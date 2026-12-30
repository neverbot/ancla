import AnclaCore
import AnclaEditor
import AnclaGit
import AppKit
import Observation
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
    /// Opened from the indicator in the page's corner.
    let syncPopover = SyncPopover()
    private(set) weak var workspace: Workspace?
    /// The window still follows the folder's repository.
    private var followsGit = true

    init(session: NoteSession, workspace: Workspace, cascadeFrom previous: NSWindow?) {
        self.session = session
        self.workspace = workspace
        editor = EditorViewController(
            session: session, theme: .current(workspace.preferences), index: workspace.index,
            images: workspace.images)
        let model = PanelModel(
            current: session.path, files: session.files, preferences: workspace.preferences,
            theme: editor.applier.theme)
        model.setIndex(workspace.index)
        panels = PanelHost(editor: editor, model: model)
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 900, height: 760),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered, defer: false)
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        // An empty unified toolbar gives a taller title bar, so the window buttons sit lower and further in,
        // clear of a floating panel's rounded border.
        let toolbar = NSToolbar(identifier: "note")
        toolbar.showsBaselineSeparator = false
        window.toolbar = toolbar
        window.toolbarStyle = .unified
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
            SnapshotMode.center(window)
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
        editor.unsavedText = { [weak self] path in self?.workspace?.unsavedTexts()[path] }
        editor.onConvertToUTF8 = { [weak self] in self?.convertToUTF8() }
        editor.onKeepSide = { [weak self] side in self?.keep(side) }

        model.onOpen = { [weak self] path, line, newWindow in
            self?.open(path, scrollingTo: line.map { .line($0) }, newWindow: newWindow)
        }
        model.onOpenFile = { [weak self] path in
            guard let self else { return }
            EditorViewController.openFile(path, in: self.session.files)
        }
        model.onOpenMatch = { [weak self] path, range, newWindow in
            self?.open(path, scrollingTo: .range(range), newWindow: newWindow)
        }
        model.unsavedTexts = { [weak self] in self?.workspace?.unsavedTexts() ?? [:] }
        model.onTogglePin = { [weak self] side in self?.togglePin(side) }
        setUpNoteListActions()
        setUpImageInsertion()
        model.onResize = { [weak self] _ in self?.workspace?.panelPreferencesDidChange() }
        // Floating panels close when typing resumes, on a click in the page and on Escape.
        editor.textView.onTextChange = { [weak self] in
            self?.panels.closeFloating()
            self?.textChanged()
        }
        editor.textView.onMouseDown = { [weak self] in self?.panels.closeFloating() }
        editor.textView.onEscape = { [weak self] in self?.escapeInText() ?? false }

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

        editor.indicator.onClick = { [weak self] event in
            guard let self else { return }
            if let event, self.syncPopover.closed(by: event) { return }
            self.showSyncPopover()
        }
        editor.onIndicatorChange = { [weak self] in self?.updateIndicator() }
        syncPopover.model.perform = { [weak self] action in self?.perform(action) }
        syncPopover.model.settleUnusedImages = { [weak self] delete in
            guard let self else { return }
            if delete { self.workspace?.deleteUnusedImages() } else { self.workspace?.keepUnusedImages() }
        }
        followGit()
    }

    let navigation = TitlebarNavigation()

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    private func editedDidChange(_ edited: Bool) {
        window?.isDocumentEdited = edited
        updateIndicator()
        workspace?.noteEditedDidChange(path: session.path, edited: edited)
    }

    // MARK: - Saving

    /// Saves the note (⌘S): writes it, and in a repository writes every other edited note too and commits and syncs
    /// the folder. Returns false, with an alert on the window, when this note cannot be written.
    @discardableResult
    func save() -> Bool {
        guard write() else { return false }
        if let workspace, workspace.git?.mayBeRepository == true, workspace.files?.root == session.files.root {
            workspace.saveAndSync()
        }
        return true
    }

    /// Writes the text, into the folder the note was read from, when it differs from the file. On failure returns
    /// false, after showing an alert on the window when `reporting`.
    @discardableResult
    func write(reporting: Bool = true) -> Bool {
        do {
            if try withFolderLock({ try session.save(text: editor.textView.string) }), let workspace,
                workspace.files?.root == session.files.root
            {
                workspace.noteWritten(session.path)
            }
            git?.noteSaved(session.path)
            return true
        } catch is NoteFile.ChangedOnDisk {
            // The notice about the change shows; the user chooses which text stays.
            if reporting {
                window?.makeKeyAndOrderFront(nil)
                NSSound.beep()
            }
            return false
        } catch {
            if reporting {
                showSaveError(error)
            } else {
                Self.log.error("A note was not saved on its own: \(NoteSession.describe(error), privacy: .private)")
            }
            return false
        }
    }

    /// Writes the note's edits for an automatic write, quietly: a note that cannot be written keeps its edits and says
    /// why at the next save the user makes. Text still being composed, a read-only note and a note whose folder is
    /// gone are left as they are.
    func writeOnItsOwn() {
        guard session.isEdited, !session.isReadOnly, session.diskNotice != .folderUnavailable,
              !editor.textView.hasMarkedText()
        else { return }
        write(reporting: false)
    }

    /// The text changed through an edit: the automatic write and commit of the note's folder wait from now.
    private func textChanged() {
        guard git != nil else { return }
        workspace?.noteTextChanged()
    }

    /// Rewrites a note in another encoding as UTF-8 and shows it, editable, where the page was. On failure shows an
    /// alert on the window and the note stays read-only.
    func convertToUTF8() {
        let previous = session.notice
        do {
            try withFolderLock { try session.convertToUTF8() }
        } catch is NoteFile.ChangedOnDisk {
            // Someone else wrote or removed the file since it was read: show what is there now instead.
            NSSound.beep()
            fileChangedOnDisk(settled: true)
            return
        } catch {
            showError(String(localized: "The note could not be converted."), error)
            return
        }
        editor.reloadKeepingPlace(previousNotice: previous)
        if let workspace, workspace.files?.root == session.files.root {
            workspace.rebuildIndex(changed: [session.path])
        }
    }

    /// Saves only when the note has unsaved edits. While the folder is unavailable nothing can be saved: the user
    /// is asked whether to let the edits go.
    func saveIfEdited() -> Bool {
        guard session.isEdited else { return true }
        if session.diskNotice == .folderUnavailable { return confirmDiscardingEdits() }
        return write()
    }

    /// Runs `body`, which writes the note, while no update from the remote writes the folder.
    private func withFolderLock<T>(_ body: () throws -> T) rethrows -> T {
        guard let workspace, let git = workspace.git, workspace.files?.root == session.files.root else { return try body() }
        return try git.folderLock.withLock(body)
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

    /// How long a change on disk must stay before the note acts on it: a file written in several steps (emptied,
    /// removed and created again) is read once it is whole.
    static let settleDelay: Duration = .milliseconds(300)
    /// A second look at the file is scheduled; events meanwhile wait for it.
    private var recheckScheduled = false

    /// The note's file, or a folder on its way, changed on disk. Reads it again and reloads the note when it has no
    /// unsaved edits; otherwise keeps the text and says what happened. Anything but the bytes last seen is read again
    /// `settleDelay` later before the note acts on it. Returns true when the bytes on disk are the ones last read or
    /// written (the app's own save, or a change that was undone).
    @discardableResult
    func fileChangedOnDisk(settled: Bool = false) -> Bool {
        guard session.diskNotice != .folderUnavailable, settled || !recheckScheduled else { return false }
        enum Disk {
            case bytes(Data)
            case missing
            case unreadable(any Error)
        }
        let disk: Disk
        do {
            disk = .bytes(try session.files.read(session.path))
        } catch RepositoryFileError.notARegularFile {
            disk = .missing
        } catch RepositoryFileError.system(let code) where code == ENOENT || code == ENOTDIR {
            disk = .missing
        } catch {
            disk = .unreadable(error)
        }
        let known = session.onDisk
        if case .bytes(let bytes) = disk, bytes == known {
            session.fileChanged(to: bytes)
            if session.diskNotice != nil { session.diskNotice = nil }
            return true
        }
        guard settled else {
            recheckScheduled = true
            Task { [weak self] in
                try? await Task.sleep(for: Self.settleDelay)
                guard let self else { return }
                self.recheckScheduled = false
                self.fileChangedOnDisk(settled: true)
            }
            return false
        }
        switch disk {
        case .unreadable(let error):
            Self.log.error("The changed note could not be read: \(NoteSession.describe(error), privacy: .public)")
            // Unsaved text stays, and the next save does not replace a file nobody could compare.
            if session.isEdited { session.diskNotice = .changedOnDisk(nil) } else { reload() }
        case .missing, .bytes:
            guard let known else {
                // The note could not be read before; show it now that it can.
                if case .bytes = disk, !session.isEdited { reload() }
                return false
            }
            let bytes: Data? = if case .bytes(let data) = disk { data } else { nil }
            switch ExternalChange.classify(disk: bytes, known: known, hasUnsavedEdits: session.isEdited) {
            case .none:
                break
            case .reload:
                reload()
            case .changedWhileEditing(let changed):
                session.diskNotice = .changedOnDisk(changed)
            case .removed:
                session.fileChanged(to: nil)
                session.diskNotice = .removed
            }
        }
        return false
    }

    /// The note's file was renamed on disk with only its letter case changed: the window follows the new name.
    func noteRenamed(to path: String) {
        let previous = session.path
        guard path != previous else { return }
        session.renamed(to: path)
        window?.title = (path as NSString).lastPathComponent
        workspace?.noteWindow(self, movedFrom: previous)
        panels.model.setCurrent(path)
    }

    /// False while the folder is unavailable: the window keeps its note, whose text cannot be saved.
    var canLeaveNote: Bool { session.diskNotice != .folderUnavailable }

    /// The app itself rewrote the note's file while undoing or redoing a move, and the text has no edits: shows the
    /// file's text in place, keeping the Undo history, whose entries below the move were cleared when the move
    /// rewrote the note. A note with a notice, or with edits, is left to the usual comparison with its file.
    func adoptRewrite() {
        guard !session.isEdited, session.notice == nil, let bytes = try? session.files.read(session.path),
              bytes != session.onDisk
        else { return }
        session.load()
        guard session.notice == nil else {
            editor.reloadKeepingPlace(previousNotice: nil)
            return
        }
        editor.reloadKeepingPlace(previousNotice: nil, clearingUndo: false)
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

    func showError(_ message: String, _ error: any Error) {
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
        if path != session.path, !canLeaveNote {
            NSSound.beep()
            return
        }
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
        show(path, scrollingTo: target)
    }

    @objc func goBack() {
        guard canLeaveNote else { return NSSound.beep() }
        let current = editor.currentLocation()
        guard let target = session.history.back(from: current) else { return }
        if !go(to: target) { _ = session.history.forward(from: target) }
        updateNavigation()
    }

    @objc func goForward() {
        guard canLeaveNote else { return NSSound.beep() }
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
        return saveOnLeaving()
    }

    /// Saves the note's edits as the window closes or shows another note; with automatic saving on, the folder's
    /// edits are committed and synced too. Returns false, keeping the note, when it cannot be saved.
    private func saveOnLeaving() -> Bool {
        let edited = session.isEdited
        guard saveIfEdited() else { return false }
        if git != nil { workspace?.noteLeft(wasEdited: edited) }
        return true
    }

    /// Replaces the note shown in this window with the one at `path`, scrolled to `target` when given, else at rest
    /// at the top.
    func show(_ path: String, scrollingTo target: EditorViewController.ScrollTarget?) {
        let previous = session.path
        session.open(path: path)
        editor.showSession(newNote: true)
        editor.renderAll()
        if let target { editor.scroll(to: target) }
        window?.title = (path as NSString).lastPathComponent
        workspace?.noteWindow(self, movedFrom: previous)
        panels.model.setCurrent(path)
        updateNavigation()
    }

    // MARK: - Quick open

    /// Shows quick open over this window's page, or focuses its field when it already shows.
    func showQuickOpen() {
        guard canLeaveNote else { return NSSound.beep() }
        quickOpen.show(in: panels.view)
    }

    // MARK: - Panels

    /// The checkmark of the Source Mode menu item while this window is key.
    var sourceModeState: NSControl.StateValue { editor.mode == .source ? .on : .off }

    /// Shows the note as source, or styled again. Each window keeps its own choice while it is open.
    func toggleSourceMode() {
        editor.setMode(editor.mode.toggled)
    }

    /// Opens or closes the note list or the backlinks. The note list opens on the list, never on a search or the
    /// tags; while it shows the tags it goes back to the list and stays open.
    func togglePanel(_ side: PanelSide) {
        let model = panels.model
        if side == .left, model.leftVisible, model.showingTags {
            model.showNoteList()
            return
        }
        if side == .left, !model.leftVisible {
            if model.searching { panels.endSearch() }
            model.showNoteList()
        }
        panels.toggle(side)
    }

    /// Opens the left panel on the tags, or closes it while it shows them.
    func toggleTags() {
        let model = panels.model
        if model.leftVisible, model.showingTags {
            panels.toggle(.left)
            return
        }
        quickOpen.close(restoringFocus: false)
        panels.showTags()
    }

    /// Escape in the text: a tag's notes go back to the tags, else the floating panels close.
    private func escapeInText() -> Bool {
        let model = panels.model
        if model.leftVisible, model.showingTags, model.leaveTag() { return true }
        return panels.closeFloating()
    }

    /// Opens the note list searching the notes' text, its field holding the keyboard.
    func showSearch() {
        quickOpen.close(restoringFocus: false)
        panels.beginSearch()
    }

    /// Pins a floating panel beside the page, or lets a pinned one float, in every window.
    private func togglePin(_ side: PanelSide) {
        guard let preferences = workspace?.preferences else { return }
        switch side {
        case .left: preferences.leftPanelPinned.toggle()
        case .right: preferences.rightPanelPinned.toggle()
        }
        panels.update(animated: true)
        workspace?.panelPreferencesDidChange()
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

    // MARK: - Indicator and syncing

    /// The open folder's repository, when this note is in it.
    private var git: GitController? {
        guard let workspace, workspace.files?.root == session.files.root else { return nil }
        return workspace.git
    }

    /// Shows the repository's state in the indicator and the popover, and does it again after each change of the
    /// folder's repository or of its state. Observation reports one change and stops, so it is armed again each
    /// time.
    private func followGit() {
        guard followsGit else { return }
        withObservationTracking {
            updateIndicator()
        } onChange: { [weak self] in
            // Called before the new value is stored.
            Task { @MainActor in self?.followGit() }
        }
    }

    /// Shows the note's and the repository's state in the indicator, and in the popover when it is open.
    func updateIndicator() {
        let git = self.git
        let status = git?.isRepository == true ? git?.status : nil
        let remote = status == nil ? nil : git?.remote
        let activity = git?.activity ?? .idle
        let problem = git?.problem
        showConflict()
        editor.indicator.state = SyncIndicatorState.make(
            noteEdited: session.isEdited, status: status, hasRemote: remote != nil, activity: activity,
            problem: problem)
        var summary = SyncSummary.make(
            noteEdited: session.isEdited, notePath: session.path, status: status, remote: remote,
            activity: activity, problem: problem, gitHubSignIn: workspace?.canSignInToGitHub ?? false,
            canUndoMerge: git?.canUndoMerge ?? false,
            canStartHistory: git.map { !$0.isRepository && $0.canStartHistory } ?? false,
            canConnectRemote: git?.canConnectRemote ?? false)
        summary.actions = summary.actions.filter(isAvailable)
        let model = syncPopover.model
        if model.summary != summary { model.summary = summary }
        let lastSynced = status == nil ? nil : git?.lastSynced
        if model.lastSynced != lastSynced { model.lastSynced = lastSynced }
        let syncing = activity == .syncing
        if model.isSyncing != syncing { model.isSyncing = syncing }
        let unused = git?.unusedImages ?? []
        if model.unusedImages != unused { model.unusedImages = unused }
        let check = git?.imageCheck ?? .idle
        if model.imageCheck != check { model.imageCheck = check }
    }

    /// The popover's actions this window can run.
    private func isAvailable(_ action: SyncAction) -> Bool {
        switch action {
        case .save, .syncNow, .useHTTPSAddress, .showInFinder, .keepFolder, .useToken, .enterIdentity, .undoMerge,
             .openNote, .keep, .saveAnyway, .startHistory, .connectRemote:
            true
        case .signIn: workspace?.canSignInToGitHub == true
        case .allowAccess: workspace?.gitHubApp?.installationURL != nil
        }
    }

    func showSyncPopover() {
        workspace?.recheckUnusedImages()
        updateIndicator()
        syncPopover.show(relativeTo: editor.indicator, night: editor.applier.theme.variant == .night)
    }

    private func perform(_ action: SyncAction) {
        switch action {
        case .save:
            save()
        case .syncNow:
            git?.syncNow()
        case .useHTTPSAddress(let url):
            syncPopover.close()
            confirmHTTPSAddress(url)
        case .showInFinder(let paths):
            syncPopover.close()
            showInFinder(paths)
        case .keepFolder:
            guard let git else { return }
            Task { await git.keepFolder() }
        case .signIn(let host):
            syncPopover.close()
            workspace?.present(.signIn(host: host), on: window)
        case .useToken(let host):
            syncPopover.close()
            workspace?.present(.token(host: host), on: window)
        case .enterIdentity:
            syncPopover.close()
            workspace?.present(.identity, on: window)
        case .startHistory:
            syncPopover.close()
            workspace?.present(.startHistory, on: window)
        case .connectRemote:
            syncPopover.close()
            workspace?.present(.connectRemote, on: window)
        case .allowAccess:
            syncPopover.close()
            if let url = workspace?.gitHubApp?.installationURL { NSWorkspace.shared.open(url) }
        case .undoMerge:
            undoMerge()
        case .saveAnyway:
            syncPopover.close()
            workspace?.saveAndSync(anyway: true)
        case .openNote(let path):
            syncPopover.close()
            open(path, scrollingTo: nil, newWindow: false)
        case .keep(let side, let path):
            keepFile(side, path: path)
        }
    }

    // MARK: - Conflicts

    /// Shows the conflict notice while the note is in conflict in a merge from the remote.
    private func showConflict() {
        let conflict: NoteSession.ConflictNotice? = if let git, git.isConflicted(session.path) {
            git.stillMarked.contains(session.path) ? .stillMarked : .unresolved
        } else if let git, git.markedNotes.contains(session.path) {
            .markersLeft
        } else {
            nil
        }
        if session.conflict != conflict { session.conflict = conflict }
    }

    /// Resolves the note's conflict with one side's version and shows it as one undoable replacement, so Undo
    /// brings back the text with the conflict markers. Once no conflict is left, saving concludes the merge.
    private func keep(_ side: ConflictSide) {
        guard let git else { return }
        let path = session.path
        Task {
            guard await git.keep(side, path: path) else { return NSSound.beep() }
            // The window may show another note by now; the file was written either way.
            if session.path == path, !showKept(side) { fileChangedOnDisk(settled: true) }
            concludeIfResolved()
        }
    }

    /// Shows the note's file, just written by keeping `side`, in place of the text. False when it cannot be shown
    /// as an edit (the file is gone, or is not UTF-8 text): the caller compares the note with the file instead.
    private func showKept(_ side: ConflictSide) -> Bool {
        guard let bytes = try? session.files.read(session.path), NoteFile(onDisk: bytes).problem == nil else {
            return false
        }
        let name = side == .mine ? String(localized: "Keep Mine") : String(localized: "Keep Theirs")
        editor.replaceText(with: bytes, actionName: name)
        return true
    }

    /// Resolves a conflicted file that is not a note with one side's version, from the popover.
    private func keepFile(_ side: ConflictSide, path: String) {
        guard let git else { return }
        Task {
            guard await git.keep(side, path: path) else { return NSSound.beep() }
            workspace?.filesChanged(FolderWatcher.Batch(changed: [path]))
            concludeIfResolved()
        }
    }

    /// Once the merge has no conflict left, saves: the save writes the notes, commits the merge and pushes it.
    private func concludeIfResolved() {
        guard let git, git.mergeIsResolved else { return }
        workspace?.saveAndSync()
    }

    /// Ends the merge and puts the folder back as it was before it; refused, with a beep, once a file it wrote
    /// was changed.
    private func undoMerge() {
        guard let git else { return }
        syncPopover.close()
        Task {
            if !(await git.undoMerge()) { NSSound.beep() }
        }
    }

    /// Selects `paths` of the note's folder in Finder; those that are gone are shown through the nearest folder that
    /// still exists.
    private func showInFinder(_ paths: [String]) {
        let root = session.files.root
        let manager = FileManager.default
        var urls: [URL] = []
        for path in paths {
            var url = root.appendingPathComponent(path)
            while !manager.fileExists(atPath: url.path), url.path.count > root.path.count {
                url.deleteLastPathComponent()
            }
            if !urls.contains(url) { urls.append(url) }
        }
        NSWorkspace.shared.activateFileViewerSelecting(urls.isEmpty ? [root] : urls)
    }

    /// Asks before changing the remote's address to `url`, then changes it and syncs.
    private func confirmHTTPSAddress(_ url: URL) {
        guard let window else { return }
        let alert = NSAlert()
        alert.messageText = String(format: String(localized: "Change the remote's address to %@?"), url.absoluteString)
        alert.informativeText = String(localized: "The folder then syncs over HTTPS. Only this repository's settings change.")
        alert.addButton(withTitle: String(localized: "Use the HTTPS Address"))
        alert.addButton(withTitle: String(localized: "Cancel"))
        alert.beginSheetModal(for: window) { [weak self] response in
            guard response == .alertFirstButtonReturn else { return }
            MainActor.assumeIsolated {
                guard let self, let git = self.git else { return }
                Task {
                    let changed = await git.useHTTPSAddress(url)
                    guard !changed, let window = self.window else { return }
                    let failed = NSAlert()
                    failed.alertStyle = .warning
                    failed.messageText = String(localized: "The remote's address could not be changed.")
                    failed.informativeText = String(localized: "This repository's settings turn the HTTPS address into one that is not HTTPS, or the remote is gone.")
                    failed.beginSheetModal(for: window) { _ in }
                }
            }
        }
    }

    // MARK: - NSWindowDelegate

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        saveOnLeaving()
    }

    func windowWillClose(_ notification: Notification) {
        quickOpen.close(restoringFocus: false)
        syncPopover.close()
        followsGit = false
        if session.isEdited { session.isEdited = false }
        workspace?.noteWindowWillClose(self)
    }

    func windowWillReturnFieldEditor(_ sender: NSWindow, to client: Any?) -> Any? {
        quickOpen.fieldEditor(for: client) ?? panels.searchFieldEditor(for: client)
    }

    func windowDidBecomeKey(_ notification: Notification) {
        workspace?.noteWindowDidBecomeKey(self)
    }
}
