import Foundation

public struct Heading: Sendable, Equatable {
    public let level: Int
    public let title: String
    /// The anchor GitHub gives this heading, unique within the document.
    public let slug: String
    public let range: ByteRange
}

public struct FrontMatter: Sendable, Equatable {
    public enum Format: String, Sendable, Codable { case yaml, toml }
    public let format: Format
    public let range: ByteRange
}

public struct CodeBlock: Sendable, Equatable {
    /// The info string's language (`swift`, `math`, `mermaid`…); nil for indented blocks and bare fences.
    public let language: String?
    public let range: ByteRange
}

public struct TaskItem: Sendable, Equatable {
    public let isDone: Bool
    /// The plain text of the item's first line.
    public let title: String
    public let range: ByteRange
}

public struct MathSpan: Sendable, Equatable {
    /// `$$…$$` rather than `$…$`.
    public let isDisplay: Bool
    public let range: ByteRange
}

/// Not reported: bare URLs and `www.` autolinks, email autolinks, HTML that points outside the repository, and links
/// whose text contains brackets.
public struct Link: Sendable, Equatable {
    public enum Kind: String, Sendable, Codable {
        case inline, image, reference, autolink, wiki, wikiEmbed
        /// `<img src>` or `<a href>` in raw HTML, with a local path.
        case html
    }

    public let kind: Kind
    /// The destination as written: for reference links, their definition's; for wiki links, the target; for HTML,
    /// the attribute's value. A link of HTML spans its whole tag.
    public let destination: String
    public let range: ByteRange
}

/// What a note contains, read from its text, without the text itself: ranges are byte offsets into the text it was
/// read from.
public struct DocumentSummary: Sendable {
    /// The length of the text in UTF-8 bytes.
    public let byteCount: Int
    public let lines: LineTable
    public let hasSyntaxErrors: Bool
    /// The text nests deeper than the parser follows; content below that depth is not in the model.
    public let isTruncated: Bool
    public let frontMatter: FrontMatter?
    public let headings: [Heading]
    /// Every link in document order.
    public let links: [Link]
    /// Text shaped like an inline link or image whose destination holds an unescaped space, which markdown reads as
    /// plain text, in document order. The destination is the text between the parentheses, trimmed.
    public let unescapedSpaces: [Link]
    public let tasks: [TaskItem]
    public let codeBlocks: [CodeBlock]
    public let math: [MathSpan]
    /// Pipe tables, from the header row to the last row, in document order.
    public let tables: [ByteRange]

    /// The 1-based number of the line containing byte `offset`, as `SourceText.line(ofByte:)` counts it.
    public func line(ofByte offset: Int) -> Int {
        lines.line(ofByte: offset)
    }
}

/// What a note contains, read from its text. The text is never changed or re-serialised from this model.
public struct MarkdownDocument: Sendable {
    public let text: SourceText
    public let summary: DocumentSummary

    public var hasSyntaxErrors: Bool { summary.hasSyntaxErrors }
    /// The text nests deeper than the parser follows; content below that depth is not in the model.
    public var isTruncated: Bool { summary.isTruncated }
    public var frontMatter: FrontMatter? { summary.frontMatter }
    public var headings: [Heading] { summary.headings }
    /// Every link in document order.
    public var links: [Link] { summary.links }
    public var tasks: [TaskItem] { summary.tasks }
    public var codeBlocks: [CodeBlock] { summary.codeBlocks }
    public var math: [MathSpan] { summary.math }

    public init(text: SourceText, parser: MarkdownParser) {
        self.init(text: text, tree: parser.parse(text))
    }

