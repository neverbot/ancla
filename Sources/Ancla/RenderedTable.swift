import AnclaEditor
import AppKit
import CoreText

/// A table drawn as a grid for one width: each cell's text in the theme's body font with its inline styles, and the
/// grid's layout. Built, drawn and searched on the main thread only: its cells' lines and layouts are cached as they
/// are first needed. Layout fragments draw on the main thread, which `drawRow` checks.
final class RenderedTable: @unchecked Sendable {
    /// Space between the grid and the text above and below it.
    static let margin: CGFloat = 6

    let geometry: TableGeometry
    let rows: [[TableCell]]
    let alignments: [ColumnAlignment]
    private let text: CellText
    let fill: NSColor
    let rule: NSColor

    /// What the table was laid out from, to find it again: its cells' hash, the room it had, the theme's generation.
    let contentHash: Int
    /// Unique among the tables made while the app runs: tells a table from a later one at the same address.
    let serial: Int
    @MainActor private static var made = 0
    let available: CGFloat
    let themeGeneration: Int

    @MainActor
    init(
        _ key: TableContent.LayoutKey, hash: Int, available: CGFloat, theme: ThemeAttributes, themeGeneration: Int
    ) {
        contentHash = hash
        Self.made += 1
        serial = Self.made
        self.available = available
        self.themeGeneration = themeGeneration
        rows = key.rows
        alignments = key.alignments
        let built = key.rows.enumerated().map { index, row in
            row.enumerated().map { column, cell in
                Self.attributed(cell, alignment: column < key.alignments.count ? key.alignments[column] : .left,
                                isHeader: index == 0, theme: theme)
            }
        }
        text = CellText(cells: built, alignments: key.alignments, theme: theme)
        let em = theme.em
        geometry = TableGeometry(
            rows: built.count, columns: key.alignments.count, available: Double(available),
            padding: TableGeometry.Padding(horizontal: Double((0.6 * em).rounded()), vertical: Double((0.25 * em).rounded())),
            rule: 1, measuring: text)
        text.forgetUnusedLayouts(keeping: geometry)
        fill = theme.code
        rule = theme.rule
    }

    /// The height drawn for row `row`: the rule above it, the row, and the rule below the last row.
    func blockHeight(_ row: Int) -> CGFloat {
        guard row < geometry.rowHeights.count else { return 0 }
        let last = row == geometry.rowHeights.count - 1
        return CGFloat(geometry.rowHeights[row] + geometry.rule * (last ? 2 : 1))
    }

    var width: CGFloat { CGFloat(geometry.width) }

    @MainActor
    /// The cell's text with its styles; the header's text is bold throughout, so its columns are measured bold.
    static func attributed(
        _ cell: TableCell, alignment: ColumnAlignment, isHeader: Bool = false, theme: ThemeAttributes
    ) -> NSAttributedString {
        let paragraph = theme.bodyParagraph.mutableCopy() as! NSMutableParagraphStyle
        paragraph.lineBreakMode = .byWordWrapping
        switch alignment {
        case .left: paragraph.alignment = .left
        case .center: paragraph.alignment = .center
        case .right: paragraph.alignment = .right
        }
        let text = NSMutableAttributedString(string: cell.text, attributes: [
            .font: theme.bodyFont, .foregroundColor: theme.ink, .paragraphStyle: paragraph,
        ])
        let length = text.length
        func each(_ wanted: (TableCell.Style) -> Bool, _ body: (NSRange, TableCell.Style) -> Void) {
            for span in cell.spans where wanted(span.style) && span.range.end <= length { body(span.range.nsRange, span.style) }
        }
        // Fonts first, so the bold and italic faces apply to the code font too.
        each({ $0 == .code }) { range, _ in
            text.addAttributes([.font: theme.codeFont, .backgroundColor: theme.code], range: range)
        }
        each({ $0 == .emphasis || $0 == .strong }) { range, style in
            let trait: NSFontTraitMask = style == .strong ? .boldFontMask : .italicFontMask
            text.enumerateAttribute(.font, in: range) { value, part, _ in
                guard let font = value as? NSFont else { return }
                text.addAttribute(.font, value: NSFontManager.shared.convert(font, toHaveTrait: trait), range: part)
            }
        }
        if isHeader, length > 0 {
            text.enumerateAttribute(.font, in: NSRange(location: 0, length: length)) { value, part, _ in
                guard let font = value as? NSFont else { return }
                text.addAttribute(.font, value: NSFontManager.shared.convert(font, toHaveTrait: .boldFontMask), range: part)
            }
        }
        each({ $0 == .strikethrough }) { range, _ in
            text.addAttribute(.strikethroughStyle, value: NSUnderlineStyle.single.rawValue, range: range)
        }
        each({ if case .link = $0 { true } else { false } }) { range, style in
            let broken = style == .link(broken: true)
            let pattern: NSUnderlineStyle = broken ? [.single, .patternDot] : .single
            text.addAttributes(
                [.underlineStyle: pattern.rawValue, .underlineColor: broken ? theme.amber : theme.muted], range: range)
        }
        each({ $0 == .muted }) { range, _ in
            text.addAttribute(.foregroundColor, value: theme.muted, range: range)
        }
        return text
    }

