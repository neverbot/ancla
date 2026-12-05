import CLibgit2
import Foundation

/// One path that differs from the last commit, counting the index and the working folder together.
public struct GitChange: Equatable, Sendable {
    public enum Kind: Equatable, Sendable {
        case added
        case modified
        case deleted
        case renamed(from: String)
        /// A file became a link or the other way round.
        case typeChanged
    }

    /// The path relative to the repository folder, `/`-separated. For a rename, the new path.
    public let path: String
    public let kind: Kind

    public init(path: String, kind: Kind) {
        self.path = path
        self.kind = kind
    }
}

/// Where the repository stands: its branch, what is not committed and how it compares with its upstream.
public struct GitStatus: Equatable, Sendable {
    /// The branch HEAD points at; nil when HEAD is detached.
    public var branch: String?
    public var isUnborn: Bool
    /// The upstream branch, as `remote/branch`.
    public var upstream: String?
    /// Changes in the index and the working folder against HEAD, filtered by `ChangeFilter`, sorted by path.
    public var changes: [GitChange]
    /// Paths with conflict entries in the index, sorted.
    public var conflicts: [String]
    /// Commits on the branch that the remote does not have.
    public var ahead: Int
    /// Commits on the upstream that the branch does not have.
    public var behind: Int
    public var state: RepositoryState

    public init(
        branch: String?, isUnborn: Bool, upstream: String?, changes: [GitChange], conflicts: [String],
        ahead: Int, behind: Int, state: RepositoryState
    ) {
        self.branch = branch
        self.isUnborn = isUnborn
        self.upstream = upstream
        self.changes = changes
        self.conflicts = conflicts
        self.ahead = ahead
        self.behind = behind
        self.state = state
    }

    public var hasUncommittedChanges: Bool { !changes.isEmpty || !conflicts.isEmpty }
}

/// Which changed paths saving may commit.
///
/// The filter applies to every change, tracked or not: a file whose name matches is never staged by the app, even
/// when it was committed on purpose elsewhere. Conflicts are never filtered, since they block a merge until resolved.
public enum ChangeFilter {
    /// False for paths saving never commits: the editor's temporary files (`.` + name + `.` + decimal number +
    /// `.tmp`, left behind only when a write is interrupted) and Finder's folder metadata.
    public static func isEligible(_ path: String) -> Bool {
        let name = path.split(separator: "/", omittingEmptySubsequences: false).last.map(String.init) ?? path
        if name == ".DS_Store" { return false }
        return !isTemporaryName(name)
    }

    private static func isTemporaryName(_ name: String) -> Bool {
        let bytes = Array(name.utf8)
        let suffix = Array(".tmp".utf8)
        guard bytes.count > suffix.count, bytes.first == UInt8(ascii: "."), bytes.suffix(suffix.count).elementsEqual(suffix)
        else { return false }
        let stem = bytes[1..<(bytes.count - suffix.count)]
        guard let dot = stem.lastIndex(of: UInt8(ascii: ".")) else { return false }
        let digits = stem[(dot + 1)...]
        let base = stem[..<dot]
        return !base.isEmpty && !digits.isEmpty && digits.allSatisfy { (UInt8(ascii: "0")...UInt8(ascii: "9")).contains($0) }
    }
}

extension GitRepository {
    /// Most commits counted for a branch that has no upstream.
    static let unpushedCountLimit = 1000

    /// The branch, the filtered changes against HEAD, the conflicts and the distance to the upstream.
    public func status() throws -> GitStatus {
        let (changes, conflicts) = try changesAndConflicts()
        let branch = headBranch
        let unborn = isUnborn
        var upstream: String?
        var ahead = 0
        var behind = 0
        if branch != nil, !unborn {
            if let distance = try upstreamDistance() {
                (upstream, ahead, behind) = (distance.name, distance.ahead, distance.behind)
            } else if try hasRemotes() {
                ahead = try unpushedCount()
            }
        }
        return GitStatus(
            branch: branch, isUnborn: unborn, upstream: upstream, changes: changes, conflicts: conflicts,
            ahead: ahead, behind: behind, state: state
        )
    }

    private func changesAndConflicts() throws -> ([GitChange], [String]) {
        var options = git_status_options()
        try GitError.call { git_status_options_init(&options, UInt32(GIT_STATUS_OPTIONS_VERSION)) }
        options.show = GIT_STATUS_SHOW_INDEX_AND_WORKDIR
        let flags: [git_status_opt_t] = [
            GIT_STATUS_OPT_INCLUDE_UNTRACKED, GIT_STATUS_OPT_RECURSE_UNTRACKED_DIRS,
            GIT_STATUS_OPT_RENAMES_HEAD_TO_INDEX, GIT_STATUS_OPT_RENAMES_INDEX_TO_WORKDIR,
            GIT_STATUS_OPT_SORT_CASE_SENSITIVELY, GIT_STATUS_OPT_EXCLUDE_SUBMODULES,
        ]
        options.flags = flags.reduce(0) { $0 | $1.rawValue }
        var list: OpaquePointer?
        try GitError.call { git_status_list_new(&list, pointer, &options) }
        defer { git_status_list_free(list) }

        var changes: [GitChange] = []
        var conflicts: [String] = []
        for position in 0..<git_status_list_entrycount(list) {
            guard let entry = git_status_byindex(list, position)?.pointee else { continue }
            let flags = entry.status.rawValue
            let index = entry.head_to_index?.pointee
            let workdir = entry.index_to_workdir?.pointee
            if flags & GIT_STATUS_CONFLICTED.rawValue != 0 {
                if let path = Self.path(workdir?.old_file) ?? Self.path(index?.old_file) ?? Self.path(workdir?.new_file) {
                    conflicts.append(path)
                }
                continue
            }
            if let change = Self.fold(flags: flags, index: index, workdir: workdir).flatMap(Self.filtered) {
                changes.append(change)
            }
        }
        changes.sort { $0.path.utf8.lexicographicallyPrecedes($1.path.utf8) }
        conflicts.sort { $0.utf8.lexicographicallyPrecedes($1.utf8) }
        return (changes, conflicts)
    }

