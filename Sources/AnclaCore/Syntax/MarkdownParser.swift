import CTreeSitter
import CTreeSitterMarkdown
import CTreeSitterMarkdownInline

/// Parses markdown into a `SyntaxTree`. This is the only type that touches tree-sitter.
///
/// The grammar comes in two halves. The block grammar parses the document; its `inline` and `pipe_table_cell` nodes
/// mark inline content, which the inline grammar then parses. The named children of those nodes (block
/// continuations such as a quote's `> ` on later lines) are cut out of the ranges handed to the inline parse. The
/// result is one tree of named nodes where each inline region holds the inline grammar's nodes.
///
/// The inline grammar pairs any two `$` runs of the same length as math (`latex_block`). A region that holds a `$`
/// is parsed from a private copy of the text, at most three times:
///
/// 1. With every `$` replaced by a byte the grammar gives no meaning to, which shows the `$` that are literal: in
///    code spans, autolinks, raw HTML, link destinations and titles, or backslash-escaped.
/// 2. With the `$` of the pairs that follow the dollar rules (see `dollarMathPairs`) and hold no part of a link of
///    the first parse put back.
/// 3. Only when the grammar pairs those `$` differently, with the pairs it disagrees on replaced as well.
///
/// The replacement keeps byte offsets, so node ranges are the text's.
///
/// Not Sendable: keep each parser within one isolation domain.
public final class MarkdownParser {
    /// Nodes at this depth keep their kind and range but lose their children. Every recursion over the tree
    /// (traversal, `sExpression`, destruction of the nested nodes) is bounded by this depth, so deeply nested input
    /// cannot overflow the stack.
    public static let maximumDepth = 256

    /// What a `$` that is not a math delimiter becomes for the inline parse: ASCII punctuation with no inline
    /// meaning, so the flanking of nearby delimiters and backslash escapes read the same as with the `$`.
    private static let neutralByte = CChar(UInt8(ascii: "%"))
    private static let dollarByte = CChar(UInt8(ascii: "$"))

    private let parser: OpaquePointer
    private let mathSymbols: Set<TSSymbol>
    private let mathDelimiterSymbols: Set<TSSymbol>
    private let escapeSymbols: Set<TSSymbol>
    /// Inline nodes in which a `$` is literal text.
    private let literalSymbols: Set<TSSymbol>
    /// Inline nodes that are always links.
    private let linkSymbols: Set<TSSymbol>
    /// Inline nodes that are links when their label has a definition.
    private let referenceSymbols: Set<TSSymbol>
    /// Images: a link with a `link_destination` child, otherwise a reference whose label may have a definition.
    private let imageSymbols: Set<TSSymbol>
    /// The child of a link or image holding its destination.
    private let destinationSymbols: Set<TSSymbol>
    /// The children holding a reference's label: `link_label`, else `link_text` or `image_description`.
    private let labelSymbols: Set<TSSymbol>
    private let textLabelSymbols: Set<TSSymbol>
    /// Inline nodes whose text is not prose, so `[[…]]` inside them is not a wiki link. Math is left out: this
    /// list applies to the region's tree without math.
    private let notProseSymbols: Set<TSSymbol>
    private let definitionSymbols: Set<TSSymbol>
    private let definitionLabelSymbols: Set<TSSymbol>
    /// Normalised labels of the link reference definitions of the text being parsed, when it holds a `$`.
    private var definedLabels: Set<String> = []

    /// The most times one inline region was parsed during the last `parse`.
    private(set) var mostInlineParses = 0

