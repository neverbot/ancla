import CLibgit2
import Foundation

extension GitRepository {
    /// The label conflict markers give to the local side: `<<<<<<< mine`. The remote side is labelled with the
    /// remote's name.
    static let mineLabel = "mine"

    /// One path the merge could not settle: its blob and mode on each side, nil where that side has no file.
    struct ConflictEntry {
        struct Side {
            var id: git_oid
            var mode: UInt32
        }

        var path: String
        var ancestor: Side?
        var ours: Side?
        var theirs: Side?

        var involvesLink: Bool { involves(GIT_FILEMODE_LINK) }

        var involvesSubmodule: Bool { involves(GIT_FILEMODE_COMMIT) }

        private func involves(_ mode: git_filemode_t) -> Bool {
            [ancestor, ours, theirs].contains { $0?.mode == mode.rawValue }
        }
    }

    /// Merges the commit `incoming` into HEAD's branch, whose history diverged from it.
    ///
    /// The merge is computed in memory first, with rename detection off: a file renamed on one side and edited on
    /// the other ends up as both files. Nothing is written, and the result is `.needsManualUpdate`, when:
    /// - the remote renamed a path by letter case or Unicode composition only (`.caseCollision`), which the merge,
    ///   on a folder that takes both spellings as one name, would drop;
    /// - a conflicted path is a symbolic link on any side (`.symbolicLink`) or a submodule (`.submodule`);
    /// - a conflicted path is a file on one side and a folder on the other (`.fileFolder`).
    /// What the folder must hold is then written with the same checks as a fast-forward:
    /// - with no conflict, the merge commit (parents HEAD and `incoming`) is made before the folder is written and
    ///   HEAD's branch moves to it after the check, returning `.merged`;
    /// - with conflicts, each conflicted text file is written with conflict markers, a binary file keeps the local
    ///   version, and a file deleted on one side and changed on the other holds the changed version. The index then
    ///   records the conflicts and MERGE_HEAD the incoming commit, HEAD does not move, and the result is
    ///   `.conflicts` with a snapshot for `undoMerge`.
    /// Refuses with `.blockedByLocalChanges` while the folder has changes.
    func merge(branch: String, remote: RemoteInfo, incoming: git_oid, identity: GitIdentity?, date: Date) throws -> IntegrateResult {
        let pending = try status()
        let local = pending.changes.flatMap { change -> [String] in
            if case .renamed(let from) = change.kind { return [from, change.path] }
            return [change.path]
        } + pending.conflicts
        if !local.isEmpty { return .blockedByLocalChanges(Array(Set(local)).sorted { $0.utf8.lexicographicallyPrecedes($1.utf8) }) }

        guard let ours = try headCommit() else {
            throw GitError(kind: .unbornBranch, message: "HEAD has no commit to merge into.")
        }
        defer { git_commit_free(ours) }
        guard var oursID = git_commit_id(ours)?.pointee else {
            throw GitError(kind: .notFound, message: "HEAD's commit cannot be read.")
        }
        var theirsID = incoming
        var theirs: OpaquePointer?
        try GitError.call { git_commit_lookup(&theirs, pointer, &theirsID) }
        defer { git_commit_free(theirs) }

        var options = git_merge_options()
        try GitError.call { git_merge_options_init(&options, UInt32(GIT_MERGE_OPTIONS_VERSION)) }
        options.flags = 0
        options.file_favor = GIT_MERGE_FILE_FAVOR_NORMAL
        options.file_flags = GIT_MERGE_FILE_STYLE_MERGE.rawValue
        var merged: OpaquePointer?
        try GitError.call { git_merge_commits(&merged, pointer, ours, theirs, &options) }
        defer { git_index_free(merged) }

        var oldTree: OpaquePointer?
        try GitError.call { git_commit_tree(&oldTree, ours) }
        defer { git_tree_free(oldTree) }
        var theirTree: OpaquePointer?
        try GitError.call { git_commit_tree(&theirTree, theirs) }
        defer { git_tree_free(theirTree) }
        var baseID = git_oid()
        git_error_clear()
        let baseCode = git_merge_base(&baseID, pointer, &oursID, &theirsID)
        var baseTree: OpaquePointer?
        if baseCode == GIT_ENOTFOUND.rawValue {
            git_error_clear()
        } else {
            try GitError.check(baseCode)
            baseTree = try tree(of: baseID)
        }
        defer { git_tree_free(baseTree) }
        let respelled = try respelledPaths(base: baseTree, mine: oldTree, theirs: theirTree)
        if !respelled.isEmpty { return .needsManualUpdate(respelled, .caseCollision) }

        let conflicts = try conflictEntries(in: merged)
        func sorted(_ paths: [String]) -> [String] {
            Array(Set(paths)).sorted { $0.utf8.lexicographicallyPrecedes($1.utf8) }
        }
        let submodules = conflicts.filter(\.involvesSubmodule).map(\.path)
        if !submodules.isEmpty { return .needsManualUpdate(sorted(submodules), .submodule) }
        let linked = conflicts.filter(\.involvesLink).map(\.path)
        if !linked.isEmpty { return .needsManualUpdate(sorted(linked), .symbolicLink) }
        let clashing = fileFolderClashes(conflicts, in: merged)
        if !clashing.isEmpty { return .needsManualUpdate(sorted(clashing), .fileFolder) }
        for conflict in conflicts {
            try settleForFolder(conflict, in: merged, theirLabel: remote.name)
        }
        var treeID = git_oid()
        try GitError.call { git_index_write_tree_to(&treeID, merged, pointer) }
        var newTree: OpaquePointer?
        try GitError.call { git_tree_lookup(&newTree, pointer, &treeID) }
        defer { git_tree_free(newTree) }

        if conflicts.isEmpty {
            guard let identity else {
                throw GitError(kind: .identityMissing, message: "Merging needs a name and an email address for the merge commit.")
            }
            let author = identity.trimmed
            guard author.isValid else {
                throw GitError(kind: .other(GIT_EINVALID.rawValue), message: "A commit needs a name and an email address without line breaks or angle brackets.")
            }
            let signature = try Self.signature(author, date: date)
            defer { git_signature_free(signature) }
            var mergeID = git_oid()
            var parents: [OpaquePointer?] = [ours, theirs]
            // Made without moving any branch: HEAD's branch moves to it only once the folder holds its tree.
            try GitError.call {
                git_commit_create(
                    &mergeID, pointer, nil, signature, signature, nil, CommitMessage.merge(remote: remote.name), newTree, 2, &parents)
            }

            let changed: [String]
            let marked: Bool
            switch try writeFolder(from: oldTree, oldID: oursID, to: newTree, recordedAs: mergeID) {
            case .stopped(let result): return result
            case .written(let paths, let withMarker): (changed, marked) = (paths, withMarker)
            }
            var moved: OpaquePointer?
            do {
                try GitError.call {
                    git_reference_create_matching(&moved, pointer, "refs/heads/\(branch)", &mergeID, 1, &oursID, "pull: merge")
                }
            } catch {
                if marked { _ = try rollBack(changed, from: newTree, to: oldTree) }
                throw error
            }
            git_reference_free(moved)
            if marked { try SafeWriter.remove(Self.integratingMarker, under: root) }
            return .merged(changed: changed)
        }

        let changed: [String]
        switch try writeFolder(from: oldTree, oldID: oursID, to: newTree, recordedAs: treeID, merging: true) {
        case .stopped(let result): return result
        case .written(let paths, _): changed = paths
        }
        let snapshot: MergeSnapshot
        do {
            try recordConflicts(conflicts, over: newTree)
            let message = CommitMessage.merge(remote: remote.name) + "\n"
            try SafeWriter.write(Data((GitCommitID(oursID).hex + "\n").utf8), to: ".git/ORIG_HEAD", under: root)
            try SafeWriter.write(Data(message.utf8), to: ".git/MERGE_MSG", under: root)
            try SafeWriter.write(Data((GitCommitID(theirsID).hex + "\n").utf8), to: ".git/MERGE_HEAD", under: root)
            let record = "\(GitCommitID(oursID).hex)\n\(GitCommitID(theirsID).hex)\n\(GitCommitID(treeID).hex)\n"
            try SafeWriter.write(Data(record.utf8), to: Self.mergeRecord, under: root)
            var files: [String: String?] = [:]
            for path in changed { files[path] = try fileID(path) }
            snapshot = MergeSnapshot(
                files: files, head: GitCommitID(oursID).hex, incoming: GitCommitID(theirsID).hex, tree: GitCommitID(treeID).hex)
        } catch {
            _ = try rollBack(changed, from: newTree, to: oldTree, endingMerge: true)
            throw error
        }
        try SafeWriter.remove(Self.integratingMarker, under: root)
        let paths = conflicts.map(\.path).sorted { $0.utf8.lexicographicallyPrecedes($1.utf8) }
        return .conflicts(paths, snapshot)
    }

