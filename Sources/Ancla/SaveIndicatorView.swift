import AppKit

/// A small circle in the bottom-right corner of the page: hollow when the note is saved, filled when it has
/// unsaved changes.
@MainActor
final class SaveIndicatorView: NSView {
    static let diameter: CGFloat = 7
    private static let stroke: CGFloat = 1.3

    /// Muted of the page's theme.
    var color = NSColor.secondaryLabelColor {
        didSet { needsDisplay = true }
    }

    var isEdited = false {
        didSet {
            guard isEdited != oldValue else { return }
            needsDisplay = true
            updateAccessibility()
        }
    }

    override init(frame: NSRect) {
        super.init(frame: frame)
        setAccessibilityElement(true)
        setAccessibilityRole(.image)
        updateAccessibility()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override var intrinsicContentSize: NSSize { NSSize(width: Self.diameter, height: Self.diameter) }
    override var mouseDownCanMoveWindow: Bool { false }

    override func draw(_ dirtyRect: NSRect) {
        let inset = Self.stroke / 2
        let circle = NSBezierPath(ovalIn: bounds.insetBy(dx: inset, dy: inset))
        color.set()
        if isEdited { circle.fill() }
        circle.lineWidth = Self.stroke
        circle.stroke()
    }

    private func updateAccessibility() {
        setAccessibilityLabel(isEdited ? String(localized: "Unsaved changes") : String(localized: "Saved"))
    }
}