    /// The document of `text`, read from `tree`, which must have been parsed from `text`.
    public init(text: SourceText, tree: SyntaxTree) {
        var builder = DocumentBuilder(text: text)
        builder.visit(tree.root)
        self.text = text
        self.summary = DocumentSummary(
            byteCount: text.bytes.count, lines: text.lines, hasSyntaxErrors: tree.hasError,
            isTruncated: tree.isTruncated, frontMatter: builder.frontMatter, headings: builder.headings,
            links: builder.finishLinks(), unescapedSpaces: builder.unescapedSpaces, tasks: builder.tasks, codeBlocks: builder.codeBlocks, math: builder.math,
            tables: builder.tables)
    }

    public init(_ string: String) {
        self.init(text: SourceText(string), parser: MarkdownParser())
    }
}

struct DocumentBuilder {
    let text: SourceText
    var frontMatter: FrontMatter?
    var headings: [Heading] = []
    var tasks: [TaskItem] = []
    var codeBlocks: [CodeBlock] = []
    var math: [MathSpan] = []
    var tables: [ByteRange] = []
    var unescapedSpaces: [Link] = []
    private var links: [Link] = []
    private var references: [(label: String, range: ByteRange, kind: Link.Kind)] = []
    private var wikiRanges: [ByteRange] = []
    private var definitions: [String: String] = [:]
    private var slugger = HeadingSlugger()

    /// Inline nodes whose text is not prose, so `[[…]]` inside them is not a wiki link.
    static let notProse: Set<String> = [
        "code_span", "latex_block", "uri_autolink", "email_autolink", "html_tag", "inline_link",
    ]

    init(text: SourceText) {
        self.text = text
    }

    /// Walks the tree in document order with an explicit stack, so nesting depth never grows the call stack.
    mutating func visit(_ root: SyntaxNode) {
        var stack = [root]
        while let node = stack.popLast() {
            if process(node) {
                stack.append(contentsOf: node.children.reversed())
            }
        }
    }

    /// Reads one node; false when its children are not to be visited.
    private mutating func process(_ node: SyntaxNode) -> Bool {
        switch node.kind {
        case "minus_metadata":
            frontMatter = FrontMatter(format: .yaml, range: node.range)
        case "plus_metadata":
            frontMatter = FrontMatter(format: .toml, range: node.range)
        case "atx_heading":
            let marker = node.children.first { $0.kind.hasPrefix("atx_h") && $0.kind.hasSuffix("_marker") }
            let level = marker.flatMap { Int(String($0.kind.dropFirst(5).prefix(1))) } ?? 1
            addHeading(level: level, content: node.first("inline"), range: node.range)
        case "setext_heading":
            let level = node.first("setext_h2_underline") == nil ? 1 : 2
            addHeading(level: level, content: node.first("paragraph")?.first("inline"), range: node.range)
        case "fenced_code_block":
            let language = node.first("info_string")?.first("language").map { text.substring($0.range) }
            codeBlocks.append(CodeBlock(language: language, range: node.range))
            return false
        case "indented_code_block":
            codeBlocks.append(CodeBlock(language: nil, range: node.range))
            return false
        case "list_item":
            let marker = node.children.first {
                $0.kind == "task_list_marker_checked" || $0.kind == "task_list_marker_unchecked"
            }
            if let marker {
                let content = node.first("paragraph")?.first("inline")
                let title = content.map { PlainText.firstLine(PlainText.of($0, in: text)) } ?? ""
                tasks.append(TaskItem(isDone: marker.kind == "task_list_marker_checked", title: title, range: node.range))
            }
        case "link_reference_definition":
            if let label = node.first("link_label"), let destination = node.first("link_destination") {
                let raw = text.substring(label.range)
                let key = Self.normalizedLabel(raw)
                if !Self.isFootnote(raw), definitions[key] == nil { definitions[key] = text.substring(destination.range) }
            }
            return false
        case "inline_link":
            let destination = node.first("link_destination").map { text.substring($0.range) } ?? ""
            links.append(Link(kind: .inline, destination: destination, range: node.range))
        case "image":
            if let destination = node.first("link_destination") {
                links.append(Link(kind: .image, destination: text.substring(destination.range), range: node.range))
            } else if let label = node.first("link_label") ?? node.first("image_description") {
                references.append((text.substring(label.range), node.range, .image))
            }
        case "full_reference_link":
            if let label = node.first("link_label") {
                references.append((text.substring(label.range), node.range, .reference))
            }
        case "collapsed_reference_link", "shortcut_link":
            if let label = node.first("link_text") {
                references.append((text.substring(label.range), node.range, .reference))
            }
        case "uri_autolink":
            let destination = String(text.substring(node.range).dropFirst().dropLast())
            links.append(Link(kind: .autolink, destination: destination, range: node.range))
        case "html_tag", "html_block":
            for html in HTMLLinkScanner.scan(text.bytes, in: node.range) {
                let reference = LinkReference(htmlAttribute: html.value)
                if case .local = reference, reference != .local(path: "", fragment: nil) {
                    links.append(Link(kind: .html, destination: html.value, range: html.range))
                }
            }
            return node.kind != "html_block"
        case "pipe_table":
            tables.append(node.range)
        case "latex_block":
            math.append(MathSpan(isDisplay: text.substring(node.range).hasPrefix("$$"), range: node.range))
        case "inline", "pipe_table_cell":
            var excluded: [ByteRange] = []
            node.forEachDescendant {
                if Self.notProse.contains($0.kind) || ($0.kind == "image" && $0.first("link_destination") != nil) {
                    excluded.append($0.range)
                }
            }
            for wiki in WikiLinkScanner.scan(text.bytes, in: node.range, excluding: excluded) {
                wikiRanges.append(wiki.range)
                excluded.append(wiki.range)
                links.append(Link(kind: wiki.isEmbed ? .wikiEmbed : .wiki, destination: wiki.target, range: wiki.range))
            }
            unescapedSpaces += UnescapedSpaceScanner.scan(text.bytes, in: node.range, excluding: excluded)
        default:
            break
        }
        return true
    }

