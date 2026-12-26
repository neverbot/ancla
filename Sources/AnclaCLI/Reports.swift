import AnclaCore
import Foundation

extension Duration {
    var milliseconds: Double {
        Double(components.seconds) * 1000 + Double(components.attoseconds) / 1e15
    }
}

/// `ancla-cli scan`: field names are a contract for scripts.
struct ScanReport: Encodable {
    struct Counts: Encodable {
        var notes = 0, files = 0, unreadable = 0, syntaxErrors = 0
        var headings = 0, tasks = 0, codeBlocks = 0, math = 0, frontMatter = 0
        var links = 0, localLinks = 0, externalLinks = 0, wikiLinks = 0, brokenLinks = 0
        /// Text shaped like a link that markdown reads as plain text because of an unescaped space; each is also
        /// counted in `brokenLinks` and listed in `broken`, but not counted in `links`.
        var unescapedSpaces = 0
    }

    struct Broken: Encodable {
        let source: String
        let line: Int
        let destination: String
        let problem: String
        /// For `caseMismatch`: the path as it is on disk; null otherwise.
        let actual: String?
        /// The source line where the link starts, trimmed and cut as `RepositoryIndex.LinkContext.text` is; empty
        /// when the file no longer holds the link.
        let context: String
        /// Where the link starts in its note, for ordering.
        let offset: Int

        enum CodingKeys: String, CodingKey { case source, line, destination, problem, actual, context }

        func encode(to encoder: Encoder) throws {
            var container = encoder.container(keyedBy: CodingKeys.self)
            try container.encode(source, forKey: .source)
            try container.encode(line, forKey: .line)
            try container.encode(destination, forKey: .destination)
            try container.encode(problem, forKey: .problem)
            try container.encode(actual, forKey: .actual)
            try container.encode(context, forKey: .context)
        }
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
            let document = note.summary
            counts.headings += document.headings.count
            counts.tasks += document.taskCount
            counts.codeBlocks += document.codeBlockCount
            counts.math += document.mathCount
            counts.frontMatter += document.frontMatter == nil ? 0 : 1
            counts.syntaxErrors += document.hasSyntaxErrors ? 1 : 0
        }
        var brokenLinks: [RepositoryIndex.ResolvedLink] = []
        for resolved in index.links {
            counts.links += 1
            switch resolved.link.kind {
            case .wiki, .wikiEmbed: counts.wikiLinks += 1
            default: break
            }
            if case .external = resolved.resolution { counts.externalLinks += 1 } else { counts.localLinks += 1 }
            if resolved.problem != nil {
                counts.brokenLinks += 1
                brokenLinks.append(resolved)
            }
        }
        counts.unescapedSpaces = index.unescapedSpaces.count
        counts.brokenLinks += index.unescapedSpaces.count
        brokenLinks += index.unescapedSpaces
        // The index keeps where links are; their lines are read from the files again.
        var bySource: [String: [RepositoryIndex.ResolvedLink]] = [:]
        for resolved in brokenLinks { bySource[resolved.source, default: []].append(resolved) }
        var broken: [Broken] = []
        for (_, links) in bySource {
            let contexts = RepositoryIndex.contexts(of: links, root: root)
            for (resolved, context) in zip(links, contexts) {
                var actual: String?
                if case .caseMismatch(_, let real) = resolved.resolution { actual = real }
                broken.append(Broken(source: resolved.source, line: resolved.line, destination: resolved.link.destination,
                                     problem: (resolved.problem ?? .missing).rawValue, actual: actual,
                                     context: context?.text ?? "", offset: resolved.link.range.start))
            }
        }
        // Both lists are by source, then in document order; sorting keeps that order for each.
        broken.sort { ($0.source, $0.offset) < ($1.source, $1.offset) }
        let parse = index.notes.values.reduce(Duration.zero) { $0 + $1.parseTime }
        let slowest = Self.rank(index.notes.values.map {
            Slow(path: $0.path, bytes: $0.summary.byteCount, milliseconds: $0.parseTime.milliseconds)
        }).prefix(10)
        self.folder = folder
        self.counts = counts
        self.broken = broken
        self.syntaxErrors = index.notes.values.filter(\.summary.hasSyntaxErrors).map(\.path).sorted()
        self.unreadable = index.unreadable.map { Unreadable(path: $0.path, reason: $0.reason.rawValue) }
        self.timing = Timing(totalMilliseconds: total.milliseconds, parseMilliseconds: parse.milliseconds,
                             slowest: Array(slowest))
    }

    /// Slowest first; equal times by path.
    static func rank(_ items: [Slow]) -> [Slow] {
        items.sorted { $0.milliseconds != $1.milliseconds ? $0.milliseconds > $1.milliseconds : $0.path < $1.path }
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
        lines += unreadable.map { "unreadable: \(CLI.printable($0.path)) (\(Self.describe($0.reason)))" }
        lines += syntaxErrors.map { "syntax error: \(CLI.printable($0))" }
        for item in broken {
            let actual = item.actual.map { " (on disk: \(CLI.printable($0)))" } ?? ""
            lines.append("\(CLI.printable(item.source)):\(item.line)  \(CLI.printable(item.destination))  "
                + "\(item.problem)\(actual)")
        }
        return lines.joined(separator: "\n")
    }
}