    // MARK: Drawing

    /// Draws row `row` with its top-left corner at `origin`, in flipped coordinates: the header in bold on the code
    /// background, the rules around every cell, and the cells' text. Nothing is drawn right of `limit`.
    func drawRow(_ row: Int, at origin: CGPoint, limit: CGFloat, in context: CGContext) {
        dispatchPrecondition(condition: .onQueue(.main))
        guard row < rows.count else { return }
        let height = blockHeight(row)
        let ruleWidth = CGFloat(geometry.rule)
        let block = CGRect(x: origin.x, y: origin.y, width: width, height: height)
        context.saveGState()
        context.clip(to: CGRect(x: origin.x, y: origin.y, width: max(0, min(width, limit - origin.x)), height: height))
        if row == 0 {
            context.setFillColor(fill.cgColor)
            context.fill(block)
        }
        context.setFillColor(rule.cgColor)
        context.fill(CGRect(x: block.minX, y: block.minY, width: block.width, height: ruleWidth))
        if row == rows.count - 1 {
            context.fill(CGRect(x: block.minX, y: block.maxY - ruleWidth, width: block.width, height: ruleWidth))
        }
        for column in 0...geometry.columnWidths.count {
            let x = column < geometry.columnWidths.count
                ? CGFloat(geometry.columnLeft(column)) - ruleWidth : width - ruleWidth
            context.fill(CGRect(x: block.minX + x, y: block.minY, width: ruleWidth, height: block.height))
        }
        for column in geometry.columnWidths.indices where column < rows[row].count && !rows[row][column].text.isEmpty {
            let box = geometry.textBox(row: row, column: column).offsetBy(dx: origin.x, dy: origin.y)
            let cell = CGRect(x: origin.x + CGFloat(geometry.columnLeft(column)), y: origin.y + ruleWidth,
                              width: CGFloat(geometry.columnWidths[column]), height: CGFloat(geometry.rowHeights[row]))
            context.saveGState()
            context.clip(to: cell)
            text.draw(row: row, column: column, in: box, wraps: geometry.wraps(row: row, column: column), context: context)
            context.restoreGState()
        }
        context.restoreGState()
    }

    // MARK: Hit testing

    /// Where a point of row `row` falls in the source: the place for a caret, and the character under the point
    /// when there is one, both as offsets from the start of the row's line. `point` is in the row block, whose
    /// top-left corner is the origin. A point outside every cell goes to the nearest one.
    func source(row: Int, at point: CGPoint) -> (caret: Int, character: Int?)? {
        geometry.source(in: rows, row: row, at: point, locating: text)
    }

    /// The rectangle of the character at `offset` from the start of row `row`'s line, in the row block; nil when no
    /// cell shows it.
    func rect(row: Int, source offset: Int) -> CGRect? {
        guard row < rows.count else { return nil }
        for (column, cell) in rows[row].enumerated() where column < geometry.columnWidths.count {
            guard let index = cell.sourceOffsets.dropLast().firstIndex(of: offset) else { continue }
            let box = geometry.textBox(row: row, column: column)
            guard let local = text.rect(row: row, column: column, index: index, width: box.width,
                                        wraps: geometry.wraps(row: row, column: column))
            else { return nil }
            return local.offsetBy(dx: box.minX, dy: box.minY)
        }
        return nil
    }

    /// Whether every cell laid out on one line also fits one line in the layout that draws wrapped cells.
    func singleLinesAgree() -> Bool {
        for row in rows.indices {
            for column in geometry.columnWidths.indices where column < rows[row].count {
                guard !geometry.wraps(row: row, column: column), !rows[row][column].text.isEmpty else { continue }
                let width = geometry.textBox(row: row, column: column).width
                if text.lineCount(row: row, column: column, width: width) != 1 { return false }
            }
        }
        return true
    }
}

