import CLibgit2
import Foundation

/// What bringing the remote branch into the local one did.
public enum IntegrateResult: Equatable, Sendable {
    /// Why an update is left to the user.
    public enum ManualReason: Equatable, Sendable {
        /// A symbolic link is added, changed or removed. Links are kept as plain files holding their target, which
        /// cannot be told apart from an edit.
        case symbolicLink
        /// Two paths differ only in letter case or Unicode composition, which this file system takes as one name.
        case caseCollision
        /// One side has a file where the other has a folder of the same name.
        case fileFolder
        /// A submodule entry is in conflict.
        case submodule
    }

    case upToDate
    /// The branch moved to the remote's commit; the paths whose content changed in the working folder.
    case fastForwarded(changed: [String])
    /// A merge commit was made; the paths whose content changed in the working folder.
    case merged(changed: [String])
    /// The merge stopped with these paths in conflict; the snapshot holds the bytes it wrote.
    case conflicts([String], MergeSnapshot)
    /// Updating the folder would overwrite uncommitted work in these paths; nothing was written.
    case blockedByLocalChanges([String])
    /// The update touches these paths in a way that is not applied automatically; nothing was written.
    case needsManualUpdate([String], ManualReason)
    /// The folder did not end up as the remote's commit for these paths; the update was undone where the folder
    /// still held what it wrote, and HEAD did not move.
    case incomplete([String])
    /// The remote branch does not exist yet.
    case nothingOnRemote
    /// An earlier update was interrupted; this call only dealt with it. Integrating again continues.
    case recoveredInterruptedUpdate(InterruptedUpdate)
}

/// What happened to an update that a crash or a failure interrupted while it was writing the folder.
public enum InterruptedUpdate: Equatable, Sendable {
    public enum Reason: Equatable, Sendable {
        /// HEAD is on neither the commit the update started from nor the one it was bringing in.
        case headMovedElsewhere
        /// The record of the update, or the commits it names, cannot be read.
        case unreadable
    }

    /// HEAD had not moved: the folder went back to HEAD wherever it still held what the update writes or what
    /// HEAD has. The paths that held something else (text typed since, or a file cut off mid-write) were left as
    /// they are.
    case rolledBack(unrestored: [String])
    /// HEAD had already moved to the incoming commit; nothing was left to do.
    case completed
    /// The record was dropped without writing anything in the folder.
    case abandoned(Reason)
}

/// What a merge that stopped at conflicts wrote in the working folder, so an undo can prove nothing was edited
/// since.
public struct MergeSnapshot: Equatable, Sendable {
    /// For each path the merge wrote, the id its bytes hash to as a git blob right after the merge, or nil when the
    /// merge left no file there.
    let files: [String: String?]
    /// The commit HEAD was on.
    let head: String
    /// The commit being merged in.
    let incoming: String
    /// The tree the folder was written from.
    let tree: String

    /// The commit being merged in, as a hexadecimal id.
    public var incomingCommit: String { incoming }

    /// The paths the merge wrote, sorted.
    public var paths: [String] {
        files.keys.sorted { $0.utf8.lexicographicallyPrecedes($1.utf8) }
    }
}

extension GitRepository {
    /// Written in the git folder while an update writes the folder: the commit HEAD was on (`-` for none) and the
    /// commit being brought in, one per line. An update that leaves a merge in progress records the tree it writes in
    /// place of the commit, and a third line `merge`.
    static let integratingMarker = ".git/ancla-integrating"
    /// Beside MERGE_HEAD while a merge that stopped at conflicts waits: HEAD's commit, the incoming commit and the
    /// tree the folder was written from, one per line, so the merge can be undone after the folder is opened again.
    static let mergeRecord = ".git/ancla-merge"

    /// Whether an update was interrupted while writing the folder. Commits are refused until `integrate` runs again.
    public var hasInterruptedUpdate: Bool {
        SafeWriter.exists(Self.integratingMarker, under: root)
    }