/// `ancla-cli parse`: field names are a contract for scripts.
struct ParseReport: Encodable {
    struct HeadingItem: Encodable { let level: Int; let title: String; let slug: String; let line: Int }
    struct LinkItem: Encodable { let kind: String; let destination: String; let line: Int }
    struct TaskEntry: Encodable { let done: Bool; let title: String; let line: Int }
    struct CodeItem: Encodable {
        let language: String?
        let line: Int

        enum CodingKeys: String, CodingKey { case language, line }

        func encode(to encoder: Encoder) throws {
            var container = encoder.container(keyedBy: CodingKeys.self)
            try container.encode(language, forKey: .language)
            try container.encode(line, forKey: .line)
        }
    }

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
    /// The syntax tree as an s-expression, built only when asked for.
    let tree: String?

    /// Reads and parses `file`; `tree` also renders its syntax tree.
    init(file: String, tree: Bool = false) throws {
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
        self.tree = tree ? parser.parse(text).root.sExpression : nil
    }

    enum CodingKeys: String, CodingKey {
        case file, bytes, milliseconds, syntaxErrors, frontMatter, headings, links, tasks, codeBlocks, math
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(file, forKey: .file)
        try container.encode(bytes, forKey: .bytes)
        try container.encode(milliseconds, forKey: .milliseconds)
        try container.encode(syntaxErrors, forKey: .syntaxErrors)
        try container.encode(frontMatter, forKey: .frontMatter)
        try container.encode(headings, forKey: .headings)
        try container.encode(links, forKey: .links)
        try container.encode(tasks, forKey: .tasks)
        try container.encode(codeBlocks, forKey: .codeBlocks)
        try container.encode(math, forKey: .math)
    }

    var text: String {
        let timing = String(format: "%.2f", milliseconds)
        var lines = ["\(CLI.printable(file)): \(bytes) bytes, parsed in \(timing) ms"
            + (syntaxErrors ? ", with syntax errors" : "")]
        lines += headings.map {
            "\(String(repeating: "#", count: $0.level)) \(CLI.printable($0.title))  "
                + "(#\(CLI.printable($0.slug)), line \($0.line))"
        }
        lines += links.map { "link \($0.kind) \(CLI.printable($0.destination))  (line \($0.line))" }
        lines += tasks.map { "task [\($0.done ? "x" : " ")] \(CLI.printable($0.title))  (line \($0.line))" }
        return lines.joined(separator: "\n")
    }
}
