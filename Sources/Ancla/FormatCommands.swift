import AnclaEditor
import AppKit

/// The commands of the Format menu. Each one reads the text and the selection, asks `MarkdownFormat` for the change
/// and makes it as one undoable edit that leaves the rest of the note as it is.
extension EditorTextView {
    /// The actions of the Format menu, enabled while the note can be edited.
    static let formatActions: Set<Selector> = [
        #selector(formatBold(_:)), #selector(formatItalic(_:)), #selector(formatStrikethrough(_:)),
        #selector(formatInlineCode(_:)), #selector(formatCodeBlock(_:)), #selector(formatLink(_:)),
        #selector(formatHeading(_:)), #selector(formatNumberedList(_:)), #selector(formatBulletedList(_:)),
        #selector(formatQuote(_:)), #selector(formatToggleTask(_:)), #selector(formatIndent(_:)),
        #selector(formatOutdent(_:)), #selector(formatMoveLineUp(_:)), #selector(formatMoveLineDown(_:)),
    ]

    @objc func formatBold(_ sender: Any?) {
        inline(.bold, String(localized: "Bold"))
    }

    @objc func formatItalic(_ sender: Any?) {
        inline(.italic, String(localized: "Italic"))
    }

    @objc func formatStrikethrough(_ sender: Any?) {
        inline(.strikethrough, String(localized: "Strikethrough"))
    }

    @objc func formatInlineCode(_ sender: Any?) {
        inline(.code, String(localized: "Inline Code"))
    }

    @objc func formatCodeBlock(_ sender: Any?) {
        let ending = session?.lineEnding ?? .lf
        format(String(localized: "Code Block")) {
            MarkdownFormat.toggleCodeBlock(in: $0, selection: $1, lineEnding: ending)
        }
    }

    @objc func formatLink(_ sender: Any?) {
        format(String(localized: "Link")) { MarkdownFormat.toggleLink(in: $0, selection: $1) }
    }

    /// The level is the sender's tag: 0 for a paragraph, 1 to 6 for a heading.
    @objc func formatHeading(_ sender: Any?) {
        let level = min(max((sender as? NSMenuItem)?.tag ?? 0, 0), 6)
        let name = level == 0
            ? String(localized: "Paragraph") : String(format: String(localized: "Heading %lld"), level)
        format(name) { MarkdownFormat.setHeading(level, in: $0, selection: $1) }
    }

    @objc func formatNumberedList(_ sender: Any?) {
        format(String(localized: "Numbered List")) { MarkdownFormat.toggleList(.numbered, in: $0, selection: $1) }
    }

    @objc func formatBulletedList(_ sender: Any?) {
        format(String(localized: "Bulleted List")) { MarkdownFormat.toggleList(.bulleted, in: $0, selection: $1) }
    }

    @objc func formatQuote(_ sender: Any?) {
        format(String(localized: "Quote")) { MarkdownFormat.toggleQuote(in: $0, selection: $1) }
    }

    @objc func formatToggleTask(_ sender: Any?) {
        format(String(localized: "Toggle Task")) { MarkdownFormat.toggleTask(in: $0, selection: $1) }
    }

    @objc func formatIndent(_ sender: Any?) {
        format(String(localized: "Indent")) { MarkdownFormat.indentListItems(in: $0, selection: $1) }
    }

    @objc func formatOutdent(_ sender: Any?) {
        format(String(localized: "Outdent")) { MarkdownFormat.outdentListItems(in: $0, selection: $1) }
    }

    @objc func formatMoveLineUp(_ sender: Any?) {
        format(String(localized: "Move Line Up")) { MarkdownFormat.moveLines(up: true, in: $0, selection: $1) }
    }

    @objc func formatMoveLineDown(_ sender: Any?) {
        format(String(localized: "Move Line Down")) { MarkdownFormat.moveLines(up: false, in: $0, selection: $1) }
    }

    private func inline(_ style: InlineStyle, _ name: String) {
        format(name) { MarkdownFormat.toggle(style, in: $0, selection: $1) }
    }

    /// Runs a command on the text and the selection and makes its change. Beeps when the command does not apply
    /// there, or the note cannot be edited.
    func format(_ name: String, _ command: (NSString, UTF16Range) -> FormatChange?) {
        guard isEditable, !hasMarkedText(), let storage = textStorage else { return NSSound.beep() }
        let text = storage.string as NSString
        let selection = UTF16Range(selectedRange())
        guard selection.end <= text.length, let change = command(text, selection) else { return NSSound.beep() }
        apply(change, named: name, to: text)
    }

    /// Makes `change` to `text`, the text view's characters, as its own undo step named `name`: one replacement over
    /// the changed range, with the characters between the command's replacements as they were.
    private func apply(_ change: FormatChange, named name: String, to text: NSString) {
        let selection = change.selection.nsRange
        guard let whole = change.combined(in: text) else {
            setSelectedRange(selection)
            return
        }
        let range = whole.range.nsRange
        breakUndoCoalescing()
        guard shouldChangeText(in: range, replacementString: whole.text), let storage = textStorage else { return }
        storage.replaceCharacters(in: range, with: whole.text)
        didChangeText()
        breakUndoCoalescing()
        undoManager?.setActionName(name)
        setSelectedRange(selection)
        scrollRangeToVisible(selection)
    }

    /// Tab and Shift-Tab in a list item indent and outdent it; false when the caret is not in one.
    func listIndent(outdent: Bool) -> Bool {
        guard isEditable, !hasMarkedText(), let storage = textStorage else { return false }
        let text = storage.string as NSString
        let selection = UTF16Range(selectedRange())
        let change = outdent
            ? MarkdownFormat.outdentListItems(in: text, selection: selection)
            : MarkdownFormat.indentListItems(in: text, selection: selection)
        guard let change else { return false }
        apply(change, named: outdent ? String(localized: "Outdent") : String(localized: "Indent"), to: text)
        return true
    }
}
