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
    var font: NSFont = .monospacedDigitSystemFont(ofSize: 12, weight: .regular) {
        didSet { baselineAboveBottom = nil }
    }
    /// Measured on a written line of the current font.
    private var baselineAboveBottom: CGFloat?
    var color: NSColor = .secondaryLabelColor
    /// The space between the numbers and the text.
    var gap: CGFloat = 12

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

    /// True when the line shows a character: it holds more than line breaks.
    private func isWritten(_ line: NSTextLineFragment) -> Bool {
        let string = line.attributedString.string as NSString
        let range = line.characterRange
        guard NSMaxRange(range) <= string.length else { return false }
        for index in range.location..<NSMaxRange(range) {
            let character = string.character(at: index)
            if character != 10 && character != 13 { return true }
        }
        return false
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let textView, let layout = textView.textLayoutManager, let content = layout.textContentManager
        else { return }
        let origin = textView.textContainerOrigin
        let attributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: color]
        let right = bounds.width - gap
        let documentStart = content.documentRange.location
        let top = max(0, dirtyRect.minY - origin.y)
        let bottom = dirtyRect.maxY - origin.y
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
                let number = String(self.lineStarts.line(containing: offset)) as NSString
                let width = number.size(withAttributes: attributes).width
                let bounds = line.typographicBounds
                // An empty line's glyph origin sits higher than a written line's: its number takes the distance from
                // the bottom of the line to the baseline that written lines have.
                if self.isWritten(line) {
                    self.baselineAboveBottom = bounds.maxY - (bounds.minY + line.glyphOrigin.y)
                }
                let above = self.baselineAboveBottom ?? (bounds.maxY - (bounds.minY + line.glyphOrigin.y))
                let baseline = origin.y + frame.minY + bounds.maxY - above
                number.draw(
                    with: NSRect(x: right - width, y: baseline, width: width, height: 0), options: [],
                    attributes: attributes, context: nil)
            }
            return true
        }
    }
}
