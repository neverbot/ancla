import CLibgit2

/// The process-wide state of the bundled git library.
public enum GitRuntime {
    private static let initialisation: Int32 = git_libgit2_init()

    /// Initialises the library. Only the first call does any work; later calls return at once.
    public static func start() {
        _ = initialisation
    }
}
