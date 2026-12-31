import AnclaCore
import Foundation

/// Reads a parsed note into the runs, markers, links, images, tables and headings the editor styles.
public struct StylePlanner: Sendable {
    public init() {}

    /// The plan of `document`, read from `tree`, which must have been parsed from the document's text.
    public func plan(_ document: MarkdownDocument, tree: SyntaxTree) -> StylePlan {
        var builder = PlanBuilder(text: document.text, links: document.links)
        builder.walk(tree.root)
        builder.addWikiLinks(document.links)
        builder.addHeadings(document.headings)
        return builder.finish()
    }
}

private struct PlanBuilder {
    let text: SourceText
    let bytes: [UInt8]
    /// Links the document reports, by node range: a link node missing here (an undefined reference) is plain text.
    let linksByRange: [ByteRange: Link]

    var runs: [StyleRun] = []
    var markers: [Marker] = []
    var links: [(link: Link, range: ByteRange, text: ByteRange)] = []
    var images: [PlannedImage] = []
    var tables: [PlannedTable] = []
    var headings: [PlannedHeading] = []
    var math: [PlannedMath] = []
    var diagrams: [PlannedDiagram] = []

    init(text: SourceText, links: [Link]) {
        self.text = text
        self.bytes = text.bytes
        var byRange: [ByteRange: Link] = [:]
        for link in links where link.kind != .wiki && link.kind != .wikiEmbed {
            byRange[link.range] = link
        }
        self.linksByRange = byRange
    }

    // MARK: Walk

    /// Visits the tree in document order with an explicit stack, so nesting depth never grows the call stack.
    mutating func walk(_ root: SyntaxNode) {
        var stack: [(node: SyntaxNode, parent: String, quoteDepth: Int, containers: [Container])] = [(root, "", 0, [])]
        while let (node, parent, quoteDepth, containers) = stack.popLast() {
            guard process(node, parent: parent, quoteDepth: quoteDepth, containers: containers) else { continue }
            let depth = node.kind == "block_quote" ? quoteDepth + 1 : quoteDepth
            var inner = containers
            switch node.kind {
            case "block_quote": inner.append(.quote)
            case "list_item": inner.append(.listItem(width: listItemWidth(node, outer: containers)))
            default: break
            }
            for child in node.children.reversed() {
                stack.append((child, node.kind, depth, inner))
            }
        }
    }

    /// A block that other blocks sit in, as it shows at the start of each of its lines.
    enum Container: Equatable {
        /// A `>` with the blank after it.
        case quote
        /// The columns of blanks that continue a list item.
        case listItem(width: Int)
    }

    /// Plans one node; false when its children are not to be visited.
    private mutating func process(_ node: SyntaxNode, parent: String, quoteDepth: Int, containers: [Container]) -> Bool {
        switch node.kind {
        case "minus_metadata", "plus_metadata":
            frontMatter(node)
            return false
        case "atx_heading":
            atxHeading(node)
        case "setext_heading":
            setextHeading(node)
        case "emphasis":
            emphasis(node, role: .emphasis)
        case "strong_emphasis":
            emphasis(node, role: .strong)
        case "strikethrough":
            // `~~x~~` nests a strikethrough inside another; the outer one owns both pairs of delimiters.
            if parent != "strikethrough" { emphasis(node, role: .strikethrough) }
        case "code_span":
            run(.codeSpan, node.range)
            let delimiters = node.children.filter { $0.kind == "code_span_delimiter" }.map(\.range)
            let visibility = hidesAround(node.range, delimiters: delimiters)
            for delimiter in delimiters { marker(.code, delimiter, owner: node.range, visibility) }
            return false
        case "fenced_code_block":
            fencedCode(node)
            return false
        case "indented_code_block":
            indentedCode(node, containers: containers)
            return false
        case "block_quote":
            blockQuote(node, depth: quoteDepth + 1)
        case "list_item":
            listItem(node)
        case "thematic_break":
            run(.thematicBreak, node.range)
            let line = withoutLineBreak(node.range)
            marker(.thematicBreak, line, owner: line, .replaced)
        case "pipe_table":
            table(node)
        case "inline_link", "full_reference_link", "collapsed_reference_link", "shortcut_link":
            if let link = linksByRange[node.range] {
                let label = node.first("link_text")?.range ?? ByteRange(node.range.start + 1, node.range.start + 1)
                addLink(link, node: node.range, text: label, kind: .link)
            }
        case "uri_autolink":
            if let link = linksByRange[node.range], node.range.count >= 2 {
                addLink(link, node: node.range, text: ByteRange(node.range.start + 1, node.range.end - 1), kind: .autolink)
            }
            return false
        case "image":
            if let link = linksByRange[node.range] { image(link, node) }
        case "backslash_escape":
            marker(.escape, ByteRange(node.range.start, node.range.start + 1), owner: node.range, .hidden)
        case "latex_block":
            run(.math, node.range)
            addMath(node.range)
            return false
        case "link_reference_definition":
            // A definition is markup through and through: the whole of it shows in Muted.
            let line = withoutLineBreak(withoutTrailingBlankLines(node.range))
            marker(.definition, line, owner: line, .dimmed)
            return false
        case "link_destination", "link_title", "link_label":
            // Their escapes are part of a destination or label that hides as a whole.
            return false
        default:
            break
        }
        return true
    }

