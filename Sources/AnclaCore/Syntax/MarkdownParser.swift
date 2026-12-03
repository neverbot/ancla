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
/// The inline grammar pairs any two `$` runs of the same length as math (`latex_block`). The pairs that count are
/// decided in document order (see `rejectedDollarRuns`): an opening run pairs with the next run of its length when
/// the two follow the dollar rules (see `isMath`), and is rejected otherwise. Rejected runs are replaced, in a private
/// copy of the text, by a byte the grammar gives no meaning to, and the region is parsed again until no run is
/// rejected, so the links, emphasis and code a false pair covered come back, and the later runs pair again. Node
/// ranges are byte offsets, which the replacement keeps.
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
    /// whose rejected `$` delimiters the inline pass overwrites.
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
        let regionStart = Int(ranges[0].start_byte)
        guard var tree = ts_parser_parse_string(parser, nil, source.text, source.length) else {
            flags.hasError = true
            return []
        }
        while let writable = source.writable {
            let rejected = rejectedMathRuns(ts_tree_root_node(tree), regionStart: regionStart, source: source)
            var changed = false
            for run in rejected {
                for offset in run where writable[offset] == CChar(UInt8(ascii: "$")) {
                    writable[offset] = Self.neutralByte
                    changed = true
                }
            }
            if !changed { break }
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

    /// The `$` runs of the math pairs under `root` that do not pair under the dollar rules. Walks with an explicit
    /// stack.
    private func rejectedMathRuns(_ root: TSNode, regionStart: Int, source: Source) -> [Range<Int>] {
        var runs: [Range<Int>] = []
        var unclosed: [Range<Int>] = []
        var stack = [root]
        while let node = stack.popLast() {
            let count = ts_node_named_child_count(node)
            if ts_node_symbol(node) == mathSymbol {
                var delimiters: [Range<Int>] = []
                for index in 0..<count {
                    let child = ts_node_named_child(node, index)
                    if ts_node_symbol(child) == mathDelimiterSymbol, !ts_node_is_missing(child) {
                        delimiters.append(Self.byteRange(child))
                    }
                }
                guard let opening = delimiters.first, opening.lowerBound == Int(ts_node_start_byte(node)) else {
                    continue
                }
                if let closing = delimiters.dropFirst().last {
                    runs.append(opening)
                    runs.append(closing)
                } else {
                    unclosed.append(opening)
                }
                continue
            }
            for index in 0..<count {
                stack.append(ts_node_named_child(node, index))
            }
        }
        return Self.rejectedDollarRuns(runs, unclosed: unclosed, regionStart: regionStart,
                                       length: Int(source.length)) { source.byte($0) }
    }

    /// Pairs `$` runs in document order: each run that is not yet paired opens, and pairs with the next run of the
    /// same length when the two follow the dollar rules. Returns the runs that open without pairing, with every
    /// run of `unclosed` (openings the grammar found no closing for). Empty runs are ignored.
    static func rejectedDollarRuns(_ runs: [Range<Int>], unclosed: [Range<Int>], regionStart: Int, length: Int,
                                   byte: (Int) -> UInt8) -> [Range<Int>] {
        var rejected = unclosed.filter { !$0.isEmpty }
        let skipped = Set(rejected.map(\.lowerBound))
        var sorted = runs.filter { !$0.isEmpty && !skipped.contains($0.lowerBound) }
        sorted.sort { $0.lowerBound < $1.lowerBound }
        var nextOfSameLength = [Int?](repeating: nil, count: sorted.count)
        var latest: [Int: Int] = [:]
        for index in sorted.indices.reversed() {
            nextOfSameLength[index] = latest[sorted[index].count]
            latest[sorted[index].count] = index
        }
        var index = 0
        while index < sorted.count {
            guard let partner = nextOfSameLength[index] else {
                index += 1
                continue
            }
            if isMath(opening: sorted[index], closing: sorted[partner], regionStart: regionStart, length: length,
                      byte: byte) {
                index = partner + 1
            } else {
                rejected.append(sorted[index])
                index += 1
            }
        }
        return rejected.sorted { $0.lowerBound < $1.lowerBound }
    }

    /// The dollar rules. Both delimiters are unescaped and enclose some text. For single `$`, the opening one is
    /// followed by a non-whitespace byte, the closing one is preceded by a non-whitespace byte and not followed by an
    /// ASCII digit. `$$` may enclose line breaks and spaces.
    private static func isMath(opening: Range<Int>, closing: Range<Int>, regionStart: Int, length: Int,
                               byte: (Int) -> UInt8) -> Bool {
        guard opening.upperBound < closing.lowerBound else { return false }
        if isEscaped(opening.lowerBound, after: regionStart, byte: byte) { return false }
        if isEscaped(closing.lowerBound, after: opening.upperBound, byte: byte) { return false }
        guard opening.count == 1 else { return true }
        if isWhitespace(byte(opening.upperBound)) { return false }
        if isWhitespace(byte(closing.lowerBound - 1)) { return false }
        if closing.upperBound < length {
            let next = byte(closing.upperBound)
            if next >= UInt8(ascii: "0") && next <= UInt8(ascii: "9") { return false }
        }
        return true
    }

    /// Whether an odd run of backslashes, starting no earlier than `lowerBound`, ends right before `offset`.
    private static func isEscaped(_ offset: Int, after lowerBound: Int, byte: (Int) -> UInt8) -> Bool {
        var backslashes = 0
        while offset - backslashes - 1 >= lowerBound, byte(offset - backslashes - 1) == UInt8(ascii: "\\") {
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
