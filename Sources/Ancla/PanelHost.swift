import AnclaEditor
import AppKit
import QuartzCore
import SwiftUI

/// The content of a note window: the page between two side panels. A panel either floats over the page, inset from
/// the window's edges, and closes when typing resumes; or is pinned beside it, the page narrowing to make room, and
/// stays open. The same panel view moves between the two places.
@MainActor
final class PanelHost: NSViewController {
    static let minimumPanelWidth = CGFloat(PanelFit.minimumPanelWidth)
    static let maximumPanelWidth = CGFloat(PanelFit.maximumPanelWidth)
    static let floatingInset: CGFloat = 8
    static let editorMinimumWidth = CGFloat(PanelFit.pageMinimumWidth)
    static let minimumHeight: CGFloat = 240
    /// Distance from the window's top to a header below the window buttons, past the title bar.
    static let headerGap: CGFloat = 4
    static let slideDuration: TimeInterval = 0.22
    static let slideTiming = CAMediaTimingFunction(controlPoints: 0.22, 1, 0.36, 1)

    private enum Placement: Equatable {
        case hidden, floating, pinned
    }

    let model: PanelModel
    private let editor: EditorViewController
    private let split = PanelSplitController()
    private let leftSlot = NSViewController()
    private let rightSlot = NSViewController()
    private let leftItem: NSSplitViewItem
    private let rightItem: NSSplitViewItem
    private let editorItem: NSSplitViewItem
    private let leftPanel: PanelChromeView
    private let rightPanel: PanelChromeView
    private var placements: [PanelSide: Placement] = [.left: .hidden, .right: .hidden]
    /// The constraints holding each panel in its current place.
    private var placeConstraints: [PanelSide: [NSLayoutConstraint]] = [:]
    /// For a floating panel, the constraint between its outer edge and the window's, animated to slide it.
    private var slideConstraints: [PanelSide: NSLayoutConstraint] = [:]
    /// For a floating panel, the constraint holding it at the width in the preferences.
    private var widthConstraints: [PanelSide: NSLayoutConstraint] = [:]
    /// The panels that are visible and pinned, oldest pin first.
    private var pinOrder: [PanelSide] = []
    /// Pinned panels that float in this window because it cannot be made wide enough for them.
    private var overflow: Set<PanelSide> = []
    /// Watches mouse-downs on the title-bar strip, which never reach the page.
    private var clickMonitor: Any?
    private var resizeObserver: NSObjectProtocol?
    /// The widest the window may grow for pinned panels, besides its screen's width; the snapshot mode sets it to
    /// stand in for a narrow screen.
    var maximumWindowWidth: CGFloat?
    /// A placement update is queued after a resize.
    private var updateQueued = false

    init(editor: EditorViewController, model: PanelModel) {
        self.model = model
        self.editor = editor
        leftPanel = PanelChromeView(side: .left, content: PanelView(model: model, side: .left))
        rightPanel = PanelChromeView(side: .right, content: PanelView(model: model, side: .right))
        leftPanel.contentView.menuForRow = { [weak model] row in
            guard let model, let node = model.node(row.path) else { return nil }
            return model.onMenu?(node)
        }
        model.onShowMenu = { [weak leftPanel] path in leftPanel?.contentView.showMenu(forRow: path) }
        leftPanel.contentView.onListKey = { [weak model] key in model?.handleListKey(key) ?? false }
        leftPanel.contentView.onResignKeyboard = { [weak model] in
            if model?.selected != nil { model?.selected = nil }
        }
        leftPanel.contentView.onDoubleClickRow = { [weak model] path in model?.doubleClick(path) ?? false }
        leftSlot.view = NSView()
        rightSlot.view = NSView()
        leftItem = NSSplitViewItem(viewController: leftSlot)
        rightItem = NSSplitViewItem(viewController: rightSlot)
        editorItem = NSSplitViewItem(viewController: editor)
        super.init(nibName: nil, bundle: nil)
        for item in [leftItem, rightItem] {
            item.minimumThickness = Self.minimumPanelWidth
            item.maximumThickness = Self.maximumPanelWidth
            // Pinned panels keep their width as the window resizes; the page takes the difference.
            item.holdingPriority = NSLayoutConstraint.Priority(NSLayoutConstraint.Priority.defaultLow.rawValue + 10)
            item.canCollapse = true
            item.isCollapsed = true
        }
        editorItem.minimumThickness = Self.editorMinimumWidth
        let splitView = HairlessSplitView()
        split.splitView = splitView
        split.splitView.isVertical = true
        split.addSplitViewItem(leftItem)
        split.addSplitViewItem(editorItem)
        split.addSplitViewItem(rightItem)
        model.onInteraction = { [weak self] in self?.returnKeyboardToText() }
        model.onSelect = { [weak self] in self?.giveKeyboardToList() }
        split.isCollapsed = { [weak self] index in
            guard let self else { return true }
            return index == 0 ? self.leftItem.isCollapsed : self.rightItem.isCollapsed
        }
        splitView.onDragEnded = { [weak self] in self?.edgeDragEnded() }
        model.onToolTips = { [weak self] side, tips in
            self?.panel(side).setToolTips(tips.visible)
            self?.panel(side).contentView.setRows(tips.visibleRows)
            if side == .left { self?.panel(side).contentView.placeSearchField(tips.placedSearchField) }
        }
        setUpSearch()
    }

    // MARK: - Searching

    /// The note list's search field, laid over its place in the panel while the panel searches.
    let searchField = PanelSearchField()

    private func setUpSearch() {
        leftPanel.contentView.addSearchField(searchField)
        let theme = editor.applier.theme
        searchField.setStyle(font: model.fonts.nameFont, ink: theme.ink, muted: theme.muted)
        searchField.onChange = { [weak self] text in self?.model.setSearchText(text) }
        searchField.onMove = { [weak self] delta in self?.model.moveSearchSelection(by: delta) }
        searchField.onReturn = { [weak self] in
            if self?.model.openSearchSelection(newWindow: false) != true { NSSound.beep() }
        }
        searchField.onEscape = { [weak self] in self?.endSearch() }
        model.onEndSearch = { [weak self] in self?.endSearch() }
        model.onToggleTags = { [weak self] in self?.toggleTagsInPanel() }
    }

