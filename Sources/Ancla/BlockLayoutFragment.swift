import AnclaDiagrams
import AnclaEditor
import AnclaMath
import AppKit

extension NSAttributedString.Key {
    /// On every character of a paragraph drawn as part of a block: a `CodeBlockDecoration`, `TableRowDecoration`,
    /// `RuleDecoration`, `ImageDecoration`, `DisplayMathDecoration` or `DiagramDecoration`.
    static let anclaBlock = NSAttributedString.Key("anclaBlock")
    /// On every character of a formula drawn inside a line: an `InlineMathDecoration`.
    static let anclaMath = NSAttributedString.Key("anclaMath")
    /// On the three characters of a task box while it is drawn as a box: a `TaskBoxDecoration`.
    static let anclaTaskBox = NSAttributedString.Key("anclaTaskBox")
    /// On the character of a list bullet while it is drawn as a dot: a `BulletDecoration`.
    static let anclaBullet = NSAttributedString.Key("anclaBullet")
}

// Decorations are values compared with `isEqual`, so equal neighbours merge into one attribute run and a change of
// any field invalidates the paragraph's layout.

/// One line of a code block, fences included.
final class CodeBlockDecoration: NSObject {
    let isFirst: Bool
    let isLast: Bool
    let language: String?
    /// The language is written in the top-right corner (while the fences are hidden).
    let showsLanguage: Bool
    let fill: NSColor
    let labelColor: NSColor
    /// A line written under the block, on the last line's decoration: why a diagram shows as written.
    let notice: BlockNotice?
    /// Room left clear above the fill, on the first line, and below it (and below the notice), on the last line.
    let marginAbove: CGFloat
    let marginBelow: CGFloat

    init(
        isFirst: Bool, isLast: Bool, language: String?, showsLanguage: Bool, fill: NSColor, labelColor: NSColor,
        notice: BlockNotice? = nil, marginAbove: CGFloat = 0, marginBelow: CGFloat = 0
    ) {
        self.isFirst = isFirst
        self.isLast = isLast
        self.language = language
        self.showsLanguage = showsLanguage
        self.fill = fill
        self.labelColor = labelColor
        self.notice = notice
        self.marginAbove = isFirst ? marginAbove : 0
        self.marginBelow = isLast ? marginBelow : 0
    }

    override func isEqual(_ object: Any?) -> Bool {
        guard let other = object as? CodeBlockDecoration else { return false }
        return isFirst == other.isFirst && isLast == other.isLast && language == other.language
            && showsLanguage == other.showsLanguage && fill == other.fill && labelColor == other.labelColor
            && notice == other.notice && marginAbove == other.marginAbove && marginBelow == other.marginBelow
    }

    override var hash: Int { language.hashValue ^ (isFirst ? 1 : 0) ^ (isLast ? 2 : 0) }
}

/// One row of a table drawn as a grid, in the room its line leaves above itself (the line's spacing before). The
/// row's characters are hidden; the grid shows the cells' text.
final class TableRowDecoration: NSObject {
    /// Held weakly: layout fragments that the text layout manager keeps after their paragraph changed hold their old
    /// decorations, and must not keep old tables alive. The style applier keeps every table the text shows.
    private(set) weak var table: RenderedTable?
    private let tableSerial: Int
    let row: Int
    /// Space above the row inside that room: the margin above the table, on its first row.
    let top: CGFloat
    /// Distance from the text's left edge to the grid.
    let indent: CGFloat

    init(table: RenderedTable, row: Int, top: CGFloat, indent: CGFloat) {
        self.table = table
        tableSerial = table.serial
        self.row = row
        self.top = top
        self.indent = indent
    }

    override func isEqual(_ object: Any?) -> Bool {
        guard let other = object as? TableRowDecoration else { return false }
        return tableSerial == other.tableSerial && row == other.row && top == other.top && indent == other.indent
    }

    override var hash: Int { tableSerial.hashValue ^ row }
}

/// A thematic break drawn as a line.
final class RuleDecoration: NSObject {
    let color: NSColor

    init(color: NSColor) {
        self.color = color
    }

    override func isEqual(_ object: Any?) -> Bool {
        (object as? RuleDecoration)?.color == color
    }

