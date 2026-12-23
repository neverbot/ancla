import Foundation

/// A range of a text and what replaces it. The range is in the text as it was before the change it belongs to.
public struct TextReplacement: Equatable, Sendable {
    public var range: UTF16Range
    public var text: String

    public init(_ range: UTF16Range, _ text: String) {
        self.range = range
        self.text = text
    }

    /// An insertion at `location`.
    public init(inserting text: String, at location: Int) {
        self.init(UTF16Range(location: location, length: 0), text)
    }

    /// A removal of `range`.
    public init(removing range: UTF16Range) {
        self.init(range, "")
    }
}

/// What a formatting command does to a text: replacements sorted by location that do not overlap, and the
/// selection afterwards, in the changed text. A change with no replacements leaves the text as it is.
public struct FormatChange: Equatable, Sendable {
    public var replacements: [TextReplacement]
    public var selection: UTF16Range

    public init(_ replacements: [TextReplacement], selection: UTF16Range) {
        self.replacements = replacements.sorted { lhs, rhs in
            lhs.range.location != rhs.range.location
                ? lhs.range.location < rhs.range.location
                : lhs.range.length < rhs.range.length
        }
        self.selection = selection
    }

    /// One replacement spanning every replacement of the change, with the characters between them as they are.
    /// Nil for a change that replaces nothing.
    public func combined(in text: NSString) -> TextReplacement? {
        guard let first = replacements.first, let last = replacements.last else { return nil }
        let start = first.range.location
        var result = ""
        var cursor = start
        for replacement in replacements {
            result += text.substring(with: NSRange(location: cursor, length: replacement.range.location - cursor))
            result += replacement.text
            cursor = replacement.range.end
        }
        return TextReplacement(UTF16Range(location: start, length: max(last.range.end, cursor) - start), result)
    }

    /// `text` with the change made.
    public func applied(to text: NSString) -> String {
        guard let whole = combined(in: text) else { return text as String }
        return text.replacingCharacters(in: whole.range.nsRange, with: whole.text)
    }

    /// Which way an offset goes when text is inserted right at it.
    public enum Affinity: Sendable {
        /// It stays before the inserted text.
        case before
        /// It moves after the inserted text.
        case after
    }

    /// Where `offset` of the text before `replacements` lies in the text after them. An offset inside a replaced
    /// range moves to the matching place in its replacement, or to its end when the replacement is shorter.
    public static func map(_ offset: Int, through replacements: [TextReplacement], _ affinity: Affinity) -> Int {
        var shift = 0
        for replacement in replacements {
            let range = replacement.range
            if offset < range.location { break }
            if offset == range.location, range.length > 0 || affinity == .before { break }
            let length = (replacement.text as NSString).length
            if offset >= range.end {
                shift += length - range.length
                continue
            }
            return range.location + shift + min(offset - range.location, length)
        }
        return offset + shift
    }

    /// `selection` of the text before `replacements` in the text after them: its start goes after text inserted at
    /// it and its end before. A caret goes after.
    public static func map(_ selection: UTF16Range, through replacements: [TextReplacement]) -> UTF16Range {
        let start = map(selection.location, through: replacements, .after)
        guard selection.length > 0 else { return UTF16Range(location: start, length: 0) }
        let end = map(selection.end, through: replacements, .before)
        return UTF16Range(location: start, length: max(end - start, 0))
    }
}