    public init() {
        guard let parser = ts_parser_new() else { fatalError("tree-sitter could not allocate a parser") }
        self.parser = parser
        let inline = tree_sitter_markdown_inline()
        mathSymbols = Self.symbols(["latex_block"], in: inline)
        mathDelimiterSymbols = Self.symbols(["latex_span_delimiter"], in: inline)
        escapeSymbols = Self.symbols(["backslash_escape"], in: inline)
        literalSymbols = Self.symbols(["code_span", "uri_autolink", "email_autolink", "html_tag", "link_destination",
                                       "link_title"], in: inline)
        linkSymbols = Self.symbols(["inline_link", "uri_autolink", "email_autolink"], in: inline)
        referenceSymbols = Self.symbols(["full_reference_link", "collapsed_reference_link", "shortcut_link"], in: inline)
        imageSymbols = Self.symbols(["image"], in: inline)
        destinationSymbols = Self.symbols(["link_destination"], in: inline)
        labelSymbols = Self.symbols(["link_label"], in: inline)
        textLabelSymbols = Self.symbols(["link_text", "image_description"], in: inline)
        notProseSymbols = Self.symbols(DocumentBuilder.notProse.subtracting(["latex_block"]), in: inline)
        let block = tree_sitter_markdown()
        definitionSymbols = Self.symbols(["link_reference_definition"], in: block)
        definitionLabelSymbols = Self.symbols(["link_label"], in: block)
    }

    /// Every named symbol of `language` called by one of `names`, aliases included.
    private static func symbols(_ names: Set<String>, in language: OpaquePointer?) -> Set<TSSymbol> {
        var found: Set<TSSymbol> = []
        for raw in 0..<ts_language_symbol_count(language) {
            let symbol = TSSymbol(raw)
            guard ts_language_symbol_type(language, symbol) == TSSymbolTypeRegular,
                  let name = ts_language_symbol_name(language, symbol) else { continue }
            if names.contains(String(cString: name)) { found.insert(symbol) }
        }
        return found
    }

    deinit {
        ts_parser_delete(parser)
    }

    public func parse(_ text: SourceText) -> SyntaxTree {
        guard !text.bytes.isEmpty else {
            let root = SyntaxNode(kind: "document", range: ByteRange(0, 0), children: [])
            return SyntaxTree(root: root, hasError: false, isTruncated: false)
        }
        mostInlineParses = 0
        precondition(text.bytes.count <= Int(UInt32.max), "tree-sitter reads at most 4 GiB")
        guard text.bytes.contains(UInt8(ascii: "$")) else {
            return text.bytes.withUnsafeBufferPointer { buffer in
                buffer.withMemoryRebound(to: CChar.self) { characters in
                    parse(Source(text: characters.baseAddress, writable: nil, original: buffer,
                                 length: UInt32(characters.count)))
                }
            }
        }
        var working = text.bytes
        return text.bytes.withUnsafeBufferPointer { original in
            working.withUnsafeMutableBufferPointer { buffer in
                buffer.withMemoryRebound(to: CChar.self) { characters in
                    let base = characters.baseAddress
                    return parse(Source(text: base.map { UnsafePointer($0) }, writable: base, original: original,
                                        length: UInt32(characters.count)))
                }
            }
        }
    }

    private func parse(_ source: Source) -> SyntaxTree {
        ts_parser_set_included_ranges(parser, nil, 0)
        ts_parser_set_language(parser, tree_sitter_markdown())
        guard let blockTree = ts_parser_parse_string(parser, nil, source.text, source.length) else {
            let empty = SyntaxNode(kind: "document", range: ByteRange(0, Int(source.length)), children: [])
            return SyntaxTree(root: empty, hasError: true, isTruncated: false)
        }
        defer { ts_tree_delete(blockTree) }
        let blockRoot = ts_tree_root_node(blockTree)
        var flags = Flags(hasError: ts_node_has_error(blockRoot), isTruncated: false)
        definedLabels = source.writable == nil ? [] : definedLabels(blockRoot, source: source)
        defer { definedLabels = [] }
        ts_parser_set_language(parser, tree_sitter_markdown_inline())
        let root = convertBlock(blockRoot, depth: 0, source: source, flags: &flags)
        return SyntaxTree(root: root, hasError: flags.hasError, isTruncated: flags.isTruncated)
    }