    // MARK: Blocks

    private mutating func frontMatter(_ node: SyntaxNode) {
        run(.frontMatter, node.range)
        let start = node.range.start
        let firstLine = ByteRange(start, contentEnd(ofLineAt: start))
        marker(.frontMatter, firstLine, owner: node.range, .dimmed)
        var end = node.range.end
        while end > firstLine.end, isLineBreak(bytes[end - 1]) { end -= 1 }
        let lastStart = lineStart(of: end)
        if lastStart > firstLine.end {
            marker(.frontMatter, ByteRange(lastStart, end), owner: node.range, .dimmed)
        }
    }

    private mutating func atxHeading(_ node: SyntaxNode) {
        guard let open = node.children.first(where: { $0.kind.hasPrefix("atx_h") && $0.kind.hasSuffix("_marker") })
        else { return }
        let level = Int(String(open.kind.dropFirst(5).prefix(1))) ?? 1
        run(.heading(level: level), node.range)
        let visibility = Visibility.hidden
        let lineEnd = contentEnd(ofLineAt: open.range.start)
        var openEnd = open.range.end
        while openEnd < lineEnd, isBlank(bytes[openEnd]) { openEnd += 1 }
        marker(.heading, ByteRange(open.range.start, openEnd), owner: node.range, visibility)

        // A closing sequence: blanks, `#`s, blanks at the end of the line, after a blank or the opening marker.
        var index = lineEnd
        while index > openEnd, isBlank(bytes[index - 1]) { index -= 1 }
        let hashesEnd = index
        while index > openEnd, bytes[index - 1] == UInt8(ascii: "#") { index -= 1 }
        guard index < hashesEnd, index == openEnd || isBlank(bytes[index - 1]) else { return }
        while index > openEnd, isBlank(bytes[index - 1]) { index -= 1 }
        marker(.heading, ByteRange(index, lineEnd), owner: node.range, visibility)
    }

    private mutating func setextHeading(_ node: SyntaxNode) {
        let underline = node.first("setext_h1_underline") ?? node.first("setext_h2_underline")
        run(.heading(level: underline?.kind == "setext_h2_underline" ? 2 : 1), node.range)
        if let underline {
            let line = ByteRange(underline.range.start, lineEnd(after: underline.range.end))
            marker(.heading, line, owner: node.range, .dimmed)
        }
    }

    private mutating func emphasis(_ node: SyntaxNode, role: StyleRun.Role) {
        if role == .strikethrough {
            run(role, strikethroughContent(node))
        } else {
            run(role, node.range)
        }
        var delimiters: [ByteRange] = []
        for child in node.children {
            if child.kind == "emphasis_delimiter" {
                delimiters.append(child.range)
            } else if node.kind == "strikethrough", child.kind == "strikethrough" {
                delimiters += child.children.filter { $0.kind == "emphasis_delimiter" }.map(\.range)
            }
        }
        let visibility = hidesAround(node.range, delimiters: delimiters)
        for delimiter in delimiters { marker(.emphasis, delimiter, owner: node.range, visibility) }
    }

    /// Delimiters around an empty text stay dimmed: hidden, the element would leave nothing to see.
    private func hidesAround(_ range: ByteRange, delimiters: [ByteRange]) -> Visibility {
        delimiters.reduce(0) { $0 + $1.count } < range.count ? .hidden : .dimmed
    }