    override var hash: Int { color.hash }
}

/// An image drawn in the room its line leaves above itself (the line's spacing before), at the text's left edge.
/// It names the image by path and fetches it from the cache when drawn, so text attributes never keep a decoded
/// image alive; a line whose image was dropped keeps its height and draws it again once it is decoded.
final class ImageDecoration: NSObject {
    /// Space between the image and the text above and below it, included in the line's spacing before.
    static let margin: CGFloat = 4

    let path: String
    /// The size drawn, in points.
    let size: CGSize
    /// Changes with every decode of the image, so a new decode draws the line again.
    let version: Int
    weak var cache: ImageCache?

    init(path: String, size: CGSize, version: Int, cache: ImageCache) {
        self.path = path
        self.size = size
        self.version = version
        self.cache = cache
    }

    override func isEqual(_ object: Any?) -> Bool {
        guard let other = object as? ImageDecoration else { return false }
        return path == other.path && size == other.size && version == other.version && cache === other.cache
    }

    override var hash: Int { path.hashValue ^ version }
}

/// A formula drawn as a block, centred in the column, in the room its first line leaves above itself (the line's
/// spacing before); the block's characters are hidden.
final class DisplayMathDecoration: NSObject {
    /// Space between the formula and the text above and below it, included in the line's spacing before.
    let margin: CGFloat
    let math: RenderedMath
    /// Below 1 when the formula is wider than the column: it is drawn smaller to fit.
    let scale: CGFloat

    init(math: RenderedMath, scale: CGFloat, margin: CGFloat) {
        self.math = math
        self.scale = scale
        self.margin = margin
    }

    /// The room the formula takes, margins included.
    var room: CGFloat { math.height * scale + 2 * margin }

    override func isEqual(_ object: Any?) -> Bool {
        guard let other = object as? DisplayMathDecoration else { return false }
        return math === other.math && scale == other.scale && margin == other.margin
    }

    override var hash: Int { ObjectIdentifier(math).hashValue }
}

/// One line of text drawn under a block, in the room its last line leaves below itself (the line's spacing after,
/// which also holds the block's padding).
struct BlockNotice: Equatable {
    /// Space between the block and the notice, and below the notice.
    static let gap: CGFloat = 4

    let text: String
    let font: NSFont
    let color: NSColor

    /// The room the notice takes below the block.
    var room: CGFloat { (font.ascender - font.descender + font.leading).rounded(.up) + 2 * Self.gap }
}

/// A diagram drawn as a block, centred in the column, in the room its first line leaves above itself (the line's
/// spacing before); the block's characters are hidden. Without a diagram the room is kept empty while it is laid
/// out again.
final class DiagramDecoration: NSObject {
    /// Space between the diagram and the text above and below it, included in the line's spacing before.
    let margin: CGFloat
    let diagram: RenderedDiagram?
    /// The size drawn: the diagram's, scaled down to fit the column.
    let size: CGSize

    init(diagram: RenderedDiagram?, size: CGSize, margin: CGFloat) {
        self.diagram = diagram
        self.size = size
        self.margin = margin
    }

    /// The room the diagram takes, margins included.
    var room: CGFloat { size.height + 2 * margin }

    override func isEqual(_ object: Any?) -> Bool {
        guard let other = object as? DiagramDecoration else { return false }
        return diagram === other.diagram && size == other.size && margin == other.margin
    }

    override var hash: Int { diagram.map { ObjectIdentifier($0).hashValue } ?? 0 }
}

/// A formula drawn inside a line, on its baseline, over its hidden characters; the first of them carries the
/// formula's width as kerning.
final class InlineMathDecoration: NSObject {
    /// Space kept on each side of the formula.
    static let padding: CGFloat = 1

    let math: RenderedMath

    init(math: RenderedMath) {
        self.math = math
    }

    override func isEqual(_ object: Any?) -> Bool {
        (object as? InlineMathDecoration)?.math === math
    }

    override var hash: Int { ObjectIdentifier(math).hashValue }
}

/// A task box drawn over its three characters.
final class TaskBoxDecoration: NSObject {
    let isDone: Bool
    let border: NSColor
    let fill: NSColor