    /// The text being parsed. `writable` is a private copy of the document, present when the text holds a `$`,
    /// whose `$` the inline parse overwrites; `original` is the text as given.
    private struct Source {
        let text: UnsafePointer<CChar>?
        let writable: UnsafeMutablePointer<CChar>?
        let original: UnsafeBufferPointer<UInt8>
        let length: UInt32

        func string(_ range: Range<Int>) -> String {
            String(decoding: UnsafeBufferPointer(rebasing: original[range]), as: UTF8.self)
        }

        func byte(_ offset: Int) -> UInt8 {
            UInt8(bitPattern: text![offset])
        }
    }

    private struct Flags {
        var hasError: Bool
        var isTruncated: Bool
    }

    private func convertBlock(_ node: TSNode, depth: Int, source: Source, flags: inout Flags) -> SyntaxNode {
        let kind = Self.kind(of: node)
        let range = Self.range(of: node)
        if depth >= Self.maximumDepth {
            if ts_node_named_child_count(node) > 0 { flags.isTruncated = true }
            return SyntaxNode(kind: kind, range: range, children: [])
        }
        if kind == "inline" || kind == "pipe_table_cell" {
            return SyntaxNode(kind: kind, range: range, children: parseInline(node, depth: depth + 1, source: source, flags: &flags))
        }
        var children: [SyntaxNode] = []
        let count = ts_node_named_child_count(node)
        children.reserveCapacity(Int(count))
        for index in 0..<count {
            children.append(convertBlock(ts_node_named_child(node, index), depth: depth + 1, source: source, flags: &flags))
        }
        return SyntaxNode(kind: kind, range: range, children: children)
    }

    private func parseInline(_ node: TSNode, depth: Int, source: Source, flags: inout Flags) -> [SyntaxNode] {
        var ranges: [TSRange] = []
        var startByte = ts_node_start_byte(node)
        var startPoint = ts_node_start_point(node)
        for index in 0..<ts_node_named_child_count(node) {
            let child = ts_node_named_child(node, index)
            ranges.append(TSRange(start_point: startPoint, end_point: ts_node_start_point(child),
                                  start_byte: startByte, end_byte: ts_node_start_byte(child)))
            startByte = ts_node_end_byte(child)
            startPoint = ts_node_end_point(child)
        }
        ranges.append(TSRange(start_point: startPoint, end_point: ts_node_end_point(node),
                              start_byte: startByte, end_byte: ts_node_end_byte(node)))
        ranges.removeAll { $0.start_byte >= $0.end_byte }
        guard !ranges.isEmpty else { return [] }

        let accepted = ranges.withUnsafeBufferPointer {
            ts_parser_set_included_ranges(parser, $0.baseAddress, UInt32($0.count))
        }
        guard accepted else {
            assertionFailure("tree-sitter rejected ordered inline ranges")
            flags.hasError = true
            return []
        }
        var dollars: [Int] = []
        if source.writable != nil {
            let dollar = UInt8(ascii: "$")
            for range in ranges {
                for offset in Int(range.start_byte)..<Int(range.end_byte) where source.byte(offset) == dollar {
                    dollars.append(offset)
                }
            }
        }
        var parses = 0
        func parseRegion() -> OpaquePointer? {
            parses += 1
            return ts_parser_parse_string(parser, nil, source.text, source.length)
        }
        defer { mostInlineParses = max(mostInlineParses, parses) }

        guard let writable = source.writable, !dollars.isEmpty else {
            guard let tree = parseRegion() else {
                flags.hasError = true
                return []
            }
            return convertRegion(tree, depth: depth, flags: &flags)
        }
        for offset in dollars { writable[offset] = Self.neutralByte }
        guard let plain = parseRegion() else {
            flags.hasError = true
            return []
        }
        let plainRoot = ts_tree_root_node(plain)
        let runs = dollarRuns(dollars, plainRoot: plainRoot)
        let links = linkSpans(plainRoot, region: Self.byteRange(node), source: source)
        ts_tree_delete(plain)
        let pairs = Self.dollarMathPairs(runs, length: Int(source.length), linkBoundaries: links.boundaries,
                                         wikiLinks: links.wikis) {
            source.byte($0)
        }
        for pair in pairs {
            for offset in pair.opening { writable[offset] = Self.dollarByte }
            for offset in pair.closing { writable[offset] = Self.dollarByte }
        }
        guard var tree = parseRegion() else {
            flags.hasError = true
            return []
        }
        let disputed = Set(pairs).symmetricDifference(mathPairs(ts_tree_root_node(tree)))
        if !disputed.isEmpty {
            for pair in disputed {
                for offset in Array(pair.opening) + Array(pair.closing) where writable[offset] == Self.dollarByte {
                    writable[offset] = Self.neutralByte
                }
            }
            ts_tree_delete(tree)
            guard let settled = parseRegion() else {
                flags.hasError = true
                return []
            }
            tree = settled
        }
        return convertRegion(tree, depth: depth, flags: &flags)
    }

