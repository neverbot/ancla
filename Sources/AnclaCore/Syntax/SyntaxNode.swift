/// One named node of a parsed markdown document. Kinds are the grammar's node names (`atx_heading`, `inline_link`,
/// `link_destination`…). Inline content is already merged in: an `inline` node's children are inline nodes.
public struct SyntaxNode: Sendable, Equatable {
    public let kind: String
    public let range: ByteRange
    public let children: [SyntaxNode]

    public init(kind: String, range: ByteRange, children: [SyntaxNode]) {
        self.kind = kind
        self.range = range
        self.children = children
    }

    /// The first direct child of the given kind.
    public func first(_ kind: String) -> SyntaxNode? {
        children.first { $0.kind == kind }
    }

    /// Visits every descendant, parents before children, in document order. The node itself is not visited.
    public func forEachDescendant(_ body: (SyntaxNode) -> Void) {
        var stack = Array(children.reversed())
        while let node = stack.popLast() {
            body(node)
            stack.append(contentsOf: node.children.reversed())
        }
    }

    public func descendants(ofKind kind: String) -> [SyntaxNode] {
        var found: [SyntaxNode] = []
        forEachDescendant { if $0.kind == kind { found.append($0) } }
        return found
    }

    /// The tree as `(kind (child) (child))`, for tests and the `parse --tree` command.
    public var sExpression: String {
        children.isEmpty ? "(\(kind))" : "(\(kind) " + children.map(\.sExpression).joined(separator: " ") + ")"
    }
}

public struct SyntaxTree: Sendable {
    public let root: SyntaxNode
    /// Whether the parser had to recover from text it could not fit the grammar to.
    public let hasError: Bool
    /// Whether some nodes deeper than `MarkdownParser.maximumDepth` were left without children.
    public let isTruncated: Bool
}
