import AnclaEditor
import AppKit

/// The note's text view. Line breaks typed, pasted, dropped or received from a service use the note's line ending;
/// every edit marks the session edited.
@MainActor
final class EditorTextView: NSTextView {
    weak var session: NoteSession?
    /// The text layout manager's delegate, which it does not retain.
    var blockLayoutDelegate: BlockLayoutDelegate?

    private var lineEnding: LineEnding { session?.lineEnding ?? .lf }

    override func insertNewline(_ sender: Any?) {
        breakLine(#selector(insertNewline(_:)))
    }

    override func insertNewlineIgnoringFieldEditor(_ sender: Any?) {
        breakLine(#selector(insertNewlineIgnoringFieldEditor(_:)))
    }

    override func insertParagraphSeparator(_ sender: Any?) {
        breakLine(#selector(insertParagraphSeparator(_:)))
    }

    override func insertLineBreak(_ sender: Any?) {
        breakLine(#selector(insertLineBreak(_:)))
    }

    override func insertTab(_ sender: Any?) {
        if !listIndent(outdent: false) { super.insertTab(sender) }
    }

    override func insertBacktab(_ sender: Any?) {
        if !listIndent(outdent: true) { super.insertBacktab(sender) }
    }

    private func breakLine(_ command: Selector) {
        let text = LineBreakCommand.text(for: NSStringFromSelector(command), in: lineEnding) ?? lineEnding.rawValue
        insertText(text, replacementRange: selectedRange())
    }

    override func paste(_ sender: Any?) {
        if isEditable, takeImages(from: NSPasteboard.general, isDrop: false, at: selectedRange()) { return }
        pastePlainText()
    }

    /// Images offered by a paste or a drop, with the range they replace. Set by the window, which writes them into
    /// the folder.
    var onImages: ((PasteboardImages.Content, [NSFilePromiseReceiver], NSRange) -> Void)?

    /// Hands the images `pasteboard` offers to `onImages` and returns true; false when it offers none.
    private func takeImages(
        from pasteboard: NSPasteboard, isDrop: Bool, at range: NSRange, content known: PasteboardImages.Content? = nil
    ) -> Bool {
        let content = known ?? PasteboardImages.classify(pasteboard, isDrop: isDrop)
        guard content != .none, let onImages else { return false }
        let receivers = content == .promisedFiles
            ? (pasteboard.readObjects(forClasses: [NSFilePromiseReceiver.self]) as? [NSFilePromiseReceiver]) ?? []
            : []
        onImages(content, receivers, range)
        return true
    }

    /// Paste is available for images too. The Format menu's commands need a note that can be edited.
    override func validateUserInterfaceItem(_ item: any NSValidatedUserInterfaceItem) -> Bool {
        if let action = item.action, Self.formatActions.contains(action) {
            return isEditable && !hasMarkedText()
        }
        if item.action == #selector(paste(_:)), isEditable, onImages != nil,
           PasteboardImages.offersImages(NSPasteboard.general)
        {
            return true
        }
        return super.validateUserInterfaceItem(item)
    }

    // MARK: Dropped images

    /// What the drag under way offers, read once when it enters.
    private var dragContent: PasteboardImages.Content?

    override var acceptableDragTypes: [NSPasteboard.PasteboardType] {
        super.acceptableDragTypes + PasteboardImages.draggedTypes
    }

    override func draggingEntered(_ sender: any NSDraggingInfo) -> NSDragOperation {
        dragContent = PasteboardImages.classify(sender.draggingPasteboard, isDrop: true)
        let operation = super.draggingEntered(sender)
        return imageDragOperation(operation)
    }

    override func draggingUpdated(_ sender: any NSDraggingInfo) -> NSDragOperation {
        imageDragOperation(super.draggingUpdated(sender))
    }

    override func draggingExited(_ sender: (any NSDraggingInfo)?) {
        dragContent = nil
        super.draggingExited(sender)
    }

    /// A drag of images is a copy, refused by a read-only note; any other drag is the text view's.
    private func imageDragOperation(_ operation: NSDragOperation) -> NSDragOperation {
        guard let dragContent, dragContent != .none else { return operation }
        return isEditable && onImages != nil ? .copy : []
    }

    override func performDragOperation(_ sender: any NSDraggingInfo) -> Bool {
        let content = dragContent ?? PasteboardImages.classify(sender.draggingPasteboard, isDrop: true)
        dragContent = nil
        guard content != .none else { return super.performDragOperation(sender) }
        cleanUpAfterDragOperation()
        guard isEditable else { return false }
        let index = characterIndexForInsertion(at: convert(sender.draggingLocation, from: nil))
        let length = (string as NSString).length
        let range = NSRange(location: index == NSNotFound ? length : min(index, length), length: 0)
        return takeImages(from: sender.draggingPasteboard, isDrop: true, at: range, content: content)
    }

    override func pasteAsPlainText(_ sender: Any?) {
        pastePlainText()
    }

    /// Inserted through `insertText`, so the paste is one undoable edit.
    private func pastePlainText() {
        guard isEditable, let text = NSPasteboard.general.string(forType: .string) else {
            NSSound.beep()
            return
        }
        insertText(lineEnding.normalize(text), replacementRange: selectedRange())
    }

    /// Drops and services hand over plain text here; it is inserted with the note's line ending.
    override func readSelection(from pboard: NSPasteboard, type: NSPasteboard.PasteboardType) -> Bool {
        guard type == .string, let text = pboard.string(forType: .string) else {
            return super.readSelection(from: pboard, type: type)
        }
        guard isEditable else { return false }
        insertText(lineEnding.normalize(text), replacementRange: rangeForUserTextChange)
        return true
    }

    /// The task box drawn at a character index, as the range of its three characters; nil when no box is drawn
    /// there.
    var taskBoxAt: ((Int) -> NSRange?)?

    /// The link whose visible text lies under a point of this view; nil when there is none.
    var linkAt: ((NSPoint) -> LinkHit?)?
    /// Shows the table drawn as a grid under a point of this view as its rows, with the caret in the source of the
    /// cell under the point, and returns where that source now sits in this view; nil when no grid is drawn there.
    var revealTableAt: ((NSPoint) -> NSPoint?)?
    /// A mouse selection started (true) or ended (false).
    var onMouseSelection: ((Bool) -> Void)?
    /// The last click in a grid, in window coordinates, and where it was sent: the clicks that follow it in a double
    /// or triple click land on the rows that replaced the grid and are sent to the same place.
    private var gridClick: (point: NSPoint, target: NSPoint)?
    /// True while the mouse button is down on the text.
    private(set) var isMouseSelecting = false
    /// Follows a link: the hit, and whether ⌘ was held.
    var followLink: ((LinkHit, Bool) -> Void)?
    /// The pointer moved over the text (nil when it left), with the modifier keys held.
    var onHover: ((NSPoint?, NSEvent.ModifierFlags) -> Void)?
    /// A key was pressed in the text.
    var onKeyDown: (() -> Void)?
    /// The characters changed through an edit.
    var onTextChange: (() -> Void)?
    /// The mouse went down in the text, before the click is handled.
    var onMouseDown: (() -> Void)?
    /// The view is about to draw: the last moment to move what it draws behind the text.
    var onWillDraw: (() -> Void)?
    /// Escape was pressed; returns true when it was used, and the text view then ignores it.
    var onEscape: (() -> Bool)?

    /// A click on a drawn task box flips it, as one undoable edit of its middle character, and leaves the selection
    /// where it was. A click on link text follows the link when its markup is hidden, and a ⌘-click always does.
    /// A click in a table drawn as a grid shows the table as its rows with the caret in the source of the cell under
    /// it: a drag from there selects from that place, and a double or triple click selects the word or the row's
    /// line there. Any other click goes to the text view.
    override func mouseDown(with event: NSEvent) {
        onMouseDown?()
        let modifiers = event.modifierFlags.intersection([.shift, .command, .option, .control])
        if event.clickCount > 1, let click = gridClick, modifiers.isEmpty,
           hypot(event.locationInWindow.x - click.point.x, event.locationInWindow.y - click.point.y) <= Self.clickSlop {
            // The rows replaced the grid under the pointer: the click selects at the place the first one went to.
            select(at: click.target, granularity: event.clickCount == 2 ? .selectByWord : .selectByParagraph)
            return
        }
        if event.clickCount == 1 { gridClick = nil }
        if event.clickCount == 1, !hasMarkedText() {
            let point = convert(event.locationInWindow, from: nil)
            if isEditable, modifiers.isEmpty {
                let index = characterIndexForInsertion(at: point)
                if let box = taskBoxAt?(index), let square = taskSquare(for: box),
                   square.insetBy(dx: -Self.taskHitSlop, dy: -Self.taskHitSlop).contains(point) {
                    toggleTask(box)
                    return
                }
            }
            let command = modifiers == [.command]
            if modifiers.isEmpty || command, let hit = linkAt?(point), hit.follows(command: command) {
                followLink?(hit, command)
                return
            }
            if modifiers.isEmpty, let source = revealTableAt?(point) {
                window?.makeFirstResponder(self)
                let target = convert(source, to: nil)
                gridClick = (event.locationInWindow, target)
                trackGridClick(event, target: target)
                return
            }
        }
        selecting { super.mouseDown(with: event) }
    }

    /// Runs `body`, the text view's own tracking of a mouse selection, with the selection marked as made by the mouse.
    private func selecting(_ body: () -> Void) {
        isMouseSelecting = true
        onMouseSelection?(true)
        defer {
            isMouseSelecting = false
            onMouseSelection?(false)
        }
        body()
    }

    /// Follows the mouse after a click in a grid: the caret stays where the click put it unless the mouse drags
    /// away, and then the text view selects from `target`, in window coordinates, to the pointer.
    private func trackGridClick(_ event: NSEvent, target: NSPoint) {
        guard let window else { return }
        while let next = window.nextEvent(matching: [.leftMouseUp, .leftMouseDragged]) {
            if next.type == .leftMouseUp { return }
            let moved = hypot(next.locationInWindow.x - event.locationInWindow.x,
                              next.locationInWindow.y - event.locationInWindow.y)
            guard moved > Self.clickSlop else { continue }
            window.postEvent(next, atStart: true)
            gridClick = nil
            selecting { super.mouseDown(with: Self.event(event, at: target)) }
            return
        }
    }

    /// Selects the word or paragraph holding the character at `point`, in window coordinates.
    private func select(at point: NSPoint, granularity: NSSelectionGranularity) {
        guard let window else { return }
        let index = characterIndex(for: window.convertPoint(toScreen: point))
        guard index != NSNotFound else { return }
        let proposed = NSRange(location: index, length: 0)
        setSelectedRange(selectionRange(forProposedRange: proposed, granularity: granularity))
    }

    /// How far, in points, the clicks of a double or triple click may stray from the first.
    private static let clickSlop: CGFloat = 4

    /// `event` moved to `location`, in window coordinates.
    private static func event(_ event: NSEvent, at location: NSPoint) -> NSEvent {
        NSEvent.mouseEvent(
            with: event.type, location: location, modifierFlags: event.modifierFlags, timestamp: event.timestamp,
            windowNumber: event.windowNumber, context: nil, eventNumber: event.eventNumber,
            clickCount: event.clickCount, pressure: event.pressure) ?? event
    }

    private var hoverArea: NSTrackingArea?

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let hoverArea { removeTrackingArea(hoverArea) }
        let area = NSTrackingArea(
            rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
            owner: self, userInfo: nil)
        addTrackingArea(area)
        hoverArea = area
    }

    /// Whether the pointer at `point`, in window coordinates, is over another view laid on the page: a floating
    /// panel, or the grab strip of a pinned panel's edge, which reaches into the page and where the split view shows
    /// its resize cursor. The hover area spans the visible rectangle, the part such a view covers too.
    private func isCovered(at point: NSPoint) -> Bool {
        guard let content = window?.contentView, let hit = content.hitTest(content.convert(point, from: nil)) else {
            return false
        }
        return !hit.isDescendant(of: enclosingScrollView ?? self)
    }

    override func mouseMoved(with event: NSEvent) {
        // The covering view owns the pointer there: the text view would set its I-beam on every move.
        if isCovered(at: event.locationInWindow) {
            onHover?(nil, [])
            return
        }
        super.mouseMoved(with: event)
        onHover?(convert(event.locationInWindow, from: nil), event.modifierFlags)
    }

    override func mouseExited(with event: NSEvent) {
        super.mouseExited(with: event)
        if event.trackingArea === hoverArea { onHover?(nil, []) }
    }

    override func flagsChanged(with event: NSEvent) {
        super.flagsChanged(with: event)
        guard let window else { return }
        let location = window.mouseLocationOutsideOfEventStream
        let point = convert(location, from: nil)
        if visibleRect.contains(point), !isCovered(at: location) { onHover?(point, event.modifierFlags) }
    }

    override func keyDown(with event: NSEvent) {
        onKeyDown?()
        if event.keyCode == Self.escapeKeyCode, !hasMarkedText(), onEscape?() == true { return }
        super.keyDown(with: event)
    }

    static let escapeKeyCode: UInt16 = 53

    // MARK: Accessibility

    private lazy var tableAccessibility = TableAccessibility(textView: self)
    private lazy var mathAccessibility = MathAccessibility(textView: self)

    /// The text's own elements, then one table element per table drawn as a grid and one image element per formula.
    override func accessibilityChildren() -> [Any]? {
        let tables: [Any] = MainActor.assumeIsolated { tableAccessibility.elements() }
        let formulas: [Any] = MainActor.assumeIsolated { mathAccessibility.elements() }
        return (super.accessibilityChildren() ?? []) + tables + formulas
    }

    /// The elements of the formulas drawn on the laid-out lines.
    var mathElements: [AccessibleFormula] {
        MainActor.assumeIsolated { mathAccessibility.elements() }
    }

    /// Over a grid, the text of the cell under the point.
    override func accessibilityHitTest(_ point: NSPoint) -> Any? {
        let cell = MainActor.assumeIsolated { () -> AccessibleCellText? in
            guard let window else { return nil }
            return tableAccessibility.element(at: convert(window.convertPoint(fromScreen: point), from: nil))
        }
        return cell ?? super.accessibilityHitTest(point)
    }

    /// How far outside the drawn square a click still toggles the box, in points.
    static let taskHitSlop: CGFloat = 2

    /// The square drawn for the task box on the characters `box`, in this view's coordinates.
    func taskSquare(for box: NSRange) -> NSRect? {
        guard let layout = textLayoutManager,
              let content = layout.textContentManager as? NSTextContentStorage,
              let location = content.location(content.documentRange.location, offsetBy: box.location),
              let fragment = layout.textLayoutFragment(for: location) as? BlockLayoutFragment,
              let start = fragment.textElement?.elementRange?.location
        else { return nil }
        let offset = content.offset(from: content.documentRange.location, to: start)
        guard let square = fragment.taskSquare(of: NSRange(location: box.location - offset, length: box.length))
        else { return nil }
        let origin = fragment.layoutFragmentFrame.origin
        return square.offsetBy(dx: origin.x + textContainerOrigin.x, dy: origin.y + textContainerOrigin.y)
    }

    /// A toggle is its own undo step, never merged with the typing around it. Skipped while marked text is open.
    private func toggleTask(_ box: NSRange) {
        guard !hasMarkedText() else { return }
        let text = string as NSString
        guard NSMaxRange(box) <= text.length, let replacement = TaskToggle.toggled(text.substring(with: box)) else {
            return
        }
        let middle = NSRange(location: box.location + 1, length: 1)
        let selection = selectedRanges
        breakUndoCoalescing()
        guard shouldChangeText(in: middle, replacementString: replacement), let storage = textStorage else { return }
        storage.replaceCharacters(in: middle, with: replacement)
        didChangeText()
        breakUndoCoalescing()
        undoManager?.setActionName(String(localized: "Toggle Task"))
        selectedRanges = selection
    }

    /// Called when marked text (a dead key, an input method) is committed or abandoned.
    var onMarkedTextEnded: (() -> Void)?

    override func unmarkText() {
        super.unmarkText()
        onMarkedTextEnded?()
    }

    override func insertText(_ string: Any, replacementRange: NSRange) {
        let wasMarked = hasMarkedText()
        super.insertText(string, replacementRange: replacementRange)
        if wasMarked, !hasMarkedText() { onMarkedTextEnded?() }
    }

    override func viewWillDraw() {
        onWillDraw?()
        super.viewWillDraw()
    }

    /// The view's layout pass ran since this was last set to false. That pass lays out the lines in the viewport.
    var laidOut = false

    override func layout() {
        super.layout()
        laidOut = true
    }

    override func didChangeText() {
        super.didChangeText()
        session?.isEdited = true
        onTextChange?()
    }

    // MARK: Editing frame

    /// A frame drawn behind the text around a block shown as its markdown while the caret is in it.
    struct EditingFrameLook: Equatable {
        /// In text view coordinates: the frame's outer edge.
        let rect: NSRect
        /// Nil for a block that keeps its own fill (code): only the border is drawn.
        let fill: NSColor?
        let border: NSColor
        /// The hint drawn with the frame, outside the text, and where its top-left corner sits in text view
        /// coordinates; drawn, never part of the text, so assistive apps do not read it as the note's.
        var hint: NSAttributedString? = nil
        var hintOrigin: NSPoint = .zero

        var hintRect: NSRect? {
            hint.map { NSRect(origin: hintOrigin, size: $0.size()) }
        }
    }

    static let editingFrameRadius: CGFloat = 3
    static let editingFrameFade: Double = 0.15

    private(set) var editingFrames: [EditingFrameLook] = []
    private var editingFrameOpacity: CGFloat = 1
    private var editingFrameFadeStart: Date?
    private var editingFrameTimer: Timer?

    /// Shows `frames`, replacing those drawn. A frame around a block that had none fades in, unless the user asked
    /// for reduced motion; a frame that only changes size (the block grew) does not.
    func setEditingFrames(_ frames: [EditingFrameLook]) {
        guard frames != editingFrames else { return }
        let old = editingFrames
        editingFrames = frames
        for frame in old + frames { setNeedsDisplay(Self.dirtyRect(of: frame)) }
        defer { showFrameHint() }
        let isNew = frames.contains { frame in !old.contains { $0.rect.intersects(frame.rect) } }
        guard isNew, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion, !SnapshotMode.isActive else {
            if frames.isEmpty { stopEditingFrameFade() }
            return
        }
        editingFrameOpacity = 0
        editingFrameFadeStart = Date()
        guard editingFrameTimer == nil else { return }
        let timer = Timer(timeInterval: 1.0 / 60, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.stepEditingFrameFade() }
        }
        RunLoop.main.add(timer, forMode: .common)
        editingFrameTimer = timer
    }

    private func stepEditingFrameFade() {
        guard let start = editingFrameFadeStart else {
            stopEditingFrameFade()
            return
        }
        let progress = min(1, Date().timeIntervalSince(start) / Self.editingFrameFade)
        // Ease out.
        editingFrameOpacity = CGFloat(1 - (1 - progress) * (1 - progress))
        frameHint.alphaValue = editingFrameOpacity
        for frame in editingFrames { setNeedsDisplay(Self.dirtyRect(of: frame)) }
        if progress >= 1 { stopEditingFrameFade() }
    }

    private func stopEditingFrameFade() {
        editingFrameTimer?.invalidate()
        editingFrameTimer = nil
        editingFrameFadeStart = nil
        editingFrameOpacity = 1
        frameHint.alphaValue = 1
    }

    private static func dirtyRect(of frame: EditingFrameLook) -> NSRect {
        frame.rect.insetBy(dx: -2, dy: -2)
    }

    /// Shows the hint of the first frame that has one, over the text and the blocks' own fills, or hides it.
    private func showFrameHint() {
        guard let frame = editingFrames.first(where: { $0.hint != nil }), let rect = frame.hintRect else {
            frameHint.isHidden = true
            frameHint.text = nil
            return
        }
        frameHint.text = frame.hint
        frameHint.frame = rect
        frameHint.alphaValue = editingFrameOpacity
        frameHint.isHidden = false
        frameHint.needsDisplay = true
        if frameHint.superview !== self || subviews.last !== frameHint {
            addSubview(frameHint, positioned: .above, relativeTo: nil)
        }
    }

    private let frameHint = FrameHintView()

    /// Views the text view adds for its lines go under the hint.
    override func didAddSubview(_ subview: NSView) {
        super.didAddSubview(subview)
        if subview !== frameHint, frameHint.superview === self {
            addSubview(frameHint, positioned: .above, relativeTo: nil)
        }
    }

    override func drawBackground(in rect: NSRect) {
        super.drawBackground(in: rect)
        guard !editingFrames.isEmpty, let context = NSGraphicsContext.current?.cgContext else { return }
        let solid = NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast
        context.saveGState()
        context.setAlpha(editingFrameOpacity)
        for frame in editingFrames where frame.rect.intersects(rect) {
            let radius = Self.editingFrameRadius
            if let fill = frame.fill {
                context.addPath(CGPath(roundedRect: frame.rect, cornerWidth: radius, cornerHeight: radius, transform: nil))
                context.setFillColor(fill.cgColor)
                context.fillPath()
            }
            // The border lies inside the frame's edge.
            let border = frame.rect.insetBy(dx: 0.5, dy: 0.5)
            context.addPath(CGPath(roundedRect: border, cornerWidth: radius - 0.5, cornerHeight: radius - 0.5,
                                   transform: nil))
            context.setStrokeColor(frame.border.cgColor)
            context.setLineWidth(1)
            context.setLineDash(phase: 0, lengths: solid ? [] : [3, 3])
            context.strokePath()
        }
        context.restoreGState()
    }
}

/// The hint of an editing frame: drawn over the page, never the note's text, so assistive apps skip it and clicks
/// pass through to the text under it.
final class FrameHintView: NSView {
    var text: NSAttributedString?

    override var isFlipped: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        text?.draw(at: .zero)
    }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func isAccessibilityElement() -> Bool { false }

    override func accessibilityChildren() -> [Any]? { [] }
}

/// A link under the pointer and what a click on it does.
struct LinkHit {
    /// Index into the rendering's `plan.links`.
    let index: Int
    /// The visible text of the link.
    let textRange: NSRange
    /// Nil while the folder has no index and the link is local: the click places the caret.
    let action: LinkAction?
    /// The link's markup shows, because the selection touches its line.
    let isRevealed: Bool
    /// Where the link's first character is drawn, in text view coordinates, when it is not on a line of text: in a
    /// table drawn as a grid.
    var drawnRect: NSRect?

    /// True when a click (⌘-click when `command`) acts on the link rather than placing the caret.
    func follows(command: Bool) -> Bool {
        action != nil && (command || !isRevealed)
    }
}
