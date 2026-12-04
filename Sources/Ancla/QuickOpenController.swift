import AnclaEditor
import AppKit

/// Quick open: a box centred in a note window where typing part of a note's path lists the notes that match. Return
/// opens the selected note, ⌘Return opens it in a new window, Escape or a click outside the box closes it.
@MainActor
final class QuickOpenController: NSObject, NSTextFieldDelegate, NSTableViewDataSource, NSTableViewDelegate {
    static let width: CGFloat = 500
    static let rowHeight: CGFloat = 26
    static let visibleRows = 10
    static let margin: CGFloat = 8
    static let fadeDuration: TimeInterval = 0.15
    /// Below `windowSizeStayPut`, so the box's preferred size never resizes the window.
    private static let yieldingPriority = NSLayoutConstraint.Priority(NSLayoutConstraint.Priority.windowSizeStayPut.rawValue - 10)
    private static let returnKeyCode: UInt16 = 36
    private static let enterKeyCode: UInt16 = 76

    /// The note paths to search, in the order shown before anything is typed.
    var paths: () -> [String] = { [] }
    /// A note was chosen: its path, and whether it opens in a new window.
    var onOpen: ((String, Bool) -> Void)?
    /// The box closed without opening a note, or before opening one.
    var onClose: (() -> Void)?

    private let box = QuickOpenBox()
    private let field = NSTextField()
    private let table = NSTableView()
    private let scroll = NSScrollView()
    private let empty = NSTextField(labelWithString: String(localized: "No notes match."))
    private let hint = NSTextField(
        labelWithString: String(localized: "Return opens · ⌘Return opens in a new window · Esc closes"))
    private var scrollHeight: NSLayoutConstraint?
    private var colors = QuickOpenColors()
    private var candidates: [QuickOpenMatcher.Candidate] = []
    private var matches: [QuickOpenMatcher.Match] = []
    private var mouseMonitor: Any?
    private var resizeObserver: (any NSObjectProtocol)?
    /// The field's own editor, so its caret colour never leaks into other fields of the window.
    private let editor = NSTextView()

    var isVisible: Bool { box.superview != nil }
    var query: String { field.stringValue }
    var resultPaths: [String] { matches.map(\.path) }

    override init() {
        super.init()
        build()
    }

    // MARK: - Showing