    /// Forgets an interrupted update without writing anything in the folder, so commits are accepted again. What
    /// the update had written stays and shows as changes.
    public func abandonInterruptedUpdate() throws {
        try SafeWriter.remove(Self.integratingMarker, under: root)
    }

    /// Brings `refs/remotes/<remote>/<branch>`, as the last fetch left it, into HEAD's branch: a fast-forward when
    /// HEAD is behind, a merge when both sides have commits. When an earlier update was left unfinished, deals with
    /// that only and returns `.recoveredInterruptedUpdate`. `identity` and `date` sign a merge commit; a merge that
    /// needs a commit throws `.identityMissing` without one, having written nothing.
    ///
    /// An update writes only the paths that differ between HEAD and what the folder must hold, and only in safe
    /// mode: a file that is untracked, ignored or differs from HEAD is never overwritten or removed. Guarantees:
    /// - if any such file is in the way, nothing is written and the result is `.blockedByLocalChanges`;
    /// - if a symbolic link is added, changed or removed, or two paths of the incoming commit (or one of them and
    ///   an untracked file) would share a name on this file system, nothing is written and the result is
    ///   `.needsManualUpdate`;
    /// - if an incoming file needs a folder where the folder holds something else, or replaces a folder that holds
    ///   anything besides the tracked files the update removes, nothing is written and the result is
    ///   `.blockedByLocalChanges`;
    /// - after writing, every changed path is checked against the remote commit in the folder and the index; on
    ///   any difference the written paths are restored from HEAD where they still hold what was written, and the
    ///   result is `.incomplete`;
    /// - HEAD's branch moves only after that check, and only if it still points where it did.
    /// A marker in the git folder covers the time between the first write and the move of HEAD (or the recording of
    /// a merge in progress), so a crash there is undone by the next call.
    ///
    /// A merge also refuses to start while the folder has any change `status()` reports (the caller commits first),
    /// so conflict markers are written only into files that hold exactly what HEAD has. See `merge` for what a
    /// merge writes.
    ///
    /// Nothing else may write the folder meanwhile: the call holds `folderLock` throughout, and other writers of the
    /// folder take it too.
    public func integrate(_ remote: RemoteInfo, identity: GitIdentity? = nil, date: Date = Date()) throws -> IntegrateResult {
        try folderLock.withLock { try integrateHoldingLock(remote, identity: identity, date: date) }
    }

    private func integrateHoldingLock(_ remote: RemoteInfo, identity: GitIdentity?, date: Date) throws -> IntegrateResult {
        if let recovered = try recoverInterruptedUpdate() { return .recoveredInterruptedUpdate(recovered) }
        switch state {
        case .clean: break
        case .merging: throw GitError(kind: .mergeConflict, message: "A merge is in progress.")
        case .other(let operation):
            throw GitError(kind: .locked, message: "The repository is in the middle of a \(operation) started by another program.")
        }
        guard let branch = headBranch else {
            throw GitError(kind: .other(GIT_EINVALID.rawValue), message: "HEAD does not name a branch.")
        }

        var target: OpaquePointer?
        git_error_clear()
        let code = git_reference_lookup(&target, pointer, "refs/remotes/\(remote.name)/\(remote.remoteBranch)")
        if code == GIT_ENOTFOUND.rawValue {
            git_error_clear()
            return .nothingOnRemote
        }
        try GitError.check(code)
        defer { git_reference_free(target) }

        var annotated: OpaquePointer?
        try GitError.call { git_annotated_commit_from_ref(&annotated, pointer, target) }
        defer { git_annotated_commit_free(annotated) }
        var analysis = git_merge_analysis_t(rawValue: 0)
        var preference = git_merge_preference_t(rawValue: 0)
        var heads: [OpaquePointer?] = [annotated]
        try GitError.call { git_merge_analysis(&analysis, &preference, pointer, &heads, 1) }

        func has(_ flag: git_merge_analysis_t) -> Bool { analysis.rawValue & flag.rawValue != 0 }
        if has(GIT_MERGE_ANALYSIS_UP_TO_DATE) { return .upToDate }
        if has(GIT_MERGE_ANALYSIS_UNBORN) || has(GIT_MERGE_ANALYSIS_FASTFORWARD) {
            guard let id = git_annotated_commit_id(annotated)?.pointee else {
                throw GitError(kind: .notFound, message: "The remote branch has no commit.")
            }
            return try fastForward(branch: branch, to: id)
        }
        guard let id = git_annotated_commit_id(annotated)?.pointee else {
            throw GitError(kind: .notFound, message: "The remote branch has no commit.")
        }
        return try merge(branch: branch, remote: remote, incoming: id, identity: identity, date: date)
    }