    /// The text between a strikethrough's delimiters, its own and those of a strikethrough nested right inside it:
    /// the line is drawn through the text only.
    private func strikethroughContent(_ node: SyntaxNode) -> ByteRange {
        var delimiters = node.children.filter { $0.kind == "emphasis_delimiter" }.map(\.range)
        for child in node.children where child.kind == "strikethrough" {
            delimiters += child.children.filter { $0.kind == "emphasis_delimiter" }.map(\.range)
        }
        delimiters.sort { $0.start < $1.start }
        var start = node.range.start
        var end = node.range.end
        for delimiter in delimiters where delimiter.start == start { start = delimiter.end }
        for delimiter in delimiters.reversed() where delimiter.end == end { end = delimiter.start }
        return end > start ? ByteRange(start, end) : node.range
    }

    /// The opening line and the closing delimiter's line hide with their line breaks, so they take no room.
    /// Inside a quote the node also takes the next line's quote marker; the block ends with its closing line.
    private mutating func fencedCode(_ node: SyntaxNode) {
        let language = node.first("info_string")?.first("language").map { text.substring($0.range) }
        let delimiters = node.children.filter { $0.kind == "fenced_code_block_delimiter" }
        var block = node.range
        if delimiters.count > 1, let last = delimiters.last {
            block = ByteRange(block.start, min(block.end, lineEnd(after: last.range.end)))
        }
        run(.codeBlock(language: language), block)
        if language == "math" || language == "mermaid" {
            let content = node.first("code_fence_content")?.range
                ?? ByteRange(lineEnd(after: node.range.start), lineEnd(after: node.range.start))
            if language == "math" {
                math.append(PlannedMath(kind: .fenced, range: utf16(block), source: utf16(content)))
            } else {
                diagrams.append(PlannedDiagram(range: utf16(block), source: utf16(content)))
            }
        }
        guard let first = delimiters.first else { return }
        var ownerEnd = max(node.range.end, lineEnd(after: first.range.end))
        let openStart = fenceLineStart(first.range.start)
        var lines = [ByteRange(openStart, lineEnd(after: first.range.end))]
        if delimiters.count > 1, let last = delimiters.last {
            let end = lineEnd(after: last.range.end)
            lines.append(ByteRange(fenceLineStart(last.range.start), end))
            ownerEnd = max(ownerEnd, end)
        }
        let owner = ByteRange(min(openStart, node.range.start), ownerEnd)
        for line in lines { marker(.fence, line, owner: owner, .hidden) }
    }

    /// The node takes in the blank lines that follow the code; they belong to the page. The indentation that makes
    /// each line code hides, so the code starts where a fenced block's does.
    private mutating func indentedCode(_ node: SyntaxNode, containers: [Container]) {
        let code = withoutTrailingBlankLines(node.range)
        run(.codeBlock(language: nil), code)
        var line = lineStart(of: code.start)
        while line < code.end {
            var cursor = LineCursor(index: line, end: contentEnd(ofLineAt: line))
            if !containers.allSatisfy({ cursor.consume($0, bytes) }) {
                // The block's first line may also hold a container's marker (`-     code`): the node starts where its
                // indentation does.
                guard line <= code.start else {
                    line = lineEnd(after: line)
                    continue
                }
                cursor = LineCursor(index: code.start, end: cursor.end, column: columns(from: line, to: code.start))
            }
            // A tab that a quote's marker holds stays the marker's: the two never share a character.
            let start = cursor.tabIsMarked ? cursor.index + 1 : cursor.index
            if cursor.consumeBlanks(4, bytes) {
                // A tab that reaches past the fourth column hides whole.
                let end = cursor.isInsideTab ? cursor.index + 1 : cursor.index
                if end > start { marker(.codeIndent, ByteRange(start, end), owner: code, .hidden) }
            }
            line = lineEnd(after: line)
        }
    }

    /// How many columns of blanks continue `item` on its later lines: the columns from where the item starts, after
    /// the prefixes of `outer`, to its content. A marker followed by five blanks or more, or by nothing, is followed
    /// by one column of them.
    private func listItemWidth(_ item: SyntaxNode, outer: [Container]) -> Int {
        guard let listMarker = item.children.first(where: { $0.kind.hasPrefix("list_marker_") }) else { return 2 }
        let line = lineStart(of: listMarker.range.start)
        let end = contentEnd(ofLineAt: line)
        var cursor = LineCursor(index: line, end: end)
        guard outer.allSatisfy({ cursor.consume($0, bytes) }) else { return 2 }
        let itemStart = cursor.column
        _ = cursor.skipBlanks(upTo: 3, bytes)
        while cursor.index < end, !isBlank(bytes[cursor.index]) {
            cursor.index += 1
            cursor.column += 1
        }
        let markerEnd = cursor.column
        let blanks = cursor.skipBlanks(upTo: Int.max, bytes)
        if cursor.index >= end || blanks >= 5 { return markerEnd - itemStart + 1 }
        return markerEnd + blanks - itemStart
    }