    init(isDone: Bool, border: NSColor, fill: NSColor) {
        self.isDone = isDone
        self.border = border
        self.fill = fill
    }

    override func isEqual(_ object: Any?) -> Bool {
        guard let other = object as? TaskBoxDecoration else { return false }
        return isDone == other.isDone && border == other.border && fill == other.fill
    }

    override var hash: Int { isDone ? 1 : 0 }
}

/// A list bullet drawn as a dot over its character.
final class BulletDecoration: NSObject {
    let color: NSColor

    init(color: NSColor) {
        self.color = color
    }

    override func isEqual(_ object: Any?) -> Bool {
        (object as? BulletDecoration)?.color == color
    }

    override var hash: Int { color.hash }
}

/// Chooses a `BlockLayoutFragment` for paragraphs that carry a decoration. A fragment is reused until its paragraph's
/// layout is invalidated; every decoration change is an attribute change, which invalidates it.
final class BlockLayoutDelegate: NSObject, NSTextLayoutManagerDelegate {
    func textLayoutManager(
        _ textLayoutManager: NSTextLayoutManager, textLayoutFragmentFor location: any NSTextLocation,
        in textElement: NSTextElement
    ) -> NSTextLayoutFragment {
        let range = textElement.elementRange
        guard let paragraph = textElement as? NSTextParagraph, BlockLayoutFragment.isDecorated(paragraph) else {
            return NSTextLayoutFragment(textElement: textElement, range: range)
        }
        return BlockLayoutFragment(textElement: textElement, range: range)
    }

    /// Lines wrap as if hidden markup were not there.
    func textLayoutManager(
        _ textLayoutManager: NSTextLayoutManager, shouldBreakLineBefore location: any NSTextLocation, hyphenating: Bool
    ) -> Bool {
        HiddenMarkup.allowsLineBreak(before: location, in: textLayoutManager)
    }
}

/// Draws a paragraph's decorations behind (code, table rows, code spans) or over (rules, task boxes, bullets) its
/// text.
final class BlockLayoutFragment: NSTextLayoutFragment {
    static let codeCornerRadius: CGFloat = 3
    static let codeSpanPadding: CGFloat = 4
    static let languageLabelTop: CGFloat = 6
    /// Room between the language label and the right edge of the code fill.
    static let languageLabelRight: CGFloat = 10

    static func isDecorated(_ paragraph: NSTextParagraph) -> Bool {
        let text = paragraph.attributedString
        guard text.length > 0 else { return false }
        if text.attribute(.anclaBlock, at: 0, effectiveRange: nil) != nil { return true }
        var found = false
        let all = NSRange(location: 0, length: text.length)
        text.enumerateAttributes(in: all) { attributes, _, stop in
            if attributes[.anclaCodeSpan] != nil || attributes[.anclaTaskBox] != nil || attributes[.anclaBullet] != nil
                || attributes[.anclaMath] != nil {
                found = true
                stop.pointee = true
            }
        }
        return found
    }

    private var text: NSAttributedString? { (textElement as? NSTextParagraph)?.attributedString }

    private var block: NSObject? {
        guard let text, text.length > 0 else { return nil }
        return text.attribute(.anclaBlock, at: 0, effectiveRange: nil) as? NSObject
    }

    private var containerWidth: CGFloat {
        textLayoutManager?.textContainer?.size.width ?? layoutFragmentFrame.width
    }

    /// The column, in this fragment's coordinates.
    private var columnRect: CGRect {
        CGRect(x: -layoutFragmentFrame.minX, y: 0, width: containerWidth, height: layoutFragmentFrame.height)
    }

    /// The column less the line fragment padding: where the text of a line starts and ends.
    private var textColumnRect: CGRect {
        let padding = textLayoutManager?.textContainer?.lineFragmentPadding ?? 0
        return columnRect.insetBy(dx: padding, dy: 0)
    }

    override var renderingSurfaceBounds: CGRect {
        var column = columnRect
        column.size.height += 1
        var bounds = super.renderingSurfaceBounds.union(column)
        // A formula inside a line may reach past the line's own bounds.
        for drawn in drawnMath() { bounds = bounds.union(drawn.rect.insetBy(dx: -1, dy: -1)) }
        // Room for the code-span padding and the language label above the first line.
        return bounds.insetBy(dx: -Self.codeSpanPadding, dy: -2)
    }

