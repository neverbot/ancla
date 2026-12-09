import AnclaEditor
import AppKit
import CoreText

/// A table drawn as a grid for one width: each cell's text in the theme's body font with its inline styles, and the
/// grid's layout. Built, drawn and searched on the main thread only: its cells' styled texts, lines and layouts are
/// made as they are needed and only those of the cells drawn lately are kept. Layout fragments draw on the main
/// thread, which `drawRow` checks.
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
        text = CellText(rows: key.rows, alignments: key.alignments, theme: theme)
        let em = theme.em
        geometry = TableGeometry(
            rows: key.rows.count, columns: key.alignments.count, available: Double(available),
            padding: TableGeometry.Padding(horizontal: Double((0.6 * em).rounded()), vertical: Double((0.25 * em).rounded())),
            rule: 1, measuring: text)
        text.laidOut(as: geometry)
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

    /// How many cells' styled texts and layouts the table keeps.
    var keptCells: (texts: Int, layouts: Int) { text.kept }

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

/// The cells' text: widths from Core Text lines, and the text of cells that take more than one line laid out by
/// TextKit for measuring, drawing and finding characters alike. Cells on one line are drawn and searched as single
/// Core Text lines. A cell's styled text, line and layout are made when first needed and only those of the cells
/// drawn or searched lately are kept, so a long table holds little more than its cells' plain text.
private final class CellText: TableTextLocating {
    let rows: [[TableCell]]
    let alignments: [ColumnAlignment]
    let lineHeight: Double
    private let style: CellStyle
    /// The grid, once laid out: which cells take more than one line.
    private var geometry: TableGeometry?
    /// The styled texts and lines of the cells drawn or searched lately: more than a screen holds.
    private var texts = RecentValues<Int, NSAttributedString>(limit: 512)
    private var lines = RecentValues<Int, CTLine>(limit: 512)
    /// The layouts of cells that take more than one line, by row and column. Each holds a text layout manager, so
    /// fewer are kept, still more than a screen's rows of wrapped cells.
    private var layouts = RecentValues<Int, CellLayout>(limit: 256)
    /// Words measured once per table: cells repeat them.
    private var words: [NSAttributedString: Double] = [:]

    @MainActor
    init(rows: [[TableCell]], alignments: [ColumnAlignment], theme: ThemeAttributes) {
        self.rows = rows
        self.alignments = alignments
        style = CellStyle(theme: theme)
        let sample = NSAttributedString(string: "X", attributes: theme.base)
        lineHeight = Double(CellLayout(sample, width: 1000).height.rounded(.up))
    }

    private func key(_ row: Int, _ column: Int) -> Int { row * max(alignments.count, 1) + column }

    /// The cell's text with its styles.
    private func text(row: Int, column: Int) -> NSAttributedString {
        if let known = texts[key(row, column)] { return known }
        guard row < rows.count, column < rows[row].count else { return NSAttributedString() }
        let made = style.attributed(rows[row][column], alignment: column < alignments.count ? alignments[column] : .left,
                                    isHeader: row == 0)
        texts.keep(made, for: key(row, column))
        return made
    }

    func widths(row: Int, column: Int) -> (minimum: Double, maximum: Double) {
        let text = text(row: row, column: column)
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
    func laidOut(as geometry: TableGeometry) {
        self.geometry = geometry
        words = [:]
        layouts.keep { key, layout in
            let row = key / max(alignments.count, 1)
            let column = key % max(alignments.count, 1)
            return geometry.wraps(row: row, column: column)
                && layout.width == geometry.textBox(row: row, column: column).width
        }
    }

    private func layout(row: Int, column: Int, width: CGFloat) -> CellLayout {
        if let known = layouts[key(row, column)], known.width == width { return known }
        let made = CellLayout(text(row: row, column: column), width: width)
        layouts.keep(made, for: key(row, column))
        return made
    }

    private func line(row: Int, column: Int) -> CTLine {
        if let known = lines[key(row, column)] { return known }
        let made = CTLineCreateWithAttributedString(text(row: row, column: column))
        lines.keep(made, for: key(row, column))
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
        if geometry?.wraps(row: row, column: column) == true {
            return layout(row: row, column: column, width: CGFloat(width)).location(at: point)
        }
        let line = line(row: row, column: column)
        let x = point.x - lineLeft(row: row, column: column, width: CGFloat(width))
        var caret = CTLineGetStringIndexForPosition(line, CGPoint(x: x, y: 0))
        if caret == kCFNotFound { caret = 0 }
        var under: Int?
        let length = text(row: row, column: column).length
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
        CellLayout(text(row: row, column: column), width: width).lineCount
    }

    func draw(row: Int, column: Int, in box: CGRect, wraps: Bool, context: CGContext) {
        if wraps {
            layout(row: row, column: column, width: box.width).draw(at: box.origin, in: context)
            return
        }
        let text = text(row: row, column: column)
        let left = lineLeft(row: row, column: column, width: box.width)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: true)
        text.draw(at: CGPoint(x: box.minX + left, y: box.minY))
        NSGraphicsContext.restoreGraphicsState()
    }

