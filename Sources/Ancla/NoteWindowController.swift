import AnclaCore
import AnclaEditor
import AppKit
import os

/// One window per note. Closing it saves unsaved edits; when the save fails the window stays open.
@MainActor
final class NoteWindowController: NSWindowController, NSWindowDelegate {
    private static let autosaveName = "Note"
    private static let log = Logger(subsystem: "com.neverbot.ancla", category: "watch")

    let session: NoteSession
    let editor: EditorViewController
    let panels: PanelHost
    let quickOpen = QuickOpenController()
    private weak var workspace: Workspace?

    init(session: NoteSession, workspace: Workspace, cascadeFrom previous: NSWindow?) {
        self.session = session
        self.workspace = workspace
        editor = EditorViewController(
            session: session, theme: .current(workspace.preferences), index: workspace.index,
            images: workspace.images)
        let model = PanelModel(
            current: session.path, preferences: workspace.preferences, colors: PanelColors(editor.applier.theme))
        model.setIndex(workspace.index)
        panels = PanelHost(editor: editor, model: model)
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 900, height: 760),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered, defer: false)
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.title = (session.path as NSString).lastPathComponent
        window.isReleasedWhenClosed = false
        window.contentViewController = panels
        window.setContentSize(NSSize(width: 900, height: 760))
        window.contentMinSize = NSSize(width: PanelHost.editorMinimumWidth, height: PanelHost.minimumHeight)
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

        editor.onThemeChange = { [weak self] theme in
            self?.navigation.tint = theme.muted
            self?.panels.setTheme(theme)
            self?.quickOpen.setTheme(theme)
        }
        navigation.onBack = { [weak self] in self?.goBack() }
        navigation.onForward = { [weak self] in self?.goForward() }
        window.addTitlebarAccessoryViewController(navigation)
        if let content = window.contentView { navigation.track(content) }
        editor.onOpenNote = { [weak self] path, fragment, newWindow in
            self?.navigate(to: path, fragment: fragment, newWindow: newWindow)
        }
        editor.onKeyDown = { [weak self] in self?.navigation.conceal() }
        editor.onConvertToUTF8 = { [weak self] in self?.convertToUTF8() }

        model.onOpen = { [weak self] path, line, newWindow in
            self?.open(path, scrollingTo: line.map { .line($0) }, newWindow: newWindow)
        }
        model.onTogglePin = { [weak self] side in self?.togglePin(side) }
        // Floating panels close when typing resumes, on a click in the page and on Escape.
        editor.textView.onTextChange = { [weak self] in self?.panels.closeFloating() }
        editor.textView.onMouseDown = { [weak self] in self?.panels.closeFloating() }
        editor.textView.onEscape = { [weak self] in self?.panels.closeFloating() ?? false }

        quickOpen.paths = { [weak self] in
            guard let self, let workspace = self.workspace else { return [] }
            return workspace.quickOpenPaths(excluding: self.session.path)
        }
        quickOpen.onClose = { [weak self] in
            guard let self else { return }
            self.window?.makeFirstResponder(self.editor.textView)
        }
        quickOpen.onOpen = { [weak self] path, newWindow in
            self?.open(path, scrollingTo: nil, newWindow: newWindow)
        }
    }

    let navigation = TitlebarNavigation()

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

    /// Rewrites a note in another encoding as UTF-8 and shows it, editable, where the page was. On failure shows an
    /// alert on the window and the note stays read-only.
    func convertToUTF8() {
        let previous = session.notice
        do {
            try session.convertToUTF8()
        } catch {
            showError(String(localized: "The note could not be converted."), error)
            return
        }
        editor.reloadKeepingPlace(previousNotice: previous)
        if let workspace, workspace.files?.root == session.files.root { workspace.rebuildIndex() }
    }

    /// Saves only when the note has unsaved edits. While the folder is unavailable nothing can be saved: the user
    /// is asked whether to let the edits go.
    func saveIfEdited() -> Bool {
        guard session.isEdited else { return true }
        if session.diskNotice == .folderUnavailable { return confirmDiscardingEdits() }
        return save()
    }

    /// Asks, in a modal alert over the window, whether the unsaved edits may be lost. True when the user agrees.
    private func confirmDiscardingEdits() -> Bool {
        if SnapshotMode.isActive { return true }
        window?.makeKeyAndOrderFront(nil)
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = String(localized: "The edits to this note cannot be saved.")
        alert.informativeText = String(
            localized: "The folder is no longer available. Copy the text you want to keep before closing the note.")
        alert.addButton(withTitle: String(localized: "Keep the Note Open"))
        alert.addButton(withTitle: String(localized: "Close Without Saving"))
        return alert.runModal() == .alertSecondButtonReturn
    }

    // MARK: - Changes on disk

    /// The note's file, or a folder on its way, changed on disk. Reads it again and reloads the note when it has no
    /// unsaved edits; otherwise keeps the text and says what happened. Returns true when the bytes on disk are the
    /// ones last read or written (the app's own save, or a change that was undone).
    @discardableResult
    func fileChangedOnDisk() -> Bool {
        guard session.diskNotice != .folderUnavailable else { return false }
        let path = session.path
        let disk: Data?
        do {
            disk = try session.files.read(path)
        } catch RepositoryFileError.tooLarge {
            if !session.isEdited { reload() }
            return false
        } catch RepositoryFileError.notARegularFile {
            disk = nil
        } catch RepositoryFileError.system(let code) where code == ENOENT || code == ENOTDIR {
            disk = nil
        } catch {
            Self.log.error("The changed note could not be read: \(NoteSession.describe(error), privacy: .public)")
            return false
        }
        guard let known = session.onDisk else {
            // The note could not be read before; show it now that it can.
            if disk != nil, !session.isEdited { reload() }
            return false
        }
        switch ExternalChange.classify(disk: disk, known: known, hasUnsavedEdits: session.isEdited) {
        case .none:
            session.fileChanged(to: disk)
            if session.diskNotice != nil { session.diskNotice = nil }
            return true
        case .reload:
            reload()
        case .changedWhileEditing(let bytes):
            session.diskNotice = .changedOnDisk(bytes)
        case .removed:
            session.fileChanged(to: nil)
            session.diskNotice = .removed
        }
        return false
    }

    /// Reads the note again and shows it where the page was.
    private func reload() {
        let previous = session.notice
        session.load()
        editor.reloadKeepingPlace(previousNotice: previous)
    }

    /// The folder was moved or removed: the note stays open, read-only, so its text can still be copied.
    func folderBecameUnavailable() {
        if editor.textView.hasMarkedText() { editor.textView.unmarkText() }
        session.diskNotice = .folderUnavailable
    }

    /// The folder is back where it was: the note can be edited again and is compared with its file.
    func folderBecameAvailable() {
        guard session.diskNotice == .folderUnavailable else { return }
        session.diskNotice = nil
        fileChangedOnDisk()
    }

    private func showSaveError(_ error: any Error) {
        showError(String(localized: "The note could not be saved."), error)
    }

    private func showError(_ message: String, _ error: any Error) {
        guard let window else { return }
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = message
        alert.informativeText = NoteSession.describe(error)
        alert.addButton(withTitle: String(localized: "Keep Editing"))
        window.makeKeyAndOrderFront(nil)
        alert.beginSheetModal(for: window)
    }

    // MARK: - Navigation

    /// Follows a link to the note at `path`. A note is shown in one window only: when another window shows it, that
    /// window comes forward. Otherwise ⌘ opens it in a new window, and a plain click shows it in this one after
    /// saving the current note; when the save fails the window stays where it is.
    func navigate(to path: String, fragment: String?, newWindow: Bool) {
        open(path, scrollingTo: fragment.flatMap { $0.isEmpty ? nil : .heading($0) }, newWindow: newWindow)
    }

    /// Shows the note at `path`, scrolled to `target` when given, by the rules of `navigate(to:fragment:newWindow:)`.
    func open(_ path: String, scrollingTo target: EditorViewController.ScrollTarget?, newWindow: Bool) {
        if path == session.path {
            guard let target else { return }
            session.history.leave(editor.currentLocation())
            updateNavigation()
            editor.scroll(to: target)
            return
        }
        guard let workspace else { return }
        if workspace.windows[path] != nil || newWindow {
            workspace.openNote(path: path, scrollingTo: target)
            return
        }
        let current = editor.currentLocation()
        guard commitAndSave() else { return }
        session.history.leave(current)
        show(path, scrollingTo: target ?? .location(NoteLocation(path: path, selection: 0, scrollOffset: 0)))
    }

    @objc func goBack() {
        let current = editor.currentLocation()
        guard let target = session.history.back(from: current) else { return }
        if !go(to: target) { _ = session.history.forward(from: target) }
        updateNavigation()
    }

    @objc func goForward() {
        let current = editor.currentLocation()
        guard let target = session.history.forward(from: current) else { return }
        if !go(to: target) { _ = session.history.back(from: target) }
        updateNavigation()
    }

    /// Shows a place taken from the history. Returns false, leaving the window as it was, when the note is shown in
    /// another window (which comes forward) or the current note cannot be saved.
    private func go(to location: NoteLocation) -> Bool {
        if location.path == session.path {
            editor.scroll(to: .location(location))
            return true
        }
        if let other = workspace?.windows[location.path], other !== self {
            other.showWindow(nil)
            return false
        }
        guard commitAndSave() else { return false }
        show(location.path, scrollingTo: .location(location))
        return true
    }

    /// Commits text still being composed (a dead key, an input method) and saves when edited, before another note
    /// replaces this one.
    private func commitAndSave() -> Bool {
        if editor.textView.hasMarkedText() { editor.textView.unmarkText() }
        return saveIfEdited()
    }

    /// Replaces the note shown in this window with the one at `path`.
    private func show(_ path: String, scrollingTo target: EditorViewController.ScrollTarget) {
        let previous = session.path
        session.open(path: path)
        editor.showSession()
        editor.renderAll()
        editor.scroll(to: target)
        window?.title = (path as NSString).lastPathComponent
        workspace?.noteWindow(self, movedFrom: previous)
        panels.model.setCurrent(path)
        updateNavigation()
    }

    // MARK: - Quick open

    /// Shows quick open over this window's page, or focuses its field when it already shows.
    func showQuickOpen() {
        quickOpen.show(in: panels.view)
    }

    // MARK: - Panels

    /// Opens or closes the note list or the backlinks.
    func togglePanel(_ side: PanelSide) {
        panels.toggle(side)
    }

    /// Pins a floating panel beside the page, or lets a pinned one float, in every window.
    private func togglePin(_ side: PanelSide) {
        guard let preferences = workspace?.preferences else { return }
        switch side {
        case .left: preferences.leftPanelPinned.toggle()
        case .right: preferences.rightPanelPinned.toggle()
        }
        panels.update(animated: true)
        workspace?.panelPinningDidChange()
    }

    /// The folder's index was built again.
    func indexDidChange(_ index: RepositoryIndex) {
        editor.index = index
        panels.model.setIndex(index)
        quickOpen.reloadPaths()
    }

    func updateNavigation() {
        navigation.update(canGoBack: session.history.canGoBack, canGoForward: session.history.canGoForward)
    }

    // MARK: - NSWindowDelegate

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        saveIfEdited()
    }

    func windowWillClose(_ notification: Notification) {
        quickOpen.close(restoringFocus: false)
        if session.isEdited { session.isEdited = false }
        workspace?.noteWindowWillClose(self)
    }

    func windowWillReturnFieldEditor(_ sender: NSWindow, to client: Any?) -> Any? {
        quickOpen.fieldEditor(for: client)
    }

    func windowDidBecomeKey(_ notification: Notification) {
        workspace?.noteWindowDidBecomeKey(self)
    }
}
