import AnclaEditor
import AppKit

/// The note's text view. New lines and pasted text use the note's line ending; every edit marks the session edited.
@MainActor
final class EditorTextView: NSTextView {
    weak var session: NoteSession?

    private var lineEnding: LineEnding { session?.lineEnding ?? .lf }

    override func insertNewline(_ sender: Any?) {
        insertText(lineEnding.rawValue, replacementRange: selectedRange())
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

    override func didChangeText() {
        super.didChangeText()
        session?.isEdited = true
    }
}
