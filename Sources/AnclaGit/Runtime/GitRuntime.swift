import CLibgit2
import CLibgit2Options

/// The process-wide state of the bundled git library.
public enum GitRuntime {
    /// The error a remote gets when its address would make the library open a network connection of its own.
    public static let refusedTransportMessage = "This remote is reached only through the app's own connection."

    private static let failure: GitError? = initialise()

    /// Initialises the library and its process-wide options. Only the first call does any work; later calls
    /// return at once, throwing again if the first one failed.
    public static func start() throws {
        if let failure { throw failure }
    }

    private static func initialise() -> GitError? {
        do {
            try GitError.call { git_libgit2_init() }
            // Configuration outside the repository folder is never read: `url.insteadOf`, credential helpers and
            // other settings from elsewhere must not change what the app does.
            for level in [GIT_CONFIG_LEVEL_SYSTEM, GIT_CONFIG_LEVEL_XDG, GIT_CONFIG_LEVEL_GLOBAL, GIT_CONFIG_LEVEL_PROGRAMDATA] {
                try GitError.call { ancla_git_opts_set_search_path(level.rawValue, "") }
            }
            for option in [GIT_OPT_ENABLE_STRICT_OBJECT_CREATION, GIT_OPT_ENABLE_STRICT_HASH_VERIFICATION, GIT_OPT_ENABLE_FSYNC_GITDIR] {
                try GitError.call { ancla_git_opts_set_int(Int32(option.rawValue), 1) }
            }
            // Registered transports are consulted before the library's own. These schemes would otherwise open
            // plain sockets (`http`, `git`) or fail for lack of TLS (`https`); the only network path is the
            // transport an operation passes in its remote callbacks.
            for scheme in ["http", "https", "git"] {
                try GitError.call { git_transport_register(scheme, refuseTransport, nil) }
            }
            return nil
        } catch {
            return error as? GitError ?? GitError(kind: .other(-1), message: "\(error)")
        }
    }
}

private func refuseTransport(
    _ out: UnsafeMutablePointer<UnsafeMutablePointer<git_transport>?>?,
    _ owner: OpaquePointer?,
    _ param: UnsafeMutableRawPointer?
) -> Int32 {
    git_error_set_str(Int32(GIT_ERROR_NET.rawValue), GitRuntime.refusedTransportMessage)
    return -1
}
