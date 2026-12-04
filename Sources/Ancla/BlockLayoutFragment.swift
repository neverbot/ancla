import AppKit

extension NSAttributedString.Key {
    /// On every character of a paragraph drawn as part of a block: a `CodeBlockDecoration`, `TableRowDecoration`,
    /// `RuleDecoration` or `ImageDecoration`.
    static let anclaBlock = NSAttributedString.Key("anclaBlock")
    /// On the three characters of a task box while it is drawn as a box: a `TaskBoxDecoration`.
    static let anclaTaskBox = NSAttributedString.Key("anclaTaskBox")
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

    init(isFirst: Bool, isLast: Bool, language: String?, showsLanguage: Bool, fill: NSColor, labelColor: NSColor) {
        self.isFirst = isFirst
        self.isLast = isLast
        self.language = language
        self.showsLanguage = showsLanguage
        self.fill = fill
        self.labelColor = labelColor
    }

    override func isEqual(_ object: Any?) -> Bool {
        guard let other = object as? CodeBlockDecoration else { return false }
        return isFirst == other.isFirst && isLast == other.isLast && language == other.language
            && showsLanguage == other.showsLanguage && fill == other.fill && labelColor == other.labelColor
    }

    override var hash: Int { language.hashValue ^ (isFirst ? 1 : 0) ^ (isLast ? 2 : 0) }
}

/// One row of a table.
final class TableRowDecoration: NSObject {
    let isHeader: Bool
    /// The laid-out width of the table's widest row.
    let tableWidth: CGFloat
    let fill: NSColor
    let rule: NSColor

    init(isHeader: Bool, tableWidth: CGFloat, fill: NSColor, rule: NSColor) {
        self.isHeader = isHeader
        self.tableWidth = tableWidth
        self.fill = fill
        self.rule = rule
    }

    override func isEqual(_ object: Any?) -> Bool {
        guard let other = object as? TableRowDecoration else { return false }
        return isHeader == other.isHeader && tableWidth == other.tableWidth && fill == other.fill
            && rule == other.rule
    }

    override var hash: Int { tableWidth.hashValue ^ (isHeader ? 1 : 0) }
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
}

/// Draws a paragraph's decorations behind (code, table header, code spans) or over (rules, task boxes) its text.
final class BlockLayoutFragment: NSTextLayoutFragment {
    static let codeCornerRadius: CGFloat = 3
    static let codeSpanPadding: CGFloat = 4
    static let languageLabelTop: CGFloat = 6

    static func isDecorated(_ paragraph: NSTextParagraph) -> Bool {
        let text = paragraph.attributedString
        guard text.length > 0 else { return false }
        if text.attribute(.anclaBlock, at: 0, effectiveRange: nil) != nil { return true }
        var found = false
        let all = NSRange(location: 0, length: text.length)
        text.enumerateAttributes(in: all) { attributes, _, stop in
            if attributes[.anclaCodeSpan] != nil || attributes[.anclaTaskBox] != nil {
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
        let bounds = super.renderingSurfaceBounds.union(column)
        // Room for the code-span padding and the language label above the first line.
        return bounds.insetBy(dx: -Self.codeSpanPadding, dy: -2)
    }

    override func draw(at point: CGPoint, in context: CGContext) {
        // A table row never wraps: its text, shading and hairline stop at the column's edge.
        let clipsToColumn = block is TableRowDecoration
        if clipsToColumn {
            context.saveGState()
            let height = layoutFragmentFrame.height
            context.clip(to: CGRect(x: point.x + columnRect.minX, y: point.y - height, width: containerWidth,
                                    height: 3 * height))
        }
        context.saveGState()
        context.translateBy(x: point.x, y: point.y)
        drawBackground(in: context)
        context.restoreGState()
        super.draw(at: point, in: context)
        context.saveGState()
        context.translateBy(x: point.x, y: point.y)
        drawForeground(in: context)
        context.restoreGState()
        if clipsToColumn { context.restoreGState() }
    }

    // MARK: Behind the text

    private func drawBackground(in context: CGContext) {
        switch block {
        case let code as CodeBlockDecoration:
            drawCodeBlock(code, in: context)
        case let row as TableRowDecoration:
            drawTableRow(row, in: context)
        case let image as ImageDecoration:
            drawImage(image, in: context)
        default:
            break
        }
        drawCodeSpans(in: context)
    }

    private func drawCodeBlock(_ code: CodeBlockDecoration, in context: CGContext) {
        var rect = textColumnRect
        // Reaches into the next line's fragment, which paints over it, so no seam shows between lines.
        if !code.isLast { rect.size.height += 1 }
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
        drawText(label, at: CGPoint(x: rect.maxX - 10 - size.width, y: rect.minY + Self.languageLabelTop), in: context)
    }

    private func drawTableRow(_ row: TableRowDecoration, in context: CGContext) {
        guard let line = textLineFragments.first else { return }
        let x = line.typographicBounds.minX + line.locationForCharacter(at: line.characterRange.location).x
        let rect = CGRect(x: x, y: 0, width: row.tableWidth, height: layoutFragmentFrame.height)
        if row.isHeader {
            context.setFillColor(row.fill.cgColor)
            context.fill(rect)
        }
        context.setFillColor(row.rule.cgColor)
        context.fill(CGRect(x: rect.minX, y: rect.maxY - 1, width: rect.width, height: 1))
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
            let font = text.attribute(.font, at: span.location, effectiveRange: nil) as? NSFont
            for (rect, baseline) in rects(of: span) {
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

    // MARK: Over the text

    private func drawForeground(in context: CGContext) {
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
    }

    // MARK: Geometry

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