    /// Opens the note list, if needed, with the search field holding the keyboard and its text selected; a query
    /// already there is searched again.
    func beginSearch() {
        model.beginSearch()
        if !model.leftVisible {
            model.setVisible(.left, true)
            update(animated: true)
        }
        if searchField.stringValue != model.searchText { searchField.stringValue = model.searchText }
        model.refreshSearch()
        searchField.focus()
    }

    /// Hides the search field and shows the note list again; the keyboard goes back to the text.
    func endSearch() {
        returnKeyboardToText()
        model.endSearch()
        searchField.stringValue = ""
    }

    /// Opens the left panel, if needed, on the tags; a search ends.
    func showTags() {
        if model.searching { endSearch() }
        model.showTags()
        if !model.leftVisible {
            model.setVisible(.left, true)
            update(animated: true)
        }
    }

    /// The tags button of the left panel's header: tags and note list take turns.
    private func toggleTagsInPanel() {
        if model.showingTags {
            model.showNoteList()
        } else {
            showTags()
        }
        returnKeyboardToText()
    }

    /// The field editor for `client` when it is the search field.
    func searchFieldEditor(for client: Any?) -> NSTextView? {
        (client as AnyObject?) === searchField ? searchField.fieldEditor : nil
    }

    /// Keeps the width a pinned panel was dragged to, for this window and every other.
    private func edgeDragEnded() {
        var changed: [PanelSide] = []
        for side in [PanelSide.left, .right] where placements[side] == .pinned {
            let width = slot(side).frame.width
            guard width > 0, abs(width - model.width(side)) >= 0.5 else { continue }
            model.setWidth(side, width)
            changed.append(side)
        }
        guard !changed.isEmpty else { return }
        update(animated: false, growsWindow: false)
        editor.pageResizeDidEnd()
        for side in changed { model.onResize?(side) }
    }

    /// Edits the name of the note-list row at `path` in place, starting from `text` with `selection` selected.
    /// `onEnd` gets the text when Return is pressed or the field loses the keyboard, nil on Escape; the keyboard
    /// then goes back to the text.
    func beginRename(_ path: String, text: String, selection: NSRange, onEnd: @escaping @MainActor (String?) -> Void) {
        if !model.leftVisible {
            model.setVisible(.left, true)
            update(animated: false)
        }
        model.renaming = path
        let theme = editor.applier.theme
        leftPanel.contentView.beginRename(
            path: path, text: text, selection: selection, font: model.fonts.nameFont, ink: theme.ink
        ) { [weak self] value in
            guard let self else { return }
            if self.model.renaming == path { self.model.renaming = nil }
            self.returnKeyboardToText()
            onEnd(value)
        }
    }

    /// The field of a rename in progress, for checks.
    var renameField: RenameField? { leftPanel.contentView.renameField }

    /// The note list takes the keyboard while one of its rows is selected.
    private func giveKeyboardToList() {
        let list = leftPanel.contentView
        guard let window = view.window, window.firstResponder !== list else { return }
        list.holdsKeyboard = true
        if !window.makeFirstResponder(list) {
            list.holdsKeyboard = false
            model.selected = nil
        }
    }

    /// Clicks in a panel leave the caret in the text, so typing goes on there and closes floating panels.
    private func returnKeyboardToText() {
        guard let window = view.window, window.firstResponder !== editor.textView else { return }
        window.makeFirstResponder(editor.textView)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func loadView() {
        let view = NSView()
        addChild(split)
        split.view.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(split.view)
        NSLayoutConstraint.activate([
            split.view.topAnchor.constraint(equalTo: view.topAnchor),
            split.view.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            split.view.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            split.view.trailingAnchor.constraint(equalTo: view.trailingAnchor),
        ])
        self.view = view
    }

    override func viewDidAppear() {
        super.viewDidAppear()
        startWatchingWindow()
        update(animated: false)
    }

    override func viewDidDisappear() {
        super.viewDidDisappear()
        stopWatchingWindow()
    }

    private func startWatchingWindow() {
        guard let window = view.window else { return }
        if clickMonitor == nil {
            clickMonitor = NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown) { [weak self] event in
                MainActor.assumeIsolated { self?.mouseDownInWindow(event) }
                return event
            }
        }
        if resizeObserver == nil {
            resizeObserver = NotificationCenter.default.addObserver(
                forName: NSWindow.didResizeNotification, object: window, queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated { self?.windowDidResize() }
            }
        }
    }

    private func stopWatchingWindow() {
        if let clickMonitor { NSEvent.removeMonitor(clickMonitor) }
        clickMonitor = nil
        if let resizeObserver { NotificationCenter.default.removeObserver(resizeObserver) }
        resizeObserver = nil
    }

    /// A click on the title-bar strip, outside the panels, closes the floating panels as a click on the page does.
    private func mouseDownInWindow(_ event: NSEvent) {
        guard let window = view.window, event.window === window else { return }
        let point = view.convert(event.locationInWindow, from: nil)
        let strip = view.bounds.height - view.safeAreaInsets.top
        let inStrip = view.isFlipped ? point.y < view.safeAreaInsets.top : point.y > strip
        guard inStrip else { return }
        for panel in [leftPanel, rightPanel] where panel.superview === view {
            if panel.frame.contains(panel.superview!.convert(event.locationInWindow, from: nil)) { return }
        }
        closeFloating()
    }

