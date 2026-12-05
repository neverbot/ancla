import CLibgit2
import Foundation

/// One side of a conflicted path.
public enum ConflictSide: Equatable, Sendable {
    /// The version committed in this folder.
    case mine
    /// The version that came from the remote.
    case theirs
}

/// What `GitRepository.resolve(saved:)` did with the notes the user saved.
public struct SavedResolution: Equatable, Sendable {
    /// Recorded as resolved, sorted.
    public var resolved: [String]
    /// Still in conflict because their files hold conflict markers, sorted.
    public var marked: [String]

    public init(resolved: [String], marked: [String]) {
        self.resolved = resolved
        self.marked = marked
    }
}

extension GitRepository {
    /// Whether `data` still holds a conflict marker: a line starting with `<<<<<<< ` or `>>>>>>> ` (a `=======`
    /// line only counts between them, so it never matters alone). Matched as plain text, so a note that quotes a
    /// marker line (inside a code fence, say) reads as conflicted too; keeping one side resolves it.
    public static func conflictMarkers(in data: Data) -> Bool {
        let start = Array("<<<<<<< ".utf8)
        let end = Array(">>>>>>> ".utf8)
        return data.split(separator: UInt8(ascii: "\n"), omittingEmptySubsequences: false).contains { line in
            line.starts(with: start) || line.starts(with: end)
        }
    }

    /// Resolves the conflict on `path` with one side's version: writes its bytes to the file, executable when that
    /// side's is (or removes the file when that side deleted it), and records the path as resolved. Throws `.notFound` when `path` is not in
    /// conflict.
    public func keep(_ side: ConflictSide, path: String) throws {
        try folderLock.withLock { try keepHoldingLock(side, path: path) }
    }

    private func keepHoldingLock(_ side: ConflictSide, path: String) throws {
        let index = try conflictIndex()
        defer { git_index_free(index) }
        let conflict = try self.conflict(at: path, in: index)
        guard let chosen = side == .mine ? conflict.ours : conflict.theirs else {
            try SafeWriter.remove(path, under: root)
            try GitError.call { git_index_remove_bypath(index, path) }
            try GitError.call { git_index_write(index) }
            return
        }
        guard chosen.mode != GIT_FILEMODE_LINK.rawValue else {
            throw GitError(kind: .other(GIT_EINVALID.rawValue), message: "\(path) is a symbolic link on that side.")
        }
        var id = chosen.id
        var blob: OpaquePointer?
        try GitError.call { git_blob_lookup(&blob, pointer, &id) }
        defer { git_blob_free(blob) }
        let size = Int(git_blob_rawsize(blob))
        let data = git_blob_rawcontent(blob).map { Data(bytes: $0, count: size) } ?? Data()
        try SafeWriter.write(data, to: path, under: root, executable: chosen.mode == GIT_FILEMODE_BLOB_EXECUTABLE.rawValue)
        try GitError.call { git_index_add_bypath(index, path) }
        try GitError.call { git_index_write(index) }
    }

    /// Records the conflict on `path` as resolved with what the file holds now (its absence included). Refuses
    /// with `.mergeConflict` while the file still holds conflict markers, and with `.notFound` when `path` is not
    /// in conflict.
    public func markResolved(path: String) throws {
        let index = try conflictIndex()
        defer { git_index_free(index) }
        _ = try conflict(at: path, in: index)
        guard let data = try SafeWriter.read(path, under: root) else {
            try GitError.call { git_index_remove_bypath(index, path) }
            try GitError.call { git_index_write(index) }
            return
        }
        if Self.conflictMarkers(in: data) {
            throw GitError(kind: .mergeConflict, message: "\(path) still has conflict markers.")
        }
        try GitError.call { git_index_add_bypath(index, path) }
        try GitError.call { git_index_write(index) }
    }

    /// Records as resolved each of `paths` (notes the user saved) that is in conflict and whose file holds no
    /// conflict marker any more. Paths not in conflict are left alone; outside a merge nothing happens. A file
    /// that still holds a marker stays in conflict and is returned in `marked`.
    public func resolve(saved paths: [String]) throws -> SavedResolution {
        guard state == .merging, !hasInterruptedUpdate else { return SavedResolution(resolved: [], marked: []) }
        let conflicted = Set(try status().conflicts)
        var resolution = SavedResolution(resolved: [], marked: [])
        for path in Set(paths).sorted(by: { $0.utf8.lexicographicallyPrecedes($1.utf8) }) where conflicted.contains(path) {
            do {
                try markResolved(path: path)
                resolution.resolved.append(path)
            } catch let error as GitError where error.kind == .mergeConflict {
                resolution.marked.append(path)
            }
        }
        return resolution
    }

