import AnclaEditor
import AppKit

/// Builds the editor's text view on TextKit 2. The view must never fall back to TextKit 1: reading
/// `NSTextView.layoutManager` or `NSTextContainer.layoutManager` switches it for good, so nothing here or elsewhere
/// touches them. Debug builds stop on the switch.
@MainActor
enum TextKitSetup {
    static func makeTextView(columnWidth: CGFloat, theme: ThemeAttributes) -> EditorTextView {
        installTextKit1Guard()
        let contentStorage = NSTextContentStorage()
        let layoutManager = NSTextLayoutManager()
        let container = NSTextContainer(size: NSSize(width: columnWidth, height: CGFloat.greatestFiniteMagnitude))
        container.widthTracksTextView = false
        layoutManager.textContainer = container
        let blocks = BlockLayoutDelegate()
        layoutManager.delegate = blocks
        contentStorage.addTextLayoutManager(layoutManager)

        let view = EditorTextView(frame: NSRect(x: 0, y: 0, width: columnWidth, height: 100), textContainer: container)
        view.blockLayoutDelegate = blocks
        view.isRichText = false
        view.importsGraphics = false
        view.allowsUndo = true
        view.usesFindBar = true
        view.isIncrementalSearchingEnabled = true
        view.usesFontPanel = false
        view.usesRuler = false
        view.allowsImageEditing = false
        view.isAutomaticQuoteSubstitutionEnabled = false
        view.isAutomaticDashSubstitutionEnabled = false
        view.isAutomaticTextReplacementEnabled = false
        view.isAutomaticSpellingCorrectionEnabled = false
        view.isAutomaticLinkDetectionEnabled = false
        view.isAutomaticDataDetectionEnabled = false
        view.smartInsertDeleteEnabled = false
        view.isHorizontallyResizable = false
        view.isVerticallyResizable = true
        view.autoresizingMask = [.width]
        view.minSize = NSSize(width: 0, height: 0)
        view.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        view.drawsBackground = true
        view.backgroundColor = theme.paper
        view.insertionPointColor = theme.ink
        view.typingAttributes = theme.base
        return view
    }

    private static var guardInstalled = false

    private static func installTextKit1Guard() {
        #if DEBUG
            guard !guardInstalled else { return }
            guardInstalled = true
            NotificationCenter.default.addObserver(
                forName: NSTextView.willSwitchToNSLayoutManagerNotification, object: nil, queue: nil
            ) { _ in
                assertionFailure("TextKit 1 fallback")
            }
        #endif
    }
}