    override func draw(at point: CGPoint, in context: CGContext) {
        context.saveGState()
        context.translateBy(x: point.x, y: point.y)
        drawBackground(in: context)
        context.restoreGState()
        super.draw(at: point, in: context)
        context.saveGState()
        context.translateBy(x: point.x, y: point.y)
        drawForeground(in: context)
        context.restoreGState()
    }

    // MARK: Behind the text

    private func drawBackground(in context: CGContext) {
        switch block {
        case let code as CodeBlockDecoration:
            drawCodeBlock(code, in: context)
        case let row as TableRowDecoration:
            let origin = tableRowOrigin(row)
            row.table?.drawRow(row.row, at: origin, limit: textColumnRect.maxX, in: context)
        case let image as ImageDecoration:
            drawImage(image, in: context)
        default:
            break
        }
        drawCodeSpans(in: context)
    }

    /// The room, in this fragment, outside a code block's fill: above it on the block's first line, below it (and
    /// its notice) on the last. Zero on other lines and outside code blocks.
    var codeMargins: (above: CGFloat, below: CGFloat) {
        guard let code = block as? CodeBlockDecoration else { return (0, 0) }
        return (code.marginAbove, code.marginBelow + (code.notice?.room ?? 0))
    }

    private func drawCodeBlock(_ code: CodeBlockDecoration, in context: CGContext) {
        var rect = textColumnRect
        rect.origin.y += code.marginAbove
        rect.size.height = max(0, rect.height - code.marginAbove - code.marginBelow)
        // Reaches into the next line's fragment, which paints over it, so no seam shows between lines.
        if !code.isLast { rect.size.height += 1 }
        if code.isLast, let notice = code.notice {
            rect.size.height = max(0, rect.height - notice.room)
            drawNotice(notice, below: rect, in: context)
        }
        let radius = Self.codeCornerRadius
        let path = CGMutablePath()
        let top = code.isFirst ? radius : 0
        let bottom = code.isLast ? radius : 0
        // Flipped coordinates: minY is the top.
        path.move(to: CGPoint(x: rect.minX, y: rect.minY + top))
        if top > 0 {
            path.addArc(tangent1End: CGPoint(x: rect.minX, y: rect.minY), tangent2End: CGPoint(x: rect.maxX, y: rect.minY),
                        radius: top)
            path.addArc(tangent1End: CGPoint(x: rect.maxX, y: rect.minY), tangent2End: CGPoint(x: rect.maxX, y: rect.maxY),
                        radius: top)
        } else {
            path.addLine(to: CGPoint(x: rect.minX, y: rect.minY))
            path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
        }
        if bottom > 0 {
            path.addArc(tangent1End: CGPoint(x: rect.maxX, y: rect.maxY), tangent2End: CGPoint(x: rect.minX, y: rect.maxY),
                        radius: bottom)
            path.addArc(tangent1End: CGPoint(x: rect.minX, y: rect.maxY), tangent2End: CGPoint(x: rect.minX, y: rect.minY),
                        radius: bottom)
        } else {
            path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
            path.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
        }
        path.closeSubpath()
        context.addPath(path)
        context.setFillColor(code.fill.cgColor)
        context.fillPath()

        guard code.isFirst, code.showsLanguage, let language = code.language, !language.isEmpty else { return }
        let label = NSAttributedString(string: language, attributes: [
            .font: NSFont.systemFont(ofSize: 11), .foregroundColor: code.labelColor,
        ])
        let size = label.size()
        drawText(label, at: CGPoint(x: rect.maxX - Self.languageLabelRight - size.width, y: rect.minY + Self.languageLabelTop), in: context)
    }