    private func fastForward(branch: String, to id: git_oid) throws -> IntegrateResult {
        var id = id
        let newTree = try tree(of: id)
        defer { git_tree_free(newTree) }
        let old = try headCommit()
        defer { git_commit_free(old) }
        var oldTree: OpaquePointer?
        if let old { try GitError.call { git_commit_tree(&oldTree, old) } }
        defer { git_tree_free(oldTree) }
        let oldID = old.flatMap { git_commit_id($0)?.pointee }

        let changed: [String]
        let marked: Bool
        switch try writeFolder(from: oldTree, oldID: oldID, to: newTree, recordedAs: id) {
        case .stopped(let result): return result
        case .written(let paths, let withMarker): (changed, marked) = (paths, withMarker)
        }

        let name = "refs/heads/\(branch)"
        let message = "pull: fast-forward"
        var moved: OpaquePointer?
        do {
            if var oldID {
                // Moves the branch only if nothing else moved it since HEAD was read.
                try GitError.call { git_reference_create_matching(&moved, pointer, name, &id, 1, &oldID, message) }
            } else {
                try GitError.call { git_reference_create(&moved, pointer, name, &id, 0, message) }
            }
        } catch {
            if marked { _ = try rollBack(changed, from: newTree, to: oldTree) }
            throw error
        }
        git_reference_free(moved)
        if marked { try SafeWriter.remove(Self.integratingMarker, under: root) }
        return .fastForwarded(changed: changed)
    }

    /// How writing the folder for an update ended.
    enum FolderUpdate {
        /// The folder and the index hold the new tree for `changed`. With `marked`, the marker is in place and the
        /// caller removes it, or rolls back, once its last step is done.
        case written(changed: [String], marked: Bool)
        /// Nothing is left written; the update ends with this result.
        case stopped(IntegrateResult)
    }

