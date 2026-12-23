import Foundation

/// A line of a text, as UTF-16 offsets. "\n", "\r\n" and a bare "\r" end a line.
public struct TextLine: Equatable, Sendable {
    public let start: Int
    /// Where the line break starts, or the end of the text for the last line.
    public let contentEnd: Int
    /// After the line break.
    public let end: Int

    public var content: UTF16Range { UTF16Range(location: start, length: contentEnd - start) }
    public var hasBreak: Bool { end > contentEnd }

    /// The line holding `offset`.
    public static func at(_ offset: Int, in text: NSString) -> TextLine {
        let length = text.length
        let offset = min(max(offset, 0), length)
        var start = offset
        while start > 0, !isBreak(text.character(at: start - 1)) { start -= 1 }
        var contentEnd = offset
        while contentEnd < length, !isBreak(text.character(at: contentEnd)) { contentEnd += 1 }
        var end = contentEnd
        if end < length {
            end += text.character(at: end) == cr && end + 1 < length && text.character(at: end + 1) == lf ? 2 : 1
        }
        return TextLine(start: start, contentEnd: contentEnd, end: end)
    }

    /// The line before `line`; nil for the first line.
    public static func before(_ line: TextLine, in text: NSString) -> TextLine? {
        guard line.start > 0 else { return nil }
        var contentEnd = line.start - 1
        if contentEnd > 0, text.character(at: contentEnd) == lf, text.character(at: contentEnd - 1) == cr {
            contentEnd -= 1
        }
        return at(contentEnd, in: text)
    }

    /// The line after `line`; nil for the last line.
    public static func after(_ line: TextLine, in text: NSString) -> TextLine? {
        line.hasBreak ? at(line.end, in: text) : nil
    }

    /// The lines a selection touches. A selection that ends at the start of a line leaves that line out.
    public static func covering(_ selection: UTF16Range, in text: NSString) -> [TextLine] {
        var lines = [at(selection.location, in: text)]
        while let last = lines.last, last.hasBreak, last.end < selection.end {
            lines.append(at(last.end, in: text))
        }
        return lines
    }

    /// True when the line holds only spaces and tabs.
    public func isBlank(in text: NSString) -> Bool {
        (start..<contentEnd).allSatisfy { TextLine.isSpace(text.character(at: $0)) }
    }

    static func isBreak(_ character: unichar) -> Bool { character == lf || character == cr }
    static func isSpace(_ character: unichar) -> Bool { character == space || character == tab }

    static let lf = unichar(UInt8(ascii: "\n"))
    static let cr = unichar(UInt8(ascii: "\r"))
    static let space = unichar(UInt8(ascii: " "))
    static let tab = unichar(UInt8(ascii: "\t"))
}

/// The markdown prefix of a line: block quote markers, indentation, a list marker and a task box.
struct LinePrefix {
    let line: TextLine
    /// After the block quote markers, each with the space that follows it.
    let quoteEnd: Int
    /// After the spaces and tabs that follow the quote markers.
    let indentEnd: Int
    let marker: Marker?

    struct Marker {
        let ordered: Bool
        /// The bullet character, or the digits and their `.` or `)`.
        let symbol: UTF16Range
        /// The digits' delimiter, for an ordered marker.
        let delimiter: String
        /// After the spaces that follow the symbol.
        let end: Int
        /// The box of a task item, `[ ]`, `[x]` or `[X]`.
        let box: UTF16Range?

        /// True for a task box with a space in it.
        let isOpen: Bool
        /// After the box and one space following it, or after the marker when there is no box.
        let taskEnd: Int
    }

    var hasQuote: Bool { quoteEnd > line.start }

    init(_ line: TextLine, in text: NSString) {
        self.line = line
        let end = line.contentEnd
        func character(_ index: Int) -> unichar? { index < end ? text.character(at: index) : nil }
        func isSpace(_ index: Int) -> Bool { character(index).map(TextLine.isSpace) ?? false }

        var index = line.start
        var quoteEnd = index
        while true {
            var probe = index
            var spaces = 0
            while spaces < 3, character(probe) == TextLine.space {
                probe += 1
                spaces += 1
            }
            guard character(probe) == Self.greater else { break }
            probe += 1
            if isSpace(probe) { probe += 1 }
            index = probe
            quoteEnd = probe
        }
        self.quoteEnd = quoteEnd
        while isSpace(index) { index += 1 }
        indentEnd = index

        var marker: Marker?
        if let first = character(index), Self.bullets.contains(first),
           character(index + 1) == nil || isSpace(index + 1) {
            marker = Self.marker(ordered: false, symbol: UTF16Range(location: index, length: 1), delimiter: "",
                                 in: text, line: line)
        } else {
            var digits = index
            while digits - index < 9, let character = character(digits), Self.isDigit(character) { digits += 1 }
            if digits > index, let delimiter = character(digits), delimiter == Self.dot || delimiter == Self.paren,
               character(digits + 1) == nil || isSpace(digits + 1) {
                marker = Self.marker(
                    ordered: true, symbol: UTF16Range(location: index, length: digits + 1 - index),
                    delimiter: delimiter == Self.dot ? "." : ")", in: text, line: line)
            }
        }
        self.marker = marker
    }

    private static func marker(
        ordered: Bool, symbol: UTF16Range, delimiter: String, in text: NSString, line: TextLine
    ) -> Marker {
        var end = symbol.end
        while end < line.contentEnd, TextLine.isSpace(text.character(at: end)) { end += 1 }
        var box: UTF16Range?
        var isOpen = false
        var taskEnd = end
        if end > symbol.end, end + 3 <= line.contentEnd, text.character(at: end) == bracketOpen,
           text.character(at: end + 2) == bracketClose,
           end + 3 == line.contentEnd || TextLine.isSpace(text.character(at: end + 3)) {
            let middle = text.character(at: end + 1)
            if middle == TextLine.space || middle == lowerX || middle == upperX {
                box = UTF16Range(location: end, length: 3)
                isOpen = middle == TextLine.space
                taskEnd = end + 3 < line.contentEnd ? end + 4 : end + 3
            }
        }
        return Marker(
            ordered: ordered, symbol: symbol, delimiter: delimiter, end: end, box: box, isOpen: isOpen, taskEnd: taskEnd)
    }

    static func isDigit(_ character: unichar) -> Bool { character >= 48 && character <= 57 }

    static let greater = unichar(UInt8(ascii: ">"))
    static let dot = unichar(UInt8(ascii: "."))
    static let paren = unichar(UInt8(ascii: ")"))
    static let bracketOpen = unichar(UInt8(ascii: "["))
    static let bracketClose = unichar(UInt8(ascii: "]"))
    static let lowerX = unichar(UInt8(ascii: "x"))
    static let upperX = unichar(UInt8(ascii: "X"))
    static let bullets: Set<unichar> = [unichar(UInt8(ascii: "-")), unichar(UInt8(ascii: "*")), unichar(UInt8(ascii: "+"))]
}