    /// Converts and deletes an inline tree.
    private func convertRegion(_ tree: OpaquePointer, depth: Int, flags: inout Flags) -> [SyntaxNode] {
        defer { ts_tree_delete(tree) }
        let root = ts_tree_root_node(tree)
        if ts_node_has_error(root) { flags.hasError = true }
        return (0..<ts_node_named_child_count(root)).map {
            convertInline(ts_node_named_child(root, $0), depth: depth, flags: &flags)
        }
    }

    private func convertInline(_ node: TSNode, depth: Int, flags: inout Flags) -> SyntaxNode {
        if depth >= Self.maximumDepth {
            if ts_node_named_child_count(node) > 0 { flags.isTruncated = true }
            return SyntaxNode(kind: Self.kind(of: node), range: Self.range(of: node), children: [])
        }
        let children = (0..<ts_node_named_child_count(node)).map {
            convertInline(ts_node_named_child(node, $0), depth: depth + 1, flags: &flags)
        }
        return SyntaxNode(kind: Self.kind(of: node), range: Self.range(of: node), children: children)
    }

    /// Groups `dollars` (sorted offsets) into runs of adjacent `$`, leaving out those the region's tree without math
    /// shows as literal: inside code spans, autolinks, raw HTML, link destinations and titles, or escaped.
    private func dollarRuns(_ dollars: [Int], plainRoot: TSNode) -> [Range<Int>] {
        var literal: [Range<Int>] = []
        var escaped: Set<Int> = []
        var stack = [plainRoot]
        while let node = stack.popLast() {
            let symbol = ts_node_symbol(node)
            if literalSymbols.contains(symbol) {
                literal.append(Self.byteRange(node))
                continue
            }
            if escapeSymbols.contains(symbol) {
                escaped.insert(Int(ts_node_end_byte(node)) - 1)
                continue
            }
            for index in 0..<ts_node_named_child_count(node) {
                stack.append(ts_node_named_child(node, index))
            }
        }
        literal.sort { $0.lowerBound < $1.lowerBound }
        var runs: [Range<Int>] = []
        var next = 0
        for offset in dollars {
            while next < literal.count, literal[next].upperBound <= offset { next += 1 }
            if next < literal.count, literal[next].contains(offset) { continue }
            if escaped.contains(offset) { continue }
            if let last = runs.last, last.upperBound == offset {
                runs[runs.count - 1] = last.lowerBound..<(offset + 1)
            } else {
                runs.append(offset..<(offset + 1))
            }
        }
        return runs
    }