    /// Writes the paths that differ between `oldTree` (HEAD's) and `newTree`, with every check `integrate`
    /// promises. The marker records `oldID` and `newID`; with `merging`, `newID` is `newTree`'s id and the marker is
    /// written even when no path changes, since the caller goes on to record a merge in progress.
    func writeFolder(
        from oldTree: OpaquePointer?, oldID: git_oid?, to newTree: OpaquePointer?, recordedAs newID: git_oid,
        merging: Bool = false
    ) throws -> FolderUpdate {
        let deltas = try differences(from: oldTree, to: newTree)
        let changed = Array(Set(deltas.flatMap { [$0.oldPath, $0.newPath] }.compactMap { $0 })).sorted()
        let links = deltas.filter(\.involvesLink).flatMap { [$0.oldPath, $0.newPath] }.compactMap { $0 }
        if !links.isEmpty { return .stopped(.needsManualUpdate(Array(Set(links)).sorted(), .symbolicLink)) }
        let collisions = try nameCollisions(in: newTree, alsoChecking: try untrackedPaths())
        if !collisions.isEmpty { return .stopped(.needsManualUpdate(collisions, .caseCollision)) }

        if !changed.isEmpty {
            let obstructed = try obstructedFolders(deltas)
            if !obstructed.isEmpty { return .stopped(.blockedByLocalChanges(obstructed)) }
            // A dry run finds every conflict and invalid path before anything is written.
            if let blocked = try checkout(newTree, baseline: nil, paths: changed, dryRun: true) {
                return .stopped(.blockedByLocalChanges(blocked))
            }
        }
        guard !changed.isEmpty || merging else { return .written(changed: [], marked: false) }

        let record = "\(oldID.map { GitCommitID($0).hex } ?? "-")\n\(GitCommitID(newID).hex)\n" + (merging ? "merge\n" : "")
        try SafeWriter.write(Data(record.utf8), to: Self.integratingMarker, under: root)
        let mismatched: [String]
        do {
            if changed.isEmpty {
                mismatched = []
            } else if let blocked = try checkout(newTree, baseline: nil, paths: changed, dryRun: false) {
                mismatched = blocked
            } else {
                afterCheckoutForTesting?()
                mismatched = try mismatches(changed, against: newTree)
            }
        } catch {
            _ = try rollBack(changed, from: newTree, to: oldTree, endingMerge: merging)
            throw error
        }
        if !mismatched.isEmpty {
            _ = try rollBack(changed, from: newTree, to: oldTree, endingMerge: merging)
            return .stopped(.incomplete(mismatched))
        }
        return .written(changed: changed, marked: true)
    }

    /// Deals with an update a crash or a failure interrupted, if any. With HEAD still on the commit the update
    /// started from, the folder goes back to HEAD wherever it still holds what the update writes; with HEAD on the
    /// incoming commit, only the record is removed; otherwise, and when the record or its commits cannot be read,
    /// the record is dropped and nothing in the folder is touched.
    public func recoverInterruptedUpdate() throws -> InterruptedUpdate? {
        try folderLock.withLock { try recoverHoldingLock() }
    }

    private func recoverHoldingLock() throws -> InterruptedUpdate? {
        guard let data = try SafeWriter.read(Self.integratingMarker, under: root) else { return nil }
        let lines = String(decoding: data, as: UTF8.self).split(separator: "\n").map(String.init)
        var oldID = git_oid()
        var newID = git_oid()
        let merging = lines.count == 3 && lines[2] == "merge"
        let parsed = (lines.count == 2 || merging) && (lines[0] == "-" || git_oid_fromstr(&oldID, lines[0]) == 0)
            && git_oid_fromstr(&newID, lines[1]) == 0
        git_error_clear()
        let head = try headCommit()
        defer { git_commit_free(head) }
        let headID = head.flatMap { git_commit_id($0)?.pointee }
        guard parsed, let newTree = try? tree(of: newID, peeling: merging) else {
            try abandonInterruptedUpdate()
            return .abandoned(.unreadable)
        }
        defer { git_tree_free(newTree) }
        func same(_ a: git_oid?, _ b: git_oid?) -> Bool {
            guard var a, var b else { return a == nil && b == nil }
            return git_oid_equal(&a, &b) != 0
        }
        if !merging, same(headID, newID) {
            try abandonInterruptedUpdate()
            return .completed
        }
        guard same(headID, lines.first == "-" ? nil : oldID) else {
            try abandonInterruptedUpdate()
            return .abandoned(.headMovedElsewhere)
        }
        var oldTree: OpaquePointer?
        if let head {
            guard git_commit_tree(&oldTree, head) == 0 else {
                git_error_clear()
                try abandonInterruptedUpdate()
                return .abandoned(.unreadable)
            }
        }
        defer { git_tree_free(oldTree) }
        let changed = Set(try differences(from: oldTree, to: newTree).flatMap { [$0.oldPath, $0.newPath] }.compactMap { $0 })
        return .rolledBack(unrestored: try rollBack(changed.sorted(), from: newTree, to: oldTree, endingMerge: merging))
    }

