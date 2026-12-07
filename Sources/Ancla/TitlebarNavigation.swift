import AppKit

/// Back and forward arrows next to the window buttons. They rest invisible, appear when the pointer moves anywhere
/// in the window, and fade out a moment after it stops or when a key is pressed.
@MainActor
final class TitlebarNavigation: NSTitlebarAccessoryViewController {
    static let symbolSize: CGFloat = 15
    static let fadeIn: TimeInterval = 0.15
    static let fadeOut: TimeInterval = 0.2
    static let restDelay: Duration = .milliseconds(1500)

    private let backButton = TitlebarButton()
    private let forwardButton = TitlebarButton()
    private var hideTask: Task<Void, Never>?
    private var trackingArea: NSTrackingArea?
    private var centerY: NSLayoutConstraint?
    private weak var trackedView: NSView?

    var onBack: (() -> Void)?
    var onForward: (() -> Void)?

    /// Muted of the page's theme.
    var tint: NSColor = .secondaryLabelColor {
        didSet {
            backButton.contentTintColor = tint
            forwardButton.contentTintColor = tint
        }
    }

    override init(nibName: NSNib.Name?, bundle: Bundle?) {
        super.init(nibName: nil, bundle: nil)
        layoutAttribute = .left
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func loadView() {
        configure(backButton, symbol: "chevron.left", label: String(localized: "Back"), action: #selector(back(_:)))
        configure(forwardButton, symbol: "chevron.right", label: String(localized: "Forward"), action: #selector(forward(_:)))
        let stack = NSStackView(views: [backButton, forwardButton])
        stack.orientation = .horizontal
        stack.spacing = 6
        stack.edgeInsets = NSEdgeInsets(top: 0, left: 8, bottom: 0, right: 4)
        stack.alignment = .centerY
        let container = TitlebarContainer(frame: NSRect(x: 0, y: 0, width: 64, height: 28))
        stack.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(stack)
        let centerY = stack.centerYAnchor.constraint(equalTo: container.centerYAnchor)
        self.centerY = centerY
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            centerY,
        ])
        container.alphaValue = 0
        view = container
        update(canGoBack: false, canGoForward: false)
    }

    /// Lines the arrows up with the window buttons, whose height in the title bar depends on its style.
    override func viewDidLayout() {
        super.viewDidLayout()
        guard let centerY, let close = view.window?.standardWindowButton(.closeButton),
              let closeParent = close.superview
        else { return }
        let buttonMid = view.convert(NSPoint(x: 0, y: close.frame.midY), from: closeParent).y
        let offset = (view.isFlipped ? 1 : -1) * (buttonMid - view.bounds.midY)
        let rounded = offset.rounded()
        if centerY.constant != rounded { centerY.constant = rounded }
    }

    private func configure(_ button: NSButton, symbol: String, label: String, action: Selector) {
        let configuration = NSImage.SymbolConfiguration(pointSize: Self.symbolSize, weight: .regular)
        button.image = NSImage(systemSymbolName: symbol, accessibilityDescription: label)?
            .withSymbolConfiguration(configuration)
        button.imagePosition = .imageOnly
        button.isBordered = false
        button.bezelStyle = .regularSquare
        button.contentTintColor = tint
        button.target = self
        button.action = action
        button.toolTip = label
    }

    @objc private func back(_ sender: Any?) { onBack?() }
    @objc private func forward(_ sender: Any?) { onForward?() }

    func update(canGoBack: Bool, canGoForward: Bool) {
        backButton.isEnabled = canGoBack
        forwardButton.isEnabled = canGoForward
    }

    /// Watches pointer moves over `content`, the window's content view.
    func track(_ content: NSView) {
        if let trackingArea, let trackedView { trackedView.removeTrackingArea(trackingArea) }
        let area = NSTrackingArea(
            rect: .zero, options: [.mouseMoved, .activeInKeyWindow, .inVisibleRect], owner: self, userInfo: nil)
        content.addTrackingArea(area)
        trackingArea = area
        trackedView = content
    }

    override func mouseMoved(with event: NSEvent) {
        reveal()
    }

    /// Shows the arrows and hides them again after a rest.
    func reveal() {
        setVisible(true)
        hideTask?.cancel()
        hideTask = Task { [weak self] in
            try? await Task.sleep(for: Self.restDelay)
            guard !Task.isCancelled else { return }
            self?.setVisible(false)
        }
    }

    /// Hides the arrows at once (a key was pressed).
    func conceal() {
        hideTask?.cancel()
        hideTask = nil
        setVisible(false)
    }

    #if ANCLA_DEVELOPMENT
    /// Shows the arrows with no fade and no timer, for snapshots.
    func showForSnapshot() {
        hideTask?.cancel()
        hideTask = nil
        view.alphaValue = 1
    }
    #endif

    private func setVisible(_ visible: Bool) {
        let target: CGFloat = visible ? 1 : 0
        guard view.alphaValue != target else { return }
        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            view.alphaValue = target
            return
        }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = visible ? Self.fadeIn : Self.fadeOut
            view.animator().alphaValue = target
        }
    }
}

/// A title-bar button that never starts a window drag.
private final class TitlebarButton: NSButton {
    override var mouseDownCanMoveWindow: Bool { false }
}

private final class TitlebarContainer: NSView {
    override var mouseDownCanMoveWindow: Bool { false }
}