    /// After a resize, pinned panels that had to float come back when there is room, and pinned panels that no
    /// longer fit float.
    private func windowDidResize() {
        guard !updateQueued else { return }
        let width = view.bounds.width
        let pinnedNow = [PanelSide.left, .right].filter { placements[$0] == .pinned }
        guard !overflow.isEmpty || width < requiredWidth(pinned: pinnedNow) else { return }
        updateQueued = true
        Task { @MainActor [weak self] in
            guard let self else { return }
            self.updateQueued = false
            self.update(animated: false, growsWindow: false)
        }
    }

    override func viewDidLayout() {
        super.viewDidLayout()
        updatePaddings()
    }

    // MARK: - Actions

    /// Opens or closes a panel.
    func toggle(_ side: PanelSide) {
        model.setVisible(side, !model.isVisible(side))
        update(animated: true)
        if !model.isVisible(side), searchField.isEditing { returnKeyboardToText() }
    }

    /// Closes the floating panels. Returns true when one was open.
    @discardableResult
    func closeFloating() -> Bool {
        var closed = false
        for side in [PanelSide.left, .right] where placements[side] == .floating {
            model.setVisible(side, false, remembered: false)
            closed = true
        }
        if closed { update(animated: true) }
        if closed, searchField.isEditing, !model.leftVisible { returnKeyboardToText() }
        return closed
    }

    func setTheme(_ theme: ThemeAttributes) {
        model.setTheme(theme)
        searchField.setStyle(font: model.fonts.nameFont, ink: theme.ink, muted: theme.muted)
        let appearance = NSAppearance(named: theme.variant == .night ? .darkAqua : .aqua)
        for panel in [leftPanel, rightPanel] {
            panel.appearance = appearance
            panel.setColors(theme)
        }
    }

    // MARK: - Placement

    /// Where each panel is, for the snapshot log.
    var placementSummary: String {
        "left \(placements[.left] ?? .hidden), right \(placements[.right] ?? .hidden)"
    }

#if ANCLA_DEVELOPMENT
    /// The frames of the panels and the page, for the snapshot log.
    var layoutSummary: String {
        func describe(_ frame: NSRect) -> String { "\(Int(frame.minX))+\(Int(frame.width))" }
        let panels = [PanelSide.left, .right].map { side in
            let panel = panel(side)
            let frame = panel.superview.map { view.convert(panel.frame, from: $0) } ?? .zero
            return "\(side) panel \(describe(frame)) slot \(describe(slot(side).frame)) collapsed \(item(side).isCollapsed)"
        }
        return panels.joined(separator: ", ") + ", page \(describe(editor.view.frame)), window \(Int(view.bounds.width))"
    }

    /// The width of a pinned panel's split item, or 0.
    func pinnedWidth(_ side: PanelSide) -> CGFloat {
        placements[side] == .pinned ? slot(side).frame.width : 0
    }

    /// The width of a floating panel, or 0.
    func floatingWidth(_ side: PanelSide) -> CGFloat {
        placements[side] == .floating ? panel(side).frame.width : 0
    }

    var pageWidth: CGFloat { editor.view.frame.width }

    /// Whether a mouse-down at either divider of the split view, or at a floating panel's inner edge, would start
    /// a drag of the split view's dividers.
    var edgesHitSplitView: Bool {
        guard let content = view.window?.contentView else { return false }
        let splitView = split.splitView
        let left = leftItem.isCollapsed ? 0 : splitView.subviews[0].frame.maxX
        let right = rightItem.isCollapsed ? splitView.bounds.width : splitView.subviews[2].frame.minX
        var points = [left, right].map { splitView.convert(NSPoint(x: $0, y: splitView.bounds.midY), to: nil) }
        points += [PanelSide.left, .right].compactMap { innerEdgeInWindow($0) }
        return points.contains { point in
            [-2, 0, 2].contains { dx in
                content.hitTest(content.convert(NSPoint(x: point.x + dx, y: point.y), from: nil)) === split.splitView
            }
        }
    }

    /// The view that hosts a panel's content.
    func panelContent(_ side: PanelSide) -> PanelHostingView { panel(side).contentView }

    /// The middle of a visible panel's edge toward the page, in window coordinates.
    func innerEdgeInWindow(_ side: PanelSide) -> NSPoint? {
        let panel = panel(side)
        guard let superview = panel.superview else { return nil }
        let frame = superview.convert(panel.frame, to: nil)
        return NSPoint(x: side == .left ? frame.maxX : frame.minX, y: frame.midY)
    }
#endif

    private func placement(_ side: PanelSide) -> Placement {
        guard model.isVisible(side) else { return .hidden }
        return model.isPinned(side) && !overflow.contains(side) ? .pinned : .floating
    }

    /// The narrowest content that holds the page and the panels of `pinned` beside it, at their widths.
    private func requiredWidth(pinned: [PanelSide]) -> CGFloat {
        CGFloat(PanelFit.requiredWidth(panels: pinned.map { Double(model.width($0)) }))
    }

    /// Moves each panel to where the model and the preferences want it: hidden, floating or pinned. Pinned panels
    /// that do not fit, after the window grew as far as it can (when `growsWindow`), float in this window, the
    /// newest pin first.
    func update(animated wanted: Bool, growsWindow: Bool = true) {
        guard isViewLoaded, let window = view.window else { return }
        let animated = wanted && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        let wanted = [PanelSide.left, .right].filter { model.isVisible($0) && model.isPinned($0) }
        pinOrder = pinOrder.filter(wanted.contains) + wanted.filter { !pinOrder.contains($0) }
        if growsWindow { grow(window, toFit: pinOrder) }
        let available = window.contentRect(forFrameRect: window.frame).width
        let fitting = PanelFit.fitting(pinOrder, available: Double(available)) { Double(self.model.width($0)) }
        overflow = Set(pinOrder).subtracting(fitting)
        // Lowered before the panels move, raised after, so the window's minimum never exceeds what fits.
        let minimum = NSSize(width: requiredWidth(pinned: fitting), height: Self.minimumHeight)
        if minimum.width < window.contentMinSize.width { window.contentMinSize = minimum }
        for side in [PanelSide.left, .right] {
            let target = placement(side)
            let current = placements[side] ?? .hidden
            guard target != current else { continue }
            placements[side] = target
            move(side, from: current, to: target, animated: animated)
        }
        applyWidths()
        window.contentMinSize = minimum
        updatePaddings()
    }