    /// Puts `paths` back as `oldTree` has them, in safe mode with `newTree` as what the folder is expected to hold:
    /// a file is restored only when it still holds what the update wrote (or what HEAD has), so text typed since is
    /// kept. The index entries of `paths` go back to `oldTree`'s. With `endingMerge`, the whole index goes back to
    /// `oldTree` and the merge state files are removed. Removes the marker once done and returns the paths left as
    /// they were; on failure the marker stays and commits stay refused until `abandonInterruptedUpdate`.
    func rollBack(
        _ paths: [String], from newTree: OpaquePointer?, to oldTree: OpaquePointer?, endingMerge: Bool = false
    ) throws -> [String] {
        var skipped: [String] = []
        if endingMerge {
            var index: OpaquePointer?
            try GitError.call { git_repository_index(&index, pointer) }
            defer { git_index_free(index) }
            // The index first holds what the merge wrote, conflicts dropped, so the checkout below compares the
            // folder with that.
            try GitError.call { git_index_read_tree(index, newTree) }
            try GitError.call { git_index_write(index) }
            if !paths.isEmpty {
                skipped = try checkout(oldTree, baseline: newTree, paths: paths, dryRun: false, allowConflicts: true) ?? []
            }
            if let oldTree {
                try GitError.call { git_index_read_tree(index, oldTree) }
            } else {
                try GitError.call { git_index_clear(index) }
            }
            try GitError.call { git_index_write(index) }
            try GitError.call { git_repository_state_cleanup(pointer) }
            try SafeWriter.remove(Self.mergeRecord, under: root)
        } else if !paths.isEmpty {
            skipped = try checkout(oldTree, baseline: newTree, paths: paths, dryRun: false, allowConflicts: true) ?? []
            var index: OpaquePointer?
            try GitError.call { git_repository_index(&index, pointer) }
            defer { git_index_free(index) }
            for path in paths {
                var entry: OpaquePointer?
                if let oldTree, git_tree_entry_bypath(&entry, oldTree, path) == 0 {
                    defer { git_tree_entry_free(entry) }
                    var indexEntry = git_index_entry()
                    indexEntry.mode = git_tree_entry_filemode(entry).rawValue
                    indexEntry.id = git_tree_entry_id(entry).pointee
                    try path.withCString { name in
                        indexEntry.path = name
                        try GitError.call { git_index_add(index, &indexEntry) }
                    }
                } else {
                    git_error_clear()
                    git_index_remove_bypath(index, path)
                    git_error_clear()
                }
            }
            try GitError.call { git_index_write(index) }
        }
        // A skipped path may already hold what HEAD has (a file the update had not removed yet).
        let unrestored = skipped.isEmpty ? [] : try mismatches(skipped, against: oldTree)
        try SafeWriter.remove(Self.integratingMarker, under: root)
        return unrestored
    }

    /// The tree of the commit `commitID`; with `peeling`, `commitID` may also name a tree. The caller frees it.
    func tree(of commitID: git_oid, peeling: Bool = false) throws -> OpaquePointer? {
        var id = commitID
        var object: OpaquePointer?
        try GitError.call { git_object_lookup(&object, pointer, &id, peeling ? GIT_OBJECT_ANY : GIT_OBJECT_COMMIT) }
        defer { git_object_free(object) }
        var tree: OpaquePointer?
        try GitError.call { git_object_peel(&tree, object, GIT_OBJECT_TREE) }
        return tree
    }

