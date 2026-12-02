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
/// Not Sendable: keep each parser within one isolation domain.
public final class MarkdownParser {
    /// Nodes at this depth keep their kind and range but lose their children. Every recursion over the tree
    /// (traversal, `sExpression`, destruction of the nested nodes) is bounded by this depth, so deeply nested input
    /// cannot overflow the stack.
    public static let maximumDepth = 256

    private let parser: OpaquePointer

    public init() {
        guard let parser = ts_parser_new() else { fatalError("tree-sitter could not allocate a parser") }
        self.parser = parser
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
        return text.bytes.withUnsafeBufferPointer { buffer in
            buffer.withMemoryRebound(to: CChar.self) { characters in
                let source = Source(base: characters.baseAddress, length: UInt32(characters.count))
                ts_parser_set_included_ranges(parser, nil, 0)
                ts_parser_set_language(parser, tree_sitter_markdown())
                guard let blockTree = ts_parser_parse_string(parser, nil, source.base, source.length) else {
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

    private struct Source {
        let base: UnsafePointer<CChar>?
        let length: UInt32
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
        guard let tree = ts_parser_parse_string(parser, nil, source.base, source.length) else {
            flags.hasError = true
            return []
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

    private static func kind(of node: TSNode) -> String {
        String(cString: ts_node_type(node))
    }

    private static func range(of node: TSNode) -> ByteRange {
        ByteRange(Int(ts_node_start_byte(node)), Int(ts_node_end_byte(node)))
    }
}
