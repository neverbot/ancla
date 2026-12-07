/// Finds text shaped like an inline link or image, `[text](…)` or `![alt](…)`, whose destination holds a space or a
/// tab outside `<…>` brackets. Markdown reads such text as plain text, so the link is lost.
enum UnescapedSpaceScanner {
    /// Scans the half-open `range` of `bytes`, which is never read outside it. Text overlapping one of the
    /// `excluded` ranges (code, math, HTML, real links) is skipped, and so are backslash-escaped openings and
    /// destinations followed by a well-formed title (`(a.md "title")`), which the parser already reads.
    static func scan(_ bytes: [UInt8], in range: ByteRange, excluding excluded: [ByteRange]) -> [Link] {
        precondition(range.start >= 0 && range.end <= bytes.count)
        let pairs = Pairs(bytes, in: range)
        let excluded = ByteRangeSet(excluded)
        var found: [Link] = []
        var index = range.start
        while index < range.end {
            guard bytes[index] == UInt8(ascii: "["), let close = pairs.partner(of: index),
                  close + 1 < range.end, bytes[close + 1] == UInt8(ascii: "("),
                  let end = pairs.partner(of: close + 1)
            else {
                index += 1
                continue
            }
            let isImage = index > range.start && bytes[index - 1] == UInt8(ascii: "!") && !pairs.isEscaped(index - 1)
            let linkRange = ByteRange(isImage ? index - 1 : index, end + 1)
            let destination = trimmed(bytes[(close + 2)..<end])
            guard isLost(destination), !excluded.overlaps(linkRange) else {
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

    /// Brackets and parentheses of a range paired in one pass, skipping characters escaped by a backslash.
    /// Brackets pair across lines; parentheses pair within a line.
    private struct Pairs {
        let start: Int
        /// Offset from `start` → the offset of its partner, or -1.
        private var partners: [Int]
        private var escaped: [Bool]

        init(_ bytes: [UInt8], in range: ByteRange) {
            start = range.start
            partners = [Int](repeating: -1, count: range.count)
            escaped = [Bool](repeating: false, count: range.count)
            var brackets: [Int] = []
            var parentheses: [Int] = []
            var index = range.start
            while index < range.end {
                switch bytes[index] {
                case UInt8(ascii: "\\"):
                    let next = index + 1 < range.end ? bytes[index + 1] : nil
                    if let next, next != UInt8(ascii: "\n"), next != UInt8(ascii: "\r") {
                        escaped[index + 1 - start] = true
                        index += 1
                    }
                case UInt8(ascii: "\n"), UInt8(ascii: "\r"):
                    parentheses.removeAll()
                case UInt8(ascii: "["):
                    brackets.append(index)
                case UInt8(ascii: "]"):
                    if let open = brackets.popLast() { pair(open, index) }
                case UInt8(ascii: "("):
                    parentheses.append(index)
                case UInt8(ascii: ")"):
                    if let open = parentheses.popLast() { pair(open, index) }
                default:
                    break
                }
                index += 1
            }
        }

        private mutating func pair(_ open: Int, _ close: Int) {
            partners[open - start] = close
            partners[close - start] = open
        }

        /// The `]` or `)` closing the unescaped `[` or `(` at `index`.
        func partner(of index: Int) -> Int? {
            let partner = partners[index - start]
            return partner > index ? partner : nil
        }

        func isEscaped(_ index: Int) -> Bool {
            escaped[index - start]
        }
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

    private static func trimmed(_ bytes: ArraySlice<UInt8>) -> ArraySlice<UInt8> {
        guard let first = bytes.firstIndex(where: { !isSpace($0) }), let last = bytes.lastIndex(where: { !isSpace($0) })
        else { return bytes[bytes.startIndex..<bytes.startIndex] }
        return bytes[first...last]
    }

    private static func isSpace(_ byte: UInt8) -> Bool {
        byte == UInt8(ascii: " ") || byte == UInt8(ascii: "\t")
    }
}
