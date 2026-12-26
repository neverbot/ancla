import AnclaCore
import Foundation

/// The part of a note shown when the pointer rests on a link to it: the start of the note after its front matter,
/// or, for a link with a heading anchor, that heading's section, heading included. At most `maxLines` lines and
/// `maxBytes` bytes, cut at a line end when one fits, never inside a character.
public struct LinkPreviewExcerpt: Equatable, Sendable {
    /// The excerpt's text, exactly as written in the note.
    public let text: String
    /// More of the note (of the section, for an anchored link) follows the excerpt.
    public let isCut: Bool
    /// The anchor matched a heading and the excerpt starts at it.
    public let startsAtHeading: Bool

    public static let defaultMaxLines = 16
    public static let defaultMaxBytes = 2400

    public init(text: String, isCut: Bool, startsAtHeading: Bool) {
        self.text = text
        self.isCut = isCut
        self.startsAtHeading = startsAtHeading
    }

    /// The excerpt of `text`, parsed with `parser`, for a link anchored at `fragment`.
    public static func make(
        _ text: String, fragment: String?, parser: MarkdownParser, maxLines: Int = defaultMaxLines,
        maxBytes: Int = defaultMaxBytes
    ) -> LinkPreviewExcerpt {
        make(MarkdownDocument(text: SourceText(text), parser: parser), fragment: fragment, maxLines: maxLines,
             maxBytes: maxBytes)
    }

    /// The excerpt of `document` for a link anchored at `fragment`. An anchor that matches no heading shows the
    /// start of the note.
    public static func make(
        _ document: MarkdownDocument, fragment: String?, maxLines: Int = defaultMaxLines,
        maxBytes: Int = defaultMaxBytes
    ) -> LinkPreviewExcerpt {
        let bytes = document.text.bytes
        var start = 0
        var limit = bytes.count
        var atHeading = false
        if let heading = heading(in: document, fragment: fragment) {
            start = lineStart(of: heading.range.start, in: bytes)
            atHeading = true
            if let next = document.headings.first(where: { $0.range.start > heading.range.start && $0.level <= heading.level }) {
                limit = lineStart(of: next.range.start, in: bytes)
            }
        } else {
            if bytes.starts(with: [0xEF, 0xBB, 0xBF]) { start = 3 }
            if let frontMatter = document.frontMatter, frontMatter.range.end > start {
                start = frontMatter.range.end
                // The front matter's closing line ends before its line break.
                if lineStart(of: start, in: bytes) != start { start = nextLineStart(after: start, in: bytes, limit: limit) }
            }
        }
        // Blank lines before the first text are left out.
        while start < limit, isBlankLine(at: start, in: bytes, limit: limit) {
            start = nextLineStart(after: start, in: bytes, limit: limit)
        }
        var end = start
        var lines = 0
        while end < limit, lines < maxLines {
            let next = nextLineStart(after: end, in: bytes, limit: limit)
            if next - start > maxBytes {
                // A line that does not fit is cut, unless whole lines are already in.
                if lines == 0 { end = scalarBoundary(atOrBefore: start + maxBytes, in: bytes) }
                break
            }
            end = next
            lines += 1
        }
        let isCut = bytes[end..<limit].contains { !isSpace($0) }
        // Trailing blank lines and the last line break are left out too.
        var trimmed = end
        while trimmed > start, isSpace(bytes[trimmed - 1]) { trimmed -= 1 }
        let text = String(decoding: bytes[start..<trimmed], as: UTF8.self)
        return LinkPreviewExcerpt(text: text, isCut: isCut, startsAtHeading: atHeading)
    }

    /// The heading `fragment` names: by its anchor, lowercased, as markdown links write it, or by its title, as a
    /// wiki link does (the title after the last `#` of a path of titles).
    static func heading(in document: MarkdownDocument, fragment: String?) -> Heading? {
        guard let fragment, !fragment.isEmpty, !fragment.hasPrefix("^") else { return nil }
        let lowered = fragment.lowercased()
        if let found = document.headings.first(where: { $0.slug == lowered }) { return found }
        var anchors = [HeadingSlugger.baseSlug(fragment)]
        if let hash = fragment.lastIndex(of: "#") {
            anchors.append(HeadingSlugger.baseSlug(String(fragment[fragment.index(after: hash)...])))
        }
        return document.headings.first { anchors.contains($0.slug) }
    }

    private static func lineStart(of offset: Int, in bytes: [UInt8]) -> Int {
        var start = min(offset, bytes.count)
        while start > 0, bytes[start - 1] != 0x0A { start -= 1 }
        return start
    }

    private static func nextLineStart(after offset: Int, in bytes: [UInt8], limit: Int) -> Int {
        var index = offset
        while index < limit, bytes[index] != 0x0A { index += 1 }
        return min(index + 1, limit)
    }

    private static func isBlankLine(at offset: Int, in bytes: [UInt8], limit: Int) -> Bool {
        var index = offset
        while index < limit, bytes[index] != 0x0A {
            if !isSpace(bytes[index]) { return false }
            index += 1
        }
        return true
    }

    private static func isSpace(_ byte: UInt8) -> Bool {
        byte == 0x20 || byte == 0x09 || byte == 0x0D || byte == 0x0A
    }

    private static func scalarBoundary(atOrBefore offset: Int, in bytes: [UInt8]) -> Int {
        var index = min(offset, bytes.count)
        while index > 0, index < bytes.count, bytes[index] & 0xC0 == 0x80 { index -= 1 }
        return index
    }
}