    /// The merge in progress as recorded when it stopped at conflicts, for undoing it after the repository was
    /// opened again; nil outside a merge, or when the record is missing, unreadable or names another HEAD, another
    /// incoming commit or a tree that is not there.
    public func currentMergeSnapshot() -> MergeSnapshot? {
        guard state == .merging, !hasInterruptedUpdate,
              let data = try? SafeWriter.read(Self.mergeRecord, under: root)
        else { return nil }
        let lines = String(decoding: data, as: UTF8.self).split(separator: "\n").map(String.init)
        guard lines.count == 3 else { return nil }
        var headID = git_oid()
        var incomingID = git_oid()
        var treeID = git_oid()
        defer { git_error_clear() }
        guard git_oid_fromstr(&headID, lines[0]) == 0, git_oid_fromstr(&incomingID, lines[1]) == 0,
              git_oid_fromstr(&treeID, lines[2]) == 0
        else { return nil }
        guard let head = try? headCommit() else { return nil }
        defer { git_commit_free(head) }
        guard let current = git_commit_id(head)?.pointee, GitCommitID(current).hex == lines[0],
              let incoming = try? mergeHeads()
        else { return nil }
        let incomingIDs = incoming.compactMap { git_commit_id($0)?.pointee }.map { GitCommitID($0).hex }
        incoming.forEach { git_commit_free($0) }
        guard incomingIDs == [lines[1]] else { return nil }
        guard let mergedTree = try? tree(of: treeID, peeling: true) else { return nil }
        defer { git_tree_free(mergedTree) }
        var headTree: OpaquePointer?
        guard git_commit_tree(&headTree, head) == 0 else { return nil }
        defer { git_tree_free(headTree) }
        guard let deltas = try? differences(from: headTree, to: mergedTree) else { return nil }
        var files: [String: String?] = [:]
        for path in Set(deltas.flatMap { [$0.oldPath, $0.newPath] }.compactMap { $0 }) {
            var entry: OpaquePointer?
            if git_tree_entry_bypath(&entry, mergedTree, path) == 0 {
                defer { git_tree_entry_free(entry) }
                files[path] = git_tree_entry_id(entry).map { GitCommitID($0.pointee).hex }
            } else {
                files[path] = .some(nil)
            }
        }
        return MergeSnapshot(files: files, head: lines[0], incoming: lines[1], tree: lines[2])
    }

    /// Whether `undoMerge(snapshot)` would go ahead: the merge is still in progress and every file it wrote still
    /// holds exactly what it wrote.
    public func canUndoMerge(_ snapshot: MergeSnapshot) -> Bool {
        (try? checkUndo(snapshot)) != nil
    }

    /// Ends the merge `snapshot` describes and puts the folder and the index back as HEAD has them. Local commits
    /// stay. Refuses with `.uncommittedChanges`, writing nothing, when any file the merge wrote was changed since
    /// (by typing, saving or keeping a side), so text written after the merge is never lost; refuses with
    /// `.notFound` when that merge is no longer in progress.
    ///
    /// The folder is written in safe mode with what the merge wrote as the expected content, so a file changed
    /// between the check and the write is left as it is; such paths are returned.
    @discardableResult
    public func undoMerge(_ snapshot: MergeSnapshot) throws -> [String] {
        try folderLock.withLock { try undoMergeHoldingLock(snapshot) }
    }

    private func undoMergeHoldingLock(_ snapshot: MergeSnapshot) throws -> [String] {
        try checkUndo(snapshot)
        var treeID = git_oid()
        try GitError.call { git_oid_fromstr(&treeID, snapshot.tree) }
        let mergedTree = try tree(of: treeID, peeling: true)
        defer { git_tree_free(mergedTree) }
        let head = try headCommit()
        defer { git_commit_free(head) }
        var headTree: OpaquePointer?
        if let head { try GitError.call { git_commit_tree(&headTree, head) } }
        defer { git_tree_free(headTree) }
        let record = "\(snapshot.head)\n\(snapshot.tree)\nmerge\n"
        try SafeWriter.write(Data(record.utf8), to: Self.integratingMarker, under: root)
        return try rollBack(snapshot.paths, from: mergedTree, to: headTree, endingMerge: true)
    }

    private func checkUndo(_ snapshot: MergeSnapshot) throws {
        if hasInterruptedUpdate {
            throw GitError(kind: .locked, message: "An update from the remote did not finish. Sync again to complete it.")
        }
        let gone = GitError(kind: .notFound, message: "This merge is no longer in progress.")
        guard state == .merging else { throw gone }
        let head = try headCommit()
        defer { git_commit_free(head) }
        guard let head, let headID = git_commit_id(head)?.pointee, GitCommitID(headID).hex == snapshot.head else { throw gone }
        let incoming = try mergeHeads()
        defer { incoming.forEach { git_commit_free($0) } }
        let incomingIDs = incoming.compactMap { git_commit_id($0)?.pointee }.map { GitCommitID($0).hex }
        guard incomingIDs == [snapshot.incoming] else { throw gone }

        var edited: [String] = []
        for path in snapshot.paths {
            let current: String?
            do {
                current = try fileID(path)
            } catch {
                edited.append(path)
                continue
            }
            if current != snapshot.files[path] ?? nil { edited.append(path) }
        }
        if !edited.isEmpty {
            throw GitError(kind: .uncommittedChanges, message: "Changed since the merge: \(edited.joined(separator: ", ")).")
        }
    }

    /// The repository's index, once checked that a merge is in progress and no update was interrupted. The caller
    /// frees it.
    private func conflictIndex() throws -> OpaquePointer? {
        if hasInterruptedUpdate {
            throw GitError(kind: .locked, message: "An update from the remote did not finish. Sync again to complete it.")
        }
        guard state == .merging else { throw GitError(kind: .notFound, message: "No merge is in progress.") }
        var index: OpaquePointer?
        try GitError.call { git_repository_index(&index, pointer) }
        return index
    }

    private func conflict(at path: String, in index: OpaquePointer?) throws -> ConflictEntry {
        guard let conflict = try conflictEntries(in: index).first(where: { Array($0.path.utf8) == Array(path.utf8) }) else {
            throw GitError(kind: .notFound, message: "\(path) has no conflict.")
        }
        return conflict
    }
}
