import AppKit

/// A small label shown under a link: why it leads nowhere (in Amber), or where it goes outside the folder (in Muted).
@MainActor
final class LinkHoverLabel: NSView {
    static let fontSize: CGFloat = 11
    static let padding = NSSize(width: 8, height: 4)
    static let cornerRadius: CGFloat = 6
    static let maximumWidth: CGFloat = 420

    private let field = NSTextField(labelWithString: "")

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.cornerRadius = Self.cornerRadius
        layer?.borderWidth = 1
        field.font = .systemFont(ofSize: Self.fontSize)
        field.lineBreakMode = .byTruncatingMiddle
        field.maximumNumberOfLines = 1
        field.cell?.truncatesLastVisibleLine = true
        addSubview(field)
        setAccessibilityElement(false)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override var mouseDownCanMoveWindow: Bool { false }

    /// Clicks reach the text under the label.
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    /// Shows `text` in `color` on `paper` with a `rule` border, sized to fit at most `width` points.
    func show(_ text: String, color: NSColor, paper: NSColor, rule: NSColor, maximumWidth width: CGFloat) {
        field.stringValue = text
        field.textColor = color
        layer?.backgroundColor = paper.cgColor
        layer?.borderColor = rule.cgColor
        let fitting = field.fittingSize
        let textWidth = min(fitting.width, max(40, min(width, Self.maximumWidth) - 2 * Self.padding.width))
        field.frame = NSRect(x: Self.padding.width, y: Self.padding.height, width: textWidth, height: fitting.height)
        setFrameSize(NSSize(width: textWidth + 2 * Self.padding.width, height: fitting.height + 2 * Self.padding.height))
        isHidden = false
    }
}