    /// The columns between two offsets of one line, with tab stops every four columns.
    private func columns(from start: Int, to end: Int) -> Int {
        var column = 0
        for index in start..<end {
            column = bytes[index] == UInt8(ascii: "\t") ? (column / 4 + 1) * 4 : column + 1
        }
        return column
    }

    /// Where a fence line's hidden part starts: the indentation before the delimiter hides with it, so the line takes
    /// no room, but a quote's `>` and the blank after it stay a quote marker.
    private func fenceLineStart(_ delimiter: Int) -> Int {
        let limit = lineStart(of: delimiter)
        var start = delimiter
        while start > limit, isBlank(bytes[start - 1]) { start -= 1 }
        if start > limit, start < delimiter { start += 1 }
        return start
    }

    /// `depth` counts this quote and the quotes around it. On each line after the first, the `>` at that depth
    /// belongs to this quote; a line without it is a lazy continuation and has no marker.
    private mutating func blockQuote(_ node: SyntaxNode, depth: Int) {
        run(.blockQuote, node.range)
        let owner = withoutLineBreak(node.range)
        if let first = quoteMarker(from: node.range.start, level: 1, end: node.range.end) {
            marker(.quote, first, owner: owner, .hidden)
        }
        var start = lineEnd(after: node.range.start)
        while start < node.range.end {
            if let mark = quoteMarker(from: start, level: depth, end: node.range.end) {
                marker(.quote, mark, owner: owner, .hidden)
            }
            start = lineEnd(after: start)
        }
    }

    /// The `level`-th `>` (and the blank after it) of the quote prefix that starts at `start`.
    private func quoteMarker(from start: Int, level: Int, end: Int) -> ByteRange? {
        var index = start
        for current in 1...level {
            while index < end, isBlank(bytes[index]) { index += 1 }
            guard index < end, bytes[index] == UInt8(ascii: ">") else { return nil }
            let markStart = index
            index += 1
            if index < end, isBlank(bytes[index]) { index += 1 }
            if current == level { return ByteRange(markStart, index) }
        }
        return nil
    }

    private mutating func listItem(_ node: SyntaxNode) {
        guard let listMarker = node.children.first(where: { $0.kind.hasPrefix("list_marker_") }) else { return }
        let box = node.children.first {
            $0.kind == "task_list_marker_checked" || $0.kind == "task_list_marker_unchecked"
        }
        let start = lineStart(of: listMarker.range.start)
        let firstLineEnd = contentEnd(ofLineAt: listMarker.range.start)
        let firstLine = ByteRange(start, firstLineEnd)
        var contentStart = box?.range.end ?? listMarker.range.end
        while contentStart < firstLineEnd, isBlank(bytes[contentStart]) { contentStart += 1 }
        run(.listItem(prefix: utf16(ByteRange(start, contentStart))),
            ByteRange(start, lineEnd(after: listMarker.range.start)))
        if let box {
            let done = box.kind == "task_list_marker_checked"
            marker(.task, listMarker.range, owner: firstLine, .hidden)
            marker(.task, box.range, owner: firstLine, .replaced)
            run(.taskBox(done: done), box.range)
            if let paragraph = node.first("paragraph") { run(.task(done: done), paragraph.range) }
        } else {
            // A bullet (`-`, `*`, `+`) is drawn as a dot over its character; a number shows as it is typed.
            var bullet = listMarker.range.start
            while bullet < listMarker.range.end, isBlank(bytes[bullet]) { bullet += 1 }
            let isBullet = bullet < listMarker.range.end
                && [UInt8(ascii: "-"), UInt8(ascii: "*"), UInt8(ascii: "+")].contains(bytes[bullet])
            if isBullet {
                marker(.list, ByteRange(bullet, bullet + 1), owner: firstLine, .replaced)
            } else {
                marker(.list, listMarker.range, owner: firstLine, .dimmed)
            }
        }
    }

