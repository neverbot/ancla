import AnclaCore
import Foundation

extension Duration {
    var milliseconds: Double {
        Double(components.seconds) * 1000 + Double(components.attoseconds) / 1e15
    }
}

/// `ancla scan`: field names are a contract for scripts.
struct ScanReport: Encodable {
    struct Counts: Encodable {
        var notes = 0, files = 0, unreadable = 0, syntaxErrors = 0
        var headings = 0, tasks = 0, codeBlocks = 0, math = 0, frontMatter = 0
        var links = 0, localLinks = 0, externalLinks = 0, wikiLinks = 0, brokenLinks = 0
    }

    struct Broken: Encodable {
        let source: String
        let line: Int
        let destination: String
        let problem: String
        /// For `caseMismatch`: the path as it is on disk.
        let actual: String?
    }

    /// A markdown file left out of the scan; `reason` is `readFailed`, `notUTF8` or `tooLarge`.
    struct Unreadable: Encodable {
        let path: String
        let reason: String
    }

    struct Slow: Encodable {
        let path: String
        let bytes: Int
        let milliseconds: Double
    }

    struct Timing: Encodable {
        let totalMilliseconds: Double
        let parseMilliseconds: Double
        let slowest: [Slow]
    }

    let folder: String
    let counts: Counts
    let broken: [Broken]
    let syntaxErrors: [String]
    let unreadable: [Unreadable]
    let timing: Timing

    init(folder: String) throws {
        let root = URL(fileURLWithPath: folder)
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: root.path, isDirectory: &isDirectory), isDirectory.boolValue else {
            throw CLI.Failure.failed("not a folder: \(folder)")
        }
        let clock = ContinuousClock()
        var built: RepositoryIndex?
        let total = try clock.measure { built = try RepositoryIndex.build(root: root) }
        let index = built!

        var counts = Counts()
        counts.notes = index.notes.count
        counts.files = index.snapshot.files.count
        counts.unreadable = index.unreadable.count
        for note in index.notes.values {
            let document = note.document
            counts.headings += document.headings.count
            counts.tasks += document.tasks.count
            counts.codeBlocks += document.codeBlocks.count
            counts.math += document.math.count
            counts.frontMatter += document.frontMatter == nil ? 0 : 1
            counts.syntaxErrors += document.hasSyntaxErrors ? 1 : 0
        }
        var broken: [Broken] = []
        for resolved in index.links {
            counts.links += 1
            switch resolved.link.kind {
            case .wiki, .wikiEmbed: counts.wikiLinks += 1
            default: break
            }
            if case .external = resolved.resolution { counts.externalLinks += 1 } else { counts.localLinks += 1 }
            if let problem = resolved.problem {
                counts.brokenLinks += 1
                var actual: String?
                if case .caseMismatch(_, let real) = resolved.resolution { actual = real }
                broken.append(Broken(source: resolved.source, line: resolved.line, destination: resolved.link.destination,
                                     problem: problem.rawValue, actual: actual))
            }
        }
        let parse = index.notes.values.reduce(Duration.zero) { $0 + $1.parseTime }
        let slowest = index.notes.values.sorted { $0.parseTime > $1.parseTime }.prefix(10).map {
            Slow(path: $0.path, bytes: $0.document.text.bytes.count, milliseconds: $0.parseTime.milliseconds)
        }
        self.folder = folder
        self.counts = counts
        self.broken = broken
        self.syntaxErrors = index.notes.values.filter(\.document.hasSyntaxErrors).map(\.path).sorted()
        self.unreadable = index.unreadable.map { Unreadable(path: $0.path, reason: $0.reason.rawValue) }
        self.timing = Timing(totalMilliseconds: total.milliseconds, parseMilliseconds: parse.milliseconds,
                             slowest: Array(slowest))
    }

    /// How a reason reads in the text report.
    static func describe(_ reason: String) -> String {
        switch RepositoryIndex.UnreadableReason(rawValue: reason) {
        case .readFailed: "read failed"
        case .notUTF8: "not UTF-8"
        case .tooLarge: "too large"
        case nil: reason
        }
    }

    var text: String {
        var lines = [
            "\(counts.notes) notes, \(counts.links) links (\(counts.localLinks) local, \(counts.externalLinks) external), "
                + "\(counts.brokenLinks) broken",
            String(format: "parsed in %.1f ms, %.1f ms in total", timing.parseMilliseconds, timing.totalMilliseconds),
        ]
        if !unreadable.isEmpty {
            lines.append("unreadable: " + unreadable.map { "\($0.path) (\(Self.describe($0.reason)))" }
                .joined(separator: ", "))
        }
        if !syntaxErrors.isEmpty { lines.append("syntax errors: " + syntaxErrors.joined(separator: ", ")) }
        for item in broken {
            let actual = item.actual.map { " (on disk: \($0))" } ?? ""
            lines.append("\(item.source):\(item.line)  \(item.destination)  \(item.problem)\(actual)")
        }
        return lines.joined(separator: "\n")
    }
}

