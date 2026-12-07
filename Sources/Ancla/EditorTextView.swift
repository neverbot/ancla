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

    private func breakLine(_ command: Selector) {
        let text = LineBreakCommand.text(for: NSStringFromSelector(command), in: lineEnding) ?? lineEnding.rawValue
        insertText(text, replacementRange: selectedRange())
    }

    override func paste(_ sender: Any?) {
        pastePlainText()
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
    /// The caret's place in the source of a table cell drawn under a point of this view; nil when no table is drawn
    /// there.
    var tableCaretAt: ((NSPoint) -> Int?)?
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
    /// Escape was pressed; returns true when it was used, and the text view then ignores it.
    var onEscape: (() -> Bool)?

    /// A click on a drawn task box flips it, as one undoable edit of its middle character, and leaves the selection
    /// where it was. A click on link text follows the link when its markup is hidden, and a ⌘-click always does.
    /// A click in a table drawn as a grid puts the caret in the cell's source, which shows the table as its rows;
    /// any other click goes to the text view.
    override func mouseDown(with event: NSEvent) {
        onMouseDown?()
        let modifiers = event.modifierFlags.intersection([.shift, .command, .option, .control])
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
            // A click in a table drawn as a grid puts the caret in the source of the cell under it.
            if modifiers.isEmpty, let caret = tableCaretAt?(point) {
                window?.makeFirstResponder(self)
                setSelectedRange(NSRange(location: caret, length: 0))
                // The rows shown in place of the grid may move the cell's text.
                scrollRangeToVisible(selectedRange())
                return
            }
        }
        super.mouseDown(with: event)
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

    override func mouseMoved(with event: NSEvent) {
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
        let point = convert(window.mouseLocationOutsideOfEventStream, from: nil)
        if visibleRect.contains(point) { onHover?(point, event.modifierFlags) }
    }

    override func keyDown(with event: NSEvent) {
        onKeyDown?()
        if event.keyCode == Self.escapeKeyCode, !hasMarkedText(), onEscape?() == true { return }
        super.keyDown(with: event)
    }

    static let escapeKeyCode: UInt16 = 53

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

    override func didChangeText() {
        super.didChangeText()
        session?.isEdited = true
        onTextChange?()
    }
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

    /// True when a click (⌘-click when `command`) acts on the link rather than placing the caret.
    func follows(command: Bool) -> Bool {
        action != nil && (command || !isRevealed)
    }
}
