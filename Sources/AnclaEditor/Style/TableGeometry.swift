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

        var heights: [Double] = []
        heights.reserveCapacity(rows)
        for row in 0..<rows {
            var tallest = measuring.lineHeight
            for column in 0..<columns {
                let text = max(1, widths[column] - sides)
                // A cell that fits on one line needs no breaking.
                guard measured[row][column].maximum > text else { continue }
                tallest = max(tallest, measuring.height(row: row, column: column, width: text))
            }
            heights.append((tallest + 2 * padding.vertical).rounded(.up))
        }
        rowHeights = heights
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

    /// The column whose cell or following rule holds `x`, measured from the table's left edge; points beyond the
    /// grid belong to the first or the last column.
    public func column(at x: Double) -> Int {
        var right = 0.0
        for (column, width) in columnWidths.enumerated() {
            right += rule + width
            if x < right { return column }
        }
        return max(0, columnWidths.count - 1)
    }
}