    /// Folds the index and working-folder sides of one entry into its net change against HEAD.
    private static func fold(flags: UInt32, index: git_diff_delta?, workdir: git_diff_delta?) -> GitChange? {
        func has(_ flag: git_status_t) -> Bool { flags & flag.rawValue != 0 }
        // HEAD's path: the index side's old path, else the working side's.
        let original = path(index?.old_file) ?? path(workdir?.old_file)
        // The path now in the working folder: the working side's new path, else the index side's.
        let current = path(workdir?.new_file) ?? path(index?.new_file)
        guard let current else { return nil }

        if has(GIT_STATUS_INDEX_NEW) {
            // Added to the index and gone from the folder since: nothing to commit.
            if has(GIT_STATUS_WT_DELETED) { return nil }
            return GitChange(path: current, kind: .added)
        }
        if has(GIT_STATUS_WT_NEW) {
            // Removed from the index but still in the folder: the file is in HEAD and on disk.
            if has(GIT_STATUS_INDEX_DELETED) { return GitChange(path: current, kind: .modified) }
            return GitChange(path: current, kind: .added)
        }
        if has(GIT_STATUS_INDEX_DELETED) || has(GIT_STATUS_WT_DELETED) {
            return GitChange(path: original ?? current, kind: .deleted)
        }
        if has(GIT_STATUS_INDEX_RENAMED) || has(GIT_STATUS_WT_RENAMED), let original, original != current {
            return GitChange(path: current, kind: .renamed(from: original))
        }
        if has(GIT_STATUS_INDEX_TYPECHANGE) || has(GIT_STATUS_WT_TYPECHANGE) {
            return GitChange(path: current, kind: .typeChanged)
        }
        return GitChange(path: current, kind: .modified)
    }

    /// Drops ineligible paths; a rename with one ineligible side becomes the addition or deletion of the other.
    private static func filtered(_ change: GitChange) -> GitChange? {
        // A path ending in `/` is a nested repository that is not a registered submodule; committing it would record
        // a link to another repository, so it is never part of the changes.
        guard !change.path.hasSuffix("/") else { return nil }
        guard case .renamed(let from) = change.kind else {
            return ChangeFilter.isEligible(change.path) ? change : nil
        }
        switch (ChangeFilter.isEligible(from), ChangeFilter.isEligible(change.path)) {
        case (true, true): return change
        case (true, false): return GitChange(path: from, kind: .deleted)
        case (false, true): return GitChange(path: change.path, kind: .added)
        case (false, false): return nil
        }
    }

    private static func path(_ file: git_diff_file?) -> String? {
        guard let file, let path = file.path else { return nil }
        return String(cString: path)
    }

    /// The upstream of HEAD's branch and the distance to it, or nil when the branch has none or its settings are
    /// unusable.
    private func upstreamDistance() throws -> (name: String, ahead: Int, behind: Int)? {
        var head: OpaquePointer?
        try GitError.call { git_repository_head(&head, pointer) }
        defer { git_reference_free(head) }
        var upstream: OpaquePointer?
        git_error_clear()
        // Not found, or settings that name no valid branch (a malformed `branch.<name>.merge`): no upstream.
        guard git_branch_upstream(&upstream, head) == 0 else {
            git_error_clear()
            return nil
        }
        defer { git_reference_free(upstream) }
        guard let local = git_reference_target(head)?.pointee, let remote = git_reference_target(upstream)?.pointee
        else { return nil }
        let name = git_reference_shorthand(upstream).map { String(cString: $0) } ?? ""
        var ahead = 0
        var behind = 0
        var localID = local
        var remoteID = remote
        try GitError.call { git_graph_ahead_behind(&ahead, &behind, pointer, &localID, &remoteID) }
        return (name, ahead, behind)
    }

    private func hasRemotes() throws -> Bool {
        var names = git_strarray()
        try GitError.call { git_remote_list(&names, pointer) }
        defer { git_strarray_dispose(&names) }
        return names.count > 0
    }

    /// Commits reachable from HEAD and from no remote-tracking branch, up to `unpushedCountLimit`.
    private func unpushedCount() throws -> Int {
        var walk: OpaquePointer?
        try GitError.call { git_revwalk_new(&walk, pointer) }
        defer { git_revwalk_free(walk) }
        try GitError.call { git_revwalk_push_head(walk) }
        try GitError.call { git_revwalk_hide_glob(walk, "refs/remotes/*") }
        var id = git_oid()
        var count = 0
        while count < Self.unpushedCountLimit {
            git_error_clear()
            let code = git_revwalk_next(&id, walk)
            if code == GIT_ITEROVER.rawValue {
                git_error_clear()
                break
            }
            try GitError.check(code)
            count += 1
        }
        return count
    }
}
