import Foundation

/// The kinds of list a command turns lines into.
public enum ListKind: Sendable {
    case bulleted, numbered
}

extension MarkdownFormat {
    /// The lines a line command acts on: those holding more than spaces, or the selection's only line.
    private static func targetLines(_ selection: UTF16Range, in text: NSString) -> [LinePrefix] {
        let lines = TextLine.covering(selection, in: text)
        let filled = lines.filter { !$0.isBlank(in: text) }
        return (filled.isEmpty ? [lines[0]] : filled).map { LinePrefix($0, in: text) }
    }

    /// The selection after line replacements. A selection that starts at a line's start keeps the prefix put there.
    private static func lineSelection(_ selection: UTF16Range, _ replacements: [TextReplacement], in text: NSString)
        -> UTF16Range
    {
        guard selection.length > 0 else { return FormatChange.map(selection, through: replacements) }
        let atLineStart = TextLine.at(selection.location, in: text).start == selection.location
        let start = FormatChange.map(selection.location, through: replacements, atLineStart ? .before : .after)
        let end = FormatChange.map(selection.end, through: replacements, .before)
        return UTF16Range(location: start, length: max(end - start, 0))
    }

    private static func change(_ replacements: [TextReplacement], _ selection: UTF16Range, in text: NSString)
        -> FormatChange
    {
        let sorted = FormatChange(replacements, selection: selection).replacements
        return FormatChange(sorted, selection: lineSelection(selection, sorted, in: text))
    }

    // MARK: Lists, quotes and tasks

    /// Turns the selected lines into list items of `kind`, numbered from 1, or takes their markers off when they
    /// all are items of that kind already. Items of the other kind change kind; their spacing stays.
    public static func toggleList(_ kind: ListKind, in text: NSString, selection: UTF16Range) -> FormatChange {
        let lines = targetLines(selection, in: text)
        let ordered = kind == .numbered
        var replacements: [TextReplacement] = []
        if lines.allSatisfy({ $0.marker?.ordered == ordered }) {
            for line in lines {
                guard let marker = line.marker else { continue }
                replacements.append(TextReplacement(removing: UTF16Range(
                    location: marker.symbol.location, length: marker.taskEnd - marker.symbol.location)))
            }
        } else {
            for (index, line) in lines.enumerated() {
                let symbol = ordered ? "\(index + 1)\(line.marker?.delimiter.nilIfEmpty ?? ".")" : "-"
                if let marker = line.marker {
                    let current = text.substring(with: marker.symbol.nsRange)
                    if marker.ordered != ordered || (ordered && current != symbol) {
                        replacements.append(TextReplacement(marker.symbol, symbol))
                    }
                } else {
                    replacements.append(TextReplacement(inserting: symbol + " ", at: line.indentEnd))
                }
            }
        }
        return change(replacements, selection, in: text)
    }

    /// Puts the selected lines in a block quote, or takes one level of quote off when they all are quoted. Blank
    /// lines between quoted lines get a bare `>`.
    public static func toggleQuote(in text: NSString, selection: UTF16Range) -> FormatChange {
        let lines = TextLine.covering(selection, in: text).map { LinePrefix($0, in: text) }
        let filled = lines.filter { !$0.line.isBlank(in: text) }
        var replacements: [TextReplacement] = []
        if !filled.isEmpty, filled.allSatisfy(\.hasQuote) {
            for line in filled {
                var index = line.line.start
                while text.character(at: index) != LinePrefix.greater { index += 1 }
                let end = index + 1 < line.line.contentEnd && TextLine.isSpace(text.character(at: index + 1))
                    ? index + 2 : index + 1
                replacements.append(TextReplacement(removing: UTF16Range(location: index, length: end - index)))
            }
        } else {
            let inside = (filled.first?.line.start ?? 0)...(filled.last?.line.start ?? 0)
            for line in lines where !line.hasQuote {
                if !line.line.isBlank(in: text) || filled.isEmpty {
                    replacements.append(TextReplacement(inserting: "> ", at: line.line.start))
                } else if inside.contains(line.line.start) {
                    replacements.append(TextReplacement(inserting: ">", at: line.line.start))
                }
            }
        }
        return change(replacements, selection, in: text)
    }

