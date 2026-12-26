import AnclaEditor
import AppKit

/// The start of a linked note, shown over the page while the pointer rests on the link: the note's name in Ink and
/// its folder in Muted, then the excerpt styled as the page styles it, smaller. A raised surface like the floating
/// panels: paper, 10 pt corners, a Rule border and a soft shadow. Text taller than the surface fades out at its
/// bottom edge. It never takes the keyboard; a click on it follows the link.
@MainActor
final class LinkPreviewView: NSView {
    static let width: CGFloat = 380
    static let maximumTextHeight: CGFloat = 200
    static let padding = NSSize(width: 14, height: 10)
    static let headerGap: CGFloat = 8
    static let cornerRadius: CGFloat = 10
    static let fadeHeight: CGFloat = 32
    static let minimumTextHeight: CGFloat = 48
    /// The excerpt's text size, relative to the page's.
    static let textScale = 0.85

    /// A click on the preview, with the keys held.
    var onClick: ((NSEvent.ModifierFlags) -> Void)?
    /// The pointer left the preview.
    var onExit: (() -> Void)?
    /// The scroll wheel turned over the preview.
    var onScroll: ((NSEvent) -> Void)?

    private let surface = FlippedView()
    private let header = NSTextField(labelWithString: "")
    private let rule = NSView()
    private let clip = FlippedView()
    private var textView: EditorTextView?
    private let fade = FadeView()
    private var trackingArea: NSTrackingArea?

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.masksToBounds = false
        surface.wantsLayer = true
        surface.layer?.masksToBounds = true
        surface.layer?.cornerRadius = Self.cornerRadius
        surface.layer?.borderWidth = 1
        addSubview(surface)
        header.lineBreakMode = .byTruncatingMiddle
        header.maximumNumberOfLines = 1
        header.cell?.truncatesLastVisibleLine = true
        surface.addSubview(header)
        rule.wantsLayer = true
        surface.addSubview(rule)
        clip.wantsLayer = true
        clip.layer?.masksToBounds = true
        surface.addSubview(clip)
        clip.addSubview(fade)
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override var mouseDownCanMoveWindow: Bool { false }
    override var acceptsFirstResponder: Bool { false }

    /// The preview takes every click inside it: the text under it is not reached and nothing in it is selected.
    override func hitTest(_ point: NSPoint) -> NSView? {
        guard !isHidden, let superview else { return nil }
        return frame.contains(point) && bounds.contains(convert(point, from: superview)) ? self : nil
    }

    override func mouseDown(with event: NSEvent) {
        onClick?(event.modifierFlags)
    }

