import AnclaCore
import Foundation

/// Turns a markdown page into the HTML of its body, from the engine's syntax tree.
///
/// What it writes: headings with GitHub's anchors as ids, paragraphs, emphasis, strong text, strikethrough, code
/// spans, fenced and indented code, bulleted, numbered and task lists, block quotes, rules, pipe tables with their
/// alignment, links, autolinks, images and hard line breaks. Raw HTML, inline or in blocks, is shown as text. Front
/// matter and link reference definitions write nothing. An image alone in its paragraph can become a figure.
public struct HTMLRenderer {
    /// The `href` or `src` to write for a destination as written in the page.
    public var rewriteLink: (String) -> String
    /// The HTML that replaces a `mermaid` code block, given its source; nil keeps the block as code.
    public var drawDiagram: (String) throws -> String?
    /// The HTML that replaces a paragraph holding only an image, given its destination as written and its
    /// description; nil keeps the paragraph.
    public var figure: (_ destination: String, _ alt: String) throws -> String?

    public init(
        rewriteLink: @escaping (String) -> String = { $0 },
        drawDiagram: @escaping (String) throws -> String? = { _ in nil },
        figure: @escaping (_ destination: String, _ alt: String) throws -> String? = { _, _ in nil }
    ) {
        self.rewriteLink = rewriteLink
        self.drawDiagram = drawDiagram
        self.figure = figure
    }

    public func render(_ markdown: String) throws -> String {
        let text = SourceText(markdown)
        let tree = MarkdownParser().parse(text)
        let document = MarkdownDocument(text: text, tree: tree)
        var rendering = Rendering(text: text, document: document, root: tree.root, renderer: self)
        return try rendering.block(tree.root, tight: false)
    }
}

/// Escapes text for HTML element content and quoted attribute values.
public func escapeHTML(_ string: String) -> String {
    var result = ""
    result.reserveCapacity(string.utf8.count)
    for character in string {
        switch character {
        case "&": result += "&amp;"
        case "<": result += "&lt;"
        case ">": result += "&gt;"
        case "\"": result += "&quot;"
        default: result.append(character)
        }
    }
    return result
}

private struct Rendering {
    let text: SourceText
    let renderer: HTMLRenderer
    /// Block continuations (a quote's `> ` and a list item's indentation on later lines), sorted by start. They sit
    /// inside the ranges of paragraphs and code, and are never part of the content.
    let continuations: [ByteRange]
    let slugs: [Int: String]
    let links: [ByteRange: Link]
    let tables: [ByteRange]
    /// How many block quotes hold the block being written. The engine's tree keeps no node for the `>` markers
    /// that continue a quote inside a paragraph, so the text between inline nodes drops them itself.
    var quoteDepth = 0

    init(text: SourceText, document: MarkdownDocument, root: SyntaxNode, renderer: HTMLRenderer) {
        self.text = text
        self.renderer = renderer
        continuations = root.descendants(ofKind: "block_continuation").map(\.range).sorted { $0.start < $1.start }
        slugs = Dictionary(document.headings.map { ($0.range.start, $0.slug) }, uniquingKeysWith: { first, _ in first })
        links = Dictionary(document.links.map { ($0.range, $0) }, uniquingKeysWith: { first, _ in first })
        tables = document.summary.tables
    }

    // MARK: Text

    /// The source text of `start..<end` without the block continuations inside it.
    func source(_ start: Int, _ end: Int) -> String {
        guard start < end else { return "" }
        var result = ""
        var cursor = start
        for continuation in continuations where continuation.end > cursor && continuation.start < end {
            if continuation.start > cursor { result += text.substring(ByteRange(cursor, continuation.start)) }
            cursor = max(cursor, continuation.end)
        }
        if cursor < end { result += text.substring(ByteRange(cursor, end)) }
        return result
    }

    func source(_ range: ByteRange) -> String {
        source(range.start, range.end)
    }

    /// `range` without the spaces, tabs and line breaks at either end.
    func trimmed(_ range: ByteRange) -> ByteRange {
        let isBlank: (UInt8) -> Bool = { $0 == 0x20 || $0 == 0x09 || $0 == 0x0A || $0 == 0x0D }
        var start = range.start
        var end = range.end
        while start < end, isBlank(text.bytes[start]) { start += 1 }
        while end > start, isBlank(text.bytes[end - 1]) { end -= 1 }
        return ByteRange(start, end)
    }

