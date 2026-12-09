import AnclaEditor
import AppKit

/// The tables a text view draws as grids, offered to assistive apps as tables: rows of cells holding the cells'
/// text without markup, each placed where the grid draws it. Elements are made when an assistive app asks for them
/// and kept while their table is drawn, so the same table answers with the same elements.
@MainActor
final class TableAccessibility {
    private unowned let textView: NSTextView
    private var tables: [AccessibleTable] = []

    init(textView: NSTextView) {
        self.textView = textView
    }

    /// One element per table drawn as a grid, in the order of the text.
    func elements() -> [AccessibleTable] {
        guard let storage = textView.textStorage else { return [] }
        var found: [(table: RenderedTable, lines: [Int])] = []
        storage.enumerateAttribute(.anclaBlock, in: NSRange(location: 0, length: storage.length)) { value, range, _ in
            guard let decoration = value as? TableRowDecoration, let table = decoration.table else { return }
            if decoration.row == 0 || found.last?.table !== table {
                found.append((table, []))
            }
            // A row's decoration covers its whole line, so the run starts at the line.
            found[found.count - 1].lines.append(range.location)
        }
        tables = found.map { table, lines in
            let element = tables.first { $0.table === table } ?? AccessibleTable(table: table, place: self)
            element.rowLines = lines
            return element
        }
        return tables
    }

    /// The cell's text element under `point`, in the text view's coordinates; nil when no grid is drawn there.
    func element(at point: NSPoint) -> AccessibleCellText? {
        guard let layout = textView.textLayoutManager, let content = layout.textContentManager else { return nil }
        let origin = textView.textContainerOrigin
        let inContainer = CGPoint(x: point.x - origin.x, y: point.y - origin.y)
        guard let fragment = layout.textLayoutFragment(for: inContainer) as? BlockLayoutFragment,
              let rowRect = fragment.tableRowRect, let start = fragment.textElement?.elementRange?.location,
              let storage = textView.textStorage
        else { return nil }
        let line = content.offset(from: content.documentRange.location, to: start)
        guard line < storage.length,
              let decoration = storage.attribute(.anclaBlock, at: line, effectiveRange: nil) as? TableRowDecoration,
              let table = decoration.table
        else { return nil }
        let frame = fragment.layoutFragmentFrame
        let x = inContainer.x - frame.minX - rowRect.minX
        let y = inContainer.y - frame.minY
        guard x >= 0, x < rowRect.width, y >= rowRect.minY, y < rowRect.maxY else { return nil }
        let column = table.geometry.column(at: Double(x))
        guard let element = elements().first(where: { $0.table === table }),
              decoration.row < element.rows.count,
              let cell = element.rows[decoration.row].cells.first(where: { $0.column == column })
        else { return nil }
        return cell.text
    }

    /// The block of row `row` of `table`, drawn on the line starting at `line`, rule above it included, in the text
    /// view's coordinates; nil when that row is not drawn there.
    func rowRect(_ table: RenderedTable, line: Int, row: Int) -> NSRect? {
        guard let layout = textView.textLayoutManager, let content = layout.textContentManager,
              let storage = textView.textStorage, line < storage.length,
              let decoration = storage.attribute(.anclaBlock, at: line, effectiveRange: nil) as? TableRowDecoration,
              decoration.table === table, decoration.row == row,
              let location = content.location(content.documentRange.location, offsetBy: line),
              let fragment = layout.textLayoutFragment(for: location) as? BlockLayoutFragment,
              let rect = fragment.tableRowRect
        else { return nil }
        let frame = fragment.layoutFragmentFrame
        let origin = textView.textContainerOrigin
        return rect.offsetBy(dx: frame.minX + origin.x, dy: frame.minY + origin.y)
    }

    /// `rect`, in the text view's coordinates, on the screen.
    func screenRect(_ rect: NSRect) -> NSRect {
        NSAccessibility.screenRect(fromView: textView, rect: rect)
    }

    /// The text's range laid out for the page on screen, as offsets.
    var viewport: Range<Int>? {
        guard let layout = textView.textLayoutManager, let content = layout.textContentManager,
              let range = layout.textViewportLayoutController.viewportRange
        else { return nil }
        let start = content.offset(from: content.documentRange.location, to: range.location)
        let end = content.offset(from: content.documentRange.location, to: range.endLocation)
        return start..<max(start, end)
    }

    var parent: NSTextView { textView }
}

// Assistive apps ask the text view and the elements below for their attributes on the main thread, which is the
// only place they are made, read and changed; whatever reads the text view goes through `MainActor.assumeIsolated`.

/// A table drawn as a grid, its header the first row.
final class AccessibleTable: NSAccessibilityElement, @unchecked Sendable {
    let table: RenderedTable
    /// Held weakly, as every element holds what holds it: assistive apps may keep an element after its text view or
    /// table is gone.
    private weak var place: TableAccessibility?
    /// Where each row's line starts in the text.
    fileprivate(set) var rowLines: [Int] = [] {
        didSet { if rowLines != oldValue { madeRows = nil } }
    }
    private var madeRows: [AccessibleTableRow]?

