import Foundation

/// The `ancla` command: opens a folder in the app whose bundle holds the command. `ancla` opens the current directory,
/// `ancla <folder>` that folder. Errors go to stderr. Exit codes: 0 ok, 1 failed, 2 usage.
public enum OpenCommand {
    /// The command's name in its own output and in the link Settings shows.
    public static let name = "ancla"
    /// Where the command lives inside the app bundle.
    public static let bundlePath = "Contents/SharedSupport/bin/ancla"
    /// Where the link Settings shows puts the command, a folder on the default `PATH`.
    public static let linkFolder = "/usr/local/bin"

    public enum ExitCode: Int32 {
        case ok = 0
        case failure = 1
        case usage = 2
    }

    public enum Request: Equatable, Sendable {
        case help
        case version
        /// Opens the path given, or the current directory when nil.
        case open(String?)
    }

    public enum Failure: Error, Equatable, Sendable {
        case usage(String)
        case failed(String)

        public var code: ExitCode {
            switch self {
            case .usage: .usage
            case .failed: .failure
            }
        }

        public var message: String {
            switch self {
            case .usage(let message), .failed(let message): message
            }
        }
    }

    /// What is found at a path.
    public enum ItemKind: Sendable {
        case missing, folder, other
    }

    static let help = """
    usage:
      \(name) [<folder>]     opens <folder> in Ancla; with no folder, the current one
      \(name) --help | -h
      \(name) --version

    `--` ends the options: the argument after it is a folder.
    exit codes: 0 ok, 1 failed, 2 usage
    """

    /// What the command is asked to do. One path at most; `--` ends the options.
    public static func parse(_ arguments: [String]) -> Result<Request, Failure> {
        var path: String?
        var request: Request?
        var optionsEnded = false
        for argument in arguments {
            if !optionsEnded, argument.hasPrefix("-"), argument != "-" {
                switch argument {
                case "--": optionsEnded = true
                case "--help", "-h": request = request ?? .help
                case "--version": request = request ?? .version
                default: return .failure(.usage("unknown option \(argument)"))
                }
                continue
            }
            guard path == nil else { return .failure(.usage("one folder at most")) }
            path = argument
        }
        if let request {
            guard path == nil else { return .failure(.usage("\(request == .help ? "--help" : "--version") takes no folder")) }
            return .success(request)
        }
        return .success(.open(path))
    }

    /// The folder `path` names, resolved against `currentDirectory` when relative; the current directory itself when
    /// `path` is nil.
    public static func folderURL(_ path: String?, currentDirectory: URL) -> URL {
        guard let path, !path.isEmpty else { return currentDirectory.standardizedFileURL }
        if path.hasPrefix("/") { return URL(fileURLWithPath: path).standardizedFileURL }
        return URL(fileURLWithPath: path, relativeTo: currentDirectory).absoluteURL.standardizedFileURL
    }

    /// The innermost `.app` folder holding `executable`, a path with its symbolic links resolved. Nil when no folder
    /// above it is an app bundle.
    public static func enclosingApp(of executable: URL) -> URL? {
        var folder = executable.standardizedFileURL.deletingLastPathComponent()
        while folder.path != "/" && !folder.path.isEmpty {
            if folder.pathExtension.lowercased() == "app" { return folder }
            folder = folder.deletingLastPathComponent()
        }
        return nil
    }

    /// The command that links the command inside the app at `app` into `linkFolder`, for Terminal: one line, the
    /// path quoted for the shell.
    public static func linkCommand(app: URL) -> String {
        let helper = app.appendingPathComponent(bundlePath).path
        let link = "\(linkFolder)/\(name)"
        return "sudo mkdir -p \(linkFolder) && sudo ln -sf \(shellQuoted(helper)) \(link)"
    }

    /// Whether macOS runs the app at `app` from a temporary read-only copy, as it does for an app opened where it was
    /// downloaded. A link into that copy stops working once the app quits.
    public static func isTranslocated(app: URL) -> Bool {
        let path = app.standardizedFileURL.path
        guard path.hasPrefix("/private/var/folders/") || path.hasPrefix("/var/folders/") else { return false }
        return app.standardizedFileURL.pathComponents.contains("AppTranslocation")
    }

    /// `text` in double quotes, with the characters the shell reads inside them escaped.
    static func shellQuoted(_ text: String) -> String {
        var quoted = "\""
        for character in text {
            if "\"\\$`".contains(character) { quoted.append("\\") }
            quoted.append(character)
        }
        return quoted + "\""
    }

    /// What the command reads and does outside itself. Tests replace it; the executable uses the system's.
    public struct Environment: Sendable {
        /// The running executable, symbolic links resolved.
        public var executable: @Sendable () -> URL?
        public var currentDirectory: @Sendable () -> URL
        public var itemKind: @Sendable (URL) -> ItemKind
        /// `CFBundleShortVersionString` of the app at the URL; nil when it has none or is not an app.
        public var appVersion: @Sendable (URL) -> String?
        /// Opens the folder in the app, launching it when it is not running. Throws when macOS cannot.
        public var open: @Sendable (_ folder: URL, _ app: URL) async throws -> Void
        public var out: @Sendable (String) -> Void
        public var err: @Sendable (String) -> Void

        public init(
            executable: @escaping @Sendable () -> URL?, currentDirectory: @escaping @Sendable () -> URL,
            itemKind: @escaping @Sendable (URL) -> ItemKind, appVersion: @escaping @Sendable (URL) -> String?,
            open: @escaping @Sendable (URL, URL) async throws -> Void,
            out: @escaping @Sendable (String) -> Void, err: @escaping @Sendable (String) -> Void
        ) {
            self.executable = executable
            self.currentDirectory = currentDirectory
            self.itemKind = itemKind
            self.appVersion = appVersion
            self.open = open
            self.out = out
            self.err = err
        }
    }

    /// Runs the command with `arguments` (without the command's own name) and returns its exit code.
    public static func run(_ arguments: [String], environment: Environment) async -> Int32 {
        do {
            switch try parse(arguments).get() {
            case .help:
                environment.out(help)
            case .version:
                let app = try enclosingApp(environment)
                environment.out("\(name) \(app.version)")
            case .open(let path):
                let folder = folderURL(path, currentDirectory: environment.currentDirectory())
                let shown = path ?? folder.path
                switch environment.itemKind(folder) {
                case .missing: throw Failure.failed("no such folder: \(shown)")
                case .other: throw Failure.failed("not a folder: \(shown)")
                case .folder: break
                }
                let app = try enclosingApp(environment)
                do {
                    try await environment.open(folder, app.url)
                } catch {
                    throw Failure.failed("Ancla could not open \(shown): \(error.localizedDescription)")
                }
            }
            return ExitCode.ok.rawValue
        } catch let failure as Failure {
            environment.err("\(name): \(failure.message)")
            if failure.code == .usage { environment.err(help) }
            return failure.code.rawValue
        } catch {
            environment.err("\(name): \(error.localizedDescription)")
            return ExitCode.failure.rawValue
        }
    }

    /// The app holding the running executable, and its version.
    private static func enclosingApp(_ environment: Environment) throws -> (url: URL, version: String) {
        guard let executable = environment.executable(), let app = enclosingApp(of: executable),
              let version = environment.appVersion(app)
        else { throw Failure.failed("Ancla not found: run this command from inside Ancla.app, or through a link to it") }
        return (app, version)
    }
}
