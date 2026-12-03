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
/// The inline grammar pairs any two `$` runs of the same length as math (`latex_block`). A pair is kept only when it
/// follows the dollar rules (see `isMath`). For every other pair the opening run is replaced, in a private copy of
/// the text, by a byte the grammar gives no meaning to, and the region is parsed again until every pair passes, so
/// the links, emphasis and code the false pair covered come back, and a later `$` can still pair with the closing
/// run. Node ranges are byte offsets, which the replacement keeps.
///
/// Not Sendable: keep each parser within one isolation domain.
public final class MarkdownParser {
    /// Nodes at this depth keep their kind and range but lose their children. Every recursion over the tree
    /// (traversal, `sExpression`, destruction of the nested nodes) is bounded by this depth, so deeply nested input
    /// cannot overflow the stack.
    public static let maximumDepth = 256

    /// What a rejected opening `$` becomes for the next inline parse: ASCII punctuation with no inline meaning,
    /// so the flanking of nearby delimiters and backslash escapes read the same as with the `$`.
    private static let neutralByte = CChar(UInt8(ascii: "%"))

    private let parser: OpaquePointer
    private let mathSymbol: TSSymbol
    private let mathDelimiterSymbol: TSSymbol

    public init() {
        guard let parser = ts_parser_new() else { fatalError("tree-sitter could not allocate a parser") }
        self.parser = parser
        let inline = tree_sitter_markdown_inline()
        mathSymbol = ts_language_symbol_for_name(inline, "latex_block", 11, true)
        mathDelimiterSymbol = ts_language_symbol_for_name(inline, "latex_span_delimiter", 20, true)
    }

    deinit {
        ts_parser_delete(parser)
    }

    public func parse(_ text: SourceText) -> SyntaxTree {
        guard !text.bytes.isEmpty else {
            let root = SyntaxNode(kind: "document", range: ByteRange(0, 0), children: [])
            return SyntaxTree(root: root, hasError: false, isTruncated: false)
        }
        precondition(text.bytes.count <= Int(UInt32.max), "tree-sitter reads at most 4 GiB")
        var working = text.bytes
        return working.withUnsafeMutableBufferPointer { buffer in
            buffer.withMemoryRebound(to: CChar.self) { characters in
                let source = Source(base: characters.baseAddress, length: UInt32(characters.count))
                ts_parser_set_included_ranges(parser, nil, 0)
                ts_parser_set_language(parser, tree_sitter_markdown())
                guard let blockTree = ts_parser_parse_string(parser, nil, source.text, source.length) else {
                    let empty = SyntaxNode(kind: "document", range: ByteRange(0, text.bytes.count), children: [])
                    return SyntaxTree(root: empty, hasError: true, isTruncated: false)
                }
                defer { ts_tree_delete(blockTree) }
                let blockRoot = ts_tree_root_node(blockTree)
                var flags = Flags(hasError: ts_node_has_error(blockRoot), isTruncated: false)
                ts_parser_set_language(parser, tree_sitter_markdown_inline())
                let root = convertBlock(blockRoot, depth: 0, source: source, flags: &flags)
                return SyntaxTree(root: root, hasError: flags.hasError, isTruncated: flags.isTruncated)
            }
        }
    }

    /// The text being parsed: a copy of the document whose rejected `$` delimiters the inline pass overwrites.
    private struct Source {
        let base: UnsafeMutablePointer<CChar>?
        let length: UInt32

        var text: UnsafePointer<CChar>? { base.map { UnsafePointer($0) } }

        func byte(_ offset: Int) -> UInt8 {
            UInt8(bitPattern: base![offset])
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
        let regionStart = Int(ranges[0].start_byte)
        guard var tree = ts_parser_parse_string(parser, nil, source.text, source.length) else {
            flags.hasError = true
            return []
        }
        while true {
            let rejected = rejectedMathOpenings(ts_tree_root_node(tree), regionStart: regionStart, source: source)
            if rejected.isEmpty { break }
            for opening in rejected {
                for offset in opening { source.base![offset] = Self.neutralByte }
            }
            ts_tree_delete(tree)
            guard let next = ts_parser_parse_string(parser, nil, source.text, source.length) else {
                flags.hasError = true
                return []
            }
            tree = next
        }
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

    /// The opening delimiters of the math pairs under `root` that break the dollar rules. Walks with an explicit stack.
    private func rejectedMathOpenings(_ root: TSNode, regionStart: Int, source: Source) -> [Range<Int>] {
        var rejected: [Range<Int>] = []
        var stack = [root]
        while let node = stack.popLast() {
            let count = ts_node_named_child_count(node)
            if ts_node_symbol(node) == mathSymbol {
                var delimiters: [TSNode] = []
                for index in 0..<count {
                    let child = ts_node_named_child(node, index)
                    if ts_node_symbol(child) == mathDelimiterSymbol { delimiters.append(child) }
                }
                guard let opening = delimiters.first.map(Self.byteRange) else { continue }
                let closing = delimiters.count >= 2 && !ts_node_is_missing(delimiters[delimiters.count - 1])
                    ? Self.byteRange(delimiters[delimiters.count - 1]) : nil
                if !Self.isMath(opening: opening, closing: closing, regionStart: regionStart, source: source) {
                    rejected.append(opening)
                }
                continue
            }
            for index in 0..<count {
                stack.append(ts_node_named_child(node, index))
            }
        }
        return rejected
    }

    /// The dollar rules. Both delimiters are unescaped and enclose some text. For single `$`, the opening one is
    /// followed by a non-whitespace byte, the closing one is preceded by a non-whitespace byte and not followed by an
    /// ASCII digit. `$$` may enclose line breaks and spaces.
    private static func isMath(opening: Range<Int>, closing: Range<Int>?, regionStart: Int, source: Source) -> Bool {
        guard let closing, !opening.isEmpty, !closing.isEmpty, opening.upperBound < closing.lowerBound else {
            return false
        }
        if isEscaped(opening.lowerBound, after: regionStart, source: source) { return false }
        if isEscaped(closing.lowerBound, after: opening.upperBound, source: source) { return false }
        guard opening.count == 1 else { return true }
        if isWhitespace(source.byte(opening.upperBound)) { return false }
        if isWhitespace(source.byte(closing.lowerBound - 1)) { return false }
        if closing.upperBound < Int(source.length) {
            let next = source.byte(closing.upperBound)
            if next >= UInt8(ascii: "0") && next <= UInt8(ascii: "9") { return false }
        }
        return true
    }

    /// Whether an odd run of backslashes, starting no earlier than `lowerBound`, ends right before `offset`.
    private static func isEscaped(_ offset: Int, after lowerBound: Int, source: Source) -> Bool {
        var backslashes = 0
        while offset - backslashes - 1 >= lowerBound, source.byte(offset - backslashes - 1) == UInt8(ascii: "\\") {
            backslashes += 1
        }
        return backslashes % 2 == 1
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