/// The cells' text: widths from Core Text lines, and the text of cells that take more than one line laid out once
/// by TextKit for measuring, drawing and finding characters alike. Cells on one line are drawn and searched as
/// single Core Text lines.
private final class CellText: TableTextLocating {
    let cells: [[NSAttributedString]]
    let alignments: [ColumnAlignment]
    let lineHeight: Double
    /// Cells on one line, as Core Text lays them out: those drawn or searched lately, at most `lineLimit` of them.
    private var lines: [Int: CTLine] = [:]
    private static let lineLimit = 512
    /// The layouts of cells that take more than one line, by row and column.
    private var layouts: [Int: CellLayout] = [:]
    /// Words measured once per table: cells repeat them.
    private var words: [NSAttributedString: Double] = [:]

    @MainActor
    init(cells: [[NSAttributedString]], alignments: [ColumnAlignment], theme: ThemeAttributes) {
        self.cells = cells
        self.alignments = alignments
        let sample = NSAttributedString(string: "X", attributes: theme.base)
        lineHeight = Double(CellLayout(sample, width: 1000).height.rounded(.up))
    }

    private func key(_ row: Int, _ column: Int) -> Int { row * max(alignments.count, 1) + column }

    func widths(row: Int, column: Int) -> (minimum: Double, maximum: Double) {
        let text = cells[row][column]
        let maximum = Self.width(text)
        var minimum = 0.0
        let string = text.string as NSString
        var start: Int?
        for index in 0...string.length {
            let blank = index == string.length || [32, 9].contains(string.character(at: index))
            if blank, let first = start {
                let word = text.attributedSubstring(from: NSRange(location: first, length: index - first))
                let width = words[word] ?? Self.width(word)
                words[word] = width
                minimum = max(minimum, width)
                start = nil
            } else if !blank, start == nil {
                start = index
            }
        }
        return (min(minimum, maximum), maximum)
    }

    func height(row: Int, column: Int, width: Double) -> Double {
        Double(layout(row: row, column: column, width: CGFloat(width)).height.rounded(.up))
    }

    /// Words are no longer needed once the grid is laid out, nor layouts made for widths the grid did not keep.
    func forgetUnusedLayouts(keeping geometry: TableGeometry) {
        words = [:]
        layouts = layouts.filter { key, layout in
            let row = key / max(alignments.count, 1)
            let column = key % max(alignments.count, 1)
            return geometry.wraps(row: row, column: column)
                && layout.width == geometry.textBox(row: row, column: column).width
        }
    }

    private func layout(row: Int, column: Int, width: CGFloat) -> CellLayout {
        if let known = layouts[key(row, column)], known.width == width { return known }
        let made = CellLayout(cells[row][column], width: width)
        layouts[key(row, column)] = made
        return made
    }

    private func line(row: Int, column: Int) -> CTLine {
        if let known = lines[key(row, column)] { return known }
        let made = CTLineCreateWithAttributedString(cells[row][column])
        // Lines are cheap to make again: the cache only spares the rows on the screen being redrawn.
        if lines.count >= Self.lineLimit { lines.removeAll(keepingCapacity: true) }
        lines[key(row, column)] = made
        return made
    }

    /// Where a single line starts in a box `width` wide, by its column's alignment.
    private func lineLeft(row: Int, column: Int, width: CGFloat) -> CGFloat {
        let free = max(0, width - CGFloat(CTLineGetTypographicBounds(line(row: row, column: column), nil, nil, nil)))
        switch column < alignments.count ? alignments[column] : .left {
        case .left: return 0
        case .center: return (free / 2).rounded()
        case .right: return free
        }
    }

    func location(row: Int, column: Int, width: Double, at point: CGPoint) -> (caret: Int, character: Int?) {
        if let layout = layouts[key(row, column)], layout.width == CGFloat(width) {
            return layout.location(at: point)
        }
        let line = line(row: row, column: column)
        let x = point.x - lineLeft(row: row, column: column, width: CGFloat(width))
        var caret = CTLineGetStringIndexForPosition(line, CGPoint(x: x, y: 0))
        if caret == kCFNotFound { caret = 0 }
        var under: Int?
        let length = cells[row][column].length
        for candidate in [caret - 1, caret] where candidate >= 0 && candidate < length {
            let start = CTLineGetOffsetForStringIndex(line, candidate, nil)
            let end = CTLineGetOffsetForStringIndex(line, candidate + 1, nil)
            if x >= min(start, end), x <= max(start, end) { under = candidate }
        }
        return (caret, under)
    }

    func rect(row: Int, column: Int, index: Int, width: CGFloat, wraps: Bool) -> CGRect? {
        if wraps { return layout(row: row, column: column, width: width).rect(of: index) }
        let line = line(row: row, column: column)
        let left = lineLeft(row: row, column: column, width: width)
        let start = CTLineGetOffsetForStringIndex(line, index, nil)
        let end = CTLineGetOffsetForStringIndex(line, index + 1, nil)
        return CGRect(x: left + start, y: 0, width: max(end - start, 1), height: CGFloat(lineHeight))
    }