    /// The normalised labels of the link reference definitions under the block tree's `root`, footnotes left out.
    private func definedLabels(_ root: TSNode, source: Source) -> Set<String> {
        var labels: Set<String> = []
        var stack = [root]
        while let node = stack.popLast() {
            let count = ts_node_named_child_count(node)
            if definitionSymbols.contains(ts_node_symbol(node)) {
                for index in 0..<count {
                    let child = ts_node_named_child(node, index)
                    guard definitionLabelSymbols.contains(ts_node_symbol(child)) else { continue }
                    let raw = source.string(Self.byteRange(child))
                    if !DocumentBuilder.isFootnote(raw) { labels.insert(DocumentBuilder.normalizedLabel(raw)) }
                    break
                }
                continue
            }
            for index in 0..<count {
                stack.append(ts_node_named_child(node, index))
            }
        }
        return labels
    }

    /// The links in the region's tree without math: the sorted start and end offsets of inline links, images,
    /// autolinks, reference links whose label has a definition and wiki links, and the ranges of the wiki links in
    /// `region`.
    private func linkSpans(_ plainRoot: TSNode, region: Range<Int>, source: Source)
        -> (boundaries: [Int], wikis: [ByteRange]) {
        var boundaries: [Int] = []
        var notProse: [ByteRange] = []
        var stack = [plainRoot]
        while let node = stack.popLast() {
            let symbol = ts_node_symbol(node)
            let range = Self.byteRange(node)
            let hasDestination = imageSymbols.contains(symbol) && child(of: node, in: destinationSymbols) != nil
            if notProseSymbols.contains(symbol) || hasDestination {
                notProse.append(ByteRange(range.lowerBound, range.upperBound))
            }
            if linkSymbols.contains(symbol) || hasDestination || isDefinedReference(node, symbol: symbol, source: source) {
                boundaries.append(range.lowerBound)
                boundaries.append(range.upperBound)
            }
            for index in 0..<ts_node_named_child_count(node) {
                stack.append(ts_node_named_child(node, index))
            }
        }
        var wikis: [ByteRange] = []
        let open = UInt8(ascii: "[")
        if source.original[region].contains(open) {
            let found = WikiLinkScanner.scan(source.original, in: ByteRange(region.lowerBound, region.upperBound),
                                             excluding: notProse)
            for wiki in found {
                boundaries.append(wiki.range.start)
                boundaries.append(wiki.range.end)
                wikis.append(wiki.range)
            }
        }
        boundaries.sort()
        return (boundaries, wikis)
    }

    /// Whether `node` is a reference link or image without destination whose label has a definition.
    private func isDefinedReference(_ node: TSNode, symbol: TSSymbol, source: Source) -> Bool {
        guard referenceSymbols.contains(symbol) || imageSymbols.contains(symbol), !definedLabels.isEmpty else {
            return false
        }
        guard let label = child(of: node, in: labelSymbols) ?? child(of: node, in: textLabelSymbols) else {
            return false
        }
        let raw = source.string(Self.byteRange(label))
        return !DocumentBuilder.isFootnote(raw) && definedLabels.contains(DocumentBuilder.normalizedLabel(raw))
    }

    private func child(of node: TSNode, in symbols: Set<TSSymbol>) -> TSNode? {
        for index in 0..<ts_node_named_child_count(node) {
            let child = ts_node_named_child(node, index)
            if symbols.contains(ts_node_symbol(child)) { return child }
        }
        return nil
    }

    /// The math the grammar found under `root`, as delimiter pairs. A missing closing delimiter is an empty range.
    private func mathPairs(_ root: TSNode) -> Set<DollarPair> {
        var pairs: Set<DollarPair> = []
        var stack = [root]
        while let node = stack.popLast() {
            let count = ts_node_named_child_count(node)
            if mathSymbols.contains(ts_node_symbol(node)) {
                var delimiters: [Range<Int>] = []
                for index in 0..<count {
                    let child = ts_node_named_child(node, index)
                    if mathDelimiterSymbols.contains(ts_node_symbol(child)), !ts_node_is_missing(child) {
                        delimiters.append(Self.byteRange(child))
                    }
                }
                let end = Int(ts_node_end_byte(node))
                let opening = delimiters.first ?? Int(ts_node_start_byte(node))..<Int(ts_node_start_byte(node))
                let closing = delimiters.count >= 2 ? delimiters[delimiters.count - 1] : end..<end
                pairs.insert(DollarPair(opening: opening, closing: closing))
                continue
            }
            for index in 0..<count {
                stack.append(ts_node_named_child(node, index))
            }
        }
        return pairs
    }

