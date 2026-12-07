import AnclaEditor
import AppKit
import CoreText

/// A table drawn as a grid for one width: each cell's text in the theme's body font with its inline styles, and the
/// grid's layout. Built on the main thread and never changed, so layout fragments may draw it from any thread.
final class RenderedTable: @unchecked Sendable {
    /// Space between the grid and the text above and below it.
    static let margin: CGFloat = 6

    let geometry: TableGeometry
    let rows: [[TableCell]]
    private let cells: [[NSAttributedString]]
    private let widths: [[(minimum: Double, maximum: Double)]]
    private let lineHeight: CGFloat
    let fill: NSColor
    let rule: NSColor

    @MainActor
    init(_ key: TableContent.LayoutKey, available: CGFloat, theme: ThemeAttributes) {
        rows = key.rows
        let built = key.rows.map { row in
            row.enumerated().map { column, cell in
                Self.attributed(cell, alignment: column < key.alignments.count ? key.alignments[column] : .left,
                                theme: theme)
            }
        }
        cells = built
        let measure = Measure(cells: built, lineHeight: Self.lineHeight(theme))
        lineHeight = measure.lineHeight
        let em = theme.em
        geometry = TableGeometry(
            rows: built.count, columns: key.alignments.count, available: Double(available),
            padding: TableGeometry.Padding(horizontal: Double((0.6 * em).rounded()), vertical: Double((0.25 * em).rounded())),
            rule: 1, measuring: measure)
        widths = measure.measured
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

    // MARK: Text

    /// One line of body text, as string drawing lays it out.
    @MainActor
    private static func lineHeight(_ theme: ThemeAttributes) -> CGFloat {
        let sample = NSAttributedString(string: "X", attributes: theme.base)
        return sample.boundingRect(
            with: NSSize(width: 1000, height: CGFloat.greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin, .usesFontLeading]
        ).height.rounded(.up)
    }

    @MainActor
    static func attributed(_ cell: TableCell, alignment: ColumnAlignment, theme: ThemeAttributes) -> NSAttributedString {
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

    /// Widths from Core Text lines, heights from string drawing, which draws the cells.
    private final class Measure: TableTextMeasuring {
        let cells: [[NSAttributedString]]
        let lineHeight: Double
        var measured: [[(minimum: Double, maximum: Double)]] = []
        /// Words measured once per table: cells repeat them.
        private var words: [NSAttributedString: Double] = [:]

        init(cells: [[NSAttributedString]], lineHeight: CGFloat) {
            self.cells = cells
            self.lineHeight = Double(lineHeight)
            measured = cells.map { row in row.map { _ in (0, 0) } }
        }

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
            let result = (min(minimum, maximum), maximum)
            measured[row][column] = result
            return result
        }

        func height(row: Int, column: Int, width: Double) -> Double {
            Double(cells[row][column].boundingRect(
                with: NSSize(width: width, height: CGFloat.greatestFiniteMagnitude),
                options: [.usesLineFragmentOrigin, .usesFontLeading]
            ).height)
        }

        static func width(_ text: NSAttributedString) -> Double {
            guard text.length > 0 else { return 0 }
            let line = CTLineCreateWithAttributedString(text)
            return CTLineGetTypographicBounds(line, nil, nil, nil)
        }
    }

    // MARK: Drawing

    /// The rectangle of the text of cell (`row`, `column`) in a row block whose top-left corner is the origin:
    /// inside its padding, centred vertically.
    private func textRect(row: Int, column: Int) -> CGRect {
        let padding = geometry.padding
        let left = CGFloat(geometry.columnLeft(column) + padding.horizontal)
        let width = max(1, CGFloat(geometry.columnWidths[column] - 2 * padding.horizontal))
        let rowHeight = CGFloat(geometry.rowHeights[row] - 2 * padding.vertical)
        let height = textHeight(row: row, column: column, width: width)
        let top = CGFloat(geometry.rule + padding.vertical) + max(0, (rowHeight - height) / 2)
        return CGRect(x: left, y: top.rounded(), width: width, height: height)
    }

    private func textHeight(row: Int, column: Int, width: CGFloat) -> CGFloat {
        guard row < widths.count, column < widths[row].count, widths[row][column].maximum > Double(width) else {
            return lineHeight
        }
        return cells[row][column].boundingRect(
            with: NSSize(width: width, height: CGFloat.greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin, .usesFontLeading]
        ).height.rounded(.up)
    }

    /// Draws row `row` with its top-left corner at `origin`, in flipped coordinates: the header on the code
    /// background, the rules around every cell, and the cells' text. Nothing is drawn right of `limit`.
    func drawRow(_ row: Int, at origin: CGPoint, limit: CGFloat, in context: CGContext) {
        guard row < cells.count else { return }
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
        if row == cells.count - 1 {
            context.fill(CGRect(x: block.minX, y: block.maxY - ruleWidth, width: block.width, height: ruleWidth))
        }
        for column in 0...geometry.columnWidths.count {
            let x = column < geometry.columnWidths.count
                ? CGFloat(geometry.columnLeft(column)) - ruleWidth : width - ruleWidth
            context.fill(CGRect(x: block.minX + x, y: block.minY, width: ruleWidth, height: block.height))
        }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: true)
        for (column, text) in cells[row].enumerated() where text.length > 0 && column < geometry.columnWidths.count {
            let rect = textRect(row: row, column: column).offsetBy(dx: origin.x, dy: origin.y)
            let cell = CGRect(x: origin.x + CGFloat(geometry.columnLeft(column)), y: origin.y + ruleWidth,
                              width: CGFloat(geometry.columnWidths[column]), height: CGFloat(geometry.rowHeights[row]))
            context.saveGState()
            context.clip(to: cell)
            text.draw(with: rect, options: [.usesLineFragmentOrigin, .usesFontLeading], context: nil)
            context.restoreGState()
        }
        NSGraphicsContext.restoreGraphicsState()
        context.restoreGState()
    }

