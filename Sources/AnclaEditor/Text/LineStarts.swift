import Foundation

/// Where each line of a text starts, as UTF-16 offsets. "\n", "\r\n" and a bare "\r" each end a line, as in the
/// index's line numbers; other separators do not. A text ending in a line break has an empty last line, which
/// starts at the text's length.
public struct LineStarts: Equatable, Sendable {
    /// Sorted; the first is always 0.
    public private(set) var offsets: [Int]

    public init(_ text: NSString) {
        offsets = [0]
        let length = text.length
        guard length > 0 else { return }
        var buffer = [unichar](repeating: 0, count: length)
        text.getCharacters(&buffer, range: NSRange(location: 0, length: length))
        for index in 0..<length {
            let character = buffer[index]
            if character == Self.lf || (character == Self.cr && (index + 1 == length || buffer[index + 1] != Self.lf)) {
                offsets.append(index + 1)
            }
        }
    }

    /// The number of lines.
    public var count: Int { offsets.count }

    /// The 1-based number of the line holding the character at `offset`.
    public func line(containing offset: Int) -> Int {
        // The number of starts at or before `offset`.
        var low = 0
        var high = offsets.count
        while low < high {
            let middle = (low + high) / 2
            if offsets[middle] <= offset { low = middle + 1 } else { high = middle }
        }
        return max(low, 1)
    }

    /// True when a line starts at `offset`.
    public func isLineStart(_ offset: Int) -> Bool {
        let line = line(containing: offset)
        return offsets[line - 1] == offset
    }

    /// Follows an edit of the text. `edit` is the edited range in `text`, the text after the edit, and `delta` the
    /// change in length. Only the starts next to the edit are looked at again; the ones after it move.
    public mutating func apply(edit: UTF16Range, delta: Int, in text: NSString) {
        let oldEnd = edit.end - delta
        // Whether a line starts at an offset depends on the characters on both sides of it, so the starts from the
        // edit's start to just past its end can change.
        let firstKept = firstIndex(after: oldEnd)
        let firstChanged = firstIndex(after: edit.location - 1)
        var found: [Int] = []
        let length = text.length
        let lower = max(edit.location, 1)
        let upper = min(edit.end, length)
        if lower <= upper {
            for offset in lower...upper where Self.startsLine(at: offset, in: text, length: length) {
                found.append(offset)
            }
        }
        let moved = offsets[firstKept...].map { $0 + delta }
        offsets.replaceSubrange(firstChanged..., with: found + moved)
        if offsets.first != 0 { offsets.insert(0, at: 0) }
    }

    /// The index of the first start after `offset`.
    private func firstIndex(after offset: Int) -> Int {
        var low = 0
        var high = offsets.count
        while low < high {
            let middle = (low + high) / 2
            if offsets[middle] <= offset { low = middle + 1 } else { high = middle }
        }
        return low
    }

    private static func startsLine(at offset: Int, in text: NSString, length: Int) -> Bool {
        let before = text.character(at: offset - 1)
        if before == lf { return true }
        guard before == cr else { return false }
        return offset == length || text.character(at: offset) != lf
    }

    private static let lf = unichar(UInt8(ascii: "\n"))
    private static let cr = unichar(UInt8(ascii: "\r"))
}
