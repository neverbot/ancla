import Foundation

/// The `ancla-cli` command, for scripts and automation. `--json` prints one JSON document on stdout, errors included;
/// without it, results go to stdout as text and errors to stderr. Exit codes: 0 ok, 1 failed, 2 usage. A failed write
/// to either stream ends the command with exit code 1 and nothing more written.
public enum CLI {
    public static let version = "0.1.0"
    /// The command's name in its own output.
    public static let name = "ancla-cli"

    public enum ExitCode: Int32 {
        case ok = 0
        case failure = 1
        case usage = 2
    }

    /// Where the command writes, one line per call. Tests capture it; the executable uses the standard streams.
    public struct Console: Sendable {
        public var out: @Sendable (String) throws -> Void
        public var err: @Sendable (String) throws -> Void

        public init(out: @escaping @Sendable (String) throws -> Void, err: @escaping @Sendable (String) throws -> Void) {
            self.out = out
            self.err = err
        }

        /// Writes each line, newline added, to the given file handles.
        public static func writing(out: FileHandle, err: FileHandle) -> Console {
            Console(out: { try out.write(contentsOf: Data(($0 + "\n").utf8)) },
                    err: { try err.write(contentsOf: Data(($0 + "\n").utf8)) })
        }

        public static let standard = writing(out: .standardOutput, err: .standardError)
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
    \(name) \(version): reads a folder of markdown notes.

    usage:
      \(name) scan <folder> [--json]          notes, links and broken links of a folder
      \(name) parse <file> [--json | --tree]  what one note contains, or its syntax tree
      \(name) help [scan | parse]
      \(name) --help | -h
      \(name) --version

    `--` ends the options: every argument after it is a folder or a file.
    exit codes: 0 ok, 1 failed, 2 usage
    """

    static let scanHelp = """
    usage: \(name) scan <folder> [--json]

    Reads every markdown file under <folder> and reports notes, links, broken links, files that could not be read
    and files with syntax errors. --json prints one JSON document.
    """

    static let parseHelp = """
    usage: \(name) parse <file> [--json | --tree]

    Reads one markdown file and reports its headings, links, tasks and code blocks. --json prints one JSON document;
    --tree prints the syntax tree as an s-expression.
    """

    /// A command line split into options and operands. Options start with `-` and come before a `--` argument;
    /// `-h` is read as `--help`.
    struct Arguments {
        var options: Set<String> = []
        var operands: [String] = []

        init(_ arguments: [String]) {
            var ended = false
            for argument in arguments {
                if ended || argument == "-" || !argument.hasPrefix("-") {
                    operands.append(argument)
                } else if argument == "--" {
                    ended = true
                } else {
                    options.insert(argument == "-h" ? "--help" : argument)
                }
            }
        }
    }

    /// Runs one command line (without the program name) and returns its exit code.
    public static func run(_ arguments: [String], console: Console = .standard) -> Int32 {
        execute(Arguments(arguments), console: console).rawValue
    }

    static func execute(_ arguments: Arguments, console: Console) -> ExitCode {
        let options = arguments.options
        let operands = arguments.operands
        let json = options.contains("--json")
        do {
            do {
                switch operands.first {
                case nil:
                    if options == ["--version"] {
                        try emit("\(name) \(version)", console.out)
                    } else {
                        try check(options, allowed: ["--help"])
                        try emit(help, console.out)
                    }
                case "help":
                    try check(options, allowed: [])
                    switch operands.dropFirst().first {
                    case nil: try emit(help, console.out)
                    case "scan" where operands.count == 2: try emit(scanHelp, console.out)
                    case "parse" where operands.count == 2: try emit(parseHelp, console.out)
                    case "scan", "parse": throw Failure.usage("help takes one command")
                    case let other?: throw Failure.usage("no help for \(other)")
                    }
                case "scan":
                    try check(options, allowed: ["--json", "--help"])
                    if options.contains("--help") {
                        try emit(scanHelp, console.out)
                        break
                    }
                    guard operands.count == 2 else { throw Failure.usage("scan takes one folder") }
                    let report = try ScanReport(folder: operands[1])
                    let output = json ? try encode(report) : report.text
                    try emit(output, console.out)
                case "parse":
                    try check(options, allowed: ["--json", "--tree", "--help"])
                    if options.contains("--help") {
                        try emit(parseHelp, console.out)
                        break
                    }
                    let tree = options.contains("--tree")
                    if json && tree { throw Failure.usage("--json and --tree cannot be used together") }
                    guard operands.count == 2 else { throw Failure.usage("parse takes one file") }
                    let report = try ParseReport(file: operands[1], tree: tree)
                    let output = try report.tree ?? (json ? encode(report) : report.text)
                    try emit(output, console.out)
                case let command?:
                    throw Failure.usage("unknown command \(command)")
                }
                return .ok
            } catch let failure as Failure {
                try report(failure, json: json, console: console)
                return failure.code
            } catch let failure as WriteFailure {
                throw failure
            } catch {
                let failure = Failure.failed(error.localizedDescription)
                try report(failure, json: json, console: console)
                return failure.code
            }
        } catch {
            return .failure
        }
    }

    /// A write to the console failed; nothing more is written.
    struct WriteFailure: Error {}

    private static func check(_ options: Set<String>, allowed: Set<String>) throws {
        if let unknown = options.subtracting(allowed).sorted().first {
            throw Failure.usage("unknown option \(unknown)")
        }
    }

    private static func report(_ failure: Failure, json: Bool, console: Console) throws {
        if json {
            try emit(try encode(["error": ["kind": failure.kind, "message": failure.message]]), console.out)
        } else {
            try emit("\(name): \(printable(failure.message))", console.err)
            if case .usage = failure { try emit(help, console.err) }
        }
    }

    /// Writes one line, turning any write error into `WriteFailure`.
    private static func emit(_ line: String, _ write: @Sendable (String) throws -> Void) throws {
        do {
            try write(line)
        } catch {
            throw WriteFailure()
        }
    }

    static func encode<T: Encodable>(_ value: T) throws -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return String(decoding: try encoder.encode(value), as: UTF8.self)
    }

    /// `text` safe to print on one terminal line: backslash, C0 and C1 controls, DEL, format characters (bidi
    /// controls, zero-width characters, byte order mark) and the line and paragraph separators are written as
    /// escapes (`\\`, `\n`, `\t`, `\r`, otherwise `\u{1b}`).
    static func printable(_ text: String) -> String {
        var result = ""
        result.unicodeScalars.reserveCapacity(text.unicodeScalars.count)
        for scalar in text.unicodeScalars {
            switch scalar.value {
            case 0x5C: result += "\\\\"
            case 0x0A: result += "\\n"
            case 0x09: result += "\\t"
            case 0x0D: result += "\\r"
            case 0x00...0x1F, 0x7F...0x9F, 0x2028, 0x2029: result += escape(scalar)
            default:
                if scalar.properties.generalCategory == .format {
                    result += escape(scalar)
                } else {
                    result.unicodeScalars.append(scalar)
                }
            }
        }
        return result
    }

    private static func escape(_ scalar: Unicode.Scalar) -> String {
        "\\u{" + String(scalar.value, radix: 16) + "}"
    }
}
