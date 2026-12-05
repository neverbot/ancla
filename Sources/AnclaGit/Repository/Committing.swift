import CLibgit2
import Foundation

/// The id of a commit.
public struct GitCommitID: Hashable, Sendable {
    /// The id in hexadecimal.
    public let hex: String

    public init(hex: String) {
        self.hex = hex
    }

    init(_ id: git_oid) {
        var id = id
        var text = [CChar](repeating: 0, count: Int(GIT_OID_MAX_HEXSIZE) + 1)
        git_oid_tostr(&text, text.count, &id)
        hex = String(decoding: text.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
    }
}

extension GitRepository {
    /// Stages every change `status()` reports (so only paths `ChangeFilter` accepts) and commits it on HEAD.
    /// Returns nil when nothing was eligible.
    ///
    /// Outside a merge the index is first reset to HEAD's tree, so entries staged earlier by another tool (a rename
    /// moved again since, a file deleted after it was staged, a temporary file) never reach the commit: the commit
    /// records exactly HEAD plus the eligible changes in the folder.
    ///
    /// While a merge is in progress, refuses with `.mergeConflict` if conflicts remain; otherwise makes the merge
    /// commit (parents HEAD and every MERGE_HEAD) and clears the merge state. Refuses with `.locked` during a
    /// rebase, cherry-pick, revert, bisect or mailbox apply started elsewhere, and while an interrupted update from
    /// the remote waits for `integrate` to undo it.
    ///
    /// Refuses with `.conflictMarkers` when a file to commit holds a conflict marker line this app writes
    /// (`<<<<<<< mine`, or `>>>>>>> ` and the name of one of the repository's remotes), unless
    /// `allowingConflictMarkers`.
    public func commitChanges(
        message: String, identity: GitIdentity, date: Date = Date(), allowingConflictMarkers: Bool = false
    ) throws -> GitCommitID? {
        try commit(
            try status().changes, message: message, identity: identity, date: date,
            allowingConflictMarkers: allowingConflictMarkers)
    }

    /// The paths among `changes` whose files hold a conflict marker line this app writes, sorted.
    func pathsWithOwnConflictMarkers(_ changes: [GitChange]) throws -> [String] {
        let start = Array("<<<<<<< \(Self.mineLabel)".utf8)
        let ends = try remoteNames().map { Array(">>>>>>> \($0)".utf8) }
        func isMarker(_ line: ArraySlice<UInt8>) -> Bool {
            var line = Array(line)
            if line.last == UInt8(ascii: "\r") { line.removeLast() }
            return line == start || ends.contains(line)
        }
        var found: [String] = []
        for change in changes {
            if case .deleted = change.kind { continue }
            // A file that cannot be read as a regular file is staged, or refused, by the commit itself.
            guard let data = try? SafeWriter.read(change.path, under: root) else { continue }
            if data.split(separator: UInt8(ascii: "\n"), omittingEmptySubsequences: false).contains(where: isMarker) {
                found.append(change.path)
            }
        }
        return found.sorted { $0.utf8.lexicographicallyPrecedes($1.utf8) }
    }

