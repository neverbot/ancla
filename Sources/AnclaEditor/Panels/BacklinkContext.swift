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
    /// What stands between the cells of a table row.
    static let cellSeparator = Array(" · ".utf16)

    /// The context of `excerpt`, read as the page shows it off the caret: every marker the style planner finds is
    /// removed, reference links keep only their text, the cells of a table row are joined by `cellSeparator`, runs
    /// of spaces and tabs become one space, and a byte order mark and blanks at the start are dropped.
    public static func make(
        _ excerpt: RepositoryIndex.LinkExcerpt, parser: MarkdownParser, width: Int = width
    ) -> BacklinkContext {
        var units = Array(excerpt.text.utf16)
        var link = excerpt.link.clamped(to: 0..<units.count)
        var others = excerpt.links.map { $0.clamped(to: 0..<units.count) }
        var dropped = 0
        while dropped < units.count, [0xFEFF, space, 0x09].contains(units[dropped]) { dropped += 1 }
        if dropped > 0 {
            units.removeFirst(dropped)
            let shift = { (range: Range<Int>) in max(0, range.lowerBound - dropped)..<max(0, range.upperBound - dropped) }
            link = shift(link)
            others = others.map(shift)
        }

        // A line read alone holds no definitions: each reference link of the line gets one after it, so it parses
        // as the link it is in the note.
        let definitions = (others + [link]).compactMap { referenceLabel(units[$0]) }
            .map { "\n\n" + $0 + ": #" }.joined()
        let source = SourceText(String(decoding: units, as: UTF16.self) + definitions)
        let tree = parser.parse(source)
        let plan = StylePlanner().plan(MarkdownDocument(text: source, tree: tree), tree: tree)
        var removed = [Bool](repeating: false, count: units.count)
        var separates = [Bool](repeating: false, count: units.count)
        for marker in plan.markers where marker.range.location < units.count {
            for index in marker.range.location..<min(marker.range.end, units.count) {
                if marker.kind == .tablePipe { separates[index] = true } else { removed[index] = true }
            }
        }
        if excerpt.isTableRow {
            var backslashes = 0
            for index in units.indices {
                if units[index] == 0x7C, backslashes % 2 == 0, !removed[index] { separates[index] = true }
                backslashes = units[index] == 0x5C ? backslashes + 1 : 0
            }
        }
        let target = UTF16Range(location: link.lowerBound, length: link.count)
        let linkText = plan.links.first { $0.range.intersects(target) }
            .map { $0.textRange.location..<$0.textRange.end } ?? link

        // A separator is written before the next text, so none starts or ends the row.
        var out: [UInt16] = []
        var map = [Int](repeating: 0, count: units.count + 1)
        var isSeparated = false
        for index in units.indices {
            map[index] = out.count
            if removed[index] { continue }
            if separates[index] {
                isSeparated = !out.isEmpty
                continue
            }
            var unit = units[index]
            if unit == 0x09 { unit = space }
            if unit == space {
                if !out.isEmpty, out.last != space { out.append(space) }
                continue
            }
            if isSeparated {
                while out.last == space { out.removeLast() }
                out += cellSeparator
                isSeparated = false
                map[index] = out.count
            }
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

    /// The label to define for the link `markup` when it is a reference link (`[text][label]`, `[label][]`,
    /// `[label]`, or the same as an image); nil for any other link.
    static func referenceLabel(_ markup: ArraySlice<UInt16>) -> String? {
        var text = String(decoding: markup, as: UTF16.self)
        if text.hasPrefix("!") { text.removeFirst() }
        guard text.hasPrefix("["), !text.hasPrefix("[["), text.hasSuffix("]") else { return nil }
        if text.hasSuffix("[]") { text.removeLast(2) }
        guard let open = text.lastIndex(of: "[") else { return nil }
        let label = String(text[open...])
        return label.count > 2 ? label : nil
    }
}
