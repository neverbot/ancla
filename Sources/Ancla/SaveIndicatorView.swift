import AnclaGit
import AppKit

/// The page's corner: a small dot, hollow when everything is committed and filled when something is not, with the
/// commits to send and to bring in (`↑2 ↓1`) and a word when syncing failed ("Not synced") or a merge waits
/// ("Conflict", in Amber, the only colour here). The dot breathes while a sync runs. A click anywhere on it calls
/// `onClick`.
///
/// Laid out right to left from the dot, which keeps its place whatever shows beside it; the view reaches
/// `padding` beyond the dot and the text on every side, so the click target is never smaller than 22 points.
@MainActor
final class SaveIndicatorView: NSView {
    static let diameter: CGFloat = 7
    /// Space around the content that still takes clicks.
    static let padding: CGFloat = 8
    static let fontSize: CGFloat = 11
    private static let dotGap: CGFloat = 6
    private static let arrowGap: CGFloat = 4
    private static let wordGap: CGFloat = 6
    /// One breath of the dot while syncing, and its faintest opacity.
    private static let breath: CFTimeInterval = 1.2
    private static let faintest: Float = 0.35
    /// The dot's opacity while syncing when the system asks for less motion.
    private static let stillSyncing: CGFloat = 0.6

    var state = SyncIndicatorState(dot: .hollow) {
        didSet {
            guard state != oldValue else { return }
            update()
        }
    }

    /// Muted of the page's theme.
    var color = NSColor.secondaryLabelColor {
        didSet { update() }
    }

    /// Amber of the page's theme.
    var amber = NSColor.systemOrange {
        didSet { update() }
    }

    /// Told of a click, with its mouse-down event, or of a press through accessibility, without one.
    var onClick: ((NSEvent?) -> Void)?

    private let dot = DotView()
    private let ahead = NSTextField(labelWithString: "")
    private let behind = NSTextField(labelWithString: "")
    private let word = NSTextField(labelWithString: "")

    override init(frame: NSRect) {
        super.init(frame: frame)
        addSubview(dot)
        for label in [ahead, behind, word] {
            label.font = .monospacedDigitSystemFont(ofSize: Self.fontSize, weight: .regular)
            label.isHidden = true
            addSubview(label)
        }
        word.font = .systemFont(ofSize: Self.fontSize)
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        NSWorkspace.shared.notificationCenter.addObserver(
            self, selector: #selector(displayOptionsChanged),
            name: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil)
        update()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override var mouseDownCanMoveWindow: Bool { false }
    override var isFlipped: Bool { false }

    override var intrinsicContentSize: NSSize {
        var width = Self.diameter
        let shown = [behind, ahead, word].filter { !$0.isHidden }
        for (number, label) in shown.enumerated() {
            width += label.fittingSize.width + (number == 0 ? Self.dotGap : gap(before: label))
        }
        return NSSize(width: width + Self.padding * 2, height: Self.diameter + Self.padding * 2)
    }

    /// The space between `label` and the one to its right.
    private func gap(before label: NSTextField) -> CGFloat {
        label === ahead && !behind.isHidden ? Self.arrowGap : label === word ? Self.wordGap : Self.dotGap
    }

    override func layout() {
        super.layout()
        let dotFrame = NSRect(
            x: bounds.maxX - Self.padding - Self.diameter, y: Self.padding, width: Self.diameter, height: Self.diameter)
        dot.frame = dotFrame
        // Each label's capitals are centred on the dot.
        var right = dotFrame.minX
        for (number, label) in [behind, ahead, word].filter({ !$0.isHidden }).enumerated() {
            let size = label.fittingSize
            right -= number == 0 ? Self.dotGap : gap(before: label)
            let font = label.font ?? .systemFont(ofSize: Self.fontSize)
            let baseline = dotFrame.midY - font.capHeight / 2
            let y = baseline - (size.height - label.firstBaselineOffsetFromTop)
            label.frame = NSRect(x: right - size.width, y: y, width: size.width, height: size.height).integral
            right -= size.width
        }
    }

    /// The whole view is one target: the labels and the dot never take the click.
    override func hitTest(_ point: NSPoint) -> NSView? {
        guard let superview else { return nil }
        return bounds.contains(convert(point, from: superview)) ? self : nil
    }

    /// The first click in an inactive window reaches the indicator too, so one click always opens the popover.
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseDown(with event: NSEvent) {
        onClick?(event)
    }

    override func accessibilityPerformPress() -> Bool {
        onClick?(nil)
        return onClick != nil
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        updateBreathing()
    }

    @objc private func displayOptionsChanged() {
        updateBreathing()
    }

    private func update() {
        let conflict = state.dot == .conflict
        dot.color = conflict ? amber : color
        dot.isFilled = state.dot != .hollow
        ahead.stringValue = "↑\(state.ahead)"
        ahead.isHidden = state.ahead <= 0
        behind.stringValue = "↓\(state.behind)"
        behind.isHidden = state.behind <= 0
        ahead.textColor = color
        behind.textColor = color
        if conflict {
            word.stringValue = String(localized: "Conflict")
            word.textColor = amber
        } else if state.notSynced {
            word.stringValue = String(localized: "Not synced")
            word.textColor = color
        }
        word.isHidden = !conflict && !state.notSynced
        invalidateIntrinsicContentSize()
        needsLayout = true
        updateBreathing()
        updateAccessibility()
    }

    private func updateBreathing() {
        let key = "breathing"
        guard state.isSyncing, window != nil else {
            dot.layer?.removeAnimation(forKey: key)
            dot.alphaValue = 1
            return
        }
        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            dot.layer?.removeAnimation(forKey: key)
            dot.alphaValue = Self.stillSyncing
            return
        }
        dot.alphaValue = 1
        guard dot.layer?.animation(forKey: key) == nil else { return }
        let animation = CABasicAnimation(keyPath: "opacity")
        animation.fromValue = 1
        animation.toValue = Self.faintest
        animation.duration = Self.breath / 2
        animation.autoreverses = true
        animation.repeatCount = .infinity
        animation.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        dot.layer?.add(animation, forKey: key)
    }

    private func updateAccessibility() {
        var parts: [String] = switch state.dot {
        case .hollow: [String(localized: "Saved")]
        case .filled: [String(localized: "Unsaved changes")]
        case .conflict: [String(localized: "Conflict")]
        }
        if state.ahead > 0 { parts.append(String(format: String(localized: "%lld to send"), state.ahead)) }
        if state.behind > 0 { parts.append(String(format: String(localized: "%lld to bring in"), state.behind)) }
        if state.isSyncing { parts.append(String(localized: "Syncing")) }
        if state.notSynced, state.dot != .conflict { parts.append(String(localized: "Not synced")) }
        setAccessibilityLabel(parts.joined(separator: ", "))
    }
}

/// The indicator's dot: a circle drawn in `color`, filled or outlined, on its own layer so it can breathe.
@MainActor
private final class DotView: NSView {
    var color = NSColor.secondaryLabelColor {
        didSet { needsDisplay = true }
    }

    var isFilled = false {
        didSet { if isFilled != oldValue { needsDisplay = true } }
    }

    private static let stroke: CGFloat = 1.3

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func draw(_ dirtyRect: NSRect) {
        let inset = Self.stroke / 2
        let circle = NSBezierPath(ovalIn: bounds.insetBy(dx: inset, dy: inset))
        color.set()
        if isFilled { circle.fill() }
        circle.lineWidth = Self.stroke
        circle.stroke()
    }
}