    /// Checks out `tree` for exactly `paths` (never every path: an empty list writes nothing) in safe mode: a file
    /// that is untracked, ignored or differs from `baseline` (HEAD when nil) is never overwritten or removed.
    /// Returns the paths in the way, having written nothing, or nil once done. With `allowConflicts` the paths in
    /// the way are skipped, the rest is written and the skipped paths are returned.
    func checkout(
        _ tree: OpaquePointer?, baseline: OpaquePointer?, paths: [String], dryRun: Bool, allowConflicts: Bool = false
    ) throws -> [String]? {
        guard !paths.isEmpty else { return nil }
        final class Blocked { var paths: [String] = [] }
        let blocked = Blocked()
        var options = git_checkout_options()
        try GitError.call { git_checkout_options_init(&options, UInt32(GIT_CHECKOUT_OPTIONS_VERSION)) }
        options.checkout_strategy = GIT_CHECKOUT_SAFE.rawValue | GIT_CHECKOUT_DONT_OVERWRITE_IGNORED.rawValue
            | GIT_CHECKOUT_DISABLE_PATHSPEC_MATCH.rawValue
            | (dryRun ? GIT_CHECKOUT_DRY_RUN.rawValue : 0)
            | (allowConflicts ? GIT_CHECKOUT_ALLOW_CONFLICTS.rawValue : 0)
        options.baseline = baseline
        options.notify_flags = GIT_CHECKOUT_NOTIFY_CONFLICT.rawValue
        options.notify_payload = Unmanaged.passUnretained(blocked).toOpaque()
        options.notify_cb = { _, path, _, _, _, payload in
            if let path, let payload {
                Unmanaged<Blocked>.fromOpaque(payload).takeUnretainedValue().paths.append(String(cString: path))
            }
            return 0
        }
        let strings = paths.map { strdup($0) }
        defer { strings.forEach { free($0) } }
        var pointers: [UnsafeMutablePointer<CChar>?] = strings
        git_error_clear()
        let code = withExtendedLifetime(blocked) {
            pointers.withUnsafeMutableBufferPointer { buffer in
                options.paths = git_strarray(strings: buffer.baseAddress, count: buffer.count)
                return git_checkout_tree(pointer, tree, &options)
            }
        }
        if code == GIT_ECONFLICT.rawValue {
            git_error_clear()
            return Array(Set(blocked.paths)).sorted()
        }
        try GitError.check(code)
        return allowConflicts ? Array(Set(blocked.paths)).sorted() : nil
    }

    /// Those of `paths` where the folder or the index does not hold what `tree` has: a different or missing file,
    /// something left where the tree has nothing, or an index entry with another id or mode.
    private func mismatches(_ paths: [String], against tree: OpaquePointer?) throws -> [String] {
        var wrong = Set<String>()
        var options = git_status_options()
        try GitError.call { git_status_options_init(&options, UInt32(GIT_STATUS_OPTIONS_VERSION)) }
        options.show = GIT_STATUS_SHOW_INDEX_AND_WORKDIR
        let flags: [git_status_opt_t] = [
            GIT_STATUS_OPT_INCLUDE_UNTRACKED, GIT_STATUS_OPT_RECURSE_UNTRACKED_DIRS, GIT_STATUS_OPT_INCLUDE_IGNORED,
            GIT_STATUS_OPT_RECURSE_IGNORED_DIRS, GIT_STATUS_OPT_DISABLE_PATHSPEC_MATCH, GIT_STATUS_OPT_EXCLUDE_SUBMODULES,
        ]
        options.flags = flags.reduce(0) { $0 | $1.rawValue }
        let strings = paths.map { strdup($0) }
        defer { strings.forEach { free($0) } }
        var pointers: [UnsafeMutablePointer<CChar>?] = strings
        var list: OpaquePointer?
        try pointers.withUnsafeMutableBufferPointer { buffer in
            options.pathspec = git_strarray(strings: buffer.baseAddress, count: buffer.count)
            try GitError.call { git_status_list_new(&list, pointer, &options) }
        }
        defer { git_status_list_free(list) }
        let workdirFlags = GIT_STATUS_WT_NEW.rawValue | GIT_STATUS_WT_MODIFIED.rawValue | GIT_STATUS_WT_DELETED.rawValue
            | GIT_STATUS_WT_TYPECHANGE.rawValue | GIT_STATUS_WT_RENAMED.rawValue | GIT_STATUS_WT_UNREADABLE.rawValue
            | GIT_STATUS_IGNORED.rawValue | GIT_STATUS_CONFLICTED.rawValue
        for position in 0..<git_status_list_entrycount(list) {
            guard let entry = git_status_byindex(list, position)?.pointee, entry.status.rawValue & workdirFlags != 0 else { continue }
            let delta = entry.index_to_workdir?.pointee ?? entry.head_to_index?.pointee
            if let path = (delta?.new_file.path ?? delta?.old_file.path).map({ String(cString: $0) }) { wrong.insert(path) }
        }

        var index: OpaquePointer?
        try GitError.call { git_repository_index(&index, pointer) }
        defer { git_index_free(index) }
        for path in paths {
            var expected: OpaquePointer?
            let found = git_tree_entry_bypath(&expected, tree, path) == 0
            git_error_clear()
            defer { if found { git_tree_entry_free(expected) } }
            // A file the update replaces with a folder of the same name is absent as a file.
            let inTree = found && git_tree_entry_type(expected) != GIT_OBJECT_TREE
            // With `core.ignorecase` the lookup also finds an entry spelled in another case: that one does not count.
            let actual = (git_index_get_bypath(index, path, 0)?.pointee)
                .flatMap { entry in entry.path.map { Array(String(cString: $0).utf8) } == Array(path.utf8) ? entry : nil }
            if inTree {
                guard var actual, actual.mode == git_tree_entry_filemode(expected).rawValue,
                      git_oid_equal(&actual.id, git_tree_entry_id(expected)) != 0
                else { wrong.insert(path); continue }
            } else if actual != nil {
                wrong.insert(path)
            }
        }
        return wrong.sorted()
    }