    /// The paths of `conflicts` that are a file where another entry of `index` (in conflict or not) is inside a
    /// folder of that name, or the other way round, together with those other paths.
    private func fileFolderClashes(_ conflicts: [ConflictEntry], in index: OpaquePointer?) -> [String] {
        let all = Set((0..<git_index_entrycount(index)).compactMap { position in
            git_index_get_byindex(index, position)?.pointee.path.map { Array(String(cString: $0).utf8) }
        })
        let slash = UInt8(ascii: "/")
        var clashing: Set<[UInt8]> = []
        for conflict in conflicts {
            let path = Array(conflict.path.utf8)
            for other in all where other != path {
                let inside = other.count > path.count && other.starts(with: path) && other[path.count] == slash
                let around = path.count > other.count && path.starts(with: other) && path[other.count] == slash
                if inside || around {
                    clashing.insert(path)
                    clashing.insert(other)
                }
            }
        }
        return clashing.map { String(decoding: $0, as: UTF8.self) }
    }

    /// The paths the remote renamed by letter case or Unicode composition only: a path of `theirs` spelled
    /// otherwise in `base` and in `mine` while the three are one name once case and composition are ignored, a
    /// rename this file system cannot tell from no change. Returned with the other spellings. Folders count. A
    /// respelling made only in `mine` is not reported: the merge keeps it.
    private func respelledPaths(base: OpaquePointer?, mine: OpaquePointer?, theirs: OpaquePointer?) throws -> [String] {
        func spellings(_ tree: OpaquePointer?) throws -> [String: Set<[UInt8]>] {
            var found: [String: Set<[UInt8]>] = [:]
            for path in try treePaths(tree) { found[Self.folded(path), default: []].insert(Array(path.utf8)) }
            return found
        }
        let inBase = try spellings(base)
        let inMine = try spellings(mine)
        var found: Set<[UInt8]> = []
        for path in try treePaths(theirs) {
            let bytes = Array(path.utf8)
            let name = Self.folded(path)
            guard let before = inBase[name], !before.contains(bytes) else { continue }
            let mineNow = inMine[name] ?? []
            if mineNow.contains(bytes) { continue }
            found.insert(bytes)
            found.formUnion(before)
            found.formUnion(mineNow)
        }
        return found.sorted { $0.lexicographicallyPrecedes($1) }.map { String(decoding: $0, as: UTF8.self) }
    }