    /// Sets each pinned panel's split item, and each floating panel, to the width in the preferences.
    private func applyWidths() {
        for side in [PanelSide.left, .right] {
            let width = model.width(side)
            if let constraint = widthConstraints[side], constraint.constant != width { constraint.constant = width }
        }
        guard [PanelSide.left, .right].contains(where: { placements[$0] == .pinned }) else { return }
        split.view.layoutSubtreeIfNeeded()
        let splitView = split.splitView
        if placements[.left] == .pinned, abs(leftSlot.view.frame.width - model.width(.left)) >= 0.5 {
            splitView.setPosition(model.width(.left), ofDividerAt: 0)
        }
        if placements[.right] == .pinned, abs(rightSlot.view.frame.width - model.width(.right)) >= 0.5 {
            splitView.setPosition(splitView.bounds.width - model.width(.right), ofDividerAt: 1)
        }
        split.view.layoutSubtreeIfNeeded()
    }

    private func panel(_ side: PanelSide) -> PanelChromeView { side == .left ? leftPanel : rightPanel }
    private func item(_ side: PanelSide) -> NSSplitViewItem { side == .left ? leftItem : rightItem }
    private func slot(_ side: PanelSide) -> NSView { side == .left ? leftSlot.view : rightSlot.view }

    private func move(_ side: PanelSide, from current: Placement, to target: Placement, animated: Bool) {
        let panel = panel(side)
        switch target {
        case .pinned:
            attach(side, toSlot: true)
            panel.style = .pinned
            setCollapsed(side, false)
        case .floating:
            if current == .pinned { setCollapsed(side, true) }
            let slides = animated && current == .hidden
            attach(side, toSlot: false, offscreen: slides)
            panel.style = .floating
            if slides { slide(side, onscreen: true) }
        case .hidden:
            if current == .pinned {
                setCollapsed(side, true)
            } else if animated {
                slide(side, onscreen: false) { [weak self] in
                    guard let self, self.placements[side] == .hidden else { return }
                    self.detach(side)
                }
            } else {
                detach(side)
            }
        }
    }

    /// Puts the panel in its split item, filling it, or over the page.
    private func attach(_ side: PanelSide, toSlot: Bool, offscreen: Bool = false) {
        let panel = panel(side)
        detach(side)
        panel.translatesAutoresizingMaskIntoConstraints = false
        if toSlot {
            let slot = slot(side)
            slot.addSubview(panel)
            placeConstraints[side] = [
                panel.topAnchor.constraint(equalTo: slot.topAnchor),
                panel.bottomAnchor.constraint(equalTo: slot.bottomAnchor),
                panel.leadingAnchor.constraint(equalTo: slot.leadingAnchor),
                panel.trailingAnchor.constraint(equalTo: slot.trailingAnchor),
            ]
        } else {
            view.addSubview(panel, positioned: .above, relativeTo: split.view)
            let inset = Self.floatingInset
            let edge = offscreen ? -(model.width(side) + 3 * inset) : inset
            let slide = side == .left
                ? panel.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: edge)
                : view.trailingAnchor.constraint(equalTo: panel.trailingAnchor, constant: edge)
            slideConstraints[side] = slide
            // As wide as the preferences say, narrower when the window is not wide enough to hold it.
            let width = panel.widthAnchor.constraint(equalToConstant: model.width(side))
            width.priority = .defaultHigh
            widthConstraints[side] = width
            placeConstraints[side] = [
                panel.topAnchor.constraint(equalTo: view.topAnchor, constant: inset),
                view.bottomAnchor.constraint(equalTo: panel.bottomAnchor, constant: inset),
                panel.widthAnchor.constraint(lessThanOrEqualTo: view.widthAnchor, constant: -2 * inset),
                width,
                slide,
            ]
        }
        NSLayoutConstraint.activate(placeConstraints[side] ?? [])
        view.layoutSubtreeIfNeeded()
    }

    private func detach(_ side: PanelSide) {
        NSLayoutConstraint.deactivate(placeConstraints[side] ?? [])
        placeConstraints[side] = nil
        slideConstraints[side] = nil
        widthConstraints[side] = nil
        panel(side).removeFromSuperview()
    }

    private func slide(_ side: PanelSide, onscreen: Bool, completion: (@MainActor () -> Void)? = nil) {
        guard let constraint = slideConstraints[side] else {
            completion?()
            return
        }
        let inset = Self.floatingInset
        NSAnimationContext.runAnimationGroup { context in
            context.duration = Self.slideDuration
            context.timingFunction = Self.slideTiming
            context.allowsImplicitAnimation = true
            constraint.constant = onscreen ? inset : -(model.width(side) + 3 * inset)
            view.layoutSubtreeIfNeeded()
        } completionHandler: {
            MainActor.assumeIsolated { completion?() }
        }
    }

    /// Pinned panels come and go at once. An animated collapse lets the split view resize the window, which
    /// would undo the width checks made for pinned panels.
    private func setCollapsed(_ side: PanelSide, _ collapsed: Bool) {
        let item = item(side)
        if item.isCollapsed != collapsed { item.isCollapsed = collapsed }
    }

    /// Widens `window` toward the width that holds the page and the `pinned` panels, as far as its screen allows.
    /// A window in full screen keeps its size.
    private func grow(_ window: NSWindow, toFit pinned: [PanelSide]) {
        guard !window.styleMask.contains(.fullScreen) else { return }
        let width = requiredWidth(pinned: pinned)
        let content = window.contentRect(forFrameRect: window.frame)
        guard content.width < width else { return }
        var frame = window.frameRect(forContentRect: NSRect(
            x: content.minX, y: content.minY, width: width, height: content.height))
        if let screen = window.screen?.visibleFrame {
            frame.size.width = min(frame.width, screen.width)
            if frame.maxX > screen.maxX { frame.origin.x = max(screen.minX, screen.maxX - frame.width) }
        }
        if let maximumWindowWidth { frame.size.width = min(frame.width, max(maximumWindowWidth, window.frame.width)) }
        window.setFrame(frame, display: true)
    }

    /// Room above each header: below the window buttons for the left panel and for a pinned right panel, close to
    /// the top for a floating right panel.
    private func updatePaddings() {
        guard isViewLoaded else { return }
        let header = view.safeAreaInsets.top + Self.headerGap
        let left = placements[.left] == .floating ? header - Self.floatingInset : header
        let right = placements[.right] == .pinned ? header : 14
        if model.leftTopPadding != left { model.leftTopPadding = left }
        if model.rightTopPadding != right { model.rightTopPadding = right }
    }
}