    /// Shows the box over `host`, centred, with the field focused and its text selected.
    func show(in host: NSView) {
        if box.superview !== host {
            box.removeFromSuperview()
            box.translatesAutoresizingMaskIntoConstraints = false
            host.addSubview(box, positioned: .above, relativeTo: nil)
            // In a small window the box moves up, then narrows and lists fewer rows, and never makes the window
            // grow: these give way below the window's own size.
            let centerY = box.centerYAnchor.constraint(equalTo: host.centerYAnchor)
            centerY.priority = Self.yieldingPriority - 10
            let width = box.widthAnchor.constraint(equalToConstant: Self.width)
            width.priority = Self.yieldingPriority
            NSLayoutConstraint.activate([
                box.centerXAnchor.constraint(equalTo: host.centerXAnchor),
                width,
                box.leadingAnchor.constraint(greaterThanOrEqualTo: host.leadingAnchor, constant: Self.margin),
                centerY,
                box.topAnchor.constraint(greaterThanOrEqualTo: host.safeAreaLayoutGuide.topAnchor, constant: Self.margin),
                host.bottomAnchor.constraint(greaterThanOrEqualTo: box.bottomAnchor, constant: Self.margin),
            ])
            candidates = QuickOpenMatcher.prepare(paths())
            field.stringValue = ""
            update()
            watchSize(of: host)
            if !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
                box.alphaValue = 0
                NSAnimationContext.runAnimationGroup { context in
                    context.duration = Self.fadeDuration
                    box.animator().alphaValue = 1
                }
            } else {
                box.alphaValue = 1
            }
            watchClicksOutside()
        }
        host.window?.makeFirstResponder(field)
        field.currentEditor()?.selectAll(nil)
    }

    /// Removes the box. Returns true when it was showing. With `restoringFocus`, `onClose` runs.
    @discardableResult
    func close(restoringFocus: Bool = true) -> Bool {
        guard isVisible else { return false }
        if let mouseMonitor { NSEvent.removeMonitor(mouseMonitor) }
        mouseMonitor = nil
        if let resizeObserver { NotificationCenter.default.removeObserver(resizeObserver) }
        resizeObserver = nil
        box.removeFromSuperview()
        if restoringFocus { onClose?() }
        return true
    }

    /// Reads the note paths again, keeping what was typed; for when the folder's index was rebuilt.
    func reloadPaths() {
        guard isVisible else { return }
        let selected = table.selectedRow >= 0 && table.selectedRow < matches.count ? matches[table.selectedRow].path : nil
        candidates = QuickOpenMatcher.prepare(paths())
        update()
        if let selected, let row = matches.firstIndex(where: { $0.path == selected }) { restoreSelection(row) }
    }

    /// The field editor for `client` when it is the box's field.
    func fieldEditor(for client: Any?) -> NSTextView? {
        (client as AnyObject?) === field ? editor : nil
    }

    /// Sets the text typed in the field, as if typed, and lists the matches.
    func setQuery(_ text: String) {
        field.stringValue = text
        update()
    }

    func setTheme(_ theme: ThemeAttributes) {
        colors = QuickOpenColors(theme)
        box.appearance = NSAppearance(named: theme.variant == .night ? .darkAqua : .aqua)
        box.setColors(paper: theme.paper, rule: theme.rule, shadow: ThemeAttributes.color(theme.palette.shadow),
                      opacity: Float(theme.palette.shadowOpacity))
        field.textColor = colors.ink
        field.placeholderAttributedString = NSAttributedString(
            string: String(localized: "Open a note"),
            attributes: [.foregroundColor: colors.muted, .font: field.font ?? NSFont.systemFont(ofSize: 16)])
        editor.insertionPointColor = colors.ink
        empty.textColor = colors.muted
        hint.textColor = colors.muted
        let selected = table.selectedRow
        table.reloadData()
        restoreSelection(selected)
    }

    /// A click anywhere in the window outside the box closes it; the click then does what it does.
    private func watchClicksOutside() {
        guard mouseMonitor == nil else { return }
        mouseMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] event in
            MainActor.assumeIsolated {
                guard let self, self.isVisible, event.window === self.box.window else { return }
                let point = self.box.convert(event.locationInWindow, from: nil)
                if !self.box.bounds.contains(point) { self.close() }
            }
            return event
        }
    }

    /// The list shows as many whole rows as fit when the window changes size.
    private func watchSize(of host: NSView) {
        if let resizeObserver { NotificationCenter.default.removeObserver(resizeObserver) }
        host.postsFrameChangedNotifications = true
        resizeObserver = NotificationCenter.default.addObserver(
            forName: NSView.frameDidChangeNotification, object: host, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.fitRows() }
        }
    }

    /// Sizes the list to whole rows: the matches, at most `visibleRows`, and no more than fit in the window.
    private func fitRows() {
        var rows = min(matches.count, Self.visibleRows)
        if let host = box.superview {
            let chrome = 12 + field.intrinsicContentSize.height + 12 + 1 + 4 + 6 + hint.intrinsicContentSize.height + 8
            let room = host.bounds.height - host.safeAreaInsets.top - 2 * Self.margin - chrome
            rows = min(rows, Int((room / Self.rowHeight).rounded(.down)))
        }
        scrollHeight?.constant = CGFloat(max(rows, 1)) * Self.rowHeight
    }

    // MARK: - Results

    private func update() {
        matches = QuickOpenMatcher.rank(field.stringValue, candidates: candidates)
        table.reloadData()
        fitRows()
        empty.isHidden = !matches.isEmpty
        scroll.isHidden = matches.isEmpty
        restoreSelection(0)
    }

    private func restoreSelection(_ row: Int) {
        guard !matches.isEmpty else { return }
        let row = min(max(row, 0), matches.count - 1)
        table.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
        table.scrollRowToVisible(row)
    }

    /// Selects the row `delta` rows below the selected one (above when negative), as the arrow keys do.
    func moveSelection(by delta: Int) {
        guard !matches.isEmpty else { return }
        restoreSelection(table.selectedRow + delta)
    }

    private func openSelected(newWindow: Bool) {
        let row = table.selectedRow
        guard row >= 0, row < matches.count else {
            NSSound.beep()
            return
        }
        let path = matches[row].path
        close()
        onOpen?(path, newWindow)
    }

    @objc private func rowClicked(_ sender: Any?) {
        let row = table.clickedRow
        guard row >= 0, row < matches.count else { return }
        table.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
        let command = NSApp.currentEvent?.modifierFlags.contains(.command) ?? false
        openSelected(newWindow: command)
    }

    // MARK: - NSTextFieldDelegate

    func controlTextDidChange(_ obj: Notification) {
        // A dead key shows its accent as marked text until the next key; the list waits for the composed letter.
        if (field.currentEditor() as? NSTextView)?.hasMarkedText() == true { return }
        update()
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        switch selector {
        case #selector(NSResponder.moveUp(_:)), #selector(NSResponder.insertBacktab(_:)):
            moveSelection(by: -1)
        case #selector(NSResponder.moveDown(_:)), #selector(NSResponder.insertTab(_:)):
            moveSelection(by: 1)
        case #selector(NSResponder.scrollPageUp(_:)), #selector(NSResponder.pageUp(_:)):
            moveSelection(by: -Self.visibleRows)
        case #selector(NSResponder.scrollPageDown(_:)), #selector(NSResponder.pageDown(_:)):
            moveSelection(by: Self.visibleRows)
        case #selector(NSResponder.insertNewline(_:)), #selector(NSResponder.insertNewlineIgnoringFieldEditor(_:)):
            let command = NSApp.currentEvent?.modifierFlags.contains(.command) ?? false
            openSelected(newWindow: command)
        case #selector(NSResponder.cancelOperation(_:)):
            close()
        default:
            return false
        }
        return true
    }

    /// ⌘Return reaches the window as a key equivalent before the field sees it.
    fileprivate func handleKeyEquivalent(_ event: NSEvent) -> Bool {
        let modifiers = event.modifierFlags.intersection([.shift, .command, .option, .control])
        guard modifiers == [.command], event.keyCode == Self.returnKeyCode || event.keyCode == Self.enterKeyCode
        else { return false }
        openSelected(newWindow: true)
        return true
    }

    // MARK: - NSTableViewDataSource, NSTableViewDelegate

    func numberOfRows(in tableView: NSTableView) -> Int { matches.count }

    func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? {
        let view = QuickOpenRowView()
        view.selectionColor = colors.code
        return view
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let cell = QuickOpenCell()
        cell.show(path: matches[row].path, colors: colors)
        return cell
    }

    // MARK: - Building

    private func build() {
        box.controller = self
        editor.isFieldEditor = true
        editor.isRichText = false

        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.font = .systemFont(ofSize: 16)
        field.usesSingleLineMode = true
        field.cell?.isScrollable = true
        field.cell?.wraps = false
        field.delegate = self
        field.setAccessibilityLabel(String(localized: "Quick Open"))
        field.translatesAutoresizingMaskIntoConstraints = false

        let hairline = RuleView()
        hairline.translatesAutoresizingMaskIntoConstraints = false
        box.hairline = hairline

        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("note"))
        column.resizingMask = .autoresizingMask
        table.addTableColumn(column)
        table.headerView = nil
        table.style = .plain
        table.rowHeight = Self.rowHeight
        table.intercellSpacing = .zero
        table.backgroundColor = .clear
        table.gridStyleMask = []
        table.columnAutoresizingStyle = .uniformColumnAutoresizingStyle
        table.refusesFirstResponder = true
        table.allowsEmptySelection = false
        table.dataSource = self
        table.delegate = self
        table.target = self
        table.action = #selector(rowClicked(_:))
        table.setAccessibilityLabel(String(localized: "Matching Notes"))

        scroll.documentView = table
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.borderType = .noBorder
        scroll.scrollerStyle = .overlay
        scroll.translatesAutoresizingMaskIntoConstraints = false

        empty.font = .systemFont(ofSize: 13)
        empty.translatesAutoresizingMaskIntoConstraints = false
        empty.isHidden = true
        hint.font = .systemFont(ofSize: 11)
        hint.lineBreakMode = .byTruncatingTail
        hint.translatesAutoresizingMaskIntoConstraints = false

        let content = box.content
        for view in [field, hairline, scroll, empty, hint] { content.addSubview(view) }
        let height = scroll.heightAnchor.constraint(equalToConstant: Self.rowHeight)
        height.priority = Self.yieldingPriority
        scrollHeight = height
        NSLayoutConstraint.activate([
            field.topAnchor.constraint(equalTo: content.topAnchor, constant: 12),
            field.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 16),
            content.trailingAnchor.constraint(equalTo: field.trailingAnchor, constant: 16),
            hairline.topAnchor.constraint(equalTo: field.bottomAnchor, constant: 12),
            hairline.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            hairline.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            hairline.heightAnchor.constraint(equalToConstant: 1),
            scroll.topAnchor.constraint(equalTo: hairline.bottomAnchor, constant: 4),
            scroll.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            height,
            scroll.heightAnchor.constraint(greaterThanOrEqualToConstant: Self.rowHeight),
            empty.centerYAnchor.constraint(equalTo: scroll.centerYAnchor),
            empty.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 16),
            hint.topAnchor.constraint(equalTo: scroll.bottomAnchor, constant: 6),
            hint.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 16),
            content.trailingAnchor.constraint(greaterThanOrEqualTo: hint.trailingAnchor, constant: 16),
            content.bottomAnchor.constraint(equalTo: hint.bottomAnchor, constant: 8),
        ])
    }
}