    /// Makes the selected lines tasks: a list item gets an open box, a plain line becomes an item with one. When
    /// every line is a task already, checks them all, or unchecks them all when none is open.
    public static func toggleTask(in text: NSString, selection: UTF16Range) -> FormatChange {
        let lines = targetLines(selection, in: text)
        var replacements: [TextReplacement] = []
        if lines.allSatisfy({ $0.marker?.box != nil }) {
            let mark = lines.contains { $0.marker?.isOpen == true } ? "x" : " "
            for line in lines {
                guard let box = line.marker?.box, line.marker?.isOpen != (mark == " ") else { continue }
                replacements.append(TextReplacement(UTF16Range(location: box.location + 1, length: 1), mark))
            }
        } else {
            for line in lines where line.marker?.box == nil {
                if let marker = line.marker {
                    let spaced = marker.end > marker.symbol.end
                    replacements.append(TextReplacement(inserting: spaced ? "[ ] " : " [ ] ", at: marker.end))
                } else {
                    replacements.append(TextReplacement(inserting: "- [ ] ", at: line.indentEnd))
                }
            }
        }
        return change(replacements, selection, in: text)
    }

    // MARK: Headings

    /// Makes the selected lines headings of `level`, 1 to 6, replacing the level of headings; level 0 makes them
    /// paragraphs, taking the `#` markers and the spaces after them off.
    public static func setHeading(_ level: Int, in text: NSString, selection: UTF16Range) -> FormatChange {
        let lines = targetLines(selection, in: text)
        var replacements: [TextReplacement] = []
        for prefix in lines {
            let line = prefix.line
            var start = line.start
            while start - line.start < 3, start < line.contentEnd, text.character(at: start) == TextLine.space {
                start += 1
            }
            var hashes = start
            while hashes < line.contentEnd, text.character(at: hashes) == hash { hashes += 1 }
            let count = hashes - start
            let isHeading = (1...6).contains(count)
                && (hashes == line.contentEnd || TextLine.isSpace(text.character(at: hashes)))
            let markers = String(repeating: "#", count: level)
            if isHeading {
                if level == 0 {
                    var end = hashes
                    while end < line.contentEnd, TextLine.isSpace(text.character(at: end)) { end += 1 }
                    replacements.append(TextReplacement(removing: UTF16Range(location: start, length: end - start)))
                } else if count != level {
                    replacements.append(TextReplacement(UTF16Range(location: start, length: count), markers))
                }
            } else if level > 0 {
                replacements.append(TextReplacement(inserting: markers + " ", at: start))
            }
        }
        return change(replacements, selection, in: text)
    }

    // MARK: Code blocks

    /// Puts the selected lines, or the caret's line, between code fences; on a blank line, an empty block with the
    /// caret inside. Lines that are a fenced block already, fences selected, lose their fences.
    public static func toggleCodeBlock(in text: NSString, selection: UTF16Range, lineEnding: LineEnding)
        -> FormatChange
    {
        let lines = TextLine.covering(selection, in: text)
        let eol = lineEnding.rawValue
        let first = lines[0]
        if selection.length == 0, first.isBlank(in: text) {
            let block = "```" + eol + eol + "```"
            return FormatChange(
                [TextReplacement(first.content, block)],
                selection: UTF16Range(location: first.start + 3 + (eol as NSString).length, length: 0))
        }
        let last = lines[lines.count - 1]
        if lines.count >= 2, let open = fence(first, in: text), let close = fence(last, in: text),
           open.character == close.character, close.length >= open.length, close.isBare {
            let closing = last.hasBreak
                ? last.start..<last.end
                : lines[lines.count - 2].contentEnd..<last.end
            var replacements = [TextReplacement(removing: UTF16Range(location: first.start, length: first.end - first.start))]
            if closing.lowerBound < first.end {
                replacements = [TextReplacement(removing: UTF16Range(
                    location: first.start, length: closing.upperBound - first.start))]
            } else {
                replacements.append(TextReplacement(removing: UTF16Range(
                    location: closing.lowerBound, length: closing.count)))
            }
            return FormatChange(replacements, selection: FormatChange.map(selection, through: replacements))
        }
        var longest = 2
        for line in lines { if let inner = fence(line, in: text), inner.character == backtick { longest = max(longest, inner.length) } }
        let marker = String(repeating: "`", count: longest + 1)
        var replacements = [TextReplacement(inserting: marker + eol, at: first.start)]
        replacements.append(last.hasBreak
            ? TextReplacement(inserting: marker + eol, at: last.end)
            : TextReplacement(inserting: eol + marker, at: last.contentEnd))
        let change = FormatChange(replacements, selection: selection)
        let start = FormatChange.map(
            selection.location, through: change.replacements, selection.location == first.start ? .after : .before)
        let end = selection.length > 0
            ? FormatChange.map(selection.end, through: change.replacements, .before) : start
        return FormatChange(change.replacements, selection: UTF16Range(location: start, length: end - start))
    }