    /// Links in document order, with reference links whose label has a definition. A `[label]` without a
    /// definition is plain text.
    func finishLinks() -> [Link] {
        var all = links
        // Wiki links never overlap one another, so sorted by start their ends are sorted too: the only one that can
        // contain a reference is the last one starting at or before it.
        let wikis = wikiRanges.sorted { $0.start < $1.start }
        for reference in references where !Self.isFootnote(reference.label) {
            var low = 0, high = wikis.count
            while low < high {
                let middle = (low + high) / 2
                if wikis[middle].start <= reference.range.start { low = middle + 1 } else { high = middle }
            }
            let insideWiki = low > 0 && reference.range.end <= wikis[low - 1].end
            if !insideWiki, let destination = definitions[Self.normalizedLabel(reference.label)] {
                all.append(Link(kind: reference.kind, destination: destination, range: reference.range))
            }
        }
        return all.sorted { ($0.range.start, $0.range.end) < ($1.range.start, $1.range.end) }
    }

    private mutating func addHeading(level: Int, content: SyntaxNode?, range: ByteRange) {
        let title = content.map { PlainText.headingTitle(of: $0, in: text) } ?? ""
        headings.append(Heading(level: level, title: title, slug: slugger.slug(title), range: range))
    }

    /// Link labels match case-insensitively with runs of whitespace collapsed, brackets ignored.
    static func normalizedLabel(_ raw: String) -> String {
        var label = Substring(raw)
        if label.count >= 2, label.hasPrefix("["), label.hasSuffix("]") {
            label = label.dropFirst().dropLast()
        }
        return String(label).folding(options: [.caseInsensitive], locale: nil)
            .split(whereSeparator: { $0 == " " || $0 == "\t" || $0.isNewline }).joined(separator: " ")
    }

    /// `[^1]` labels name footnotes, which are not links.
    static func isFootnote(_ rawLabel: String) -> Bool {
        var label = Substring(rawLabel)
        if label.hasPrefix("[") { label = label.dropFirst() }
        return label.hasPrefix("^")
    }
}
