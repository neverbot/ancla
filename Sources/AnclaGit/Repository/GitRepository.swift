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
    /// Taken around every update of the working folder; see `FolderLock`.
    public let folderLock: FolderLock
    /// Set by tests to change the folder while an update is between writing it and checking it.
    var afterCheckoutForTesting: (() -> Void)?
    /// Set by tests to change the text a merge produced for a conflicted file before it is used.
    var mergedTextForTesting: ((inout git_merge_file_result) -> Void)?
    /// Set by tests to replace the status the remote reports for a pushed reference (nil means accepted).
    var pushStatusForTesting: ((_ reference: String, _ status: String?) -> String?)?

    /// Settings forced on every repository, above anything its own configuration says. Held in memory only.
    static let overrides = """
        [core]
        \tsymlinks = false
        \tprecomposeunicode = true
        \tprotectHFS = true
        \tprotectNTFS = true
        \tfsmonitor = false
        \thooksPath = /dev/null
        [merge]
        \tconflictStyle = merge

        """

    private init(pointer: OpaquePointer, root: URL, folderLock: FolderLock) {
        self.pointer = pointer
        self.root = root
        self.folderLock = folderLock
    }

    deinit { git_repository_free(pointer) }

    /// Opens the repository whose `.git` folder is directly inside `root` and whose working folder is `root`.
    /// Returns nil when there is none, when `.git` is a link or a file pointing elsewhere, for bare repositories,
    /// linked worktrees, a `core.worktree` or `commondir` that points elsewhere. Throws `GitError` with
    /// `.notOwned` when the folder belongs to another user. Updates of the folder hold `folderLock`.
    public static func open(_ root: URL, folderLock: FolderLock = FolderLock()) throws -> GitRepository? {
        try GitRuntime.start()
        let gitFolder = root.appendingPathComponent(".git")
        var info = stat()
        guard lstat(gitFolder.path, &info) == 0, info.st_mode & S_IFMT == S_IFDIR else { return nil }
        var repo: OpaquePointer?
        // `.git` itself is the start path and nothing is appended or searched, so `root` is never taken for the
        // git folder even when it looks like one.
        let flags = GIT_REPOSITORY_OPEN_NO_SEARCH.rawValue | GIT_REPOSITORY_OPEN_NO_DOTGIT.rawValue
        git_error_clear()
        let code = git_repository_open_ext(&repo, gitFolder.path, UInt32(flags), nil)
        if code == GIT_ENOTFOUND.rawValue {
            git_error_clear()
            return nil
        }
        try GitError.check(code)
        guard let repo else { return nil }
        let repository = GitRepository(pointer: repo, root: root, folderLock: folderLock)
        guard git_repository_is_bare(repo) == 0, git_repository_is_worktree(repo) == 0 else { return nil }
        guard let workdir = git_repository_workdir(repo).map({ String(cString: $0) }),
              let commondir = git_repository_commondir(repo).map({ String(cString: $0) }),
              let gitdir = git_repository_path(repo).map({ String(cString: $0) }),
              let realRoot = realPath(root.path), let realGitFolder = realPath(gitFolder.path),
              realPath(workdir) == realRoot, realPath(gitdir) == realGitFolder, realPath(commondir) == realGitFolder
        else { return nil }
        // Added before any other call, so no setting has been read and cached from the repository's own file.
        try addOverrides(to: repo)
        return repository
    }

    private static func realPath(_ path: String) -> String? {
        guard let resolved = Darwin.realpath(path, nil) else { return nil }
        defer { free(resolved) }
        return String(cString: resolved)
    }

    /// Adds `overrides` to the configuration of `repo`, above every other level. Must come before anything reads
    /// a setting, which the library then caches.
    static func addOverrides(to repo: OpaquePointer?) throws {
        var config: OpaquePointer?
        try GitError.call { git_repository_config(&config, repo) }
        defer { git_config_free(config) }
        var backend: UnsafeMutablePointer<git_config_backend>?
        let text = Array(Self.overrides.utf8)
        try GitError.call {
            text.withUnsafeBufferPointer { buffer in
                buffer.withMemoryRebound(to: CChar.self) { characters in
                    git_config_backend_from_string(&backend, characters.baseAddress, characters.count, nil)
                }
            }
        }
        git_error_clear()
        let code = git_config_add_backend(config, backend, GIT_CONFIG_LEVEL_APP, repo, 1)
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
        try GitError.call { git_repository_config(&config, pointer) }
        defer { git_config_free(config) }
        var value: Int32 = 0
        git_error_clear()
        let code = git_config_get_bool(&value, config, name)
        if code == GIT_ENOTFOUND.rawValue {
            git_error_clear()
            return nil
        }
        try GitError.check(code)
        return value != 0
    }

    /// The effective string value of `name`, or nil when nothing sets it.
    func configString(_ name: String) throws -> String? {
        var config: OpaquePointer?
        try GitError.call { git_repository_config(&config, pointer) }
        defer { git_config_free(config) }
        var buffer = git_buf()
        defer { git_buf_dispose(&buffer) }
        git_error_clear()
        let code = git_config_get_string_buf(&buffer, config, name)
        if code == GIT_ENOTFOUND.rawValue {
            git_error_clear()
            return nil
        }
        try GitError.check(code)
        return buffer.ptr.map { String(cString: $0) }
    }
}
