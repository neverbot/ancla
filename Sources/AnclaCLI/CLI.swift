import Foundation

/// The `ancla` command, for scripts and automation. `--json` prints one JSON document on stdout, errors included;
/// without it, results go to stdout as text and errors to stderr. Exit codes: 0 ok, 1 failed, 2 usage.
public enum CLI {
    public static let version = "0.1.0"

    public enum ExitCode: Int32 {
        case ok = 0
        case failure = 1
        case usage = 2
    }

    /// Where the command writes. Tests capture it; the executable uses the standard streams.
    public struct Console: Sendable {
        public var out: @Sendable (String) -> Void
        public var err: @Sendable (String) -> Void

        public init(out: @escaping @Sendable (String) -> Void, err: @escaping @Sendable (String) -> Void) {
            self.out = out
            self.err = err
        }

        public static let standard = Console(
            out: { FileHandle.standardOutput.write(Data(($0 + "\n").utf8)) },
            err: { FileHandle.standardError.write(Data(($0 + "\n").utf8)) })
    }

    enum Failure: Error {
        case usage(String)
        case failed(String)

        var code: ExitCode {
            switch self {
            case .usage: .usage
            case .failed: .failure
            }
        }

        var kind: String {
            switch self {
            case .usage: "usage"
            case .failed: "failure"
            }
        }

        var message: String {
            switch self {
            case .usage(let message), .failed(let message): message
            }
        }
    }

    static let help = """
    ancla \(version): reads a folder of markdown notes.

    usage:
      ancla scan <folder> [--json]          notes, links and broken links of a folder
      ancla parse <file> [--json | --tree]  what one note contains, or its syntax tree
      ancla help | --help
      ancla --version

    exit codes: 0 ok, 1 failed, 2 usage
    """

    /// Runs one command line (without the program name) and returns its exit code.
    public static func run(_ arguments: [String], console: Console = .standard) -> Int32 {
        let flags = Set(arguments.filter { $0.hasPrefix("--") })
        let positional = arguments.filter { !$0.hasPrefix("--") }
        let json = flags.contains("--json")
        do {
            switch positional.first {
            case nil where flags.contains("--version"):
                try check(flags, allowed: ["--version"])
                console.out("ancla \(version)")
            case nil, "help":
                try check(flags, allowed: ["--help", "--json"])
                console.out(help)
            case "scan":
                try check(flags, allowed: ["--json"])
                guard positional.count == 2 else { throw Failure.usage("scan takes one folder") }
                let report = try ScanReport(folder: positional[1])
                console.out(json ? try encode(report) : report.text)
            case "parse":
                try check(flags, allowed: ["--json", "--tree"])
                guard positional.count == 2 else { throw Failure.usage("parse takes one file") }
                let report = try ParseReport(file: positional[1])
                console.out(flags.contains("--tree") ? report.tree : json ? try encode(report) : report.text)
            case let command?:
                throw Failure.usage("unknown command \(command)")
            }
            return ExitCode.ok.rawValue
        } catch let failure as Failure {
            report(failure, json: json, console: console)
            return failure.code.rawValue
        } catch {
            let failure = Failure.failed(error.localizedDescription)
            report(failure, json: json, console: console)
            return failure.code.rawValue
        }
    }

    private static func check(_ flags: Set<String>, allowed: Set<String>) throws {
        if let unknown = flags.subtracting(allowed).sorted().first {
            throw Failure.usage("unknown option \(unknown)")
        }
    }

    private static func report(_ failure: Failure, json: Bool, console: Console) {
        if json, let text = try? encode(["error": ["kind": failure.kind, "message": failure.message]]) {
            console.out(text)
        } else {
            console.err("ancla: \(failure.message)")
            if case .usage = failure { console.err(help) }
        }
    }

    static func encode<T: Encodable>(_ value: T) throws -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return String(decoding: try encoder.encode(value), as: UTF8.self)
    }
}