    // MARK: Blocks

    mutating func block(_ node: SyntaxNode, tight: Bool) throws -> String {
        switch node.kind {
        case "minus_metadata", "plus_metadata", "link_reference_definition", "block_continuation":
            return ""
        case "paragraph":
            guard let content = node.first("inline") else { return "" }
            if let figure = try figure(content) { return figure }
            let html = inline(content, trimmed(content.range))
            return tight ? html : "<p>\(html)</p>\n"
        case "atx_heading":
            let marker = node.children.first { $0.kind.hasPrefix("atx_h") && $0.kind.hasSuffix("_marker") }
            let level = marker.flatMap { Int(String($0.kind.dropFirst(5).prefix(1))) } ?? 1
            guard let content = node.first("inline") else { return heading(level, "", node) }
            return heading(level, inline(content, withoutClosingSequence(trimmed(content.range))), node)
        case "setext_heading":
            let level = node.first("setext_h2_underline") == nil ? 1 : 2
            let content = node.first("paragraph")?.first("inline")
            return heading(level, content.map { inline($0, trimmed($0.range)) } ?? "", node)
        case "list":
            return try list(node)
        case "block_quote":
            quoteDepth += 1
            defer { quoteDepth -= 1 }
            var html = "<blockquote>\n"
            for child in node.children where child.kind != "block_quote_marker" {
                html += try block(child, tight: false)
            }
            return html + "</blockquote>\n"
        case "thematic_break":
            return "<hr>\n"
        case "fenced_code_block":
            return try fencedCode(node)
        case "indented_code_block":
            // The indentation of later lines is a block continuation; the first line's is in the block's range.
            var code = Substring(source(node.range))
            if code.hasPrefix("    ") { code = code.dropFirst(4) } else if code.hasPrefix("\t") { code = code.dropFirst() }
            return codeBlock(String(code), language: nil)
        case "html_block":
            return codeBlock(source(node.range), language: nil)
        case "pipe_table":
            return table(node)
        default:
            var html = ""
            for child in node.children { html += try block(child, tight: tight) }
            return html
        }
    }

    /// The figure for a paragraph whose only content is an inline image, if the renderer makes one.
    func figure(_ content: SyntaxNode) throws -> String? {
        let range = trimmed(content.range)
        let inside = content.children.filter { $0.range.start >= range.start && $0.range.start < range.end }
        guard inside.count == 1, let image = inside.first, image.kind == "image", image.range == range,
              let destination = image.first("link_destination").map({ source($0.range) })
        else { return nil }
        let alt = image.first("image_description").map { plain($0) } ?? ""
        return try renderer.figure(unbracketed(destination), alt)
    }

    func heading(_ level: Int, _ content: String, _ node: SyntaxNode) -> String {
        let id = slugs[node.range.start].map { " id=\"\(escapeHTML($0))\"" } ?? ""
        return "<h\(level)\(id)>\(content)</h\(level)>\n"
    }

    /// An ATX heading's content without its closing `#` sequence.
    func withoutClosingSequence(_ range: ByteRange) -> ByteRange {
        var start = range.end
        while start > range.start, text.bytes[start - 1] == UInt8(ascii: "#") { start -= 1 }
        guard start < range.end else { return range }
        if start == range.start { return ByteRange(range.start, range.start) }
        let before = text.bytes[start - 1]
        guard before == 0x20 || before == 0x09 else { return range }
        return trimmed(ByteRange(range.start, start))
    }

    static let listMarkers: Set<String> = [
        "list_marker_minus", "list_marker_plus", "list_marker_star", "list_marker_dot", "list_marker_parenthesis",
        "task_list_marker_checked", "task_list_marker_unchecked", "block_continuation",
    ]