    struct DollarPair: Hashable {
        let opening: Range<Int>
        let closing: Range<Int>
    }

    /// Pairs `$` runs (sorted, non-overlapping) in document order. A run of one or two `$` opens, and pairs with the
    /// next run of its length when the two follow the dollar rules; otherwise it is skipped and the next run opens.
    /// Runs between a pair's delimiters are part of its content. A pair never holds a link's start or end, given in
    /// `linkBoundaries` (sorted): math lies wholly inside or outside every link. A pair never overlaps one of
    /// `wikiLinks` either, since the text of a wiki link is its target.
    static func dollarMathPairs(_ runs: [Range<Int>], length: Int, linkBoundaries: [Int] = [],
                                wikiLinks: [ByteRange] = [], byte: (Int) -> UInt8) -> [DollarPair] {
        let runs = runs.filter { !$0.isEmpty }
        let wikis = ByteRangeSet(wikiLinks)
        var nextOfSameLength = [Int?](repeating: nil, count: runs.count)
        var latest: [Int: Int] = [:]
        for index in runs.indices.reversed() {
            nextOfSameLength[index] = latest[runs[index].count]
            latest[runs[index].count] = index
        }
        var pairs: [DollarPair] = []
        var index = 0
        while index < runs.count {
            if runs[index].count <= 2, let partner = nextOfSameLength[index],
               isMath(opening: runs[index], closing: runs[partner], length: length, byte: byte),
               !holdsBoundary(linkBoundaries, after: runs[index].lowerBound, before: runs[partner].upperBound),
               !wikis.overlaps(ByteRange(runs[index].lowerBound, runs[partner].upperBound)) {
                pairs.append(DollarPair(opening: runs[index], closing: runs[partner]))
                index = partner + 1
            } else {
                index += 1
            }
        }
        return pairs
    }

    /// Whether some offset of `boundaries` (sorted) lies strictly between `start` and `end`.
    private static func holdsBoundary(_ boundaries: [Int], after start: Int, before end: Int) -> Bool {
        var low = 0, high = boundaries.count
        while low < high {
            let middle = (low + high) / 2
            if boundaries[middle] > start { high = middle } else { low = middle + 1 }
        }
        return low < boundaries.count && boundaries[low] < end
    }

    /// The dollar rules for unescaped delimiters. They enclose some text. For single `$`, the opening one is
    /// followed by a non-whitespace byte, the closing one is preceded by a non-whitespace byte and not followed by an
    /// ASCII digit. `$$` may enclose line breaks and spaces.
    private static func isMath(opening: Range<Int>, closing: Range<Int>, length: Int, byte: (Int) -> UInt8) -> Bool {
        guard opening.upperBound < closing.lowerBound else { return false }
        guard opening.count == 1 else { return true }
        if isWhitespace(byte(opening.upperBound)) { return false }
        if isWhitespace(byte(closing.lowerBound - 1)) { return false }
        if closing.upperBound < length {
            let next = byte(closing.upperBound)
            if next >= UInt8(ascii: "0") && next <= UInt8(ascii: "9") { return false }
        }
        return true
    }

    private static func isWhitespace(_ byte: UInt8) -> Bool {
        byte == 0x20 || (byte >= 0x09 && byte <= 0x0D)
    }

    private static func byteRange(_ node: TSNode) -> Range<Int> {
        Int(ts_node_start_byte(node))..<Int(ts_node_end_byte(node))
    }

    private static func kind(of node: TSNode) -> String {
        String(cString: ts_node_type(node))
    }

    private static func range(of node: TSNode) -> ByteRange {
        ByteRange(Int(ts_node_start_byte(node)), Int(ts_node_end_byte(node)))
    }
}
