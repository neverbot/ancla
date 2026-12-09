import Foundation

/// Measures the text of a table's cells, in points.
public protocol TableTextMeasuring {
    /// The height of a cell whose text fits on one line, empty cells included.
    var lineHeight: Double { get }
    /// The width of the cell's longest unbreakable word, and of all of its text on one line.
    func widths(row: Int, column: Int) -> (minimum: Double, maximum: Double)
    /// The height of the cell's text broken into lines at most `width` wide; a word longer than that breaks anywhere.
    func height(row: Int, column: Int, width: Double) -> Double
}

/// Finds characters in a table's cells laid out as the grid draws them.
public protocol TableTextLocating: TableTextMeasuring {
    /// The caret place nearest to `point` in the cell's text broken into lines `width` wide, and the character whose
    /// glyphs hold the point when there is one, as offsets in the cell's text. `point` is measured from the top-left
    /// corner of the text.
    func location(row: Int, column: Int, width: Double, at point: CGPoint) -> (caret: Int, character: Int?)
}

/// Column widths and row heights of a table drawn as a grid, in points.
///
/// A column is at least as wide as its longest word and at most as wide as its longest cell on one line. When every
/// column fits at its widest, the table takes no more; otherwise the room left after every column's words is shared
/// in proportion to how much more each column wants. When even the words do not fit, the room is shared in
/// proportion to them and words break inside their cells. The table never exceeds `available` unless its rules and
/// padding alone do.
///
/// The grid starts with a rule on the left and on top: column `c` starts at `columnLeft(c)`, each column and row is
/// followed by a rule. Widths are whole points; heights are rounded up to whole points.
public struct TableGeometry: Equatable, Sendable {
    public struct Padding: Equatable, Sendable {
        public let horizontal: Double
        public let vertical: Double

        public init(horizontal: Double, vertical: Double) {
            self.horizontal = horizontal
            self.vertical = vertical
        }
    }

    /// Each column's width, padding included, rules excluded.
    public let columnWidths: [Double]
    /// Each row's height, padding included, rules excluded.
    public let rowHeights: [Double]
    /// The height of each cell's text, row after row.
    private let textHeights: [Double]
    /// One line of text.
    public let lineHeight: Double
    public let padding: Padding
    public let rule: Double

    public init(
        rows: Int, columns: Int, available: Double, padding: Padding, rule: Double, measuring: some TableTextMeasuring
    ) {
        self.padding = padding
        self.rule = rule
        let sides = 2 * padding.horizontal
        var minimum = [Double](repeating: sides, count: columns)
        var maximum = [Double](repeating: sides, count: columns)
        var measured: [[(minimum: Double, maximum: Double)]] = []
        measured.reserveCapacity(rows)
        for row in 0..<rows {
            var line: [(minimum: Double, maximum: Double)] = []
            line.reserveCapacity(columns)
            for column in 0..<columns {
                let widths = measuring.widths(row: row, column: column)
                line.append(widths)
                minimum[column] = max(minimum[column], (widths.minimum + sides).rounded(.up))
                maximum[column] = max(maximum[column], (widths.maximum + sides).rounded(.up))
            }
            measured.append(line)
        }
        let room = max(0, available - Double(columns + 1) * rule)
        let wanted = maximum.reduce(0, +)
        let least = minimum.reduce(0, +)
        var widths: [Double]
        if wanted <= room {
            widths = maximum
        } else if least < room {
            let extra = room - least
            let more = wanted - least
            widths = zip(minimum, maximum).map { low, high in (low + extra * (high - low) / more).rounded(.down) }
        } else {
            widths = Self.capped(minimum, to: room)
        }
        widths = widths.map { max($0, 1) }
        columnWidths = widths

        lineHeight = measuring.lineHeight
        var heights: [Double] = []
        var texts = [Double](repeating: measuring.lineHeight, count: rows * columns)
        heights.reserveCapacity(rows)
        for row in 0..<rows {
            var tallest = measuring.lineHeight
            for column in 0..<columns {
                let text = max(1, widths[column] - sides)
                // A cell that fits on one line needs no breaking.
                guard measured[row][column].maximum > text else { continue }
                let height = measuring.height(row: row, column: column, width: text)
                texts[row * columns + column] = height
                tallest = max(tallest, height)
            }
            heights.append((tallest + 2 * padding.vertical).rounded(.up))
        }
        rowHeights = heights
        textHeights = texts
    }

    /// `wanted` with every width above a common cap lowered to it, the cap chosen so the widths fill `room`.
    private static func capped(_ wanted: [Double], to room: Double) -> [Double] {
        var left = room
        var open = wanted.count
        var cap = room
        for width in wanted.sorted() {
            cap = left / Double(open)
            guard width <= cap else { break }
            left -= width
            open -= 1
        }
        return wanted.map { min($0, cap).rounded(.down) }
    }

    /// Rules and columns side by side.
    public var width: Double { columnWidths.reduce(0, +) + Double(columnWidths.count + 1) * rule }

    /// Where column `column` starts, after the rule before it.
    public func columnLeft(_ column: Int) -> Double {
        columnWidths.prefix(column).reduce(0, +) + Double(column + 1) * rule
    }

    /// The column whose cell or preceding rule holds `x`, measured from the table's left edge: a rule between two
    /// columns belongs to the one after it. Points beyond the grid belong to the first or the last column.
    public func column(at x: Double) -> Int {
        var right = rule
        for (column, width) in columnWidths.enumerated() {
            right += width
            if x < right { return column }
            right += rule
        }
        return max(0, columnWidths.count - 1)
    }

    /// The height of the cell's text.
    public func textHeight(row: Int, column: Int) -> Double {
        textHeights[row * columnWidths.count + column]
    }

    /// Whether the cell's text takes more than one line.
    public func wraps(row: Int, column: Int) -> Bool {
        textHeight(row: row, column: column) > lineHeight
    }

    /// Where the text of a cell sits in its row, inside the padding and centred vertically. The row's top rule is at
    /// y 0 and the table's left edge at x 0.
    public func textBox(row: Int, column: Int) -> CGRect {
        let left = columnLeft(column) + padding.horizontal
        let width = max(1, columnWidths[column] - 2 * padding.horizontal)
        let height = textHeight(row: row, column: column)
        let room = rowHeights[row] - 2 * padding.vertical
        let top = rule + padding.vertical + max(0, (room - height) / 2)
        return CGRect(x: left, y: top, width: width, height: height)
    }

    /// Where `point` of row `row` falls in the source: the caret place and the character under the point when there
    /// is one, as offsets from the start of the row's line. The row's top rule is at y 0 and the table's left edge at
    /// x 0; a point outside every cell goes to the nearest one.
    public func source(
        in rows: [[TableCell]], row: Int, at point: CGPoint, locating: some TableTextLocating
    ) -> (caret: Int, character: Int?)? {
        guard row < rows.count, row < rowHeights.count, !columnWidths.isEmpty else { return nil }
        let column = self.column(at: Double(point.x))
        guard column < rows[row].count else { return nil }
        let offsets = rows[row][column].sourceOffsets
        guard let end = offsets.last else { return nil }
        guard offsets.count > 1 else { return (end, nil) }
        let box = textBox(row: row, column: column)
        let found = locating.location(
            row: row, column: column, width: Double(box.width),
            at: CGPoint(x: point.x - box.minX, y: point.y - box.minY))
        let caret = offsets[min(max(found.caret, 0), offsets.count - 1)]
        let character = found.character.flatMap { $0 >= 0 && $0 < offsets.count - 1 ? offsets[$0] : nil }
        return (caret, character)
    }
}
