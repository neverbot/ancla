import Foundation

/// The text a table cell shows when the table is drawn as a grid: its source without the blanks around it and
/// without its markup (emphasis and code delimiters, link destinations, the backslash of an escape).
public struct TableCell: Hashable, Sendable {
    public enum Style: Hashable, Sendable {
        case emphasis, strong, strikethrough, code
        case link(broken: Bool)
        /// Markup that the rest of the page shows dimmed.
        case muted
    }

    public struct Span: Hashable, Sendable {
        /// In `text`.
        public let range: UTF16Range
        public let style: Style
    }

    public let text: String
    public let spans: [Span]
    /// For each UTF-16 offset of `text`, and for its end, the offset of that character in the source counted from
    /// the start of the row's line.
    public let sourceOffsets: SourceOffsets
}

/// Offsets that mostly count up by one, as a cell's characters do in its source: kept as the first offset and the
/// places where the count jumps, so a cell whose characters all follow each other allocates nothing.
public struct SourceOffsets: RandomAccessCollection, Hashable, Sendable {
    /// From index `index` on, offsets count up from `offset`.
    private struct Jump: Hashable, Sendable {
        let index: Int
        let offset: Int
    }

    private let first: Int
    private let jumps: [Jump]
    public let endIndex: Int
    public var startIndex: Int { 0 }

    public init(_ offsets: [Int]) {
        first = offsets.first ?? 0
        endIndex = offsets.count
        var jumps: [Jump] = []
        for index in offsets.indices.dropFirst() where offsets[index] != offsets[index - 1] + 1 {
            jumps.append(Jump(index: index, offset: offsets[index]))
        }
        self.jumps = jumps
    }

    public subscript(position: Int) -> Int {
        precondition(position >= 0 && position < endIndex, "offset index out of range")
        // The last jump at or before `position`.
        var low = 0
        var high = jumps.count
        while low < high {
            let middle = (low + high) / 2
            if jumps[middle].index <= position { low = middle + 1 } else { high = middle }
        }
        guard low > 0 else { return first + position }
        let jump = jumps[low - 1]
        return jump.offset + position - jump.index
    }
}

/// A table's cells as the grid shows them: one row per header or body row, each with one cell per column of the
/// header. Missing cells are empty and cells past the header's columns are left out.
public struct TableContent: Sendable {
    /// Everything the grid's layout depends on; equal for equal tables wherever they sit in the note.
    public struct LayoutKey: Hashable, Sendable {
        public let alignments: [ColumnAlignment]
        public let rows: [[TableCell]]
    }

    public let layoutKey: LayoutKey
    /// Where each row's line starts in the text.
    public let rowLines: [Int]

    public var alignments: [ColumnAlignment] { layoutKey.alignments }
    public var rows: [[TableCell]] { layoutKey.rows }

    /// Reads `table` of `plan` from `text`, the plan's text. `isBroken` says whether link `i` of the plan is broken.
    public init(_ table: PlannedTable, plan: StylePlan, text: NSString, isBroken: (Int) -> Bool) {
        let columns = max(table.cells.first?.count ?? 0, 1)
        let alignments = (0..<columns).map { $0 < table.alignments.count ? table.alignments[$0] : ColumnAlignment.left }
        let markers = Self.markers(in: table.range, of: plan)
        var styled: [(range: UTF16Range, style: TableCell.Style)] = []
        for run in plan.runs where run.range.location >= table.range.location && run.range.end <= table.range.end {
            switch run.role {
            case .emphasis: styled.append((run.range, .emphasis))
            case .strong: styled.append((run.range, .strong))
            case .strikethrough: styled.append((run.range, .strikethrough))
            case .codeSpan: styled.append((run.range, .code))
            case .link(let index): styled.append((run.range, .link(broken: isBroken(index))))
            default: break
            }
        }
        var rows: [[TableCell]] = []
        var lines: [Int] = []
        rows.reserveCapacity(table.cells.count)
        for (index, cells) in table.cells.enumerated() {
            let start = index < table.rows.count ? table.rows[index].location : cells.first?.location ?? 0
            let line = text.lineRange(for: NSRange(location: min(start, text.length), length: 0)).location
            let rowEnd = index < table.rows.count ? table.rows[index].end : cells.last?.end ?? start
            lines.append(line)
            rows.append((0..<columns).map { column in
                guard column < cells.count else {
                    return TableCell(text: "", spans: [], sourceOffsets: SourceOffsets([max(rowEnd - line, 0)]))
                }
                return Self.cell(cells[column], line: line, text: text, markers: markers, styled: styled)
            })
        }
        layoutKey = LayoutKey(alignments: alignments, rows: rows)
        rowLines = lines
    }