    private struct Fence {
        let character: unichar
        let length: Int
        /// Nothing but spaces follows the fence.
        let isBare: Bool
    }

    /// The code fence a line starts with, after up to three spaces.
    private static func fence(_ line: TextLine, in text: NSString) -> Fence? {
        var index = line.start
        while index - line.start < 3, index < line.contentEnd, text.character(at: index) == TextLine.space { index += 1 }
        guard index < line.contentEnd else { return nil }
        let character = text.character(at: index)
        guard character == backtick || character == tilde else { return nil }
        var end = index
        while end < line.contentEnd, text.character(at: end) == character { end += 1 }
        guard end - index >= 3 else { return nil }
        let rest = UTF16Range(location: end, length: line.contentEnd - end)
        let isBare = (rest.location..<rest.end).allSatisfy { TextLine.isSpace(text.character(at: $0)) }
        return Fence(character: character, length: end - index, isBare: isBare)
    }

    // MARK: List indentation

    /// Indents the list items of the selection by one level: the width of the marker of the item before them at
    /// their level, or of their own, or a tab when they are indented with tabs. Nil when the caret's line is not a
    /// list item.
    public static func indentListItems(in text: NSString, selection: UTF16Range) -> FormatChange? {
        let lines = targetLines(selection, in: text)
        guard let first = lines.first, let marker = first.marker else { return nil }
        let unit: String
        if text.substring(with: NSRange(location: first.quoteEnd, length: first.indentEnd - first.quoteEnd))
            .contains("\t") {
            unit = "\t"
        } else {
            let sibling = previousItem(before: first, in: text) { $0 == first.indentEnd - first.quoteEnd }
            let width = (sibling?.marker).map(markerWidth) ?? markerWidth(marker)
            unit = String(repeating: " ", count: width)
        }
        let replacements = lines.map { TextReplacement(inserting: unit, at: $0.quoteEnd) }
        return change(replacements, selection, in: text)
    }

    /// Takes the list items of the selection out one level, back to the indentation of the item they belong to.
    /// Nil when the caret's line is not a list item; no replacements for an item that is not indented.
    public static func outdentListItems(in text: NSString, selection: UTF16Range) -> FormatChange? {
        let lines = targetLines(selection, in: text)
        guard let first = lines.first, first.marker != nil else { return nil }
        let indent = first.indentEnd - first.quoteEnd
        let parent = previousItem(before: first, in: text) { $0 < indent }
        let amount = indent - (parent.map { $0.indentEnd - $0.quoteEnd } ?? 0)
        var replacements: [TextReplacement] = []
        for line in lines {
            var end = line.quoteEnd
            if end < line.indentEnd, text.character(at: end) == TextLine.tab {
                end += 1
            } else {
                while end < line.indentEnd, end - line.quoteEnd < amount, text.character(at: end) == TextLine.space {
                    end += 1
                }
            }
            if end > line.quoteEnd {
                replacements.append(TextReplacement(removing: UTF16Range(location: line.quoteEnd, length: end - line.quoteEnd)))
            }
        }
        return change(replacements, selection, in: text)
    }

    private static func markerWidth(_ marker: LinePrefix.Marker) -> Int {
        max(marker.end - marker.symbol.location, marker.symbol.length + 1)
    }

    /// The nearest list item above `line` whose indentation `fits`, looking past blank lines and deeper lines, up to
    /// a line that is less indented than `line` and is not a list item.
    private static func previousItem(
        before line: LinePrefix, in text: NSString, fits: (Int) -> Bool
    ) -> LinePrefix? {
        var current = line.line
        var looked = 0
        while looked < 500, let previous = TextLine.before(current, in: text) {
            looked += 1
            current = previous
            if previous.isBlank(in: text) { continue }
            let prefix = LinePrefix(previous, in: text)
            let indent = prefix.indentEnd - prefix.quoteEnd
            if prefix.marker != nil, fits(indent) { return prefix }
            if prefix.marker == nil, indent == 0 { return nil }
        }
        return nil
    }

    // MARK: Moving lines