    /// How many cells' styled texts and layouts are kept.
    var kept: (texts: Int, layouts: Int) { (texts.count, layouts.count) }

    static func width(_ text: NSAttributedString) -> Double {
        guard text.length > 0 else { return 0 }
        return CTLineGetTypographicBounds(CTLineCreateWithAttributedString(text), nil, nil, nil)
    }
}

/// The theme's look of cells' text: fonts, colours, a paragraph style per alignment, and the bold and italic faces
/// of every font a cell can use, found once on the main thread so cells are styled anywhere.
private final class CellStyle: @unchecked Sendable {
    private let bodyFont: NSFont
    private let codeFont: NSFont
    private let ink: NSColor
    private let muted: NSColor
    private let amber: NSColor
    private let code: NSColor
    private let paragraphs: [ColumnAlignment: NSParagraphStyle]
    /// For each font a cell can use, its face with a trait added, as the font manager converts it.
    private let faces: [NSFont: (bold: NSFont, italic: NSFont)]

    @MainActor
    init(theme: ThemeAttributes) {
        bodyFont = theme.bodyFont
        codeFont = theme.codeFont
        ink = theme.ink
        muted = theme.muted
        amber = theme.amber
        code = theme.code
        var paragraphs: [ColumnAlignment: NSParagraphStyle] = [:]
        for alignment in [ColumnAlignment.left, .center, .right] {
            let paragraph = theme.bodyParagraph.mutableCopy() as! NSMutableParagraphStyle
            paragraph.lineBreakMode = .byWordWrapping
            switch alignment {
            case .left: paragraph.alignment = .left
            case .center: paragraph.alignment = .center
            case .right: paragraph.alignment = .right
            }
            paragraphs[alignment] = paragraph
        }
        self.paragraphs = paragraphs
        // Every face reachable from the body and code fonts by adding bold or italic, however often.
        var faces: [NSFont: (bold: NSFont, italic: NSFont)] = [:]
        var pending = [theme.bodyFont, theme.codeFont]
        while let font = pending.popLast() {
            guard faces[font] == nil else { continue }
            let bold = NSFontManager.shared.convert(font, toHaveTrait: .boldFontMask)
            let italic = NSFontManager.shared.convert(font, toHaveTrait: .italicFontMask)
            faces[font] = (bold, italic)
            pending += [bold, italic]
        }
        self.faces = faces
    }

    /// The cell's text with its styles; the header's text is bold throughout, so its columns are measured bold.
    func attributed(_ cell: TableCell, alignment: ColumnAlignment, isHeader: Bool) -> NSAttributedString {
        let text = NSMutableAttributedString(string: cell.text, attributes: [
            .font: bodyFont, .foregroundColor: ink, .paragraphStyle: paragraphs[alignment] ?? NSParagraphStyle.default,
        ])
        let length = text.length
        func each(_ wanted: (TableCell.Style) -> Bool, _ body: (NSRange, TableCell.Style) -> Void) {
            for span in cell.spans where wanted(span.style) && span.range.end <= length { body(span.range.nsRange, span.style) }
        }
        func convert(_ range: NSRange, bold: Bool) {
            text.enumerateAttribute(.font, in: range) { value, part, _ in
                guard let font = value as? NSFont, let face = faces[font] else { return }
                text.addAttribute(.font, value: bold ? face.bold : face.italic, range: part)
            }
        }
        // Fonts first, so the bold and italic faces apply to the code font too.
        each({ $0 == .code }) { range, _ in
            text.addAttributes([.font: codeFont, .backgroundColor: code], range: range)
        }
        each({ $0 == .emphasis || $0 == .strong }) { range, style in convert(range, bold: style == .strong) }
        if isHeader, length > 0 { convert(NSRange(location: 0, length: length), bold: true) }
        each({ $0 == .strikethrough }) { range, _ in
            text.addAttribute(.strikethroughStyle, value: NSUnderlineStyle.single.rawValue, range: range)
        }
        each({ if case .link = $0 { true } else { false } }) { range, style in
            let broken = style == .link(broken: true)
            let pattern: NSUnderlineStyle = broken ? [.single, .patternDot] : .single
            text.addAttributes([.underlineStyle: pattern.rawValue, .underlineColor: broken ? amber : muted], range: range)
        }
        each({ $0 == .muted }) { range, _ in
            text.addAttribute(.foregroundColor, value: muted, range: range)
        }
        return text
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