/// Hosts a panel's content, which takes the keyboard from the text only while a note-list row is selected. Shows
/// the tool tips of the rows as native tool tips of its own, registered over each row's frame.
final class PanelHostingView: NSHostingView<PanelView>, NSViewToolTipOwner {
    /// True from the selection of a note-list row until the view gives the keyboard up.
    var holdsKeyboard = false
    override var acceptsFirstResponder: Bool { holdsKeyboard }
    override var mouseDownCanMoveWindow: Bool { false }
    /// A key the note list answers, while the view holds the keyboard; false when it was not used.
    var onListKey: ((NoteListKey) -> Bool)?
    /// The view gave the keyboard up.
    var onResignKeyboard: (() -> Void)?
    /// A double click on the note-list row at a path; true when it opened the row.
    var onDoubleClickRow: ((String) -> Bool)?

    /// The tool tips registered, in this view's coordinates.
    private(set) var toolTips: [PanelToolTip] = []
    /// The note-list rows that show, in this view's coordinates.
    private(set) var rows: [PanelRowFrame] = []
    /// The menu of a row clicked with the secondary button, or with Control held.
    var menuForRow: ((PanelRowFrame) -> NSMenu?)?
    /// The field of a rename in progress.
    private(set) var renameField: RenameField?

    /// Takes the rows' frames, whose rectangles have the origin at the top left, and moves the rename field with
    /// its row.
    func setRows(_ rows: [PanelRowFrame]) {
        let placed = rows.map { row in
            PanelRowFrame(path: row.path, isFolder: row.isFolder, rect: placed(row.rect), label: placed(row.label))
        }
        guard placed != self.rows else { return }
        self.rows = placed
        placeRenameField()
    }

    private func placed(_ rect: CGRect) -> CGRect {
        isFlipped ? rect : NSRect(x: rect.minX, y: bounds.height - rect.maxY, width: rect.width, height: rect.height)
    }

    /// The row at `point`, in this view's coordinates.
    func row(at point: NSPoint) -> PanelRowFrame? {
        rows.last { $0.rect.contains(point) }
    }

    override func rightMouseDown(with event: NSEvent) {
        if !showMenu(for: event) { super.rightMouseDown(with: event) }
    }

    override func mouseDown(with event: NSEvent) {
        if event.modifierFlags.contains(.control), showMenu(for: event) { return }
        if event.clickCount == 2, let row = row(at: convert(event.locationInWindow, from: nil)), !row.isFolder {
            _ = onDoubleClickRow?(row.path)
        }
        super.mouseDown(with: event)
    }

    override func keyDown(with event: NSEvent) {
        let key: NoteListKey? = switch event.keyCode {
        case 126: .up
        case 125: .down
        case 36, 76: .open
        case 53: .end
        default: nil
        }
        let plain = event.modifierFlags.intersection([.command, .option, .control, .shift]).isEmpty
        if holdsKeyboard, plain, let key, onListKey?(key) == true { return }
        super.keyDown(with: event)
    }

    override func resignFirstResponder() -> Bool {
        let resigned = super.resignFirstResponder()
        if resigned, holdsKeyboard {
            holdsKeyboard = false
            onResignKeyboard?()
        }
        return resigned
    }

    /// Shows the menu of the row under the event; false when there is no row there or it has no menu.
    private func showMenu(for event: NSEvent) -> Bool {
        let point = convert(event.locationInWindow, from: nil)
        guard let row = row(at: point), let menu = menuForRow?(row) else { return false }
        NSMenu.popUpContextMenu(menu, with: event, for: self)
        return true
    }

    /// Shows the menu of the row at `path` below its name, for VoiceOver's Show Menu.
    func showMenu(forRow path: String) {
        guard let row = rows.first(where: { $0.path == path }), let menu = menuForRow?(row) else { return }
        menu.popUp(positioning: nil, at: NSPoint(x: row.label.minX, y: isFlipped ? row.rect.maxY : row.rect.minY), in: self)
    }

    /// Shows a field over the name of the row at `path`; see `PanelHost.beginRename`.
    func beginRename(
        path: String, text: String, selection: NSRange, font: NSFont, ink: NSColor,
        onEnd: @escaping @MainActor (String?) -> Void
    ) {
        renameField?.finish(nil)
        let field = RenameField(path: path)
        field.font = font
        field.textColor = ink
        field.stringValue = text
        field.onEnd = { [weak self, weak field] value in
            guard let self, let field else { return }
            if self.renameField === field { self.renameField = nil }
            // Removed once the field editor has finished with it.
            DispatchQueue.main.async { field.removeFromSuperview() }
            onEnd(value)
        }
        renameField = field
        addSubview(field)
        placeRenameField()
        field.select(selection)
    }