/// `ancla parse`: field names are a contract for scripts.
struct ParseReport: Encodable {
    struct HeadingItem: Encodable { let level: Int; let title: String; let slug: String; let line: Int }
    struct LinkItem: Encodable { let kind: String; let destination: String; let line: Int }
    struct TaskEntry: Encodable { let done: Bool; let title: String; let line: Int }
    struct CodeItem: Encodable { let language: String?; let line: Int }

    let file: String
    let bytes: Int
    let milliseconds: Double
    let syntaxErrors: Bool
    let frontMatter: String?
    let headings: [HeadingItem]
    let links: [LinkItem]
    let tasks: [TaskEntry]
    let codeBlocks: [CodeItem]
    let math: Int
    private let treeText: String

    init(file: String) throws {
        guard let data = FileManager.default.contents(atPath: file) else { throw CLI.Failure.failed("cannot read \(file)") }
        // Decoding repairs invalid sequences, so the bytes differ from the file's exactly when it is not UTF-8.
        let string = String(decoding: data, as: UTF8.self)
        guard string.utf8.elementsEqual(data) else { throw CLI.Failure.failed("not UTF-8: \(file)") }
        let text = SourceText(string)
        let parser = MarkdownParser()
        var document: MarkdownDocument?
        let time = ContinuousClock().measure { document = MarkdownDocument(text: text, parser: parser) }
        let parsed = document!
        self.file = file
        self.bytes = text.bytes.count
        self.milliseconds = time.milliseconds
        self.syntaxErrors = parsed.hasSyntaxErrors
        self.frontMatter = parsed.frontMatter?.format.rawValue
        self.headings = parsed.headings.map {
            HeadingItem(level: $0.level, title: $0.title, slug: $0.slug, line: text.line(ofByte: $0.range.start))
        }
        self.links = parsed.links.map {
            LinkItem(kind: $0.kind.rawValue, destination: $0.destination, line: text.line(ofByte: $0.range.start))
        }
        self.tasks = parsed.tasks.map { TaskEntry(done: $0.isDone, title: $0.title, line: text.line(ofByte: $0.range.start)) }
        self.codeBlocks = parsed.codeBlocks.map { CodeItem(language: $0.language, line: text.line(ofByte: $0.range.start)) }
        self.math = parsed.math.count
        self.treeText = parser.parse(text).root.sExpression
    }

    enum CodingKeys: String, CodingKey {
        case file, bytes, milliseconds, syntaxErrors, frontMatter, headings, links, tasks, codeBlocks, math
    }

    var tree: String { treeText }

    var text: String {
        let timing = String(format: "%.2f", milliseconds)
        var lines = ["\(file): \(bytes) bytes, parsed in \(timing) ms" + (syntaxErrors ? ", with syntax errors" : "")]
        lines += headings.map { "\(String(repeating: "#", count: $0.level)) \($0.title)  (#\($0.slug), line \($0.line))" }
        lines += links.map { "link \($0.kind) \($0.destination)  (line \($0.line))" }
        lines += tasks.map { "task [\($0.done ? "x" : " ")] \($0.title)  (line \($0.line))" }
        return lines.joined(separator: "\n")
    }
}