    mutating func list(_ node: SyntaxNode) throws -> String {
        let items = node.children.filter { $0.kind == "list_item" }
        let firstMarker = items.first?.children.first { $0.kind.hasPrefix("list_marker_") }
        let ordered = firstMarker.map { $0.kind == "list_marker_dot" || $0.kind == "list_marker_parenthesis" } ?? false
        var open = ordered ? "<ol" : "<ul"
        if ordered, let firstMarker {
            let digits = source(firstMarker.range).filter(\.isNumber)
            if let start = Int(digits), start != 1 { open += " start=\"\(start)\"" }
        }
        var html = open + ">\n"
        for item in items {
            let task = item.children.first { $0.kind.hasPrefix("task_list_marker_") }
            let content = item.children.filter { !Self.listMarkers.contains($0.kind) }
            let tight = content.filter { $0.kind == "paragraph" }.count <= 1
            if let task {
                let checked = task.kind == "task_list_marker_checked" ? " checked" : ""
                html += "<li class=\"task\"><input type=\"checkbox\" disabled\(checked)> "
            } else {
                html += "<li>"
            }
            for (index, child) in content.enumerated() {
                let rendered = try block(child, tight: tight)
                // A nested block after a tight paragraph starts on a line of its own.
                html += tight && index > 0 && child.kind != "paragraph" ? "\n" + rendered : rendered
            }
            html += "</li>\n"
        }
        return html + (ordered ? "</ol>\n" : "</ul>\n")
    }

    mutating func fencedCode(_ node: SyntaxNode) throws -> String {
        let language = node.first("info_string")?.first("language").map { source($0.range) }
        var code = node.first("code_fence_content").map { source($0.range) } ?? ""
        if code.hasSuffix("\n") { code.removeLast() }
        if code.hasSuffix("\r") { code.removeLast() }
        if language == "mermaid", let drawing = try renderer.drawDiagram(code) {
            return drawing
        }
        return codeBlock(code, language: language)
    }

