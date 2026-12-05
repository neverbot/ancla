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
}

/// The working-folder bytes a merge wrote, by path, so an undo can prove nothing was edited since.
public struct MergeSnapshot: Equatable, Sendable {
    public let files: [String: Data]

    public init(files: [String: Data]) {
        self.files = files
    }
}

extension GitRepository {
    /// Written in the git folder, holding the commit being checked out, while an update writes the folder.
    static let integratingMarker = ".git/ancla-integrating"

    /// Whether an update was interrupted while writing the folder. Commits are refused until `integrate` runs again.
    public var hasInterruptedUpdate: Bool {
        SafeWriter.exists(Self.integratingMarker, under: root)
    }

    /// Brings `refs/remotes/<remote>/<branch>`, as the last fetch left it, into HEAD's branch, after undoing any
    /// update an earlier call left unfinished.
    ///
    /// A fast-forward writes only the paths that differ between HEAD and the remote commit, and only in safe mode:
    /// a file that is untracked, ignored or differs from HEAD is never overwritten or removed. Guarantees:
    /// - if any such file is in the way, nothing is written and the result is `.blockedByLocalChanges`;
    /// - if a symbolic link is added, changed or removed, or two paths would share a name on this file system,
    ///   nothing is written and the result is `.needsManualUpdate`;
    /// - after writing, every changed path is checked against the remote commit in the folder and the index; on
    ///   any difference the written paths are restored from HEAD where they still hold what was written, and the
    ///   result is `.incomplete`;
    /// - HEAD's branch moves only after that check, and only if it still points where it did.
    /// A marker in the git folder covers the time between the first write and the move of HEAD, so a crash there is
    /// undone by the next call.
    ///
    /// Nothing else may write the folder meanwhile: editor saves and this call must run one after the other (the
    /// app runs both on the repository's worker).
    ///
    /// Histories that diverged need a merge, which this does not make: they are reported as blocked with no paths.
    public func integrate(_ remote: RemoteInfo) throws -> IntegrateResult {
        try recoverInterruptedUpdate()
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
        return .blockedByLocalChanges([])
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

        let deltas = try differences(from: oldTree, to: newTree)
        let changed = Array(Set(deltas.flatMap { [$0.oldPath, $0.newPath] }.compactMap { $0 })).sorted()
        let links = deltas.filter(\.involvesLink).flatMap { [$0.oldPath, $0.newPath] }.compactMap { $0 }
        if !links.isEmpty { return .needsManualUpdate(Array(Set(links)).sorted(), .symbolicLink) }
        let collisions = try nameCollisions(in: newTree, alsoChecking: deltas.compactMap(\.oldPath))
        if !collisions.isEmpty { return .needsManualUpdate(collisions, .caseCollision) }

        if !changed.isEmpty {
            let obstructed = try obstructedFolders(deltas)
            if !obstructed.isEmpty { return .blockedByLocalChanges(obstructed) }
            // A dry run finds every conflict and invalid path before anything is written.
            if let blocked = try checkout(newTree, baseline: nil, paths: changed, dryRun: true) {
                return .blockedByLocalChanges(blocked)
            }
            try SafeWriter.write(Data(GitCommitID(id).hex.utf8), to: Self.integratingMarker, under: root)
            let mismatched: [String]
            do {
                if let blocked = try checkout(newTree, baseline: nil, paths: changed, dryRun: false) {
                    mismatched = blocked
                } else {
                    afterCheckoutForTesting?()
                    mismatched = try mismatches(changed, against: newTree)
                }
            } catch {
                try rollBack(changed, from: newTree, to: oldTree)
                throw error
            }
            if !mismatched.isEmpty {
                try rollBack(changed, from: newTree, to: oldTree)
                return .incomplete(mismatched)
            }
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
            if !changed.isEmpty { try rollBack(changed, from: newTree, to: oldTree) }
            throw error
        }
        git_reference_free(moved)
        try SafeWriter.remove(Self.integratingMarker, under: root)
        return .fastForwarded(changed: changed)
    }