    /// The conflicts recorded in `index`, one per path.
    func conflictEntries(in index: OpaquePointer?) throws -> [ConflictEntry] {
        var iterator: OpaquePointer?
        try GitError.call { git_index_conflict_iterator_new(&iterator, index) }
        defer { git_index_conflict_iterator_free(iterator) }
        var entries: [ConflictEntry] = []
        while true {
            var ancestor: UnsafePointer<git_index_entry>?
            var ours: UnsafePointer<git_index_entry>?
            var theirs: UnsafePointer<git_index_entry>?
            git_error_clear()
            let code = git_index_conflict_next(&ancestor, &ours, &theirs, iterator)
            if code == GIT_ITEROVER.rawValue {
                git_error_clear()
                break
            }
            try GitError.check(code)
            func side(_ entry: UnsafePointer<git_index_entry>?) -> ConflictEntry.Side? {
                entry.map { ConflictEntry.Side(id: $0.pointee.id, mode: $0.pointee.mode) }
            }
            guard let path = (ours ?? theirs ?? ancestor)?.pointee.path.map({ String(cString: $0) }) else { continue }
            entries.append(ConflictEntry(path: path, ancestor: side(ancestor), ours: side(ours), theirs: side(theirs)))
        }
        return entries
    }

    /// Replaces the conflict entries of `conflict` in the in-memory `index` with the one file the folder shows for
    /// it: the text merged with conflict markers, the local version of a binary file, or the side that still has
    /// the file when the other deleted it.
    private func settleForFolder(_ conflict: ConflictEntry, in index: OpaquePointer?, theirLabel: String) throws {
        var shown: ConflictEntry.Side?
        if let ours = conflict.ours, let theirs = conflict.theirs {
            let binary = try [conflict.ancestor, ours, theirs].contains { side in
                guard let side else { return false }
                return try isBinary(side.id)
            }
            shown = binary ? ours : try mergedWithMarkers(conflict, ours: ours, theirs: theirs, theirLabel: theirLabel)
        } else {
            shown = conflict.ours ?? conflict.theirs
        }
        git_error_clear()
        let removed = git_index_conflict_remove(index, conflict.path)
        if removed != GIT_ENOTFOUND.rawValue { try GitError.check(removed) }
        git_error_clear()
        guard let shown else { return }
        var entry = git_index_entry()
        entry.mode = shown.mode
        entry.id = shown.id
        try conflict.path.withCString { name in
            entry.path = name
            try GitError.call { git_index_add(index, &entry) }
        }
    }