    // MARK: Hit testing

    /// Where a point of row `row` falls in the source: the place for a caret, and the character under the point
    /// when there is one, both as offsets from the start of the row's line. `point` is in the row block, whose
    /// top-left corner is the origin. A point outside every cell goes to the nearest one.
    func source(row: Int, at point: CGPoint) -> (caret: Int, character: Int?)? {
        guard row < rows.count, !geometry.columnWidths.isEmpty else { return nil }
        let column = geometry.column(at: Double(point.x))
        guard column < rows[row].count else { return nil }
        let cell = rows[row][column]
        let offsets = cell.sourceOffsets
        guard let end = offsets.last else { return nil }
        let text = cells[row][column]
        guard text.length > 0, offsets.count == text.length + 1 else { return (end, nil) }
        let rect = textRect(row: row, column: column)
        let local = CGPoint(x: point.x - rect.minX, y: point.y - rect.minY)
        let (insertion, under) = Self.index(in: text, width: rect.width, at: local)
        let clamped = min(max(insertion, 0), text.length)
        return (offsets[clamped], under.map { offsets[$0] })
    }

    /// The caret index nearest to `point`, and the character whose glyphs hold it, laid out by Core Text in a
    /// box `width` wide whose top-left corner is the origin.
    private static func index(in text: NSAttributedString, width: CGFloat, at point: CGPoint) -> (Int, Int?) {
        let tall: CGFloat = 100_000
        let framesetter = CTFramesetterCreateWithAttributedString(text)
        let path = CGPath(rect: CGRect(x: 0, y: 0, width: width, height: tall), transform: nil)
        let frame = CTFramesetterCreateFrame(framesetter, CFRange(location: 0, length: 0), path, nil)
        let lines = CTFrameGetLines(frame) as? [CTLine] ?? []
        guard !lines.isEmpty else { return (0, nil) }
        var origins = [CGPoint](repeating: .zero, count: lines.count)
        CTFrameGetLineOrigins(frame, CFRange(location: 0, length: 0), &origins)
        var chosen = lines.count - 1
        for (index, line) in lines.enumerated() {
            var descent: CGFloat = 0
            CTLineGetTypographicBounds(line, nil, &descent, nil)
            if point.y <= tall - origins[index].y + descent {
                chosen = index
                break
            }
        }
        let line = lines[chosen]
        let x = point.x - origins[chosen].x
        let insertion = CTLineGetStringIndexForPosition(line, CGPoint(x: x, y: 0))
        let range = CTLineGetStringRange(line)
        var under: Int?
        for candidate in [insertion - 1, insertion] where candidate >= range.location && candidate < range.location + range.length {
            let start = CTLineGetOffsetForStringIndex(line, candidate, nil)
            let end = CTLineGetOffsetForStringIndex(line, candidate + 1, nil)
            if x >= min(start, end), x <= max(start, end) { under = candidate }
        }
        return (insertion == kCFNotFound ? 0 : insertion, under)
    }
}
