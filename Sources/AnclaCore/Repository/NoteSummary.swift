import Foundation

/// What the repository index keeps of a note: what resolving and checking links needs, where each link starts,
/// its tags and a few counts. Ranges are byte offsets into the text it was read from; the text itself is not kept.
public struct NoteSummary: Sendable, Equatable {
    /// Where a link starts in its note.
    public struct Place: Sendable, Equatable {
        /// 1-based line, as `SourceText.line(ofByte:)` counts it.
        public let line: Int
        /// UTF-16 code units from the start of the line.
        public let column: Int

        public init(line: Int, column: Int) {
            self.line = line
            self.column = column
        }
    }

    /// The length of the text in UTF-8 bytes.
    public let byteCount: Int
    public let hasSyntaxErrors: Bool
    /// The text nests deeper than the parser follows; content below that depth is not in the model.
    public let isTruncated: Bool
    public let frontMatter: FrontMatter?
    public let headings: [Heading]
    /// Every link in document order.
    public let links: [Link]
    /// Where each of `links` starts, in the same order.
    public let linkPlaces: [Place]
    /// Text shaped like a link whose destination holds an unescaped space, in document order.
    public let unescapedSpaces: [Link]
    /// Where each of `unescapedSpaces` starts, in the same order.
    public let unescapedSpacePlaces: [Place]
    public let taskCount: Int
    public let codeBlockCount: Int
    public let mathCount: Int
    /// The front matter's tags, as `FrontMatterTags` reads them.
    public let tags: [String]

    public init(
        byteCount: Int, hasSyntaxErrors: Bool, isTruncated: Bool, frontMatter: FrontMatter?, headings: [Heading],
        links: [Link], linkPlaces: [Place], unescapedSpaces: [Link], unescapedSpacePlaces: [Place],
        taskCount: Int, codeBlockCount: Int, mathCount: Int, tags: [String] = []
    ) {
        self.byteCount = byteCount
        self.hasSyntaxErrors = hasSyntaxErrors
        self.isTruncated = isTruncated
        self.frontMatter = frontMatter
        self.headings = headings
        self.links = links
        self.linkPlaces = linkPlaces
        self.unescapedSpaces = unescapedSpaces
        self.unescapedSpacePlaces = unescapedSpacePlaces
        self.taskCount = taskCount
        self.codeBlockCount = codeBlockCount
        self.mathCount = mathCount
        self.tags = tags
    }

    /// The summary of `document`.
    public init(_ document: MarkdownDocument) {
        let summary = document.summary
        self.init(
            byteCount: summary.byteCount, hasSyntaxErrors: summary.hasSyntaxErrors, isTruncated: summary.isTruncated,
            frontMatter: summary.frontMatter, headings: summary.headings, links: summary.links,
            linkPlaces: Self.places(of: summary.links, in: document.text), unescapedSpaces: summary.unescapedSpaces,
            unescapedSpacePlaces: Self.places(of: summary.unescapedSpaces, in: document.text),
            taskCount: summary.tasks.count, codeBlockCount: summary.codeBlocks.count, mathCount: summary.math.count,
            tags: FrontMatterTags.tags(in: document.text, frontMatter: summary.frontMatter))
    }

    /// Where each of `links` starts in `text`, in their order. Columns are counted forward from the previous link of
    /// the same line when it starts earlier.
    static func places(of links: [Link], in text: SourceText) -> [Place] {
        let bytes = text.bytes
        var lineStarts: [Int: Int] = [:]
        var lastColumn: [Int: (byte: Int, column: Int)] = [:]
        return links.map { link in
            let start = link.range.start
            let line = text.line(ofByte: start)
            let lineStart: Int
            if let known = lineStarts[line] {
                lineStart = known
            } else {
                var found = start
                while found > 0, !TextBytes.isLineBreak(bytes[found - 1]) { found -= 1 }
                lineStart = found
                lineStarts[line] = found
            }
            var from = (byte: lineStart, column: 0)
            if let last = lastColumn[line], last.byte <= start { from = last }
            let column = from.column + TextBytes.utf16Count(bytes[from.byte..<start])
            lastColumn[line] = (start, column)
            return Place(line: line, column: column)
        }
    }
}

/// Byte-level helpers for valid UTF-8 text.
enum TextBytes {
    static func isContinuation(_ byte: UInt8) -> Bool {
        byte & 0xC0 == 0x80
    }

    /// UTF-16 code units of valid UTF-8 `bytes`: one per scalar, two for scalars of four bytes.
    static func utf16Count(_ bytes: ArraySlice<UInt8>) -> Int {
        var count = 0
        for byte in bytes where !isContinuation(byte) {
            count += byte >= 0xF0 ? 2 : 1
        }
        return count
    }

    static func isLineBreak(_ byte: UInt8) -> Bool {
        byte == UInt8(ascii: "\n") || byte == UInt8(ascii: "\r")
    }
}