    /// The places where the update would lose something in the working folder that a checkout limited to the
    /// changed paths does not look at: a folder an incoming file needs that is held by a link or by a file the
    /// update does not remove; and a folder an incoming file replaces that holds anything besides the tracked files
    /// the update removes (an untracked note, a link, `.DS_Store`).
    private func obstructedFolders(_ deltas: [Delta]) throws -> [String] {
        let removed = Set(deltas.compactMap { $0.newPath == nil ? $0.oldPath : nil })
        var obstructed = Set<String>()
        for path in deltas.compactMap(\.newPath) {
            var prefix = ""
            for component in path.split(separator: "/").dropLast() {
                prefix += (prefix.isEmpty ? "" : "/") + component
                let type: mode_t?
                do {
                    type = try SafeWriter.type(of: prefix, under: root)
                } catch {
                    obstructed.insert(prefix)
                    break
                }
                guard let type else { break }
                if type == S_IFDIR { continue }
                if type != S_IFREG || !removed.contains(prefix) { obstructed.insert(prefix) }
                break
            }
            let type: mode_t?
            do {
                type = try SafeWriter.type(of: path, under: root)
            } catch {
                continue
            }
            if type == S_IFDIR {
                let held = (try? SafeWriter.contents(of: path, under: root)) ?? [path + "/"]
                if !held.allSatisfy(removed.contains) { obstructed.insert(path) }
            }
        }
        return obstructed.sorted()
    }

    /// The untracked files in the working folder, not counting ignored ones.
    private func untrackedPaths() throws -> [String] {
        var options = git_status_options()
        try GitError.call { git_status_options_init(&options, UInt32(GIT_STATUS_OPTIONS_VERSION)) }
        options.show = GIT_STATUS_SHOW_WORKDIR_ONLY
        options.flags = GIT_STATUS_OPT_INCLUDE_UNTRACKED.rawValue | GIT_STATUS_OPT_RECURSE_UNTRACKED_DIRS.rawValue
            | GIT_STATUS_OPT_EXCLUDE_SUBMODULES.rawValue
        var list: OpaquePointer?
        try GitError.call { git_status_list_new(&list, pointer, &options) }
        defer { git_status_list_free(list) }
        return (0..<git_status_list_entrycount(list)).compactMap { position in
            guard let entry = git_status_byindex(list, position)?.pointee,
                  entry.status.rawValue & GIT_STATUS_WT_NEW.rawValue != 0,
                  let path = entry.index_to_workdir?.pointee.new_file.path
            else { return nil }
            return String(cString: path)
        }
    }