    private func isBinary(_ id: git_oid) throws -> Bool {
        var id = id
        var blob: OpaquePointer?
        try GitError.call { git_blob_lookup(&blob, pointer, &id) }
        defer { git_blob_free(blob) }
        return git_blob_is_binary(blob) != 0
    }

    /// Both sides merged line by line, with `<<<<<<< mine`, `=======` and `>>>>>>> <theirLabel>` around each part
    /// that differs, stored as a blob.
    private func mergedWithMarkers(
        _ conflict: ConflictEntry, ours: ConflictEntry.Side, theirs: ConflictEntry.Side, theirLabel: String
    ) throws -> ConflictEntry.Side {
        var options = git_merge_file_options()
        try GitError.call { git_merge_file_options_init(&options, UInt32(GIT_MERGE_FILE_OPTIONS_VERSION)) }
        options.favor = GIT_MERGE_FILE_FAVOR_NORMAL
        options.flags = GIT_MERGE_FILE_STYLE_MERGE.rawValue
        var result = git_merge_file_result()
        defer { git_merge_file_result_free(&result) }
        try conflict.path.withCString { path in
            try Self.mineLabel.withCString { mine in
                try theirLabel.withCString { label in
                    options.our_label = mine
                    options.their_label = label
                    func entry(_ side: ConflictEntry.Side) -> git_index_entry {
                        var entry = git_index_entry()
                        entry.mode = side.mode
                        entry.id = side.id
                        entry.path = path
                        return entry
                    }
                    var oursEntry = entry(ours)
                    var theirsEntry = entry(theirs)
                    if let ancestor = conflict.ancestor {
                        var ancestorEntry = entry(ancestor)
                        try GitError.call {
                            git_merge_file_from_index(&result, pointer, &ancestorEntry, &oursEntry, &theirsEntry, &options)
                        }
                    } else {
                        try GitError.call { git_merge_file_from_index(&result, pointer, nil, &oursEntry, &theirsEntry, &options) }
                    }
                }
            }
        }
        mergedTextForTesting?(&result)
        // No text comes back when the merge takes a file as binary (one too large to compare, say): the folder
        // keeps mine, as for any binary file.
        guard result.ptr != nil else { return ours }
        var id = git_oid()
        try GitError.call { git_blob_create_from_buffer(&id, pointer, result.ptr, result.len) }
        return ConflictEntry.Side(id: id, mode: result.mode == 0 ? ours.mode : result.mode)
    }

    /// Sets the repository's index to `tree` with each of `conflicts` recorded as its three stages.
    private func recordConflicts(_ conflicts: [ConflictEntry], over tree: OpaquePointer?) throws {
        var index: OpaquePointer?
        try GitError.call { git_repository_index(&index, pointer) }
        defer { git_index_free(index) }
        try GitError.call { git_index_read_tree(index, tree) }
        for conflict in conflicts {
            try conflict.path.withCString { path in
                func entry(_ side: ConflictEntry.Side?) -> git_index_entry? {
                    guard let side else { return nil }
                    var entry = git_index_entry()
                    entry.mode = side.mode
                    entry.id = side.id
                    entry.path = path
                    return entry
                }
                var ancestor = entry(conflict.ancestor)
                var ours = entry(conflict.ours)
                var theirs = entry(conflict.theirs)
                _ = try withPointer(&ancestor) { ancestorPointer in
                    try withPointer(&ours) { oursPointer in
                        try withPointer(&theirs) { theirsPointer in
                            try GitError.call { git_index_conflict_add(index, ancestorPointer, oursPointer, theirsPointer) }
                        }
                    }
                }
            }
        }
        try GitError.call { git_index_write(index) }
    }

    /// The id the file at `path` hashes to as a blob; nil when no file sits there (nothing, or a folder). Throws
    /// for anything else, such as a link.
    func fileID(_ path: String) throws -> String? {
        let type = try SafeWriter.type(of: path, under: root)
        guard let type, type != S_IFDIR else { return nil }
        guard type == S_IFREG, let data = try SafeWriter.read(path, under: root) else {
            throw GitError(kind: .other(-1), message: "\(path) is not a regular file.")
        }
        var id = git_oid()
        _ = try data.withUnsafeBytes { bytes in
            try GitError.call { git_odb_hash(&id, bytes.baseAddress, bytes.count, GIT_OBJECT_BLOB) }
        }
        return GitCommitID(id).hex
    }
}

/// Runs `body` with a pointer to the value in `optional`, or nil when it holds none.
private func withPointer<T, R>(_ optional: inout T?, _ body: (UnsafeMutablePointer<T>?) throws -> R) rethrows -> R {
    guard optional != nil else { return try body(nil) }
    return try withUnsafeMutablePointer(to: &optional!) { try body($0) }
}