    /// Undoes an update a crash interrupted: the folder goes back to HEAD for every path it would have changed,
    /// wherever it still holds what the update writes. When HEAD already moved, only the marker is left to remove.
    private func recoverInterruptedUpdate() throws {
        guard let data = try SafeWriter.read(Self.integratingMarker, under: root) else { return }
        let hex = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        var id = git_oid()
        guard git_oid_fromstr(&id, hex) == 0 else {
            git_error_clear()
            throw GitError(kind: .locked, message: "An interrupted update left a marker that cannot be read.")
        }
        let old = try headCommit()
        defer { git_commit_free(old) }
        if let old, let head = git_commit_id(old), git_oid_equal(head, &id) != 0 {
            try SafeWriter.remove(Self.integratingMarker, under: root)
            return
        }
        let newTree = try tree(of: id)
        defer { git_tree_free(newTree) }
        var oldTree: OpaquePointer?
        if let old { try GitError.call { git_commit_tree(&oldTree, old) } }
        defer { git_tree_free(oldTree) }
        let changed = Array(Set(try differences(from: oldTree, to: newTree).flatMap { [$0.oldPath, $0.newPath] }.compactMap { $0 }))
        try rollBack(changed.sorted(), from: newTree, to: oldTree)
    }

    /// Puts `paths` back as `oldTree` has them, in safe mode with `newTree` as what the folder is expected to hold:
    /// a file is restored only when it still holds what the update wrote (or what HEAD has), so text typed since is
    /// kept. The index entries of `paths` go back to `oldTree`'s. Removes the marker once done; on failure the
    /// marker stays and commits stay refused.
    private func rollBack(_ paths: [String], from newTree: OpaquePointer?, to oldTree: OpaquePointer?) throws {
        if !paths.isEmpty {
            _ = try checkout(oldTree, baseline: newTree, paths: paths, dryRun: false, allowConflicts: true)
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
        try SafeWriter.remove(Self.integratingMarker, under: root)
    }

    private func tree(of commitID: git_oid) throws -> OpaquePointer? {
        var id = commitID
        var commit: OpaquePointer?
        try GitError.call { git_commit_lookup(&commit, pointer, &id) }
        defer { git_commit_free(commit) }
        var tree: OpaquePointer?
        try GitError.call { git_commit_tree(&tree, commit) }
        return tree
    }

    /// Checks out `tree` for exactly `paths` (never every path: an empty list writes nothing) in safe mode: a file
    /// that is untracked, ignored or differs from `baseline` (HEAD when nil) is never overwritten or removed.
    /// Returns the paths in the way, having written nothing, or nil once done. With `allowConflicts` the paths in
    /// the way are skipped and the rest is written.
    private func checkout(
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
        return nil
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
            let actual = git_index_get_bypath(index, path, 0)?.pointee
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

    /// The folders an incoming file needs that the working folder holds as something else: a link, or a file the
    /// update does not itself remove. A checkout limited to the changed paths does not look at them.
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
        }
        return obstructed.sorted()
    }

    /// One difference between two trees.
    private struct Delta {
        var oldPath: String?
        var newPath: String?
        var involvesLink: Bool
    }

    /// The differences between two trees, one per path (a nil tree is empty).
    private func differences(from old: OpaquePointer?, to new: OpaquePointer?) throws -> [Delta] {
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

    /// The paths of `tree`, plus `others`, that share a name with another once letter case and Unicode
    /// composition are ignored, comparing every folder on the way as well. Sorted.
    private func nameCollisions(in tree: OpaquePointer?, alsoChecking others: [String]) throws -> [String] {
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
        // Compared as bytes: Swift strings that differ only in composition compare equal.
        var seen: [String: [UInt8]] = [:]
        var colliding: [[UInt8]: String] = [:]
        for path in collected.all + others {
            var exact = ""
            var folded = ""
            for component in path.split(separator: "/").map(String.init) {
                exact += (exact.isEmpty ? "" : "/") + component
                folded += (folded.isEmpty ? "" : "/") + component.precomposedStringWithCanonicalMapping.lowercased()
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
