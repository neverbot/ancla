import AnclaEditor
import AppKit

/// The line numbers of the source view, in the page's left margin. A subview of the text view, so it scrolls with
/// the text. It draws only the lines in the rectangle being drawn, from the layout fragments already laid out for
/// the viewport: a keystroke never lays out the whole note. A wrapped line shows its number on its first visual
/// line only.
@MainActor
final class LineNumberGutter: NSView {
    /// Where the lines of the text view's current text start; kept up to date by the editor.
    var lineStarts = LineStarts("" as NSString)
    private(set) var font: NSFont = .monospacedDigitSystemFont(ofSize: 12, weight: .regular)
    /// The height of one line of the text, where an empty note's number goes.
    private var lineHeight: CGFloat = 16
    /// How far a written line's baseline sits above its bottom, measured on one line laid out alone with the
    /// text's attributes. An empty line's glyph origin sits higher than a written one's, so every number is placed
    /// from the bottom of its line.
    private var baselineAboveBottom: CGFloat = 3
    var color: NSColor = .secondaryLabelColor
    /// The space between the numbers and the text.
    var gap: CGFloat = 12

    /// The text's attributes, whose font the numbers use.
    func setTextAttributes(_ attributes: [NSAttributedString.Key: Any]) {
        font = attributes[.font] as? NSFont ?? font
        let measured = Self.measureLine(attributes)
        lineHeight = measured.height
        baselineAboveBottom = measured.baselineAboveBottom
        refresh()
    }

    /// Lays out one written line with `attributes`, apart from any view.
    private static func measureLine(
        _ attributes: [NSAttributedString.Key: Any]
    ) -> (height: CGFloat, baselineAboveBottom: CGFloat) {
        let content = NSTextContentStorage()
        let layout = NSTextLayoutManager()
        layout.textContainer = NSTextContainer(size: NSSize(width: 1000, height: CGFloat.greatestFiniteMagnitude))
        content.addTextLayoutManager(layout)
        content.textStorage?.setAttributedString(NSAttributedString(string: "0", attributes: attributes))
        layout.ensureLayout(for: layout.documentRange)
        guard let fragment = layout.textLayoutFragment(for: layout.documentRange.location),
              let line = fragment.textLineFragments.first
        else {
            let font = attributes[.font] as? NSFont ?? .systemFont(ofSize: 12)
            return (font.ascender - font.descender, -font.descender)
        }
        let bounds = line.typographicBounds
        return (bounds.maxY, bounds.maxY - (bounds.minY + line.glyphOrigin.y))
    }

    private weak var textView: NSTextView?

    init(textView: NSTextView) {
        self.textView = textView
        super.init(frame: .zero)
        autoresizingMask = [.height]
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override var isFlipped: Bool { true }
    override var isOpaque: Bool { false }

    /// Clicks reach the text view underneath.
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    /// Draws the visible numbers again, after an edit or a change of layout.
    func refresh() {
        guard !isHidden else { return }
        setNeedsDisplay(visibleRect)
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let textView, let layout = textView.textLayoutManager, let content = layout.textContentManager
        else { return }
        let origin = textView.textContainerOrigin
        let attributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: color]
        let documentStart = content.documentRange.location
        let top = max(0, dirtyRect.minY - origin.y)
        let bottom = dirtyRect.maxY - origin.y
        if content.documentRange.isEmpty {
            // An empty note has no line to lay out; its one line is numbered where it would be.
            if dirtyRect.minY <= origin.y + lineHeight {
                draw("1", baseline: origin.y + lineHeight - baselineAboveBottom, attributes: attributes)
            }
            return
        }
        // Nothing below the last line; starting from the top would lay out everything above the rectangle.
        guard let first = layout.textLayoutFragment(for: CGPoint(x: 0, y: top)) else { return }
        var lastNumbered = -1
        layout.enumerateTextLayoutFragments(from: first.rangeInElement.location, options: [.ensuresLayout]) { fragment in
            let frame = fragment.layoutFragmentFrame
            if frame.minY > bottom { return false }
            guard frame.maxY >= top else { return true }
            let paragraphStart = content.offset(from: documentStart, to: fragment.rangeInElement.location)
            for line in fragment.textLineFragments {
                let offset = paragraphStart + line.characterRange.location
                guard offset != lastNumbered, self.lineStarts.isLineStart(offset) else { continue }
                lastNumbered = offset
                let number = String(self.lineStarts.line(containing: offset))
                let bounds = line.typographicBounds
                let baseline = origin.y + frame.minY + bounds.maxY - self.baselineAboveBottom
                self.draw(number, baseline: baseline, attributes: attributes)
            }
            return true
        }
    }

    /// Draws `number` right-aligned before the gap, on `baseline`.
    private func draw(_ number: String, baseline: CGFloat, attributes: [NSAttributedString.Key: Any]) {
        let string = number as NSString
        let width = string.size(withAttributes: attributes).width
        string.draw(
            with: NSRect(x: bounds.width - gap - width, y: baseline, width: width, height: 0), options: [],
            attributes: attributes, context: nil)
    }
}