    func lineCount(row: Int, column: Int, width: CGFloat) -> Int {
        CellLayout(cells[row][column], width: width).lineCount
    }

    func draw(row: Int, column: Int, in box: CGRect, wraps: Bool, context: CGContext) {
        if wraps {
            layout(row: row, column: column, width: box.width).draw(at: box.origin, in: context)
            return
        }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: true)
        cells[row][column].draw(at: CGPoint(x: box.minX + lineLeft(row: row, column: column, width: box.width), y: box.minY))
        NSGraphicsContext.restoreGraphicsState()
    }

    static func width(_ text: NSAttributedString) -> Double {
        guard text.length > 0 else { return 0 }
        return CTLineGetTypographicBounds(CTLineCreateWithAttributedString(text), nil, nil, nil)
    }
}

/// One cell's text laid out by TextKit in a box of a fixed width, with no padding.
private final class CellLayout {
    let width: CGFloat
    private let storage = NSTextContentStorage()
    private let manager = NSTextLayoutManager()

    init(_ text: NSAttributedString, width: CGFloat) {
        self.width = width
        let container = NSTextContainer(size: CGSize(width: width, height: CGFloat.greatestFiniteMagnitude))
        container.lineFragmentPadding = 0
        manager.textContainer = container
        storage.addTextLayoutManager(manager)
        storage.attributedString = text
        manager.ensureLayout(for: manager.documentRange)
    }

    var height: CGFloat { manager.usageBoundsForTextContainer.height }

    private var fragments: [NSTextLayoutFragment] {
        var found: [NSTextLayoutFragment] = []
        manager.enumerateTextLayoutFragments(from: manager.documentRange.location, options: [.ensuresLayout]) {
            found.append($0)
            return true
        }
        return found
    }

    var lineCount: Int { fragments.reduce(0) { $0 + $1.textLineFragments.count } }

    func draw(at origin: CGPoint, in context: CGContext) {
        for fragment in fragments {
            let frame = fragment.layoutFragmentFrame
            fragment.draw(at: CGPoint(x: origin.x + frame.minX, y: origin.y + frame.minY), in: context)
        }
    }

    /// The offset of the paragraph that `fragment` lays out, in the cell's text.
    private func start(of fragment: NSTextLayoutFragment) -> Int {
        guard let location = fragment.textElement?.elementRange?.location else { return 0 }
        return storage.offset(from: storage.documentRange.location, to: location)
    }

    func location(at point: CGPoint) -> (caret: Int, character: Int?) {
        let all = fragments
        guard let fragment = all.first(where: { point.y < $0.layoutFragmentFrame.maxY }) ?? all.last else {
            return (0, nil)
        }
        let frame = fragment.layoutFragmentFrame
        let lines = fragment.textLineFragments
        let y = point.y - frame.minY
        guard let line = lines.first(where: { y < $0.typographicBounds.maxY }) ?? lines.last else { return (0, nil) }
        let bounds = line.typographicBounds
        let local = CGPoint(x: point.x - frame.minX - bounds.minX, y: y - bounds.minY)
        let base = start(of: fragment)
        let range = line.characterRange
        var caret = line.characterIndex(for: local)
        // Past the end of a line that breaks at a blank, the caret goes before the blank.
        let text = storage.attributedString?.string as NSString?
        var end = NSMaxRange(range)
        while end > range.location, let text, [32, 9, 10].contains(text.character(at: base + end - 1)) { end -= 1 }
        caret = min(max(caret, range.location), end)
        var under: Int?
        for candidate in [caret - 1, caret] where candidate >= range.location && candidate < end {
            let x0 = line.locationForCharacter(at: candidate).x
            let x1 = line.locationForCharacter(at: candidate + 1).x
            if local.x >= min(x0, x1), local.x <= max(x0, x1) { under = candidate }
        }
        return (base + caret, under.map { base + $0 })
    }

    func rect(of index: Int) -> CGRect? {
        for fragment in fragments {
            let base = start(of: fragment)
            for line in fragment.textLineFragments {
                let range = line.characterRange
                guard index >= base + range.location, index < base + NSMaxRange(range) else { continue }
                let local = index - base
                let frame = fragment.layoutFragmentFrame
                let bounds = line.typographicBounds
                let x0 = line.locationForCharacter(at: local).x
                let x1 = line.locationForCharacter(at: local + 1).x
                return CGRect(x: frame.minX + bounds.minX + min(x0, x1), y: frame.minY + bounds.minY,
                              width: max(abs(x1 - x0), 1), height: bounds.height)
            }
        }
        return nil
    }
}