    /// A code block. In a `markdown` block, lines that open or close a fence show in the muted colour.
    func codeBlock(_ code: String, language: String?) -> String {
        var lines = code.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline).map(String.init)
        while lines.last?.isEmpty == true { lines.removeLast() }
        let isMarkdown = language == "markdown" || language == "md"
        let body = lines.map { line -> String in
            let trimmed = line.drop { $0 == " " }
            if isMarkdown, trimmed.hasPrefix("```") || trimmed.hasPrefix("~~~") {
                return "<span class=\"m\">\(escapeHTML(line))</span>"
            }
            return escapeHTML(line)
        }.joined(separator: "\n")
        let attribute = language.map { " class=\"language-\(escapeHTML($0))\"" } ?? ""
        return "<pre><code\(attribute)>\(body)</code></pre>\n"
    }

    func table(_ node: SyntaxNode) -> String {
        var alignments: [String?] = []
        if let delimiters = node.first("pipe_table_delimiter_row") {
            for cell in delimiters.children where cell.kind == "pipe_table_delimiter_cell" {
                let left = cell.first("pipe_table_align_left") != nil
                let right = cell.first("pipe_table_align_right") != nil
                alignments.append(left && right ? "center" : right ? "right" : left ? "left" : nil)
            }
        }
        func row(_ row: SyntaxNode, tag: String) -> String {
            let cells = row.children.filter { $0.kind == "pipe_table_cell" }
            var html = "<tr>"
            for column in 0..<max(alignments.count, cells.count) {
                let alignment = column < alignments.count ? alignments[column] : nil
                let attribute = alignment.map { " class=\"\($0)\"" } ?? ""
                let content = column < cells.count ? inline(cells[column], trimmed(cells[column].range)) : ""
                html += "<\(tag)\(attribute)>\(content)</\(tag)>"
            }
            return html + "</tr>\n"
        }
        var html = "<table>\n"
        if let header = node.first("pipe_table_header") {
            html += "<thead>\n" + row(header, tag: "th") + "</thead>\n"
        }
        let rows = node.children.filter { $0.kind == "pipe_table_row" }
        if !rows.isEmpty {
            html += "<tbody>\n" + rows.map { row($0, tag: "td") }.joined() + "</tbody>\n"
        }
        return html + "</table>\n"
    }

    // MARK: Inline content

    /// The HTML of `node`'s inline content within `range`: the text between its children, escaped, and each child
    /// that starts inside the range.
    func inline(_ node: SyntaxNode, _ range: ByteRange) -> String {
        var html = ""
        var cursor = range.start
        for child in node.children where child.range.start >= range.start && child.range.start < range.end {
            if child.range.start > cursor { html += escapeHTML(prose(cursor, child.range.start)) }
            html += inlineNode(child)
            cursor = max(cursor, child.range.end)
        }
        if cursor < range.end { html += escapeHTML(prose(cursor, range.end)) }
        return html
    }

    /// The source text of `start..<end` without the quote markers that start its lines inside block quotes.
    func prose(_ start: Int, _ end: Int) -> String {
        let raw = source(start, end)
        guard quoteDepth > 0 else { return raw }
        let startsLine = start > 0 && (text.bytes[start - 1] == 0x0A || text.bytes[start - 1] == 0x0D)
        var lines = raw.split(omittingEmptySubsequences: false, whereSeparator: { $0 == "\n" }).map(String.init)
        for index in lines.indices where index > 0 || startsLine {
            var line = Substring(lines[index])
            for _ in 0..<quoteDepth {
                let indented = line.drop { $0 == " " }
                guard line.count - indented.count <= 3, indented.first == ">" else { break }
                line = indented.dropFirst()
                if line.first == " " { line = line.dropFirst() }
            }
            lines[index] = String(line)
        }
        return lines.joined(separator: "\n")
    }

    func inlineNode(_ node: SyntaxNode) -> String {
        switch node.kind {
        case "emphasis_delimiter", "code_span_delimiter", "latex_span_delimiter", "link_destination", "link_title",
             "link_label", "block_continuation":
            return ""
        case "emphasis":
            return "<em>\(inline(node, node.range))</em>"
        case "strong_emphasis":
            return "<strong>\(inline(node, node.range))</strong>"
        case "strikethrough":
            // `~~text~~` is a strikethrough of one tilde around another.
            if node.first("strikethrough") != nil { return inline(node, node.range) }
            return "<del>\(inline(node, node.range))</del>"
        case "code_span":
            return "<code>\(escapeHTML(codeSpan(node)))</code>"
        case "inline_link":
            let destination = node.first("link_destination").map { source($0.range) } ?? ""
            return anchor(destination: destination, title: node.first("link_title"), node: node)
        case "full_reference_link", "collapsed_reference_link", "shortcut_link":
            guard let link = links[node.range] else { return unlinked(node) }
            return anchor(destination: link.destination, title: nil, node: node)
        case "image":
            guard let destination = node.first("link_destination").map({ source($0.range) })
                    ?? links[node.range]?.destination else { return unlinked(node) }
            let alt = node.first("image_description").map { plain($0) } ?? ""
            let title = node.first("link_title").map { " title=\"\(escapeHTML(unquoted($0)))\"" } ?? ""
            return "<img src=\"\(escapeHTML(renderer.rewriteLink(unbracketed(destination))))\" alt=\"\(escapeHTML(alt))\"\(title)>"
        case "uri_autolink":
            let url = String(source(node.range).dropFirst().dropLast())
            return "<a href=\"\(escapeHTML(url))\">\(escapeHTML(url))</a>"
        case "email_autolink":
            let address = String(source(node.range).dropFirst().dropLast())
            return "<a href=\"mailto:\(escapeHTML(address))\">\(escapeHTML(address))</a>"
        case "backslash_escape":
            return escapeHTML(String(source(node.range).dropFirst()))
        case "hard_line_break":
            return "<br>\n"
        case "entity_reference", "numeric_character_reference":
            return escapeHTML(Self.decodeReference(source(node.range)) ?? source(node.range))
        case "html_tag", "latex_block":
            return escapeHTML(source(node.range))
        default:
            return inline(node, node.range)
        }
    }

    /// A reference or image whose label has no definition: its brackets and label as text, its link text or image
    /// description with their inline styles.
    func unlinked(_ node: SyntaxNode) -> String {
        var html = ""
        var cursor = node.range.start
        for child in node.children where child.range.start >= cursor {
            if child.range.start > cursor { html += escapeHTML(prose(cursor, child.range.start)) }
            if child.kind == "link_text" || child.kind == "image_description" {
                html += inline(child, child.range)
            } else {
                html += escapeHTML(prose(child.range.start, child.range.end))
            }
            cursor = child.range.end
        }
        if cursor < node.range.end { html += escapeHTML(prose(cursor, node.range.end)) }
        return html
    }

    func anchor(destination: String, title: SyntaxNode?, node: SyntaxNode) -> String {
        let href = renderer.rewriteLink(unbracketed(destination))
        let titleAttribute = title.map { " title=\"\(escapeHTML(unquoted($0)))\"" } ?? ""
        let content = node.first("link_text").map { inline($0, $0.range) } ?? escapeHTML(source(node.range))
        return "<a href=\"\(escapeHTML(href))\"\(titleAttribute)>\(content)</a>"
    }

    /// A code span's text: between its delimiters, line breaks as spaces, one space stripped from each end when
    /// both ends have one and the text is not only spaces.
    func codeSpan(_ node: SyntaxNode) -> String {
        let delimiters = node.children.filter { $0.kind == "code_span_delimiter" }
        guard delimiters.count >= 2 else { return source(node.range) }
        var code = source(delimiters[0].range.end, delimiters[delimiters.count - 1].range.start)
            .replacingOccurrences(of: "\r\n", with: " ").replacingOccurrences(of: "\n", with: " ")
        if code.count >= 2, code.hasPrefix(" "), code.hasSuffix(" "), code.contains(where: { $0 != " " }) {
            code = String(code.dropFirst().dropLast())
        }
        // In a table, `\|` keeps a pipe from splitting the cell, also inside code.
        if tables.contains(where: { $0.start <= node.range.start && node.range.end <= $0.end }) {
            code = code.replacingOccurrences(of: "\\|", with: "|")
        }
        return code
    }

    /// The text a reader sees for inline content: delimiters, destinations and titles removed, escapes resolved.
    func plain(_ node: SyntaxNode) -> String {
        var result = ""
        var cursor = node.range.start
        for child in node.children {
            if child.range.start > cursor { result += source(cursor, child.range.start) }
            switch child.kind {
            case "emphasis_delimiter", "code_span_delimiter", "latex_span_delimiter", "link_destination",
                 "link_title", "link_label", "html_tag", "block_continuation":
                break
            case "backslash_escape":
                result += String(source(child.range).dropFirst())
            case "entity_reference", "numeric_character_reference":
                result += Self.decodeReference(source(child.range)) ?? source(child.range)
            default:
                result += plain(child)
            }
            cursor = max(cursor, child.range.end)
        }
        if cursor < node.range.end { result += source(cursor, node.range.end) }
        return result
    }

    /// A destination without the angle brackets that may wrap it.
    func unbracketed(_ destination: String) -> String {
        destination.hasPrefix("<") && destination.hasSuffix(">") && destination.count >= 2
            ? String(destination.dropFirst().dropLast()) : destination
    }

    /// A link title without its quotes or parentheses.
    func unquoted(_ title: SyntaxNode) -> String {
        let raw = source(title.range)
        return raw.count >= 2 ? String(raw.dropFirst().dropLast()) : raw
    }

    static let entities: [String: String] = [
        "amp": "&", "lt": "<", "gt": ">", "quot": "\"", "apos": "'", "nbsp": "\u{A0}", "copy": "\u{A9}",
        "reg": "\u{AE}", "trade": "\u{2122}", "hellip": "\u{2026}", "mdash": "\u{2014}", "ndash": "\u{2013}",
        "laquo": "\u{AB}", "raquo": "\u{BB}", "middot": "\u{B7}", "times": "\u{D7}",
    ]

    /// The character of `&name;`, `&#123;` or `&#x7B;`; nil for a name it does not know.
    static func decodeReference(_ reference: String) -> String? {
        if reference.hasPrefix("&#") {
            var digits = String(reference.dropFirst(2).dropLast())
            var radix = 10
            if digits.first == "x" || digits.first == "X" {
                digits.removeFirst()
                radix = 16
            }
            guard let value = UInt32(digits, radix: radix), value != 0, let scalar = Unicode.Scalar(value) else {
                return "\u{FFFD}"
            }
            return String(scalar)
        }
        return entities[String(reference.dropFirst().dropLast())]
    }
}