    /// Draws `notice` on one line under `block`, cut short with an ellipsis when wider than the column.
    private func drawNotice(_ notice: BlockNotice, below block: CGRect, in context: CGContext) {
        let style = NSMutableParagraphStyle()
        style.lineBreakMode = .byTruncatingTail
        let text = NSAttributedString(string: notice.text, attributes: [
            .font: notice.font, .foregroundColor: notice.color, .paragraphStyle: style,
        ])
        let height = notice.room - 2 * BlockNotice.gap
        let rect = CGRect(x: block.minX, y: block.maxY + BlockNotice.gap, width: block.width, height: height)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: true)
        text.draw(with: rect, options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
        NSGraphicsContext.restoreGraphicsState()
    }

    /// The top-left corner of a table row's grid, in this fragment's coordinates.
    private func tableRowOrigin(_ row: TableRowDecoration) -> CGPoint {
        CGPoint(x: textColumnRect.minX + row.indent, y: row.top)
    }

    /// The block of the table row drawn here, rule above it included, in this fragment's coordinates; nil when no
    /// table row is drawn here.
    var tableRowRect: CGRect? {
        guard let row = block as? TableRowDecoration, let table = row.table else { return nil }
        return CGRect(origin: tableRowOrigin(row), size: CGSize(width: table.width, height: table.blockHeight(row.row)))
    }

    /// The top of the table row's grid drawn here, in this fragment's coordinates; nil when no table row is drawn
    /// here.
    var tableRowTop: CGFloat? {
        (block as? TableRowDecoration).map { tableRowOrigin($0).y }
    }

    /// The middle, in this fragment's coordinates, of the line of the drawn row's cell that shows the caret at
    /// `offset` from the start of the paragraph: the line of the character after it, else of the one before it
    /// (a caret at the end of a cell's text), else the middle of the row. Nil when no table row is drawn here.
    func tableLineMiddle(caret offset: Int) -> CGFloat? {
        guard let row = block as? TableRowDecoration, let table = row.table else { return nil }
        if let rect = tableRect(source: offset) ?? (offset > 0 ? tableRect(source: offset - 1) : nil) {
            return rect.midY
        }
        return tableRowOrigin(row).y + table.blockHeight(row.row) / 2
    }

    /// Where `point`, in this fragment's coordinates, falls in the source of the table row drawn here: offsets from
    /// the start of the paragraph. Nil when no table row is drawn here.
    func tableSource(at point: CGPoint) -> (caret: Int, character: Int?)? {
        guard let row = block as? TableRowDecoration else { return nil }
        let origin = tableRowOrigin(row)
        return row.table?.source(row: row.row, at: CGPoint(x: point.x - origin.x, y: point.y - origin.y))
    }

    /// The rectangle, in this fragment's coordinates, where the table row drawn here shows the character at `offset`
    /// from the start of the paragraph. Nil when no table row is drawn here or no cell shows that character.
    func tableRect(source offset: Int) -> CGRect? {
        guard let row = block as? TableRowDecoration,
              let rect = row.table?.rect(row: row.row, source: offset)
        else { return nil }
        let origin = tableRowOrigin(row)
        return rect.offsetBy(dx: origin.x, dy: origin.y)
    }

