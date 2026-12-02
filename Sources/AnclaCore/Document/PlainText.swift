import Foundation

/// The text a reader sees for a piece of inline content: markup delimiters, link destinations and titles removed,
/// link text and image descriptions kept, escapes resolved.
enum PlainText {
    private static let dropped: Set<String> = [
        "emphasis_delimiter", "code_span_delimiter", "latex_span_delimiter",
        "link_destination", "link_title", "link_label", "html_tag",
    ]

    static func of(_ node: SyntaxNode, in text: SourceText) -> String {
        if dropped.contains(node.kind) { return "" }
        switch node.kind {
        case "inline_link", "full_reference_link", "collapsed_reference_link", "shortcut_link":
            return node.first("link_text").map { of($0, in: text) } ?? ""
        case "image":
            return node.first("image_description").map { of($0, in: text) } ?? ""
        case "backslash_escape":
            return String(text.substring(node.range).dropFirst())
        default:
            var result = ""
            var cursor = node.range.start
            for child in node.children {
                result += text.substring(ByteRange(cursor, child.range.start))
                result += of(child, in: text)
                cursor = child.range.end
            }
            result += text.substring(ByteRange(cursor, node.range.end))
            return result
        }
    }

    /// A heading's title: line breaks joined with spaces, surrounding whitespace and an ATX closing sequence
    /// (`## Title ##`) removed.
    static func headingTitle(_ raw: String) -> String {
        let joined = raw.replacingOccurrences(of: "\n", with: " ").trimmingCharacters(in: .whitespaces)
        if joined.allSatisfy({ $0 == "#" }) { return "" }
        return joined
            .replacingOccurrences(of: #"\s+#+$"#, with: "", options: .regularExpression)
            .trimmingCharacters(in: .whitespaces)
    }

    /// The first line of `raw`, trimmed.
    static func firstLine(_ raw: String) -> String {
        String(raw.split(separator: "\n", omittingEmptySubsequences: false).first ?? "")
            .trimmingCharacters(in: .whitespaces)
    }
}