/// The theme's colours as quick open uses them.
@MainActor
struct QuickOpenColors {
    var ink = NSColor.labelColor
    var muted = NSColor.secondaryLabelColor
    /// Muted, readable on the selected row's Code background.
    var mutedOnCode = NSColor.secondaryLabelColor
    var code = NSColor.selectedContentBackgroundColor
    var rule = NSColor.separatorColor

    init() {}

    init(_ theme: ThemeAttributes) {
        ink = theme.ink
        muted = theme.muted
        mutedOnCode = theme.codeLabel
        code = theme.code
        rule = theme.rule
    }
}

/// The raised surface of quick open: paper, a Rule border, 10 pt corners and two soft shadows, one wide and one
/// close.
@MainActor
private final class QuickOpenBox: NSView {
    static let cornerRadius: CGFloat = 10

    weak var controller: QuickOpenController?
    let content = NSView()
    var hairline: RuleView?
    /// Carries the close shadow; the box's own layer carries the wide one.
    private let near = NSView()

    init() {
        super.init(frame: NSRect(x: 0, y: 0, width: QuickOpenController.width, height: 200))
        wantsLayer = true
        layer?.masksToBounds = false
        near.wantsLayer = true
        near.layer?.masksToBounds = false
        near.translatesAutoresizingMaskIntoConstraints = false
        content.wantsLayer = true
        content.layer?.masksToBounds = true
        content.layer?.cornerRadius = Self.cornerRadius
        content.layer?.borderWidth = 1
        content.translatesAutoresizingMaskIntoConstraints = false
        addSubview(near)
        near.addSubview(content)
        for (outer, inner) in [(self as NSView, near), (near, content)] {
            NSLayoutConstraint.activate([
                inner.topAnchor.constraint(equalTo: outer.topAnchor),
                inner.bottomAnchor.constraint(equalTo: outer.bottomAnchor),
                inner.leadingAnchor.constraint(equalTo: outer.leadingAnchor),
                inner.trailingAnchor.constraint(equalTo: outer.trailingAnchor),
            ])
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override var mouseDownCanMoveWindow: Bool { false }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if controller?.handleKeyEquivalent(event) == true { return true }
        return super.performKeyEquivalent(with: event)
    }

    func setColors(paper: NSColor, rule: NSColor, shadow: NSColor, opacity: Float) {
        content.layer?.backgroundColor = paper.cgColor
        content.layer?.borderColor = rule.cgColor
        hairline?.color = rule
        for (layer, offset, blur) in [(layer, 14.0, 40.0), (near.layer, 2.0, 6.0)] {
            layer?.shadowColor = shadow.cgColor
            layer?.shadowOpacity = opacity
            layer?.shadowRadius = blur / 2
            layer?.shadowOffset = CGSize(width: 0, height: -offset)
        }
    }

    override func layout() {
        super.layout()
        let path = CGPath(
            roundedRect: bounds, cornerWidth: Self.cornerRadius, cornerHeight: Self.cornerRadius, transform: nil)
        layer?.shadowPath = path
        near.layer?.shadowPath = path
    }
}

/// A one-point line in the Rule colour.
@MainActor
private final class RuleView: NSView {
    var color = NSColor.separatorColor {
        didSet { needsDisplay = true }
    }

