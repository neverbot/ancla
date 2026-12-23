import Foundation

/// The markdown commands of the Format menu, as changes to a text and its selection.
public enum MarkdownFormat {}

/// Inline styles a command wraps text in.
public enum InlineStyle: Sendable, CaseIterable {
    case bold, italic, strikethrough, code

    /// The markers written around the text.
    public var marker: String {
        switch self {
        case .bold: "**"
        case .italic: "*"
        case .strikethrough: "~~"
        case .code: "`"
        }
    }
}

extension MarkdownFormat {
    /// Wraps the selection in `style`, or unwraps it when it already has the style. With no selection the word at the
    /// caret is used; with no word there, an empty pair of markers goes in with the caret between them, and an empty
    /// pair around the caret is taken out. Text wrapped across the selection's edges is joined into one span. Nil for
    /// a selection that crosses a line break, or holds only spaces.
    public static func toggle(_ style: InlineStyle, in text: NSString, selection: UTF16Range) -> FormatChange? {
        let target: UTF16Range
        if selection.length > 0 {
            guard let trimmed = trimmed(selection, in: text) else { return nil }
            target = trimmed
        } else {
            target = word(at: selection.location, in: text)
        }
        let line = TextLine.at(target.location, in: text)
        guard target.end <= line.contentEnd else { return nil }
        let spans = InlineSpans.find(style, on: line, in: text)

        if let span = spans.first(where: { $0.whole.location <= target.location && target.end <= $0.whole.end }) {
            let replacements = [TextReplacement(removing: span.open), TextReplacement(removing: span.close)]
            return FormatChange(replacements, selection: FormatChange.map(selection, through: replacements))
        }
        if target.length == 0 {
            let caret = target.location
            let width = (style.marker as NSString).length
            if caret >= width, caret + width <= text.length,
               text.substring(with: NSRange(location: caret - width, length: 2 * width)) == style.marker + style.marker {
                return FormatChange(
                    [TextReplacement(removing: UTF16Range(location: caret - width, length: 2 * width))],
                    selection: UTF16Range(location: caret - width, length: 0))
            }
            let pair = style.marker + style.marker
            return FormatChange(
                [TextReplacement(inserting: pair, at: caret)],
                selection: UTF16Range(location: caret + (style.marker as NSString).length, length: 0))
        }
        let overlapping = spans.filter { $0.whole.location < target.end && target.location < $0.whole.end }
        let whole = overlapping.reduce(target) { $0.union($1.whole) }
        var removed: [TextReplacement] = []
        for span in overlapping {
            removed.append(TextReplacement(removing: span.open))
            removed.append(TextReplacement(removing: span.close))
        }
        let content = FormatChange(removed, selection: whole).applied(to: text.substring(to: whole.end) as NSString)
        let inner = (content as NSString).substring(from: whole.location)
        let (open, close) = markers(style, around: inner)
        let replacements = [TextReplacement(inserting: open, at: whole.location)] + removed
            + [TextReplacement(inserting: close, at: whole.end)]
        let change = FormatChange(replacements, selection: selection)
        let mapped: UTF16Range
        if selection.length > 0 {
            let start = FormatChange.map(target.location, through: change.replacements, .after)
            let end = FormatChange.map(target.end, through: change.replacements, .before)
            mapped = UTF16Range(location: start, length: end - start)
        } else {
            let caret = selection.location
            let affinity: FormatChange.Affinity = caret == target.end ? .before : .after
            mapped = UTF16Range(location: FormatChange.map(caret, through: change.replacements, affinity), length: 0)
        }
        return FormatChange(change.replacements, selection: mapped)
    }

    /// The markers around `content`. A code span takes one backtick more than the longest run inside it, and a
    /// space inside each marker when the content starts or ends with a backtick.
    private static func markers(_ style: InlineStyle, around content: String) -> (String, String) {
        guard style == .code, content.contains("`") else { return (style.marker, style.marker) }
        var longest = 0
        var run = 0
        for character in content {
            run = character == "`" ? run + 1 : 0
            longest = max(longest, run)
        }
        let fence = String(repeating: "`", count: longest + 1)
        let padded = content.hasPrefix("`") || content.hasSuffix("`")
        return padded ? (fence + " ", " " + fence) : (fence, fence)
    }

    /// `range` without the spaces, tabs and line breaks at its ends; nil when nothing else is left.
    static func trimmed(_ range: UTF16Range, in text: NSString) -> UTF16Range? {
        var start = range.location
        var end = range.end
        func isWhite(_ index: Int) -> Bool {
            let character = text.character(at: index)
            return TextLine.isSpace(character) || TextLine.isBreak(character)
        }
        while start < end, isWhite(start) { start += 1 }
        while end > start, isWhite(end - 1) { end -= 1 }
        return end > start ? UTF16Range(location: start, length: end - start) : nil
    }

