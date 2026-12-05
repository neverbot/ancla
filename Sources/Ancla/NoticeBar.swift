import AppKit

/// A quiet bar under the title bar: one sentence about the note (changed on disk, removed, in another encoding)
/// and, when there is something to choose, a few buttons. Drawn on the theme's Code colour with a rule below. The
/// bar reaches up behind the transparent title bar, so the text scrolling under it is covered; its sentence and
/// buttons sit in the bottom `height` points, and clicks above them pass through.
@MainActor
final class NoticeBar: NSView {
    struct Action {
        let title: String
        let perform: @MainActor () -> Void
    }

    static let height: CGFloat = 36
    static let fontSize: CGFloat = 12
    static let horizontalPadding: CGFloat = 16

    private let label = NSTextField(labelWithString: "")
    private let buttons = NSStackView()
    private var actions: [Action] = []
    private var background = NSColor.windowBackgroundColor
    private var rule = NSColor.separatorColor

    override init(frame: NSRect) {
        super.init(frame: frame)
        label.font = .systemFont(ofSize: Self.fontSize)
        label.lineBreakMode = .byTruncatingTail
        label.maximumNumberOfLines = 1
        label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        label.translatesAutoresizingMaskIntoConstraints = false
        addSubview(label)
        buttons.orientation = .horizontal
        buttons.spacing = 8
        buttons.setHuggingPriority(.required, for: .horizontal)
        buttons.translatesAutoresizingMaskIntoConstraints = false
        addSubview(buttons)
        let content = NSLayoutGuide()
        addLayoutGuide(content)
        NSLayoutConstraint.activate([
            content.leadingAnchor.constraint(equalTo: leadingAnchor),
            content.trailingAnchor.constraint(equalTo: trailingAnchor),
            content.bottomAnchor.constraint(equalTo: bottomAnchor),
            content.heightAnchor.constraint(equalToConstant: Self.height),
            heightAnchor.constraint(greaterThanOrEqualToConstant: Self.height),
            label.leadingAnchor.constraint(equalTo: leadingAnchor, constant: Self.horizontalPadding),
            label.centerYAnchor.constraint(equalTo: content.centerYAnchor),
            buttons.leadingAnchor.constraint(greaterThanOrEqualTo: label.trailingAnchor, constant: 12),
            buttons.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -Self.horizontalPadding),
            buttons.centerYAnchor.constraint(equalTo: content.centerYAnchor),
        ])
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override var mouseDownCanMoveWindow: Bool { false }

    /// The sentence is left out when the buttons leave it room for fewer than about this many characters; the
    /// tooltip and the accessibility label still carry it whole.
    static let minimumVisibleCharacters = 15

    override func layout() {
        super.layout()
        let font = label.font ?? .systemFont(ofSize: Self.fontSize)
        let sample = String(repeating: "n", count: Self.minimumVisibleCharacters) as NSString
        let needed = sample.size(withAttributes: [.font: font]).width
        let room = buttons.frame.minX - 12 - Self.horizontalPadding
        let hides = !actions.isEmpty && room < needed
        if label.isHidden != hides { label.isHidden = hides }
    }

    /// Whether the sentence shows, for snapshots.
    var showsMessage: Bool { !label.isHidden }

    /// Only the bottom `height` points take clicks; the part behind the title bar lets them through.
    override func hitTest(_ point: NSPoint) -> NSView? {
        guard let superview else { return nil }
        let local = convert(point, from: superview)
        guard local.y >= 0, local.y <= Self.height else { return nil }
        return super.hitTest(point)
    }

    /// Shows `message` with a button per action, in the order given. The tooltip holds the whole message, which a
    /// narrow window cuts short, followed by `detail` when given.
    func show(_ message: String, detail: String? = nil, actions: [Action]) {
        label.stringValue = message
        label.toolTip = [message, detail].compactMap { $0 }.joined(separator: "\n\n")
        setAccessibilityLabel(message)
        setAccessibilityHelp(detail)
        self.actions = actions
        for view in buttons.arrangedSubviews {
            buttons.removeArrangedSubview(view)
            view.removeFromSuperview()
        }
        for (number, action) in actions.enumerated() {
            let button = NSButton(title: action.title, target: self, action: #selector(buttonPressed(_:)))
            button.bezelStyle = .push
            button.controlSize = .small
            button.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
            button.tag = number
            buttons.addArrangedSubview(button)
        }
        isHidden = false
    }

    /// The titles of the buttons shown, for snapshots.
    var actionTitles: [String] { actions.map(\.title) }

    /// Presses the button titled `title`, as a click would.
    func press(_ title: String) {
        guard let button = buttons.arrangedSubviews.compactMap({ $0 as? NSButton }).first(where: { $0.title == title })
        else { return }
        button.performClick(nil)
    }

    func setColors(text: NSColor, background: NSColor, rule: NSColor) {
        label.textColor = text
        self.background = background
        self.rule = rule
        needsDisplay = true
    }

    @objc private func buttonPressed(_ sender: NSButton) {
        guard actions.indices.contains(sender.tag) else { return }
        actions[sender.tag].perform()
    }

    override func draw(_ dirtyRect: NSRect) {
        background.setFill()
        bounds.fill()
        rule.setFill()
        NSRect(x: 0, y: 0, width: bounds.width, height: 1).fill()
    }
}