    private func placeRenameField() {
        guard let field = renameField else { return }
        guard let row = rows.first(where: { $0.path == field.path }) else {
            field.isHidden = true
            return
        }
        let height = ceil((field.font ?? .systemFont(ofSize: 12)).boundingRectForFont.height) + 2
        let frame = NSRect(
            x: row.label.minX - 2, y: (row.rect.midY - height / 2).rounded(), width: max(row.rect.maxX - row.label.minX, 40),
            height: height)
        if field.frame != frame { field.frame = frame }
        field.isHidden = false
        field.select(nil)
    }
    private var texts: [NSView.ToolTipTag: String] = [:]

    /// The search field, hidden until a place for it is given.
    private(set) var searchField: PanelSearchField?

    func addSearchField(_ field: PanelSearchField) {
        searchField = field
        field.isHidden = true
        addSubview(field)
    }

    /// Lays the search field over `rect`, its place with the origin at the top left, vertically centred; hides it
    /// for nil.
    func placeSearchField(_ rect: CGRect?) {
        guard let field = searchField else { return }
        guard let rect, !rect.isEmpty else {
            if !field.isHidden { field.isHidden = true }
            return
        }
        let placed = placed(rect)
        let height = ceil((field.font ?? .systemFont(ofSize: 12)).boundingRectForFont.height) + 2
        let frame = NSRect(x: placed.minX, y: (placed.midY - height / 2).rounded(), width: placed.width, height: height)
        if field.frame != frame { field.frame = frame }
        if field.isHidden { field.isHidden = false }
        field.takeFocusIfWanted()
    }

    /// Registers `tips`, whose rectangles have the origin at the top left, in place of the earlier ones.
    func setToolTips(_ tips: [PanelToolTip]) {
        let placed = tips.map { tip in
            PanelToolTip(rect: isFlipped ? tip.rect : NSRect(
                x: tip.rect.minX, y: bounds.height - tip.rect.maxY, width: tip.rect.width, height: tip.rect.height),
                text: tip.text, inList: tip.inList)
        }
        guard placed != toolTips else { return }
        removeAllToolTips()
        texts = [:]
        toolTips = placed
        for tip in placed {
            texts[addToolTip(tip.rect, owner: self, userData: nil)] = tip.text
        }
    }

    /// The text of the tool tip at `point`, in this view's coordinates; nil when none is registered there.
    func toolTip(at point: NSPoint) -> String? {
        toolTips.last { $0.rect.contains(point) }?.text
    }

    nonisolated func view(
        _ view: NSView, stringForToolTip tag: NSView.ToolTipTag, point: NSPoint, userData data: UnsafeMutableRawPointer?
    ) -> String {
        MainActor.assumeIsolated { texts[tag] ?? "" }
    }
}

/// The field that edits a note-list row's name in place. Return keeps the text, Escape cancels, and leaving the
/// field keeps the text too.
@MainActor
final class RenameField: NSTextField, NSTextFieldDelegate {
    let path: String
    /// Called once, with the text or nil when cancelled.
    var onEnd: (@MainActor (String?) -> Void)?
    /// The range to select once the field has the keyboard.
    private var pendingSelection: NSRange?

    init(path: String) {
        self.path = path
        super.init(frame: .zero)
        isBordered = false
        isBezeled = false
        // The row's own background shows through: the open note's highlight, or the panel.
        drawsBackground = false
        focusRingType = .exterior
        lineBreakMode = .byClipping
        usesSingleLineMode = true
        cell?.isScrollable = true
        cell?.wraps = false
        delegate = self
        setAccessibilityLabel(String(localized: "Name"))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    /// Takes the keyboard, once in a window, selecting `range` (or the range asked for before).
    func select(_ range: NSRange?) {
        if let range { pendingSelection = range }
        guard let window, !isHidden, onEnd != nil else { return }
        if currentEditor() == nil { window.makeFirstResponder(self) }
        if let selection = pendingSelection, let editor = currentEditor() {
            editor.selectedRange = selection
            pendingSelection = nil
        }
    }

    func finish(_ value: String?) {
        guard let onEnd else { return }
        self.onEnd = nil
        onEnd(value)
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        switch selector {
        case #selector(NSResponder.insertNewline(_:)):
            finish(stringValue)
            return true
        case #selector(NSResponder.cancelOperation(_:)):
            finish(nil)
            return true
        default:
            return false
        }
    }

    func controlTextDidEndEditing(_ notification: Notification) {
        finish(stringValue)
    }
}

/// The field of the note list's search. Typing changes the query; ↑ and ↓ choose a match, Return opens it, Escape
/// ends the search. It has its own field editor, so its caret colour never leaks into other fields of the window.
@MainActor
final class PanelSearchField: NSTextField, NSTextFieldDelegate {
    var onChange: ((String) -> Void)?
    var onMove: ((Int) -> Void)?
    var onReturn: (() -> Void)?
    var onEscape: (() -> Void)?
    let fieldEditor = NSTextView()
    /// The field takes the keyboard as soon as it shows in a window.
    private var wantsFocus = false

    init() {
        super.init(frame: .zero)
        isBordered = false
        isBezeled = false
        drawsBackground = false
        focusRingType = .none
        lineBreakMode = .byClipping
        usesSingleLineMode = true
        cell?.isScrollable = true
        cell?.wraps = false
        delegate = self
        fieldEditor.isFieldEditor = true
        fieldEditor.isRichText = false
        setAccessibilityLabel(String(localized: "Search in Notes"))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override var mouseDownCanMoveWindow: Bool { false }

    /// True while the field holds the keyboard.
    var isEditing: Bool { currentEditor() != nil }

    /// Takes the keyboard, with the text selected, now or once the field shows in a window.
    func focus() {
        wantsFocus = true
        takeFocusIfWanted()
    }

    func takeFocusIfWanted() {
        guard wantsFocus, let window, !isHidden else { return }
        wantsFocus = false
        if currentEditor() == nil { window.makeFirstResponder(self) }
        currentEditor()?.selectAll(nil)
    }

    func setStyle(font: NSFont, ink: NSColor, muted: NSColor) {
        self.font = font
        textColor = ink
        fieldEditor.insertionPointColor = ink
        placeholderAttributedString = NSAttributedString(
            string: String(localized: "Search in notes"), attributes: [.foregroundColor: muted, .font: font])
    }

    func controlTextDidChange(_ notification: Notification) {
        // A dead key shows its accent as marked text until the next key; the search waits for the composed letter.
        if (currentEditor() as? NSTextView)?.hasMarkedText() == true { return }
        onChange?(stringValue)
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        switch selector {
        case #selector(NSResponder.moveUp(_:)):
            onMove?(-1)
        case #selector(NSResponder.moveDown(_:)):
            onMove?(1)
        case #selector(NSResponder.insertNewline(_:)):
            onReturn?()
        case #selector(NSResponder.cancelOperation(_:)):
            onEscape?()
        default:
            return false
        }
        return true
    }
}

/// A split view without visible dividers: the pinned panels draw their own edge, and a strip along it resizes them.
private final class HairlessSplitView: NSSplitView {
    /// A drag of a divider ended.
    var onDragEnded: (() -> Void)?