    private mutating func table(_ node: SyntaxNode) {
        let index = tables.count
        let owner = withoutLineBreak(node.range)
        var alignments: [ColumnAlignment] = []
        var rows: [UTF16Range] = []
        var cells: [[UTF16Range]] = []
        for child in node.children {
            switch child.kind {
            case "pipe_table_delimiter_row":
                for cell in child.children where cell.kind == "pipe_table_delimiter_cell" {
                    let left = cell.first("pipe_table_align_left") != nil
                    let right = cell.first("pipe_table_align_right") != nil
                    alignments.append(left && right ? .center : right ? .right : .left)
                }
                let line = ByteRange(child.range.start, lineEnd(after: child.range.end))
                marker(.tableDelimiter, line, owner: owner, .hidden)
            case "pipe_table_header", "pipe_table_row":
                let rowCells = child.children.filter { $0.kind == "pipe_table_cell" }.map(\.range)
                let rowPipes = separators(in: child.range, outside: rowCells)
                run(.tableRow(table: index), child.range)
                rows.append(utf16(child.range))
                for pipe in rowPipes { marker(.tablePipe, pipe, owner: owner, .dimmed) }
                cells.append(rowCells.map(utf16))
            default:
                break
            }
        }
        tables.append(PlannedTable(range: utf16(node.range), rows: rows, alignments: alignments, cells: cells))
    }

    /// Unescaped `|` bytes of `row` that lie outside every cell.
    private func separators(in row: ByteRange, outside cells: [ByteRange]) -> [ByteRange] {
        var found: [ByteRange] = []
        var cellIndex = 0
        for index in row.start..<row.end where bytes[index] == UInt8(ascii: "|") {
            while cellIndex < cells.count, cells[cellIndex].end <= index { cellIndex += 1 }
            if cellIndex < cells.count, cells[cellIndex].start <= index { continue }
            var backslashes = 0
            while index - backslashes > row.start, bytes[index - backslashes - 1] == UInt8(ascii: "\\") {
                backslashes += 1
            }
            if backslashes % 2 == 0 { found.append(ByteRange(index, index + 1)) }
        }
        return found
    }

    // MARK: Inline

    /// A `$…$` or `$$…$$` span: display math when it opens with `$$` and has its lines to itself.
    private mutating func addMath(_ range: ByteRange) {
        let dollar = UInt8(ascii: "$")
        var opening = 0
        while opening < 2, range.start + opening < range.end, bytes[range.start + opening] == dollar { opening += 1 }
        var closing = 0
        while closing < opening, range.end - closing > range.start + opening, bytes[range.end - 1 - closing] == dollar {
            closing += 1
        }
        let source = ByteRange(range.start + opening, range.end - closing)
        var before = range.start
        while before > 0, isBlank(bytes[before - 1]) { before -= 1 }
        var after = range.end
        while after < bytes.count, isBlank(bytes[after]) { after += 1 }
        let alone = (before == 0 || isLineBreak(bytes[before - 1])) && (after == bytes.count || isLineBreak(bytes[after]))
        let kind: PlannedMath.Kind = opening == 2 && closing == 2 && alone ? .display : .inline
        math.append(PlannedMath(kind: kind, range: utf16(range), source: utf16(source)))
    }

    /// Markup around an empty text stays dimmed: hidden, the element would leave nothing to see or click.
    private mutating func addLink(_ link: Link, node: ByteRange, text label: ByteRange, kind: Marker.Kind) {
        links.append((link, node, label))
        let visibility: Visibility = label.count == 0 ? .dimmed : .hidden
        marker(kind, ByteRange(node.start, label.start), owner: node, visibility)
        marker(kind, ByteRange(label.end, node.end), owner: node, visibility)
    }

    private mutating func image(_ link: Link, _ node: SyntaxNode) {
        let range = node.range
        let alt = node.first("image_description")?.range ?? ByteRange(range.start + 2, range.start + 2)
        // Scans stop at the first byte that is not blank, so many images on one line stay linear.
        var before = range.start
        while before > 0, isBlank(bytes[before - 1]) { before -= 1 }
        var after = range.end
        while after < bytes.count, isBlank(bytes[after]) { after += 1 }
        let isAlone = (before == 0 || isLineBreak(bytes[before - 1]))
            && (after == bytes.count || isLineBreak(bytes[after]))
        run(.image(images.count), range)
        images.append(PlannedImage(link: link, range: utf16(range), altRange: utf16(alt), isAlone: isAlone))
        let visibility: Visibility = alt.count == 0 ? .dimmed : .hidden
        marker(.image, ByteRange(range.start, alt.start), owner: range, visibility)
        marker(.image, ByteRange(alt.end, range.end), owner: range, visibility)
    }