    override func draw(_ dirtyRect: NSRect) {
        color.setFill()
        bounds.fill()
    }
}

/// A result row: the selected one sits on the Code background.
@MainActor
private final class QuickOpenRowView: NSTableRowView {
    var selectionColor = NSColor.selectedContentBackgroundColor

    override var isSelected: Bool {
        didSet {
            for case let cell as QuickOpenCell in subviews { cell.isSelected = isSelected }
        }
    }

    override func drawSelection(in dirtyRect: NSRect) {
        selectionColor.setFill()
        bounds.fill()
    }

    override var isEmphasized: Bool {
        get { false }
        set {}
    }

    /// Plain text on the selected row; the default for a selection draws its text raised.
    override var interiorBackgroundStyle: NSView.BackgroundStyle { .normal }

    override func didAddSubview(_ subview: NSView) {
        super.didAddSubview(subview)
        (subview as? QuickOpenCell)?.isSelected = isSelected
    }
}

/// The note's name in Ink at the left, its folder in Muted at the right.
@MainActor
private final class QuickOpenCell: NSView {
    private let name = PlainLabel()
    private let folder = PlainLabel()
    private var colors = QuickOpenColors()

    var isSelected = false {
        didSet { folder.textColor = isSelected ? colors.mutedOnCode : colors.muted }
    }