    /// The markers starting inside `range`; the plan keeps them sorted by location.
    private static func markers(in range: UTF16Range, of plan: StylePlan) -> ArraySlice<Marker> {
        let markers = plan.markers
        var low = 0
        var high = markers.count
        while low < high {
            let middle = (low + high) / 2
            if markers[middle].range.location < range.location { low = middle + 1 } else { high = middle }
        }
        var end = low
        while end < markers.count, markers[end].range.location < range.end { end += 1 }
        return markers[low..<end]
    }

    /// The elements of `sorted`, ordered by `location`, whose location lies in `bounds`.
    private static func starting<Element>(
        in bounds: Range<Int>, _ sorted: ArraySlice<Element>, at location: (Element) -> Int
    ) -> ArraySlice<Element> {
        var low = sorted.startIndex
        var high = sorted.endIndex
        while low < high {
            let middle = (low + high) / 2
            if location(sorted[middle]) < bounds.lowerBound { low = middle + 1 } else { high = middle }
        }
        var end = low
        while end < sorted.endIndex, location(sorted[end]) < bounds.upperBound { end += 1 }
        return sorted[low..<end]
    }

    /// Markup the grid hides although the page dims it: the delimiters of emphasis, strikethrough and code spans,
    /// and the backslash of an escape. Cells then read as the formatted text alone, with their styles kept.
    private static func hidesInGrid(_ marker: Marker) -> Bool {
        switch marker.kind {
        case .emphasis, .code, .escape: true
        default: false
        }
    }

    private static func cell(
        _ range: UTF16Range, line: Int, text: NSString, markers: ArraySlice<Marker>,
        styled: [(range: UTF16Range, style: TableCell.Style)]
    ) -> TableCell {
        let end = min(range.end, text.length)
        let inCell = Self.starting(in: range.location..<max(end, range.location), markers, at: { $0.range.location })
        var shown = [Bool](repeating: true, count: max(end - range.location, 0))
        var muted: [UTF16Range] = []
        let pipe = unichar(UInt8(ascii: "|"))
        for marker in inCell {
            if marker.offCaret == .hidden || Self.hidesInGrid(marker) {
                for location in marker.range.location..<min(marker.range.end, end) { shown[location - range.location] = false }
            } else if marker.offCaret == .dimmed {
                muted.append(marker.range)
            }
        }
        // Inside a code span the backslash of `\|` is not an escape the parser saw, but the table hides it as well.
        let backslash = unichar(UInt8(ascii: "\\"))
        let codeSpans = Self.starting(in: range.location..<max(end, range.location), styled[...], at: { $0.range.location })
        for (code, style) in codeSpans where style == .code {
            for location in code.location..<min(code.end, end) - 1
            where text.character(at: location) == backslash && text.character(at: location + 1) == pipe {
                shown[location - range.location] = false
            }
        }
        var units: [unichar] = []
        var offsets: [Int] = []
        for location in range.location..<max(end, range.location) where shown[location - range.location] {
            units.append(text.character(at: location))
            offsets.append(location)
        }
        // Blanks around the text are not part of it.
        let blank: (unichar) -> Bool = { $0 == 32 || $0 == 9 }
        var first = 0
        var last = units.count
        while first < last, blank(units[first]) { first += 1 }
        while last > first, blank(units[last - 1]) { last -= 1 }
        let kept = Array(units[first..<last])
        var sources = Array(offsets[first..<last])
        let endSource = last > first ? sources[sources.count - 1] + 1 : (first < offsets.count ? offsets[first] : range.location)
        sources.append(endSource)

        /// The first shown character whose source is at or after `location`.
        func display(_ location: Int) -> Int {
            var low = 0
            var high = kept.count
            while low < high {
                let middle = (low + high) / 2
                if sources[middle] < location { low = middle + 1 } else { high = middle }
            }
            return low
        }
        var spans: [TableCell.Span] = []
        for (source, style) in Self.starting(in: range.location..<max(end, range.location), styled[...], at: { $0.range.location }) {
            let lower = display(source.location)
            let upper = display(source.end)
            if upper > lower { spans.append(TableCell.Span(range: UTF16Range(location: lower, length: upper - lower), style: style)) }
        }
        for source in muted {
            let lower = display(source.location)
            let upper = display(source.end)
            if upper > lower { spans.append(TableCell.Span(range: UTF16Range(location: lower, length: upper - lower), style: .muted)) }
        }
        return TableCell(
            text: String(utf16CodeUnits: kept, count: kept.count), spans: spans,
            sourceOffsets: SourceOffsets(sources.map { $0 - line }))
    }
}