    @MainActor
    fileprivate init(table: RenderedTable, place: TableAccessibility) {
        self.table = table
        self.place = place
        super.init()
        setAccessibilityElement(true)
        setAccessibilityRole(.table)
        setAccessibilityParent(place.parent)
    }

    var rows: [AccessibleTableRow] {
        if let madeRows { return madeRows }
        let made = rowLines.indices.map { AccessibleTableRow(row: $0, of: self) }
        madeRows = made
        return made
    }

    /// The block of row `row`, rule above it included, on the screen; nil when that row is not drawn.
    fileprivate func rowRect(_ row: Int) -> NSRect? {
        guard row >= 0, row < rowLines.count, let place else { return nil }
        let table = table
        let line = rowLines[row]
        return MainActor.assumeIsolated { place.rowRect(table, line: line, row: row).map { place.screenRect($0) } }
    }

    override func accessibilityChildren() -> [Any]? { rows }
    override func accessibilityRows() -> [Any]? { rows }
    override func accessibilityRowCount() -> Int { rowLines.count }
    override func accessibilityColumnCount() -> Int { table.geometry.columnWidths.count }

    override func accessibilityVisibleRows() -> [Any]? {
        guard let place, let viewport = MainActor.assumeIsolated({ place.viewport }) else { return [] }
        return rows.filter { viewport.contains(rowLines[$0.row]) }
    }

    override func accessibilityColumnHeaderUIElements() -> [Any]? {
        rows.first?.cells
    }

    override func accessibilityFrame() -> NSRect {
        guard let first = rowRect(0), let last = rowRect(rowLines.count - 1) else { return .zero }
        return first.union(last)
    }
}

/// One row of a drawn table.
final class AccessibleTableRow: NSAccessibilityElement, @unchecked Sendable {
    let row: Int
    fileprivate weak var grid: AccessibleTable?
    private var madeCells: [AccessibleTableCell]?

    fileprivate init(row: Int, of grid: AccessibleTable) {
        self.row = row
        self.grid = grid
        super.init()
        setAccessibilityElement(true)
        setAccessibilityRole(.row)
        setAccessibilityParent(grid)
        setAccessibilityIndex(row)
    }

    var cells: [AccessibleTableCell] {
        if let madeCells { return madeCells }
        guard let table = grid?.table else { return [] }
        let cells = row < table.rows.count ? table.rows[row] : []
        let made = (0..<min(table.geometry.columnWidths.count, cells.count)).map { column in
            AccessibleTableCell(row: row, column: column, text: cells[column].text, of: self)
        }
        madeCells = made
        return made
    }

    override func accessibilityChildren() -> [Any]? { cells }

    override func accessibilityFrame() -> NSRect { grid?.rowRect(row) ?? .zero }
}

/// One cell of a drawn table, holding its text.
final class AccessibleTableCell: NSAccessibilityElement, @unchecked Sendable {
    let row: Int
    let column: Int
    fileprivate weak var owner: AccessibleTableRow?
    /// The cell's text as one static text element.
    private(set) var text: AccessibleCellText!

    fileprivate init(row: Int, column: Int, text: String, of owner: AccessibleTableRow) {
        self.row = row
        self.column = column
        self.owner = owner
        super.init()
        setAccessibilityElement(true)
        setAccessibilityRole(.cell)
        setAccessibilityParent(owner)
        setAccessibilityRowIndexRange(NSRange(location: row, length: 1))
        setAccessibilityColumnIndexRange(NSRange(location: column, length: 1))
        self.text = AccessibleCellText(text, of: self)
    }

    override func accessibilityChildren() -> [Any]? { [text as Any] }

    override func accessibilityColumnHeaderUIElements() -> [Any]? {
        guard row > 0, let header = owner?.grid?.rows.first, column < header.cells.count else { return nil }
        return [header.cells[column]]
    }

    /// The cell, rules excluded, on the screen.
    override func accessibilityFrame() -> NSRect {
        guard let grid = owner?.grid, let block = grid.rowRect(row) else { return .zero }
        let geometry = grid.table.geometry
        guard column < geometry.columnWidths.count, row < geometry.rowHeights.count else { return .zero }
        // Screen coordinates rise upwards: the rule above the row is at the top of its block, the highest y.
        let height = geometry.rowHeights[row]
        return NSRect(x: block.minX + geometry.columnLeft(column), y: block.maxY - geometry.rule - height,
                      width: geometry.columnWidths[column], height: height)
    }
}

/// The text of a drawn table's cell.
final class AccessibleCellText: NSAccessibilityElement, @unchecked Sendable {
    fileprivate weak var cell: AccessibleTableCell?

    fileprivate init(_ value: String, of cell: AccessibleTableCell) {
        self.cell = cell
        super.init()
        setAccessibilityElement(true)
        setAccessibilityRole(.staticText)
        setAccessibilityParent(cell)
        setAccessibilityValue(value)
    }

    override func accessibilityFrame() -> NSRect { cell?.accessibilityFrame() ?? .zero }
}