    override func scrollWheel(with event: NSEvent) {
        onScroll?(event)
    }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .pointingHand)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingArea { removeTrackingArea(trackingArea) }
        let area = NSTrackingArea(
            rect: .zero, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self,
            userInfo: nil)
        addTrackingArea(area)
        trackingArea = area
    }

    override func mouseExited(with event: NSEvent) {
        onExit?()
    }

    /// The height the preview would take with no limit, as last shown.
    private(set) var naturalHeight: CGFloat = 0

    /// Fills the preview with `preview` in `theme` (the page's), at most `maximumWidth` points wide and
    /// `maximumHeight` tall; the text is cut to fit, never shorter than a few lines.
    func show(
        _ preview: LinkPreviewLoader.Preview, theme page: ThemeAttributes, maximumWidth: CGFloat,
        maximumHeight: CGFloat = .greatestFiniteMagnitude
    ) {
        let contrast = page.theme.palette(page.variant, increasedContrast: true) == page.palette
        let theme = ThemeAttributes(
            theme: page.theme, variant: page.variant, scale: page.scale * Self.textScale, increasedContrast: contrast)
        let width = min(Self.width, max(200, maximumWidth)).rounded()
        let textWidth = width - 2 * Self.padding.width

        // The header: the note's name, then its folder.
        let type = PanelType(bodySize: page.theme.typography.bodySize, scale: page.scale)
        let family = page.theme.typography.body
        let name = (preview.path as NSString).lastPathComponent
        let folder = (preview.path as NSString).deletingLastPathComponent
        let title = NSMutableAttributedString(string: name, attributes: [
            .font: FontRegistry.font(family, weight: .semibold, italic: false, size: CGFloat(type.size)),
            .foregroundColor: page.ink,
        ])
        if !folder.isEmpty {
            title.append(NSAttributedString(string: "  " + folder, attributes: [
                .font: FontRegistry.font(family, weight: .regular, italic: false, size: CGFloat(type.smallSize)),
                .foregroundColor: page.muted,
            ]))
        }
        header.attributedStringValue = title
        let headerHeight = ceil(header.fittingSize.height)

        // The excerpt, styled with every marker hidden, as the page shows lines away from the caret.
        let view = TextKitSetup.makeTextView(columnWidth: textWidth, theme: theme)
        view.isEditable = false
        view.isSelectable = false
        view.allowsUndo = false
        view.textContainerInset = .zero
        view.textContainer?.lineFragmentPadding = 0
        view.drawsBackground = false
        view.setAccessibilityElement(false)
        let applier = StyleApplier(theme: theme)
        applier.math = nil
        applier.columnWidth = textWidth
        applier.pixelScale = window?.backingScaleFactor ?? 2
        if let storage = view.textStorage {
            storage.setAttributedString(NSAttributedString(string: preview.excerpt.text, attributes: theme.base))
            applier.apply(
                preview.rendering, revealed: RevealedLines([]),
                ranges: [UTF16Range(location: 0, length: storage.length)], to: storage)
        }
        view.frame = NSRect(x: 0, y: 0, width: textWidth, height: 10)
        var textHeight: CGFloat = 0
        if let layout = view.textLayoutManager {
            layout.ensureLayout(for: layout.documentRange)
            textHeight = ceil(layout.usageBoundsForTextContainer.height)
        }
        view.frame = NSRect(x: 0, y: 0, width: textWidth, height: max(textHeight, 1))
        textView?.removeFromSuperview()
        clip.addSubview(view, positioned: .below, relativeTo: fade)
        textView = view
        let chrome = Self.padding.height + headerHeight + Self.headerGap + 1 + Self.headerGap + Self.padding.height
        naturalHeight = ceil(chrome + min(textHeight, Self.maximumTextHeight))
        let fitting = max(Self.minimumTextHeight, floor(maximumHeight - chrome))
        let shownHeight = min(textHeight, Self.maximumTextHeight, fitting)
        let fades = textHeight > shownHeight || preview.excerpt.isCut

        // Layout, top to bottom, in the flipped surface.
        let height = chrome + shownHeight
        setFrameSize(NSSize(width: width, height: ceil(height)))
        surface.frame = bounds
        var y = Self.padding.height
        header.frame = NSRect(x: Self.padding.width, y: y, width: textWidth, height: headerHeight)
        y += headerHeight + Self.headerGap
        rule.frame = NSRect(x: 0, y: y, width: width, height: 1)
        y += 1 + Self.headerGap
        clip.frame = NSRect(x: Self.padding.width, y: y, width: textWidth, height: shownHeight)

        // Colours.
        surface.layer?.backgroundColor = page.paper.cgColor
        surface.layer?.borderColor = page.rule.cgColor
        rule.layer?.backgroundColor = page.rule.cgColor
        layer?.shadowColor = ThemeAttributes.color(page.palette.shadow).cgColor
        layer?.shadowOpacity = Float(page.palette.shadowOpacity)
        layer?.shadowRadius = 12
        layer?.shadowOffset = CGSize(width: 0, height: -8)
        layer?.shadowPath = CGPath(
            roundedRect: bounds, cornerWidth: Self.cornerRadius, cornerHeight: Self.cornerRadius, transform: nil)
        fade.isHidden = !fades
        let fadeHeight = min(Self.fadeHeight, shownHeight)
        fade.frame = NSRect(x: 0, y: shownHeight - fadeHeight, width: textWidth, height: fadeHeight)
        fade.paper = page.paper

        let visible = Self.visibleText(view.textStorage, hiddenFont: theme.hiddenFont)
        setAccessibilityLabel(String(format: String(localized: "Preview of %@"), name))
        setAccessibilityHelp(visible)
        window?.invalidateCursorRects(for: self)
        isHidden = false
    }

    /// The characters a reader sees: the hidden markers left out.
    private static func visibleText(_ storage: NSTextStorage?, hiddenFont: NSFont) -> String {
        guard let storage else { return "" }
        var result = ""
        let text = storage.string as NSString
        storage.enumerateAttribute(.font, in: NSRange(location: 0, length: storage.length)) { font, range, _ in
            if (font as? NSFont) != hiddenFont { result += text.substring(with: range) }
        }
        return result
    }
}

/// Paper that grows opaque downwards, over the bottom of text cut short.
@MainActor
private final class FadeView: NSView {
    var paper = NSColor.white {
        didSet { needsDisplay = true }
    }

    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func draw(_ dirtyRect: NSRect) {
        NSGradient(starting: paper.withAlphaComponent(0), ending: paper)?.draw(in: bounds, angle: 90)
    }
}

/// A view whose origin is its top-left corner.
@MainActor
private final class FlippedView: NSView {
    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}