    /// One difference between two trees.
    struct Delta {
        var oldPath: String?
        var newPath: String?
        var involvesLink: Bool
    }

    /// The differences between two trees, one per path (a nil tree is empty).
    func differences(from old: OpaquePointer?, to new: OpaquePointer?) throws -> [Delta] {
        var diff: OpaquePointer?
        try GitError.call { git_diff_tree_to_tree(&diff, pointer, old, new, nil) }
        defer { git_diff_free(diff) }
        return (0..<git_diff_num_deltas(diff)).compactMap { position in
            guard let delta = git_diff_get_delta(diff, position)?.pointee else { return nil }
            let link = GIT_FILEMODE_LINK.rawValue
            func path(_ file: git_diff_file, exists: Bool) -> String? {
                exists ? file.path.map { String(cString: $0) } : nil
            }
            return Delta(
                oldPath: path(delta.old_file, exists: delta.status != GIT_DELTA_ADDED),
                newPath: path(delta.new_file, exists: delta.status != GIT_DELTA_DELETED),
                involvesLink: UInt32(delta.old_file.mode) == link || UInt32(delta.new_file.mode) == link
            )
        }
    }

    /// Every path of `tree`, folders included, in walk order (a nil tree has none).
    func treePaths(_ tree: OpaquePointer?) throws -> [String] {
        guard let tree else { return [] }
        final class Paths { var all: [String] = [] }
        let collected = Paths()
        try GitError.call {
            git_tree_walk(tree, GIT_TREEWALK_PRE, { root, entry, payload in
                guard let root, let entry, let payload else { return -1 }
                let name = String(cString: root) + String(cString: git_tree_entry_name(entry))
                Unmanaged<Paths>.fromOpaque(payload).takeUnretainedValue().all.append(name)
                return 0
            }, Unmanaged.passUnretained(collected).toOpaque())
        }
        return collected.all
    }

    /// `path` with letter case and Unicode composition folded, the way this file system compares names.
    /// `lowercased()` approximates APFS's case folding.
    static func folded(_ path: String) -> String {
        path.precomposedStringWithCanonicalMapping.lowercased()
    }

    /// The paths of `tree`, plus `others`, that share a name with another once letter case and Unicode
    /// composition are ignored, comparing every folder on the way as well. Sorted.
    ///
    /// `lowercased()` approximates the case folding of the file system (APFS folds a few characters differently);
    /// the check after writing covers what it misses.
    private func nameCollisions(in tree: OpaquePointer?, alsoChecking others: [String]) throws -> [String] {
        let all = try treePaths(tree)
        // Compared as bytes: Swift strings that differ only in composition compare equal.
        var seen: [String: [UInt8]] = [:]
        var colliding: [[UInt8]: String] = [:]
        for path in all + others {
            var exact = ""
            var folded = ""
            for component in path.split(separator: "/").map(String.init) {
                exact += (exact.isEmpty ? "" : "/") + component
                folded += (folded.isEmpty ? "" : "/") + Self.folded(component)
                let bytes = Array(exact.utf8)
                if let first = seen[folded] {
                    if first != bytes {
                        colliding[first] = String(decoding: first, as: UTF8.self)
                        colliding[bytes] = exact
                    }
                } else {
                    seen[folded] = bytes
                }
            }
        }
        return colliding.keys.sorted { $0.lexicographicallyPrecedes($1) }.compactMap { colliding[$0] }
    }
}