    /// The letters and digits around `offset`; empty at `offset` when there are none on either side.
    static func word(at offset: Int, in text: NSString) -> UTF16Range {
        var start = offset
        var end = offset
        while start > 0, isWordCharacter(text.character(at: start - 1)) { start -= 1 }
        while end < text.length, isWordCharacter(text.character(at: end)) { end += 1 }
        return UTF16Range(location: start, length: end - start)
    }

    static func isWordCharacter(_ character: unichar) -> Bool {
        guard let scalar = Unicode.Scalar(character) else { return false }
        return CharacterSet.alphanumerics.contains(scalar)
    }
}

/// A styled span of a line: the markers that open and close it.
struct InlineSpan {
    let open: UTF16Range
    let close: UTF16Range

    var whole: UTF16Range { UTF16Range(location: open.location, length: close.end - open.location) }
}

/// Finds the spans of one style on a line, by the markers' runs: code spans by matching backtick runs, emphasis and
/// strikethrough by runs that can open (followed by a non-space) and close (preceded by one), outside code spans.
enum InlineSpans {
    static func find(_ style: InlineStyle, on line: TextLine, in text: NSString) -> [InlineSpan] {
        let code = codeSpans(on: line, in: text)
        if style == .code { return code }
        var spans: [InlineSpan] = []
        var opener: Run?
        for run in runs(on: line, in: text, skipping: code) where run.fits(style) {
            if let open = opener, open.character == run.character, run.canClose,
               style != .strikethrough || open.length == run.length {
                let width = style == .bold ? 2 : style == .italic ? 1 : run.length
                spans.append(InlineSpan(
                    open: UTF16Range(location: open.end - width, length: width),
                    close: UTF16Range(location: run.location, length: width)))
                opener = nil
            } else if run.canOpen {
                opener = run
            }
        }
        return spans
    }

    struct Run {
        let character: unichar
        let location: Int
        let length: Int
        let canOpen: Bool
        let canClose: Bool

        var end: Int { location + length }

        func fits(_ style: InlineStyle) -> Bool {
            switch style {
            case .bold: character != tilde && length >= 2
            case .italic: character != tilde && length % 2 == 1
            case .strikethrough: character == tilde && length <= 2
            case .code: false
            }
        }
    }

    /// The runs of `*`, `_` and `~` on the line, outside `skipping`.
    static func runs(on line: TextLine, in text: NSString, skipping: [InlineSpan]) -> [Run] {
        var runs: [Run] = []
        var index = line.start
        let end = line.contentEnd
        func at(_ offset: Int) -> unichar? { offset >= line.start && offset < end ? text.character(at: offset) : nil }
        while index < end {
            if let span = skipping.first(where: { $0.whole.location == index }) {
                index = span.whole.end
                continue
            }
            let character = text.character(at: index)
            guard character == star || character == underscore || character == tilde else {
                index += character == backslash ? 2 : 1
                continue
            }
            var runEnd = index + 1
            while runEnd < end, text.character(at: runEnd) == character { runEnd += 1 }
            let before = at(index - 1)
            let after = at(runEnd)
            var canOpen = after.map { !isWhite($0) } ?? false
            var canClose = before.map { !isWhite($0) } ?? false
            if character == underscore {
                canOpen = canOpen && !(before.map(MarkdownFormat.isWordCharacter) ?? false)
                canClose = canClose && !(after.map(MarkdownFormat.isWordCharacter) ?? false)
            }
            runs.append(Run(character: character, location: index, length: runEnd - index,
                            canOpen: canOpen, canClose: canClose))
            index = runEnd
        }
        return runs
    }

    /// Backtick runs paired with the next run of the same length.
    static func codeSpans(on line: TextLine, in text: NSString) -> [InlineSpan] {
        var runs: [UTF16Range] = []
        var index = line.start
        while index < line.contentEnd {
            guard text.character(at: index) == backtick else {
                index += 1
                continue
            }
            var end = index + 1
            while end < line.contentEnd, text.character(at: end) == backtick { end += 1 }
            runs.append(UTF16Range(location: index, length: end - index))
            index = end
        }
        var spans: [InlineSpan] = []
        var first = 0
        while first < runs.count {
            if let match = runs[(first + 1)...].firstIndex(where: { $0.length == runs[first].length }) {
                spans.append(InlineSpan(open: runs[first], close: runs[match]))
                first = match + 1
            } else {
                first += 1
            }
        }
        return spans
    }

    static func isWhite(_ character: unichar) -> Bool {
        TextLine.isSpace(character) || TextLine.isBreak(character)
    }

    static let star = unichar(UInt8(ascii: "*"))
    static let underscore = unichar(UInt8(ascii: "_"))
    static let tilde = unichar(UInt8(ascii: "~"))
    static let backtick = unichar(UInt8(ascii: "`"))
    static let backslash = unichar(UInt8(ascii: "\\"))
}
