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
/// 2. With the `$` of the pairs that follow the dollar rules (see `dollarMathPairs`) put back.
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
                    parse(Source(text: characters.baseAddress, writable: nil, length: UInt32(characters.count)))
                }
            }
        }
        var working = text.bytes
        return working.withUnsafeMutableBufferPointer { buffer in
            buffer.withMemoryRebound(to: CChar.self) { characters in
                let base = characters.baseAddress
                return parse(Source(text: base.map { UnsafePointer($0) }, writable: base,
                                    length: UInt32(characters.count)))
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
        ts_parser_set_language(parser, tree_sitter_markdown_inline())
        let root = convertBlock(blockRoot, depth: 0, source: source, flags: &flags)
        return SyntaxTree(root: root, hasError: flags.hasError, isTruncated: flags.isTruncated)
    }

    /// The text being parsed. `writable` is a private copy of the document, present when the text holds a `$`,
    /// whose `$` the inline parse overwrites.
    private struct Source {
        let text: UnsafePointer<CChar>?
        let writable: UnsafeMutablePointer<CChar>?
        let length: UInt32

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
        let runs = dollarRuns(dollars, plainRoot: ts_tree_root_node(plain))
        ts_tree_delete(plain)
        let pairs = Self.dollarMathPairs(runs, length: Int(source.length)) { source.byte($0) }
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
    /// Runs between a pair's delimiters are part of its content.
    static func dollarMathPairs(_ runs: [Range<Int>], length: Int, byte: (Int) -> UInt8) -> [DollarPair] {
        let runs = runs.filter { !$0.isEmpty }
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
               isMath(opening: runs[index], closing: runs[partner], length: length, byte: byte) {
                pairs.append(DollarPair(opening: runs[index], closing: runs[partner]))
                index = partner + 1
            } else {
                index += 1
            }
        }
        return pairs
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
