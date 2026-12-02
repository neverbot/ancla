import Foundation

/// The text a reader sees for a piece of inline content: markup delimiters, link destinations and titles removed,
/// link text and image descriptions kept, escapes resolved.
enum PlainText {
    private static let dropped: Set<String> = [
        "emphasis_delimiter", "code_span_delimiter", "latex_span_delimiter",
        "link_destination", "link_title", "link_label", "html_tag",
    ]

    /// Link text and image descriptions are kept. A `[label]` without a definition comes out without its brackets,
    /// because the grammar cannot see definitions.
    static func of(_ node: SyntaxNode, in text: SourceText) -> String {
        of(node, in: text, upTo: node.range.end)
    }

    private enum Work {
        case bytes(ByteRange)
        case node(SyntaxNode, clip: Int)
    }

    /// Walks the nodes with an explicit stack, so nesting depth never grows the call stack.
    static func of(_ node: SyntaxNode, in text: SourceText, upTo clip: Int) -> String {
        var result = ""
        var stack: [Work] = [.node(node, clip: clip)]
        while let work = stack.popLast() {
            switch work {
            case .bytes(let range):
                result += text.substring(range)
            case .node(let node, let clip):
                if dropped.contains(node.kind) { continue }
                switch node.kind {
                case "inline_link", "full_reference_link", "collapsed_reference_link", "shortcut_link":
                    if let linkText = node.first("link_text") { stack.append(.node(linkText, clip: clip)) }
                case "image":
                    if let description = node.first("image_description") { stack.append(.node(description, clip: clip)) }
                case "backslash_escape":
                    result += String(text.substring(node.range).dropFirst())
                case "hard_line_break":
                    result += " "
                case "entity_reference":
                    let name = String(text.substring(node.range).dropFirst().dropLast())
                    result += entities[name].map { String($0) } ?? text.substring(node.range)
                case "numeric_character_reference":
                    var digits = String(text.substring(node.range).dropFirst(2).dropLast())
                    var radix = 10
                    if digits.first == "x" || digits.first == "X" {
                        digits.removeFirst()
                        radix = 16
                    }
                    let value = UInt32(digits, radix: radix) ?? 0
                    result += String(Unicode.Scalar(value).flatMap { value == 0 ? nil : $0 } ?? "\u{FFFD}")
                default:
                    let end = min(node.range.end, clip)
                    var items: [Work] = []
                    var cursor = node.range.start
                    for child in node.children where child.range.start < end {
                        items.append(.bytes(ByteRange(cursor, child.range.start)))
                        items.append(.node(child, clip: end))
                        cursor = max(cursor, min(child.range.end, end))
                    }
                    if cursor < end { items.append(.bytes(ByteRange(cursor, end))) }
                    stack.append(contentsOf: items.reversed())
                }
            }
        }
        return result
    }

    private static let entities: [String: Character] = [
        "amp": "&", "lt": "<", "gt": ">", "quot": "\"", "apos": "'", "nbsp": "\u{A0}", "copy": "\u{A9}",
        "reg": "\u{AE}", "trade": "\u{2122}", "hellip": "\u{2026}", "mdash": "\u{2014}", "ndash": "\u{2013}",
        "laquo": "\u{AB}", "raquo": "\u{BB}",
    ]

    /// A heading's title from its `inline` node: an ATX closing sequence (`## Title ##`) found in the source is
    /// left out, line breaks become spaces and surrounding whitespace is trimmed.
    static func headingTitle(of content: SyntaxNode, in text: SourceText) -> String {
        let bytes = text.bytes
        let isBlank: (UInt8) -> Bool = { $0 == 0x20 || $0 == 0x09 }
        var clip = content.range.end
        // Only an ATX heading (its content follows a `#` marker) has a closing sequence.
        var before = content.range.start
        while before > 0, isBlank(bytes[before - 1]) { before -= 1 }
        if before > 0, bytes[before - 1] == UInt8(ascii: "#") {
            var end = clip
            while end > content.range.start, isBlank(bytes[end - 1]) { end -= 1 }
            var start = end
            while start > content.range.start, bytes[start - 1] == UInt8(ascii: "#") { start -= 1 }
            if start < end, start == content.range.start || isBlank(bytes[start - 1]) { clip = start }
        }
        let raw = of(content, in: text, upTo: clip)
        return raw
            .replacingOccurrences(of: "\r\n", with: " ")
            .replacingOccurrences(of: "\r", with: " ")
            .replacingOccurrences(of: "\n", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// The first line of `raw`, trimmed.
    static func firstLine(_ raw: String) -> String {
        String(raw.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline).first ?? "")
            .trimmingCharacters(in: .whitespaces)
    }
}
