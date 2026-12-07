/// Finds text shaped like an inline link or image, `[text](…)` or `![alt](…)`, whose destination holds a space or a
/// tab outside `<…>` brackets. Markdown reads such text as plain text, so the link is lost.
enum UnescapedSpaceScanner {
    /// Scans the half-open `range` of `bytes`, which is never read outside it. Text overlapping one of the
    /// `excluded` ranges (code, math, HTML, real links) is skipped, and so are backslash-escaped openings and
    /// destinations followed by a well-formed title (`(a.md "title")`), which the parser already reads.
    static func scan(_ bytes: [UInt8], in range: ByteRange, excluding excluded: [ByteRange]) -> [Link] {
        precondition(range.start >= 0 && range.end <= bytes.count)
        var found: [Link] = []
        var index = range.start
        while index < range.end {
            guard bytes[index] == UInt8(ascii: "["), !isEscaped(bytes, index, from: range.start),
                  let close = matchingBracket(bytes, from: index, end: range.end),
                  close + 1 < range.end, bytes[close + 1] == UInt8(ascii: "("),
                  let end = closingParenthesis(bytes, from: close + 2, end: range.end)
            else {
                index += 1
                continue
            }
            let isImage = index > range.start && bytes[index - 1] == UInt8(ascii: "!")
                && !isEscaped(bytes, index - 1, from: range.start)
            let linkRange = ByteRange(isImage ? index - 1 : index, end + 1)
            let destination = trimmed(bytes[(close + 2)..<end])
            guard isLost(destination), !excluded.contains(where: { $0.overlaps(linkRange) }) else {
                index += 1
                continue
            }
            found.append(Link(
                kind: isImage ? .image : .inline, destination: String(decoding: destination, as: UTF8.self),
                range: linkRange))
            index = end + 1
        }
        return found
    }

    /// True when the text between the parentheses holds a space or a tab and is neither `<…>` nor a destination
    /// followed by a title.
    private static func isLost(_ destination: ArraySlice<UInt8>) -> Bool {
        guard let space = destination.firstIndex(where: isSpace), destination.first != UInt8(ascii: "<") else {
            return false
        }
        let title = trimmed(destination[space...])
        guard let open = title.first, let last = title.last, title.count >= 2 else { return true }
        switch open {
        case UInt8(ascii: "\""), UInt8(ascii: "'"): return last != open
        case UInt8(ascii: "("): return last != UInt8(ascii: ")")
        default: return true
        }
    }

    /// The `]` closing the `[` at `start`, counting nested brackets and skipping escaped characters.
    private static func matchingBracket(_ bytes: [UInt8], from start: Int, end: Int) -> Int? {
        var depth = 0
        var index = start
        while index < end {
            switch bytes[index] {
            case UInt8(ascii: "\\"): index += 1
            case UInt8(ascii: "["): depth += 1
            case UInt8(ascii: "]"):
                depth -= 1
                if depth == 0 { return index }
            default: break
            }
            index += 1
        }
        return nil
    }

    /// The `)` closing a destination that starts at `start`, counting nested parentheses and skipping escaped
    /// characters. Nil when the line ends first.
    private static func closingParenthesis(_ bytes: [UInt8], from start: Int, end: Int) -> Int? {
        var depth = 0
        var index = start
        while index < end {
            switch bytes[index] {
            case UInt8(ascii: "\n"), UInt8(ascii: "\r"): return nil
            case UInt8(ascii: "\\"): index += 1
            case UInt8(ascii: "("): depth += 1
            case UInt8(ascii: ")"):
                if depth == 0 { return index }
                depth -= 1
            default: break
            }
            index += 1
        }
        return nil
    }

    private static func isEscaped(_ bytes: [UInt8], _ index: Int, from start: Int) -> Bool {
        var backslashes = 0
        while index - backslashes > start, bytes[index - backslashes - 1] == UInt8(ascii: "\\") { backslashes += 1 }
        return backslashes % 2 == 1
    }

    private static func trimmed(_ bytes: ArraySlice<UInt8>) -> ArraySlice<UInt8> {
        guard let first = bytes.firstIndex(where: { !isSpace($0) }), let last = bytes.lastIndex(where: { !isSpace($0) })
        else { return bytes[bytes.startIndex..<bytes.startIndex] }
        return bytes[first...last]
    }

    private static func isSpace(_ byte: UInt8) -> Bool {
        byte == UInt8(ascii: " ") || byte == UInt8(ascii: "\t")
    }
}