    private func drawImage(_ decoration: ImageDecoration, in context: CGContext) {
        // Layout fragments draw on the main thread, where the cache lives.
        let cache = decoration.cache
        let path = decoration.path
        let image = MainActor.assumeIsolated { cache?.image(for: path) }
        guard let image else { return }
        let rect = CGRect(x: textColumnRect.minX, y: ImageDecoration.margin,
                          width: decoration.size.width, height: decoration.size.height)
        context.saveGState()
        // Flipped coordinates: CGContext.draw puts the image's first row at the bottom unless flipped back.
        context.translateBy(x: 0, y: rect.maxY)
        context.scaleBy(x: 1, y: -1)
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(x: rect.minX, y: 0, width: rect.width, height: rect.height))
        context.restoreGState()
    }

    private func drawCodeSpans(in context: CGContext) {
        guard let text else { return }
        text.enumerateAttribute(.anclaCodeSpan, in: NSRange(location: 0, length: text.length)) { value, span, _ in
            guard let color = value as? NSColor else { return }
            context.setFillColor(color.cgColor)
            // Hidden backticks carry a tiny font and leave the padding's width as kerning: the box takes the code's
            // font and wraps the text between them, so it fills that room.
            var inner = span
            while inner.length > 1, Self.isHidden(text, at: inner.location) {
                inner = NSRange(location: inner.location + 1, length: inner.length - 1)
            }
            while inner.length > 1, Self.isHidden(text, at: NSMaxRange(inner) - 1) { inner.length -= 1 }
            let font = text.attribute(.font, at: inner.location, effectiveRange: nil) as? NSFont
            for (rect, baseline) in rects(of: inner) {
                let ascent = font?.ascender ?? rect.height
                let descent = abs(font?.descender ?? 0)
                let box = CGRect(x: rect.minX, y: baseline - ascent - 1, width: rect.width, height: ascent + descent + 2)
                let padded = box.insetBy(dx: -Self.codeSpanPadding, dy: 0)
                context.addPath(CGPath(roundedRect: padded, cornerWidth: Self.codeCornerRadius,
                                       cornerHeight: Self.codeCornerRadius, transform: nil))
                context.fillPath()
            }
        }
    }

    private static func isHidden(_ text: NSAttributedString, at index: Int) -> Bool {
        ((text.attribute(.font, at: index, effectiveRange: nil) as? NSFont)?.pointSize ?? 1) < 1
    }

    // MARK: Over the text

    private func drawForeground(in context: CGContext) {
        if let display = block as? DisplayMathDecoration, let rect = displayMathRect(display) {
            display.math.draw(in: context, baselineOrigin: CGPoint(x: rect.minX, y: rect.minY + display.math.ascent * display.scale),
                              scale: display.scale)
        }
        if let decoration = block as? DiagramDecoration, let diagram = decoration.diagram {
            diagram.draw(in: context, rect: diagramRect(decoration))
        }
        drawInlineMath(in: context)
        if let rule = block as? RuleDecoration {
            let rect = textColumnRect
            context.setFillColor(rule.color.cgColor)
            context.fill(CGRect(x: rect.minX, y: (rect.midY - 0.5).rounded(), width: rect.width, height: 1))
        }
        guard let text else { return }
        text.enumerateAttribute(.anclaTaskBox, in: NSRange(location: 0, length: text.length)) { value, range, _ in
            guard let box = value as? TaskBoxDecoration, let outer = taskSquare(of: range) else { return }
            let square = outer.insetBy(dx: 0.65, dy: 0.65)
            let path = CGPath(roundedRect: square, cornerWidth: 2, cornerHeight: 2, transform: nil)
            if box.isDone {
                context.addPath(path)
                context.setFillColor(box.fill.cgColor)
                context.fillPath()
            }
            context.addPath(path)
            context.setStrokeColor(box.isDone ? box.fill.cgColor : box.border.cgColor)
            context.setLineWidth(1.3)
            context.strokePath()
        }
        text.enumerateAttribute(.anclaBullet, in: NSRange(location: 0, length: text.length)) { value, range, _ in
            guard let bullet = value as? BulletDecoration, let dot = bulletDot(of: range) else { return }
            context.setFillColor(bullet.color.cgColor)
            context.fillEllipse(in: dot)
        }
    }

    private func drawInlineMath(in context: CGContext) {
        guard let text else { return }
        text.enumerateAttribute(.anclaMath, in: NSRange(location: 0, length: text.length)) { value, range, _ in
            guard let decoration = value as? InlineMathDecoration, let (rect, baseline) = inlineMathPlace(range)
            else { return }
            decoration.math.draw(in: context, baselineOrigin: CGPoint(x: rect.minX, y: baseline))
        }
    }

    // MARK: Geometry

    /// Where the formula drawn as a block here sits, in this fragment's coordinates: centred in the text column, a
    /// margin below the top of the room above the line.
    private func displayMathRect(_ display: DisplayMathDecoration) -> CGRect? {
        let column = textColumnRect
        let width = display.math.width * display.scale
        let height = display.math.height * display.scale
        return CGRect(x: column.minX + max(0, (column.width - width) / 2), y: display.margin, width: width, height: height)
    }

    /// Where the diagram drawn as a block here sits, in this fragment's coordinates: centred in the text column, a
    /// margin below the top of the room above the line.
    func diagramRect(_ decoration: DiagramDecoration) -> CGRect {
        let column = textColumnRect
        let size = decoration.size
        return CGRect(x: column.minX + max(0, (column.width - size.width) / 2), y: decoration.margin,
                      width: size.width, height: size.height)
    }

    /// The formula drawn inside the line at `range` (paragraph offsets, the whole formula), as its ink's rectangle and
    /// the baseline it sits on, in this fragment's coordinates.
    private func inlineMathPlace(_ range: NSRange) -> (rect: CGRect, baseline: CGFloat)? {
        guard let text, range.length > 0, NSMaxRange(range) <= text.length,
              let decoration = text.attribute(.anclaMath, at: range.location, effectiveRange: nil) as? InlineMathDecoration,
              let (first, baseline) = rects(of: NSRange(location: range.location, length: 1)).first
        else { return nil }
        let math = decoration.math
        let rect = CGRect(x: first.minX + InlineMathDecoration.padding, y: baseline - math.ascent,
                          width: math.width, height: math.height)
        return (rect, baseline)
    }

    /// The formulas drawn here, each with its paragraph offset and its rectangle in this fragment's coordinates.
    func drawnMath() -> [(offset: Int, rect: CGRect, math: RenderedMath)] {
        guard let text else { return [] }
        var found: [(offset: Int, rect: CGRect, math: RenderedMath)] = []
        if let display = block as? DisplayMathDecoration, let rect = displayMathRect(display) {
            found.append((0, rect, display.math))
        }
        text.enumerateAttribute(.anclaMath, in: NSRange(location: 0, length: text.length)) { value, range, _ in
            guard let decoration = value as? InlineMathDecoration, let (rect, _) = inlineMathPlace(range) else { return }
            found.append((range.location, rect, decoration.math))
        }
        return found
    }

    /// The square drawn for the task box on the characters `range` (paragraph offsets), in this fragment's
    /// coordinates: 0.7 em wide, centred on the characters and on their x-height middle.
    func taskSquare(of range: NSRange) -> CGRect? {
        guard let text, NSMaxRange(range) <= text.length, let (rect, baseline) = rects(of: range).first else {
            return nil
        }
        let font = text.attribute(.font, at: range.location, effectiveRange: nil) as? NSFont
        let side = 0.7 * (font?.pointSize ?? rect.height)
        let middle = baseline - (font?.xHeight ?? side) / 2
        return CGRect(x: rect.midX - side / 2, y: middle - side / 2, width: side, height: side)
    }

    /// The dot drawn for the bullet on the character `range` (paragraph offsets), in this fragment's coordinates:
    /// 0.3 em across, centred on the character and on its x-height middle.
    private func bulletDot(of range: NSRange) -> CGRect? {
        guard let text, NSMaxRange(range) <= text.length, let (rect, baseline) = rects(of: range).first else {
            return nil
        }
        let font = text.attribute(.font, at: range.location, effectiveRange: nil) as? NSFont
        let side = 0.3 * (font?.pointSize ?? rect.height)
        let middle = baseline - (font?.xHeight ?? side) / 2
        return CGRect(x: rect.midX - side / 2, y: middle - side / 2, width: side, height: side)
    }

    /// The typographic rectangles, one per line fragment, that the characters of `range` (paragraph offsets) cover,
    /// with the baseline of their line, in this fragment's coordinates.
    private func rects(of range: NSRange) -> [(rect: CGRect, baseline: CGFloat)] {
        var result: [(rect: CGRect, baseline: CGFloat)] = []
        for line in textLineFragments {
            let lineRange = line.characterRange
            let start = max(range.location, lineRange.location)
            let end = min(NSMaxRange(range), NSMaxRange(lineRange))
            guard end > start else { continue }
            let bounds = line.typographicBounds
            let x0 = line.locationForCharacter(at: start).x
            let x1 = line.locationForCharacter(at: end).x
            let rect = CGRect(x: bounds.minX + x0, y: bounds.minY, width: max(x1 - x0, 0), height: bounds.height)
            result.append((rect, bounds.minY + line.glyphOrigin.y))
        }
        return result
    }

    private func drawText(_ string: NSAttributedString, at origin: CGPoint, in context: CGContext) {
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: true)
        string.draw(at: origin)
        NSGraphicsContext.restoreGraphicsState()
    }
}