    /// Wiki links show their alias (after the last `|`) or, without one, their target.
    mutating func addWikiLinks(_ all: [Link]) {
        for link in all where link.kind == .wiki || link.kind == .wikiEmbed {
            let range = link.range
            let open = range.start + (link.kind == .wikiEmbed ? 3 : 2)
            let close = range.end - 2
            guard open <= close else { continue }
            let pipe = (open..<close).last { bytes[$0] == UInt8(ascii: "|") }
            var label = trimmed(ByteRange(pipe.map { $0 + 1 } ?? open, close))
            if label.count == 0, let first = (open..<close).first(where: { bytes[$0] == UInt8(ascii: "|") }) {
                label = trimmed(ByteRange(open, first))
            }
            addLink(link, node: range, text: label, kind: .wiki)
        }
    }

    mutating func addHeadings(_ all: [Heading]) {
        headings = all.map { PlannedHeading(slug: $0.slug, range: utf16($0.range)) }
    }

    // MARK: Result

    func finish() -> StylePlan {
        var plan = StylePlan()
        let orderedLinks = links.enumerated().sorted {
            ($0.element.range.start, $0.offset) < ($1.element.range.start, $1.offset)
        }.map(\.element)
        var allRuns = runs
        for (index, link) in orderedLinks.enumerated() {
            let textRange = utf16(link.text)
            plan.links.append(PlannedLink(link: link.link, range: utf16(link.range), textRange: textRange))
            allRuns.append(StyleRun(role: .link(index), range: textRange))
        }
        // Outer elements before the elements they contain.
        plan.runs = allRuns.enumerated().sorted {
            ($0.element.range.location, -$0.element.range.length, $0.offset)
                < ($1.element.range.location, -$1.element.range.length, $1.offset)
        }.map(\.element)
        let sortedMarkers = markers.enumerated().sorted {
            ($0.element.range.location, $0.offset) < ($1.element.range.location, $1.offset)
        }.map(\.element)
        // The grammar gives `**` and `~~` as one delimiter per character; adjacent pieces become one marker.
        for marker in sortedMarkers {
            if let last = plan.markers.last, last.kind == marker.kind, last.owner == marker.owner,
               last.offCaret == marker.offCaret, last.range.end == marker.range.location {
                plan.markers[plan.markers.count - 1] = Marker(
                    kind: last.kind, range: UTF16Range(location: last.range.location,
                                                       length: last.range.length + marker.range.length),
                    owner: last.owner, offCaret: last.offCaret)
            } else {
                plan.markers.append(marker)
            }
        }
        plan.images = images
        plan.tables = tables
        plan.headings = headings
        plan.math = math.sorted { $0.range.location < $1.range.location }
        plan.diagrams = diagrams.sorted { $0.range.location < $1.range.location }
        return plan
    }

    // MARK: Helpers

    private mutating func run(_ role: StyleRun.Role, _ range: ByteRange) {
        runs.append(StyleRun(role: role, range: utf16(range)))
    }

    /// Adds a marker unless it is empty. Owners lose a trailing line break, so a caret on the line after the
    /// element does not reveal it.
    private mutating func marker(_ kind: Marker.Kind, _ range: ByteRange, owner: ByteRange, _ visibility: Visibility) {
        guard range.count > 0 else { return }
        let ownerRange = kind == .fence ? owner : withoutLineBreak(owner)
        markers.append(Marker(kind: kind, range: utf16(range), owner: utf16(ownerRange), offCaret: visibility))
    }

    private func utf16(_ range: ByteRange) -> UTF16Range {
        UTF16Range(text.utf16Range(range))
    }

    private func isLineBreak(_ byte: UInt8) -> Bool {
        byte == UInt8(ascii: "\n") || byte == UInt8(ascii: "\r")
    }

    private func isBlank(_ byte: UInt8) -> Bool {
        byte == UInt8(ascii: " ") || byte == UInt8(ascii: "\t")
    }

    /// The offset just after the line break that ends the line containing `byte`, or the end of the text.
    private func lineEnd(after byte: Int) -> Int {
        var index = contentEnd(ofLineAt: byte)
        guard index < bytes.count else { return index }
        if bytes[index] == UInt8(ascii: "\r"), index + 1 < bytes.count, bytes[index + 1] == UInt8(ascii: "\n") {
            index += 1
        }
        return index + 1
    }