    /// Moves the selected lines, or the caret's line, above the line before them (`up`) or below the line after
    /// them. The line breaks stay where they are, so the note's last line keeps its ending or lack of one. Nil at
    /// the top or bottom of the text.
    public static func moveLines(up: Bool, in text: NSString, selection: UTF16Range) -> FormatChange? {
        let lines = TextLine.covering(selection, in: text)
        let first = lines[0]
        let last = lines[lines.count - 1]
        let block = text.substring(with: NSRange(location: first.start, length: last.contentEnd - first.start))
        if up {
            guard let previous = TextLine.before(first, in: text) else { return nil }
            let content = text.substring(with: previous.content.nsRange)
            let lineBreak = text.substring(with: NSRange(location: previous.contentEnd, length: previous.end - previous.contentEnd))
            let range = UTF16Range(location: previous.start, length: last.contentEnd - previous.start)
            let shift = previous.end - previous.start
            return FormatChange(
                [TextReplacement(range, block + lineBreak + content)],
                selection: UTF16Range(location: selection.location - shift, length: selection.length))
        }
        guard let next = TextLine.after(last, in: text), next.hasBreak || next.contentEnd > next.start else { return nil }
        let content = text.substring(with: next.content.nsRange)
        let lineBreak = text.substring(with: NSRange(location: last.contentEnd, length: last.end - last.contentEnd))
        let range = UTF16Range(location: first.start, length: next.contentEnd - first.start)
        let shift = (content as NSString).length + (lineBreak as NSString).length
        return FormatChange(
            [TextReplacement(range, content + lineBreak + block)],
            selection: UTF16Range(location: selection.location + shift, length: selection.length))
    }

    // MARK: Links

    /// Makes the selection the text of a link with an empty destination and puts the caret in it; with no
    /// selection, inserts an empty link with the caret in its text. A selection or caret inside a link takes the
    /// link off and keeps its text. Nil for a selection that crosses a line break.
    public static func toggleLink(in text: NSString, selection: UTF16Range) -> FormatChange? {
        let line = TextLine.at(selection.location, in: text)
        if let link = links(on: line, in: text).first(where: {
            $0.whole.location <= selection.location && selection.end <= $0.whole.end
        }) {
            let replacements = [
                TextReplacement(removing: UTF16Range(location: link.whole.location, length: 1)),
                TextReplacement(removing: UTF16Range(location: link.label.end, length: link.whole.end - link.label.end)),
            ]
            return FormatChange(
                replacements, selection: UTF16Range(location: link.whole.location, length: link.label.length))
        }
        guard selection.end <= line.contentEnd else { return nil }
        if selection.length == 0 {
            return FormatChange(
                [TextReplacement(inserting: "[]()", at: selection.location)],
                selection: UTF16Range(location: selection.location + 1, length: 0))
        }
        return FormatChange(
            [TextReplacement(inserting: "[", at: selection.location), TextReplacement(inserting: "]()", at: selection.end)],
            selection: UTF16Range(location: selection.end + 3, length: 0))
    }

    private struct InlineLink {
        let whole: UTF16Range
        let label: UTF16Range
    }

    /// The inline links of a line, `[text](destination)`, images left out.
    private static func links(on line: TextLine, in text: NSString) -> [InlineLink] {
        var links: [InlineLink] = []
        var index = line.start
        let end = line.contentEnd
        while index < end {
            let character = text.character(at: index)
            if character == InlineSpans.backslash {
                index += 2
                continue
            }
            guard character == LinePrefix.bracketOpen,
                  index == line.start || text.character(at: index - 1) != bang,
                  let close = matching(from: index, open: LinePrefix.bracketOpen, close: LinePrefix.bracketClose,
                                       end: end, in: text),
                  close + 1 < end, text.character(at: close + 1) == parenOpen,
                  let parenEnd = matching(from: close + 1, open: parenOpen, close: parenClose, end: end, in: text)
            else {
                index += 1
                continue
            }
            links.append(InlineLink(
                whole: UTF16Range(location: index, length: parenEnd + 1 - index),
                label: UTF16Range(location: index + 1, length: close - index - 1)))
            index = parenEnd + 1
        }
        return links
    }

    /// The offset of the character closing the one at `start`, counting nested pairs; nil when the line has none.
    private static func matching(from start: Int, open: unichar, close: unichar, end: Int, in text: NSString) -> Int? {
        var depth = 0
        var index = start
        while index < end {
            let character = text.character(at: index)
            if character == InlineSpans.backslash {
                index += 2
                continue
            }
            if character == open { depth += 1 }
            if character == close {
                depth -= 1
                if depth == 0 { return index }
            }
            index += 1
        }
        return nil
    }

    private static let hash = unichar(UInt8(ascii: "#"))
    private static let backtick = unichar(UInt8(ascii: "`"))
    private static let tilde = unichar(UInt8(ascii: "~"))
    private static let bang = unichar(UInt8(ascii: "!"))
    private static let parenOpen = unichar(UInt8(ascii: "("))
    private static let parenClose = unichar(UInt8(ascii: ")"))
}

private extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}
