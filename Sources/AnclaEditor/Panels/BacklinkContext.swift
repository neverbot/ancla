import AnclaCore

/// A line that links to a note, as the backlinks panel shows it: markup removed, links reduced to their text, cut
/// around the link with "…" where the line goes on.
public struct BacklinkContext: Equatable, Sendable {
    public let text: String
    /// The text of the link to the note, in UTF-16 offsets of `text`; nil when it has none.
    public let underline: Range<Int>?

    public init(text: String, underline: Range<Int>?) {
        self.text = text
        self.underline = underline
    }

    /// The most UTF-16 code units kept from the line, ellipses aside.
    public static let width = 90
    /// How much of the line is kept before the link when the line is cut.
    static let lead = 30
    /// How far a cut moves to land on a space.
    static let snap = 15

    private static let space: UInt16 = 0x20

    /// The context of `excerpt`. Every marker the style planner finds is removed (table pipes become spaces),
    /// runs of spaces and tabs become one space, and a byte order mark at the start is dropped.
    public static func make(
        _ excerpt: RepositoryIndex.LinkExcerpt, parser: MarkdownParser, width: Int = width
    ) -> BacklinkContext {
        var units = Array(excerpt.text.utf16)
        var link = excerpt.link.clamped(to: 0..<units.count)
        var dropped = 0
        while dropped < units.count, units[dropped] == 0xFEFF { dropped += 1 }
        if dropped > 0 {
            units.removeFirst(dropped)
            link = max(0, link.lowerBound - dropped)..<max(0, link.upperBound - dropped)
        }

        let source = SourceText(String(decoding: units, as: UTF16.self))
        let tree = parser.parse(source)
        let plan = StylePlanner(hidesHeadingMarkers: true).plan(MarkdownDocument(text: source, tree: tree), tree: tree)
        var removed = [Bool](repeating: false, count: units.count)
        var spaced = [Bool](repeating: false, count: units.count)
        for marker in plan.markers {
            for index in marker.range.location..<min(marker.range.end, units.count) {
                if marker.kind == .tablePipe { spaced[index] = true } else { removed[index] = true }
            }
        }
        let target = UTF16Range(location: link.lowerBound, length: link.count)
        let linkText = plan.links.first { $0.range.intersects(target) }
            .map { $0.textRange.location..<$0.textRange.end } ?? link

        var out: [UInt16] = []
        var map = [Int](repeating: 0, count: units.count + 1)
        for index in units.indices {
            map[index] = out.count
            if removed[index] { continue }
            var unit = units[index]
            if spaced[index] || unit == 0x09 { unit = space }
            if unit == space, out.isEmpty || out.last == space { continue }
            out.append(unit)
        }
        map[units.count] = out.count
        while out.last == space { out.removeLast() }
        let count = out.count
        let lower = min(map[min(linkText.lowerBound, units.count)], count)
        let upper = min(map[min(linkText.upperBound, units.count)], count)

        var start = 0
        var end = count
        if count > width {
            start = max(0, min(lower - lead, count - width))
            end = min(count, start + width)
            if start > 0, let found = out[start..<max(start, min(lower, start + snap))].firstIndex(of: space) {
                start = found + 1
            }
            if end < count, let found = out[min(end, max(upper, end - snap))..<end].lastIndex(of: space) {
                end = found
            }
            if start > 0, start < count, UTF16.isTrailSurrogate(out[start]) { start += 1 }
            if end < count, end > start, UTF16.isTrailSurrogate(out[end]) { end -= 1 }
        }
        while start < end, out[start] == space { start += 1 }
        while end > start, out[end - 1] == space { end -= 1 }

        let prefix: [UInt16] = start > 0 || excerpt.isCutBefore ? Array("…".utf16) : []
        let suffix: [UInt16] = end < count || excerpt.isCutAfter ? Array("…".utf16) : []
        let text = String(decoding: prefix + out[start..<end] + suffix, as: UTF16.self)
        let shownLower = prefix.count + min(max(lower, start), end) - start
        let shownUpper = prefix.count + min(max(upper, start), end) - start
        return BacklinkContext(text: text, underline: shownLower < shownUpper ? shownLower..<shownUpper : nil)
    }
}
