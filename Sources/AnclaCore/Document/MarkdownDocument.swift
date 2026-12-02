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

public struct Link: Sendable, Equatable {
    public enum Kind: String, Sendable, Codable {
        case inline, image, reference, autolink, wiki, wikiEmbed
    }

    public let kind: Kind
    /// The destination as written: for reference links, their definition's; for wiki links, the target.
    public let destination: String
    public let range: ByteRange
}

/// What a note contains, read from its text. The text is never changed or re-serialised from this model.
public struct MarkdownDocument: Sendable {
    public let text: SourceText
    public let hasSyntaxErrors: Bool
    public let frontMatter: FrontMatter?
    public let headings: [Heading]
    /// Every link in document order.
    public let links: [Link]
    public let tasks: [TaskItem]
    public let codeBlocks: [CodeBlock]
    public let math: [MathSpan]

    public init(text: SourceText, parser: MarkdownParser) {
        let tree = parser.parse(text)
        var builder = DocumentBuilder(text: text)
        builder.visit(tree.root)
        self.text = text
        self.hasSyntaxErrors = tree.hasError
        self.frontMatter = builder.frontMatter
        self.headings = builder.headings
        self.links = builder.finishLinks()
        self.tasks = builder.tasks
        self.codeBlocks = builder.codeBlocks
        self.math = builder.math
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
    private var links: [Link] = []
    private var references: [(label: String, range: ByteRange)] = []
    private var definitions: [String: String] = [:]
    private var slugger = HeadingSlugger()

    /// Inline nodes whose text is not prose, so `[[…]]` inside them is not a wiki link.
    private static let notProse: Set<String> = [
        "code_span", "latex_block", "uri_autolink", "email_autolink", "html_tag", "inline_link", "image",
    ]

    init(text: SourceText) {
        self.text = text
    }

    mutating func visit(_ node: SyntaxNode) {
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
            return
        case "indented_code_block":
            codeBlocks.append(CodeBlock(language: nil, range: node.range))
            return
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
                let key = Self.normalizedLabel(text.substring(label.range))
                if definitions[key] == nil { definitions[key] = text.substring(destination.range) }
            }
            return
        case "inline_link", "image":
            let destination = node.first("link_destination").map { text.substring($0.range) } ?? ""
            links.append(Link(kind: node.kind == "image" ? .image : .inline, destination: destination, range: node.range))
        case "full_reference_link":
            if let label = node.first("link_label") {
                references.append((text.substring(label.range), node.range))
            }
        case "collapsed_reference_link", "shortcut_link":
            if let label = node.first("link_text") {
                references.append((text.substring(label.range), node.range))
            }
        case "uri_autolink":
            let destination = String(text.substring(node.range).dropFirst().dropLast())
            links.append(Link(kind: .autolink, destination: destination, range: node.range))
        case "latex_block":
            math.append(MathSpan(isDisplay: text.substring(node.range).hasPrefix("$$"), range: node.range))
        case "inline", "pipe_table_cell":
            var excluded: [ByteRange] = []
            node.forEachDescendant { if Self.notProse.contains($0.kind) { excluded.append($0.range) } }
            for wiki in WikiLinkScanner.scan(text.bytes, in: node.range, excluding: excluded) {
                links.append(Link(kind: wiki.isEmbed ? .wikiEmbed : .wiki, destination: wiki.target, range: wiki.range))
            }
        default:
            break
        }
        for child in node.children { visit(child) }
    }

    /// Links in document order, with reference links whose label has a definition. A `[label]` without a
    /// definition is plain text.
    mutating func finishLinks() -> [Link] {
        var all = links
        for reference in references {
            if let destination = definitions[Self.normalizedLabel(reference.label)] {
                all.append(Link(kind: .reference, destination: destination, range: reference.range))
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
        return label.lowercased().split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }
}
