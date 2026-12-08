import AppKit

/// The page shown while no note is open: one line and a button that opens a folder.
@MainActor
final class WelcomeViewController: NSViewController {
    enum Message {
        case start, noNotes, unreadable

        var text: String {
            switch self {
            case .start: String(localized: "Open a folder of notes to begin.")
            case .noNotes: String(localized: "This folder has no notes yet.")
            case .unreadable: String(localized: "This folder could not be read.")
            }
        }
    }

    /// Paper and muted text of the default theme, by day.
    private static let paper = NSColor(srgbRed: 0xf9 / 255, green: 0xf9 / 255, blue: 0xf7 / 255, alpha: 1)
    private static let muted = NSColor(srgbRed: 0x6f / 255, green: 0x6c / 255, blue: 0x66 / 255, alpha: 1)

    var message: Message = .start {
        didSet { label.stringValue = message.text }
    }

    private let label = NSTextField(labelWithString: "")
    private let onOpen: @MainActor () -> Void

    init(onOpen: @escaping @MainActor () -> Void) {
        self.onOpen = onOpen
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func loadView() {
        let view = NSView()
        view.wantsLayer = true
        view.layer?.backgroundColor = Self.paper.cgColor
        // The paper is a day colour: controls drawn on it use the light appearance.
        view.appearance = NSAppearance(named: .aqua)

        label.stringValue = message.text
        label.font = .systemFont(ofSize: 13)
        label.textColor = Self.muted
        label.alignment = .center

        let button = NSButton(title: String(localized: "Open Folder…"), target: self, action: #selector(openFolder(_:)))
        button.bezelStyle = .push
        button.controlSize = .regular

        let stack = NSStackView(views: [label, button])
        stack.orientation = .vertical
        stack.alignment = .centerX
        stack.spacing = 16
        stack.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.centerXAnchor.constraint(equalTo: view.safeAreaLayoutGuide.centerXAnchor),
            stack.centerYAnchor.constraint(equalTo: view.safeAreaLayoutGuide.centerYAnchor),
            stack.leadingAnchor.constraint(greaterThanOrEqualTo: view.leadingAnchor, constant: 24),
        ])
        self.view = view
    }

    @objc private func openFolder(_ sender: Any?) {
        onOpen()
    }

    /// A window styled like the note windows, showing this page.
    static func makeWindow(controller: WelcomeViewController) -> NSWindow {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 900, height: 760),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered, defer: false)
        window.title = "Ancla"
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.isReleasedWhenClosed = false
        window.contentViewController = controller
        window.setContentSize(NSSize(width: 900, height: 760))
        SnapshotMode.center(window)
        return window
    }
}
