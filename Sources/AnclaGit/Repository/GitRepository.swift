import CLibgit2
import Darwin
import Foundation

/// What the repository is in the middle of, as left by this app or by another tool.
public enum RepositoryState: Equatable, Sendable {
    case clean
    case merging
    /// A rebase, cherry-pick, revert, bisect or mailbox apply started elsewhere.
    case other(String)
}

/// A working repository whose `.git` folder sits directly in the chosen folder. Not thread-safe: create and use it
/// only inside `GitWorker.run`.
public final class GitRepository {
    let pointer: OpaquePointer
    public let root: URL

    /// Settings forced on every repository, above anything its own configuration says. Held in memory only.
    static let overrides = """
        [core]
        \tsymlinks = false
        \tprotectHFS = true
        \tprotectNTFS = true
        \tfsmonitor = false
        \thooksPath = /dev/null
        [merge]
        \tconflictStyle = merge

        """

    private init(pointer: OpaquePointer, root: URL) {
        self.pointer = pointer
        self.root = root
    }

    deinit { git_repository_free(pointer) }

    /// Opens the repository whose `.git` folder is directly inside `root`. Returns nil when there is none, when
    /// `.git` is a link or a file pointing elsewhere, and for bare repositories and linked worktrees. Throws
    /// `GitError` with `.notOwned` when the folder belongs to another user.
    public static func open(_ root: URL) throws -> GitRepository? {
        try GitRuntime.start()
        var info = stat()
        guard lstat(root.appendingPathComponent(".git").path, &info) == 0, info.st_mode & S_IFMT == S_IFDIR else {
            return nil
        }
        var repo: OpaquePointer?
        let code = git_repository_open_ext(&repo, root.path, UInt32(GIT_REPOSITORY_OPEN_NO_SEARCH.rawValue), nil)
        if code == GIT_ENOTFOUND.rawValue { return nil }
        try GitError.check(code)
        guard let repo else { return nil }
        let repository = GitRepository(pointer: repo, root: root)
        guard git_repository_is_bare(repo) == 0, git_repository_is_worktree(repo) == 0 else { return nil }
        // Added before any other call, so no setting has been read and cached from the repository's own file.
        try repository.addOverrides()
        return repository
    }

    private func addOverrides() throws {
        var config: OpaquePointer?
        try GitError.check(git_repository_config(&config, pointer))
        defer { git_config_free(config) }
        var backend: UnsafeMutablePointer<git_config_backend>?
        let text = Array(Self.overrides.utf8)
        try GitError.check(text.withUnsafeBufferPointer { buffer in
            buffer.withMemoryRebound(to: CChar.self) { characters in
                git_config_backend_from_string(&backend, characters.baseAddress, characters.count, nil)
            }
        })
        let code = git_config_add_backend(config, backend, GIT_CONFIG_LEVEL_APP, pointer, 1)
        if code < 0 {
            backend?.pointee.free(backend)
            try GitError.check(code)
        }
    }

    /// The branch HEAD points at, or nil when HEAD is detached.
    public var headBranch: String? {
        guard git_repository_head_detached(pointer) == 0 else { return nil }
        var head: OpaquePointer?
        guard git_reference_lookup(&head, pointer, "HEAD") == 0 else { return nil }
        defer { git_reference_free(head) }
        guard let target = git_reference_symbolic_target(head) else { return nil }
        let name = String(cString: target)
        let prefix = "refs/heads/"
        return name.hasPrefix(prefix) ? String(name.dropFirst(prefix.count)) : nil
    }

    /// Whether HEAD names a branch that has no commit yet.
    public var isUnborn: Bool {
        git_repository_head_unborn(pointer) == 1
    }

    public var state: RepositoryState {
        switch git_repository_state(pointer) {
        case Int32(GIT_REPOSITORY_STATE_NONE.rawValue): .clean
        case Int32(GIT_REPOSITORY_STATE_MERGE.rawValue): .merging
        case Int32(GIT_REPOSITORY_STATE_REVERT.rawValue), Int32(GIT_REPOSITORY_STATE_REVERT_SEQUENCE.rawValue): .other("revert")
        case Int32(GIT_REPOSITORY_STATE_CHERRYPICK.rawValue), Int32(GIT_REPOSITORY_STATE_CHERRYPICK_SEQUENCE.rawValue): .other("cherry-pick")
        case Int32(GIT_REPOSITORY_STATE_BISECT.rawValue): .other("bisect")
        case Int32(GIT_REPOSITORY_STATE_REBASE.rawValue), Int32(GIT_REPOSITORY_STATE_REBASE_INTERACTIVE.rawValue),
             Int32(GIT_REPOSITORY_STATE_REBASE_MERGE.rawValue): .other("rebase")
        case Int32(GIT_REPOSITORY_STATE_APPLY_MAILBOX.rawValue), Int32(GIT_REPOSITORY_STATE_APPLY_MAILBOX_OR_REBASE.rawValue): .other("apply")
        default: .other("unknown")
        }
    }

    /// The effective boolean value of `name`, or nil when nothing sets it.
    func configBool(_ name: String) throws -> Bool? {
        var config: OpaquePointer?
        try GitError.check(git_repository_config(&config, pointer))
        defer { git_config_free(config) }
        var value: Int32 = 0
        let code = git_config_get_bool(&value, config, name)
        if code == GIT_ENOTFOUND.rawValue { return nil }
        try GitError.check(code)
        return value != 0
    }

    /// The effective string value of `name`, or nil when nothing sets it.
    func configString(_ name: String) throws -> String? {
        var config: OpaquePointer?
        try GitError.check(git_repository_config(&config, pointer))
        defer { git_config_free(config) }
        var buffer = git_buf()
        defer { git_buf_dispose(&buffer) }
        let code = git_config_get_string_buf(&buffer, config, name)
        if code == GIT_ENOTFOUND.rawValue { return nil }
        try GitError.check(code)
        return buffer.ptr.map { String(cString: $0) }
    }
}
