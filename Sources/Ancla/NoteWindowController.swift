import AppKit

/// One window per note. Closing it saves unsaved edits; when the save fails the window stays open.
@MainActor
final class NoteWindowController: NSWindowController, NSWindowDelegate {
    private static let autosaveName = "Note"

    let session: NoteSession
    let editor: EditorViewController
    private weak var workspace: Workspace?

    init(session: NoteSession, workspace: Workspace, cascadeFrom previous: NSWindow?) {
        self.session = session
        self.workspace = workspace
        editor = EditorViewController(
            session: session, theme: .current(workspace.preferences), index: workspace.index,
            images: workspace.images)
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 900, height: 760),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered, defer: false)
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.title = (session.path as NSString).lastPathComponent
        window.isReleasedWhenClosed = false
        window.contentViewController = editor
        window.setContentSize(NSSize(width: 900, height: 760))
        window.minSize = NSSize(width: 360, height: 240)
        super.init(window: window)
        window.delegate = self

        if let previous {
            window.setFrameTopLeftPoint(window.cascadeTopLeft(from: NSPoint(x: previous.frame.minX, y: previous.frame.maxY)))
        } else if SnapshotMode.isActive || !window.setFrameAutosaveName(Self.autosaveName) {
            window.center()
        } else if !window.setFrameUsingName(Self.autosaveName) {
            window.center()
        }

        session.onEditedChange = { [weak self] edited in self?.editedDidChange(edited) }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    private func editedDidChange(_ edited: Bool) {
        window?.isDocumentEdited = edited
        editor.indicator.isEdited = edited
        workspace?.noteEditedDidChange(path: session.path, edited: edited)
    }

    // MARK: - Saving

    /// Saves the text, into the folder the note was read from, when it differs from the file. On failure shows an
    /// alert on the window and returns false.
    @discardableResult
    func save() -> Bool {
        do {
            if try session.save(text: editor.textView.string), let workspace,
                workspace.files?.root == session.files.root
            {
                workspace.rebuildIndex()
            }
            return true
        } catch {
            showSaveError(error)
            return false
        }
    }

    /// Saves only when the note has unsaved edits.
    func saveIfEdited() -> Bool {
        session.isEdited ? save() : true
    }

    private func showSaveError(_ error: any Error) {
        guard let window else { return }
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = String(localized: "The note could not be saved.")
        alert.informativeText = NoteSession.describe(error)
        alert.addButton(withTitle: String(localized: "Keep Editing"))
        window.makeKeyAndOrderFront(nil)
        alert.beginSheetModal(for: window)
    }

    // MARK: - NSWindowDelegate

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        saveIfEdited()
    }

    func windowWillClose(_ notification: Notification) {
        if session.isEdited { session.isEdited = false }
        workspace?.noteWindowWillClose(self)
    }

    func windowDidBecomeKey(_ notification: Notification) {
        workspace?.noteWindowDidBecomeKey(self)
    }
}