    /// Commits `changes`, a list `status()` produced. A file the list names that is gone from the folder by the time
    /// it is staged is recorded as absent from the commit.
    func commit(
        _ changes: [GitChange], message: String, identity: GitIdentity, date: Date, allowingConflictMarkers: Bool = false
    ) throws -> GitCommitID? {
        let author = identity.trimmed
        guard author.isValid else {
            throw GitError(kind: .other(GIT_EINVALID.rawValue), message: "A commit needs a name and an email address without line breaks or angle brackets.")
        }
        if hasInterruptedUpdate {
            throw GitError(kind: .locked, message: "An update from the remote did not finish. Sync again to complete it.")
        }
        let merging: Bool
        switch state {
        case .clean: merging = false
        case .merging: merging = true
        case .other(let operation):
            throw GitError(kind: .locked, message: "The repository is in the middle of a \(operation) started by another program.")
        }

        var index: OpaquePointer?
        try GitError.call { git_repository_index(&index, pointer) }
        defer { git_index_free(index) }
        if merging, git_index_has_conflicts(index) != 0 {
            throw GitError(kind: .mergeConflict, message: "Some files still have changes from both sides.")
        }

        if changes.isEmpty, !merging { return nil }
        if !allowingConflictMarkers {
            let marked = try pathsWithOwnConflictMarkers(changes)
            if !marked.isEmpty {
                throw GitError(kind: .conflictMarkers(marked), message: "Conflict markers are left in \(marked.joined(separator: ", ")).")
            }
        }

        let parent = try headCommit()
        defer { git_commit_free(parent) }
        do {
            // A merge keeps the index the merge left; otherwise start from HEAD's tree.
            if !merging {
                if let parent {
                    var tree: OpaquePointer?
                    try GitError.call { git_commit_tree(&tree, parent) }
                    defer { git_tree_free(tree) }
                    try GitError.call { git_index_read_tree(index, tree) }
                } else {
                    try GitError.call { git_index_clear(index) }
                }
            }
            for change in changes {
                switch change.kind {
                case .added, .modified, .typeChanged:
                    try stage(change.path, in: index)
                case .deleted:
                    try GitError.call { git_index_remove_bypath(index, change.path) }
                case .renamed(let from):
                    try GitError.call { git_index_remove_bypath(index, from) }
                    try stage(change.path, in: index)
                }
            }
            // Written before the commit is made, on purpose: the index now holds HEAD plus the eligible changes in
            // the folder, so if the commit below fails, the index on disk still describes the folder truthfully and
            // the next save starts again from HEAD's tree.
            try GitError.call { git_index_write(index) }
        } catch {
            // The repository caches its index object: drop the half-staged state and take the file on disk again.
            git_index_read(index, 1)
            git_error_clear()
            throw error
        }

        var treeID = git_oid()
        try GitError.call { git_index_write_tree(&treeID, index) }
        if !merging, let parent, git_oid_equal(&treeID, git_commit_tree_id(parent)) != 0 { return nil }
        var tree: OpaquePointer?
        try GitError.call { git_tree_lookup(&tree, pointer, &treeID) }
        defer { git_tree_free(tree) }

        var parents: [OpaquePointer?] = parent.map { [$0] } ?? []
        if merging { parents += try mergeHeads() }
        defer { for other in parents.dropFirst() { git_commit_free(other) } }

        let signature = try Self.signature(author, date: date)
        defer { git_signature_free(signature) }

        var commitID = git_oid()
        try GitError.call {
            git_commit_create(&commitID, pointer, "HEAD", signature, signature, nil, message, tree, parents.count, &parents)
        }
        if merging {
            try GitError.call { git_repository_state_cleanup(pointer) }
            try SafeWriter.remove(Self.mergeRecord, under: root)
        }
        return GitCommitID(commitID)
    }

    /// A signature for `identity`, already trimmed and valid, at `date` in the current time zone. The caller frees it.
    static func signature(_ identity: GitIdentity, date: Date) throws -> UnsafeMutablePointer<git_signature>? {
        var signature: UnsafeMutablePointer<git_signature>?
        let seconds = git_time_t(date.timeIntervalSince1970.rounded(.down))
        let offset = Int32(TimeZone.current.secondsFromGMT(for: date) / 60)
        try GitError.call { git_signature_new(&signature, identity.name, identity.email, seconds, offset) }
        return signature
    }

    /// Adds the folder's `path` to the index, or removes it from the index when the file is gone from the folder.
    private func stage(_ path: String, in index: OpaquePointer?) throws {
        git_error_clear()
        let code = git_index_add_bypath(index, path)
        if code == GIT_ENOTFOUND.rawValue {
            git_error_clear()
            try GitError.call { git_index_remove_bypath(index, path) }
            return
        }
        try GitError.check(code)
    }

    /// The commit HEAD points at, or nil when the branch is unborn. The caller frees it.
    func headCommit() throws -> OpaquePointer? {
        guard !isUnborn else { return nil }
        var id = git_oid()
        try GitError.call { git_reference_name_to_id(&id, pointer, "HEAD") }
        var commit: OpaquePointer?
        try GitError.call { git_commit_lookup(&commit, pointer, &id) }
        return commit
    }

    /// The commits named in MERGE_HEAD, in order. The caller frees them.
    func mergeHeads() throws -> [OpaquePointer?] {
        final class Collected { var ids: [git_oid] = [] }
        let collected = Collected()
        try GitError.call {
            git_repository_mergehead_foreach(pointer, { id, payload in
                guard let id, let payload else { return -1 }
                Unmanaged<Collected>.fromOpaque(payload).takeUnretainedValue().ids.append(id.pointee)
                return 0
            }, Unmanaged.passUnretained(collected).toOpaque())
        }
        var commits: [OpaquePointer?] = []
        do {
            for var id in collected.ids {
                var commit: OpaquePointer?
                try GitError.call { git_commit_lookup(&commit, pointer, &id) }
                commits.append(commit)
            }
        } catch {
            commits.forEach { git_commit_free($0) }
            throw error
        }
        return commits
    }
}