    init() {
        super.init(frame: NSRect(x: 0, y: 0, width: QuickOpenController.width, height: QuickOpenController.rowHeight))
        name.font = .systemFont(ofSize: 13)
        name.lineBreakMode = .byTruncatingTail
        folder.font = .systemFont(ofSize: 11.5)
        folder.lineBreakMode = .byTruncatingHead
        folder.alignment = .right
        for label in [name, folder] {
            label.translatesAutoresizingMaskIntoConstraints = false
            addSubview(label)
        }
        name.setContentCompressionResistancePriority(.defaultHigh, for: .horizontal)
        folder.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        NSLayoutConstraint.activate([
            name.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 16),
            name.centerYAnchor.constraint(equalTo: centerYAnchor),
            folder.leadingAnchor.constraint(greaterThanOrEqualTo: name.trailingAnchor, constant: 12),
            trailingAnchor.constraint(equalTo: folder.trailingAnchor, constant: 16),
            folder.firstBaselineAnchor.constraint(equalTo: name.firstBaselineAnchor),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    func show(path: String, colors: QuickOpenColors) {
        self.colors = colors
        let file = (path as NSString).lastPathComponent
        let ext = (file as NSString).pathExtension.lowercased()
        name.stringValue = ext == "md" || ext == "markdown" ? (file as NSString).deletingPathExtension : file
        folder.stringValue = (path as NSString).deletingLastPathComponent
        name.textColor = colors.ink
        folder.textColor = isSelected ? colors.mutedOnCode : colors.muted
        setAccessibilityElement(true)
        setAccessibilityRole(.staticText)
        setAccessibilityLabel(folder.stringValue.isEmpty ? name.stringValue : "\(name.stringValue), \(folder.stringValue)")
    }
}

/// A label whose text keeps its colour and weight on a selected row: it ignores the background style the table
/// hands down.
@MainActor
private final class PlainLabel: NSTextField {
    init() {
        super.init(frame: .zero)
        cell = PlainLabelCell(textCell: "")
        isEditable = false
        isSelectable = false
        isBordered = false
        drawsBackground = false
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }
}

private final class PlainLabelCell: NSTextFieldCell {
    override var backgroundStyle: NSView.BackgroundStyle {
        get { .normal }
        set {}
    }
}