    override var dividerThickness: CGFloat { 0 }

    override func drawDivider(in rect: NSRect) {}

    /// Mouse-downs reach the split view only on a divider; dragging it runs inside `super`.
    /// The pointer keeps the resize cursor it shows over the edge until the mouse goes up: every width change
    /// invalidates the cursor rectangles of the views that move, and the window would otherwise reset them during
    /// the drag and show the cursor of whatever lies under the pointer (the text's I-beam once the pointer runs
    /// ahead of the edge or past its limits, the arrow over a panel).
    override func mouseDown(with event: NSEvent) {
        guard let window else {
            super.mouseDown(with: event)
            onDragEnded?()
            return
        }
        let cursor = NSCursor.current
        window.disableCursorRects()
        cursor.push()
        super.mouseDown(with: event)
        NSCursor.pop()
        window.enableCursorRects()
        window.resetCursorRects()
        onDragEnded?()
    }
}

/// Lets a pinned panel's edge resize it and nothing else: a divider beside a closed panel neither shows the resize
/// pointer nor moves, and no drag closes a panel.
private final class PanelSplitController: NSSplitViewController {
    /// The grab strip's width, centred on the panel's edge.
    static let grabWidth: CGFloat = 8

    /// Whether the panel beside divider 0 (left) or 1 (right) is closed.
    var isCollapsed: (Int) -> Bool = { _ in true }

    override func splitView(_ splitView: NSSplitView, canCollapseSubview subview: NSView) -> Bool { false }

    override func splitView(
        _ splitView: NSSplitView, effectiveRect proposedEffectiveRect: NSRect, forDrawnRect drawnRect: NSRect,
        ofDividerAt dividerIndex: Int
    ) -> NSRect {
        guard !isCollapsed(dividerIndex) else { return .zero }
        return NSRect(
            x: drawnRect.midX - Self.grabWidth / 2, y: drawnRect.minY, width: Self.grabWidth,
            height: drawnRect.height)
    }
}

/// The surface a panel sits on. Floating: paper, rounded, a Rule border and a soft shadow. Pinned: the side colour,
/// square, with a Rule edge toward the page.
@MainActor
final class PanelChromeView: NSView {
    enum Style {
        case floating, pinned
    }

    static let cornerRadius: CGFloat = 10
    static let shadowOffset: CGFloat = 8
    static let shadowBlur: CGFloat = 24

    let side: PanelSide
    private let surface = NSView()
    private let edge = NSView()
    private let hosting: PanelHostingView
    private var paper = NSColor.windowBackgroundColor
    private var sideColor = NSColor.windowBackgroundColor
    private var rule = NSColor.separatorColor
    private var shadowColor = NSColor.black
    private var shadowOpacity: Float = 0.08

    var style: Style = .floating {
        didSet { applyStyle() }
    }

    init(side: PanelSide, content: PanelView) {
        self.side = side
        hosting = PanelHostingView(rootView: content)
        super.init(frame: NSRect(x: 0, y: 0, width: PanelFit.defaultPanelWidth, height: 400))
        wantsLayer = true
        layer?.masksToBounds = false
        surface.wantsLayer = true
        surface.layer?.masksToBounds = true
        surface.translatesAutoresizingMaskIntoConstraints = false
        addSubview(surface)
        hosting.sizingOptions = []
        hosting.translatesAutoresizingMaskIntoConstraints = false
        surface.addSubview(hosting)
        edge.wantsLayer = true
        edge.translatesAutoresizingMaskIntoConstraints = false
        addSubview(edge)
        let edgeAnchor = side == .left
            ? edge.trailingAnchor.constraint(equalTo: trailingAnchor)
            : edge.leadingAnchor.constraint(equalTo: leadingAnchor)
        NSLayoutConstraint.activate([
            surface.topAnchor.constraint(equalTo: topAnchor),
            surface.bottomAnchor.constraint(equalTo: bottomAnchor),
            surface.leadingAnchor.constraint(equalTo: leadingAnchor),
            surface.trailingAnchor.constraint(equalTo: trailingAnchor),
            hosting.topAnchor.constraint(equalTo: surface.topAnchor),
            hosting.bottomAnchor.constraint(equalTo: surface.bottomAnchor),
            hosting.leadingAnchor.constraint(equalTo: surface.leadingAnchor),
            hosting.trailingAnchor.constraint(equalTo: surface.trailingAnchor),
            edge.topAnchor.constraint(equalTo: topAnchor),
            edge.bottomAnchor.constraint(equalTo: bottomAnchor),
            edge.widthAnchor.constraint(equalToConstant: 1),
            edgeAnchor,
        ])
        applyStyle()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override var mouseDownCanMoveWindow: Bool { false }

    private var cursorArea: NSTrackingArea?

    /// The pointer turns into an arrow as it enters the panel, over the page's I-beam; a view inside the panel
    /// that wants another cursor (a text field) sets its own.
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let cursorArea { removeTrackingArea(cursorArea) }
        let area = NSTrackingArea(rect: .zero, options: [.cursorUpdate, .activeInKeyWindow, .inVisibleRect], owner: self)
        addTrackingArea(area)
        cursorArea = area
    }

