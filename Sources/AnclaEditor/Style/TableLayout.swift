import Foundation

/// Room added on each side of a table cell so that its column lines up.
public struct CellPadding: Equatable, Sendable {
    public let before: Double
    public let after: Double

    public init(before: Double, after: Double) {
        self.before = before
        self.after = after
    }
}

public enum TableLayout {
    /// Padding per row and cell, given the measured width of each cell. A column is as wide as its widest cell; a
    /// column without an alignment is left aligned. Rows keep their own number of cells.
    public static func padding(widths: [[Double]], alignments: [ColumnAlignment]) -> [[CellPadding]] {
        let columns = widths.map(\.count).max() ?? 0
        var columnWidths = [Double](repeating: 0, count: columns)
        for row in widths {
            for (column, width) in row.enumerated() { columnWidths[column] = max(columnWidths[column], width) }
        }
        return widths.map { row in
            row.enumerated().map { column, width in
                let extra = columnWidths[column] - width
                switch column < alignments.count ? alignments[column] : .left {
                case .left: return CellPadding(before: 0, after: extra)
                case .right: return CellPadding(before: extra, after: 0)
                case .center: return CellPadding(before: extra / 2, after: extra / 2)
                }
            }
        }
    }
}