    /// The offset of the line break that ends the line containing `byte`, or the end of the text.
    private func contentEnd(ofLineAt byte: Int) -> Int {
        var index = byte
        while index < bytes.count, !isLineBreak(bytes[index]) { index += 1 }
        return index
    }

    /// The offset where the line containing `byte` starts.
    private func lineStart(of byte: Int) -> Int {
        var index = min(byte, bytes.count)
        while index > 0, !isLineBreak(bytes[index - 1]) { index -= 1 }
        return index
    }

    private func withoutLineBreak(_ range: ByteRange) -> ByteRange {
        var end = range.end
        if end > range.start, bytes[end - 1] == UInt8(ascii: "\n") { end -= 1 }
        if end > range.start, bytes[end - 1] == UInt8(ascii: "\r") { end -= 1 }
        return ByteRange(range.start, end)
    }

    /// `range` up to the line break of its last line holding more than spaces and tabs.
    private func withoutTrailingBlankLines(_ range: ByteRange) -> ByteRange {
        var end = range.end
        while end > range.start {
            var lineStart = withoutLineBreak(ByteRange(range.start, end)).end
            while lineStart > range.start, !isLineBreak(bytes[lineStart - 1]) { lineStart -= 1 }
            let text = withoutLineBreak(ByteRange(lineStart, end))
            guard trimmed(text).count == 0 else { break }
            end = lineStart
        }
        return ByteRange(range.start, end)
    }

    private func trimmed(_ range: ByteRange) -> ByteRange {
        var start = range.start
        var end = range.end
        while start < end, isBlank(bytes[start]) { start += 1 }
        while end > start, isBlank(bytes[end - 1]) { end -= 1 }
        return ByteRange(start, end)
    }
}

/// A position in one line counted both in bytes and in columns, with tab stops every four columns. A tab can be
/// partly consumed: the position is then inside it, on its byte.
private struct LineCursor {
    var index: Int
    let end: Int
    var column = 0
    /// The position is inside the tab at `index`, past its first column.
    private(set) var isInsideTab = false
    /// That tab is part of a quote's marker, which hides it.
    private(set) var tabIsMarked = false

    init(index: Int, end: Int, column: Int = 0) {
        self.index = index
        self.end = end
        self.column = column
    }

    private static let space = UInt8(ascii: " ")
    private static let tab = UInt8(ascii: "\t")

    /// Consumes `count` columns of blanks; false, consuming what there was, when the line has fewer.
    mutating func consumeBlanks(_ count: Int, _ bytes: [UInt8]) -> Bool {
        let target = column + count
        while column < target {
            guard index < end else { return false }
            switch bytes[index] {
            case Self.space:
                column += 1
                index += 1
            case Self.tab:
                let tabEnd = (column / 4 + 1) * 4
                if tabEnd <= target {
                    column = tabEnd
                    index += 1
                    isInsideTab = false
                    tabIsMarked = false
                } else {
                    column = target
                    isInsideTab = true
                }
            default:
                return false
            }
        }
        return true
    }

    /// Consumes up to `limit` columns of blanks and returns how many it consumed.
    mutating func skipBlanks(upTo limit: Int, _ bytes: [UInt8]) -> Int {
        let start = column
        while index < end, bytes[index] == Self.space || bytes[index] == Self.tab {
            let step = bytes[index] == Self.tab ? (column / 4 + 1) * 4 - column : 1
            if column - start + step > limit { break }
            _ = consumeBlanks(step, bytes)
        }
        return column - start
    }

    /// Consumes the prefix of `container` on this line; false when the line does not continue it.
    mutating func consume(_ container: PlanBuilder.Container, _ bytes: [UInt8]) -> Bool {
        switch container {
        case .listItem(let width):
            return consumeBlanks(width, bytes)
        case .quote:
            guard !isInsideTab else { return false }
            _ = skipBlanks(upTo: 3, bytes)
            guard !isInsideTab, index < end, bytes[index] == UInt8(ascii: ">") else { return false }
            index += 1
            column += 1
            if index < end, bytes[index] == Self.space || bytes[index] == Self.tab {
                _ = consumeBlanks(1, bytes)
                tabIsMarked = isInsideTab
            }
            return true
        }
    }
}