    override func cursorUpdate(with event: NSEvent) {
        NSCursor.arrow.set()
    }

    /// The view that hosts the panel's content.
    var contentView: PanelHostingView { hosting }

    /// Shows `tips`, with the origin at the top left of the panel's content, as native tool tips.
    func setToolTips(_ tips: [PanelToolTip]) {
        hosting.setToolTips(tips)
    }

    func setColors(_ theme: ThemeAttributes) {
        paper = theme.paper
        sideColor = ThemeAttributes.color(theme.palette.side)
        rule = theme.rule
        shadowColor = ThemeAttributes.color(theme.palette.shadow)
        shadowOpacity = Float(theme.palette.shadowOpacity)
        applyStyle()
    }

    private func applyStyle() {
        guard let layer, let surfaceLayer = surface.layer else { return }
        switch style {
        case .floating:
            surfaceLayer.backgroundColor = paper.cgColor
            surfaceLayer.cornerRadius = Self.cornerRadius
            surfaceLayer.borderWidth = 1
            surfaceLayer.borderColor = rule.cgColor
            layer.shadowColor = shadowColor.cgColor
            layer.shadowOpacity = shadowOpacity
            layer.shadowRadius = Self.shadowBlur / 2
            layer.shadowOffset = CGSize(width: 0, height: -Self.shadowOffset)
            edge.isHidden = true
        case .pinned:
            surfaceLayer.backgroundColor = sideColor.cgColor
            surfaceLayer.cornerRadius = 0
            surfaceLayer.borderWidth = 0
            layer.shadowOpacity = 0
            edge.layer?.backgroundColor = rule.cgColor
            edge.isHidden = false
        }
        updateShadowPath()
    }

    override func layout() {
        super.layout()
        updateShadowPath()
    }

    private func updateShadowPath() {
        guard style == .floating else {
            layer?.shadowPath = nil
            return
        }
        layer?.shadowPath = CGPath(
            roundedRect: bounds, cornerWidth: Self.cornerRadius, cornerHeight: Self.cornerRadius, transform: nil)
    }
}

/// A side panel's content: its header, then the note list or the backlinks.
struct PanelView: View {
    let model: PanelModel
    let side: PanelSide

    static let horizontalPadding: CGFloat = 18
    static let bottomPadding: CGFloat = 14

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            PanelHeader(
                title: side == .right ? String(localized: "Backlinks")
                    : model.searching ? String(localized: "Search")
                    : model.showingTags ? String(localized: "Tags") : String(localized: "Notes"),
                pinned: model.isPinned(side), colors: model.colors, fonts: model.fonts,
                tagsShown: side == .left ? model.showingTags : nil,
                toggleTags: { model.onToggleTags?() }
            ) {
                model.onTogglePin?(side)
                model.onInteraction?()
            }
            switch side {
            case .left:
                if model.searching { SearchFieldSlot(model: model) }
                if model.searching, model.searchQuery != nil {
                    SearchResultsView(model: model)
                } else if model.showingTags {
                    TagsView(model: model)
                } else {
                    NoteListView(model: model)
                }
            case .right: BacklinksView(model: model)
            }
        }
        .padding(.top, side == .left ? model.leftTopPadding : model.rightTopPadding)
        .padding(.horizontal, Self.horizontalPadding)
        .padding(.bottom, Self.bottomPadding)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .ignoresSafeArea()
        .panelToolTipContent()
        .environment(\.colorScheme, model.colors.night ? .dark : .light)
        .onPreferenceChange(PanelToolTipsKey.self) { [model, side] tips in
            MainActor.assumeIsolated { model.onToolTips?(side, tips) }
        }
    }
}

/// The panel's title in small capitals, letterspaced, and the pin button at its right. The note list's panel has a
/// tags button before the pin, in Ink while the tags show.
struct PanelHeader: View {
    let title: String
    let pinned: Bool
    let colors: PanelColors
    let fonts: PanelFonts
    /// Whether the tags show, nil for a panel without the tags button.
    var tagsShown: Bool? = nil
    var toggleTags: () -> Void = {}
    let togglePin: () -> Void

    var body: some View {
        HStack(alignment: .center) {
            Text(verbatim: title.uppercased())
                .font(fonts.header)
                .tracking(CGFloat(fonts.type.headerKerning))
                .lineLimit(1)
                .foregroundStyle(colors.muted)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 8)
            if let tagsShown {
                let label = tagsShown ? String(localized: "Show the Note List") : String(localized: "Show Tags")
                Button(action: toggleTags) {
                    Image(systemName: "number")
                        .font(.system(size: 11, weight: tagsShown ? .semibold : .regular))
                        .foregroundStyle(tagsShown ? colors.ink : colors.muted)
                        .opacity(tagsShown ? 1 : 0.7)
                        .frame(width: 18, height: 18)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .focusable(false)
                .panelToolTip(label, inList: false)
                .accessibilityLabel(label)
                .accessibilityAddTraits(tagsShown ? .isSelected : [])
            }
            Button(action: togglePin) {
                Image(systemName: pinned ? "pin.fill" : "pin")
                    .font(.system(size: 11))
                    .rotationEffect(.degrees(pinned ? 0 : 45))
                    .foregroundStyle(pinned ? colors.ink : colors.muted)
                    .opacity(pinned ? 1 : 0.7)
                    .frame(width: 18, height: 18)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .focusable(false)
            .panelToolTip(pinned ? String(localized: "Unpin Panel") : String(localized: "Pin Panel"), inList: false)
            .accessibilityLabel(pinned ? String(localized: "Unpin Panel") : String(localized: "Pin Panel"))
        }
    }
}

