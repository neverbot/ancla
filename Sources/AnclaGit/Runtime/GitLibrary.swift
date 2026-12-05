import CLibgit2

/// What the bundled git library reports about itself.
public enum GitLibrary {
    /// The library's version, `major.minor.revision`.
    public static var version: String {
        GitRuntime.start()
        var major: Int32 = 0
        var minor: Int32 = 0
        var revision: Int32 = 0
        git_libgit2_version(&major, &minor, &revision)
        return "\(major).\(minor).\(revision)"
    }

    /// Optional capabilities the library was compiled with.
    public struct Features: OptionSet, Sendable {
        public let rawValue: Int32
        public init(rawValue: Int32) { self.rawValue = rawValue }

        public static let threads = Features(rawValue: Int32(GIT_FEATURE_THREADS.rawValue))
        public static let https = Features(rawValue: Int32(GIT_FEATURE_HTTPS.rawValue))
        public static let ssh = Features(rawValue: Int32(GIT_FEATURE_SSH.rawValue))
        public static let nsec = Features(rawValue: Int32(GIT_FEATURE_NSEC.rawValue))
    }

    /// The capabilities the library was compiled with, limited to the ones `Features` names.
    public static var features: Features {
        GitRuntime.start()
        let known: Features = [.threads, .https, .ssh, .nsec]
        return Features(rawValue: git_libgit2_features() & known.rawValue)
    }
}
