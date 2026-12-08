import CLibgit2
import Darwin
import Foundation

extension GitRepository {
    /// The branch a repository the app creates starts on unless the user chose another.
    public static let defaultInitialBranch = "master"

    /// Whether `name` is a legal branch name, as the library checks it (`refs/heads/<name>` is a valid reference).
    public static func isValidBranchName(_ name: String) -> Bool {
        guard (try? GitRuntime.start()) != nil else { return false }
        var valid: Int32 = 0
        guard git_branch_name_is_valid(&valid, name) == 0 else {
            git_error_clear()
            return false
        }
        return valid == 1
    }

    /// Makes `root` a repository whose history starts on `initialBranch`, and opens it. Only the `.git` folder is
    /// written: the folder's files are left exactly as they are and nothing is committed. Throws `.exists` when
    /// `root` already holds anything named `.git`, and `.other` when `initialBranch` is not a legal branch name;
    /// nothing is written then.
    public static func create(
        at root: URL, initialBranch: String = defaultInitialBranch, folderLock: FolderLock = FolderLock()
    ) throws -> GitRepository {
        try GitRuntime.start()
        guard isValidBranchName(initialBranch) else {
            throw GitError(kind: .other(GIT_EINVALIDSPEC.rawValue), message: "The initial branch name is not valid.")
        }
        var info = stat()
        guard lstat(root.appendingPathComponent(".git").path, &info) != 0 else {
            throw GitError(kind: .exists, message: "The folder already holds a .git entry.")
        }
        var options = git_repository_init_options()
        try GitError.call { git_repository_init_options_init(&options, UInt32(GIT_REPOSITORY_INIT_OPTIONS_VERSION)) }
        // The folder must exist already; an existing repository is never initialised again.
        options.flags = UInt32(GIT_REPOSITORY_INIT_NO_REINIT.rawValue)
        var repo: OpaquePointer?
        try initialBranch.withCString { head in
            options.initial_head = head
            try GitError.call { git_repository_init_ext(&repo, root.path, &options) }
        }
        git_repository_free(repo)
        guard let repository = try open(root, folderLock: folderLock) else {
            throw GitError(kind: .notFound, message: "The new repository could not be opened.")
        }
        return repository
    }

    /// Whether `addRemote` can give the current branch a remote: HEAD names a branch and no remote is set.
    public var canAddRemote: Bool {
        headBranch != nil && (try? remoteNames().isEmpty) == true
    }
}
