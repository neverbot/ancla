import AnclaCore
import AnclaEditor
import AnclaGit
import AppKit
import Observation
import os

/// The open notes folder: access to it, its index, and the welcome page shown while no note is open.
@Observable @MainActor
final class Workspace {
    private static let log = Logger(subsystem: "com.neverbot.ancla", category: "folder")

    let preferences: Preferences
    private(set) var root: URL?
    private(set) var files: RepositoryFiles?
    /// Images of the open folder, decoded for the note windows.
    @ObservationIgnored private(set) var images: ImageCache?
    private(set) var index: RepositoryIndex?
    private(set) var isIndexing = false
    /// Open note windows by repository-relative path; a note is open in at most one window.
    private(set) var windows: [String: NoteWindowController] = [:]

    /// Notes opened since the folder was opened, the latest first, at most `recentLimit`.
    @ObservationIgnored private(set) var recentPaths: [String] = []
    static let recentLimit = 20

    /// Notes with unsaved edits; while any exists the app opts out of sudden termination.
    @ObservationIgnored private var editedNotes: Set<String> = []

    /// The folder whose security-scoped access was started, stopped when another folder opens.
    @ObservationIgnored private var accessedFolder: URL?
    /// Bumped on every folder change, so a build of the previous folder is dropped when it finishes.
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private var needsAnotherBuild = false
    /// Notes the app wrote since the index was last brought up to date, read again into it by the next update.
    @ObservationIgnored private var writtenNotes: Set<String> = []
    /// The work running now reads only written notes again, over the current index.
    @ObservationIgnored private var isUpdatingNotes = false
    /// Paths known to have changed since the last build started, looked at again by the next one and their notes
    /// read again whatever their stamps say.
    @ObservationIgnored private var changedSinceBuild: Set<String> = []
    /// Something changed in the folder since the last build started that no path names: the next build lists the
    /// whole folder again.
    @ObservationIgnored private var needsFullScan = false
    /// Builds told more changed paths than this list the whole folder again.
    static let changedPathLimit = 1_000
    /// Keeps the index's notes between launches; nil when the Caches folder cannot be found, and in snapshot runs,
    /// whose folders are made for one run.
    @ObservationIgnored private let indexCache = SnapshotMode.isActive
        ? nil : RepositoryIndexCache.defaultDirectory.map(RepositoryIndexCache.init)
    /// Writes the index to `indexCache` a moment after it last changed.
    @ObservationIgnored private var cacheSaveTask: Task<Void, Never>?
    static let cacheSaveDelay: Duration = .seconds(3)
    /// The build running now; cancelled when another folder opens.
    @ObservationIgnored private var buildTask: Task<Void, Never>?
    /// The folder was just opened: the first index built for it chooses the note to show.
    @ObservationIgnored private var choosesNoteAfterBuild = false
    @ObservationIgnored private var welcome: (controller: WelcomeViewController, window: NSWindow)?
    /// Reports changes made to the open folder, by the app or anyone else.
    @ObservationIgnored private var watcher: FolderWatcher?
    /// The folder was moved or removed while open.
    @ObservationIgnored private(set) var isFolderUnavailable = false
    /// The open folder's repository; replaced when another folder opens.
    private(set) var git: GitController?
    /// The credentials of every remote host, for every folder opened.
    @ObservationIgnored let credentials: AccountCredentials
    /// The GitHub App users sign in through; nil when the app is built without one, and only tokens are offered.
    @ObservationIgnored let gitHubApp: GitHubApp?
    /// Signs in to GitHub; nil when sign-in is unavailable. Snapshot runs replace it with one that never reaches
    /// the network.
    @ObservationIgnored var signInFlow: GitHubDeviceFlow?
    /// The sheet shown now, on a note window or on Settings.
    @ObservationIgnored private(set) var sheet: AccountSheet?
    /// Asks the open folder's repository, every `pullCheckInterval`, whether a pull is due.
    @ObservationIgnored private var pullTimer: Timer?
    static let pullCheckInterval: TimeInterval = 30
    /// Fires when the open folder's automatic write or commit is due.
    @ObservationIgnored private var autoSaveTimer: Timer?
    /// Whether edits are saved on their own when the setting asks for it. Snapshot runs turn it on only in the steps
    /// that check it.
    @ObservationIgnored var allowsAutomaticSaving = !SnapshotMode.isActive
    /// How long quitting waits for the remote, at most.
    static let quitLimit: Duration = .seconds(5)
    /// Notes saved whose image folders wait for an index to be looked at.
    @ObservationIgnored private var imageCheckNotes: Set<String> = []
    /// The look at the images running now, or the last one; each look waits for the one before.
    @ObservationIgnored private var imageTask: Task<Void, Never>?

    init(preferences: Preferences) {
        self.preferences = preferences
        // Snapshot runs never read or write the keychain.
        let store: any SecretStore = SnapshotMode.isActive ? MemorySecretStore() : KeychainSecretStore()
        gitHubApp = GitHubApp(bundle: .main)
        let flow = gitHubApp.map { GitHubDeviceFlow(app: $0) }
        // Snapshot runs sign in only through a GitHub of their own.
        signInFlow = SnapshotMode.isActive ? nil : flow
        credentials = AccountCredentials(store: store, flow: flow)
        observeSavingPreferences()
        observeIdentityPreferences()
        if let indexCache { Task.detached(priority: .background) { indexCache.prune() } }
    }

    /// Whether the app can sign in to GitHub.
    var canSignInToGitHub: Bool { signInFlow != nil }

    // MARK: - Folder

    /// Opens the folder saved at the last launch; shows the welcome page when there is none or it cannot be found.
    func restore() {
        guard let data = preferences.folderBookmark, let (url, isStale) = FolderAccess.resolve(data) else {
            showWelcome(.start)
            return
        }
        activate(url)
        if isStale { storeBookmark(for: url) }
    }

    /// Opens `folder`, a folder the user picked, and remembers it for the next launch. The open notes are saved and
    /// closed first; when one cannot be saved nothing changes.
    func open(folder: URL) {
        guard closeAllNotes() else { return }
        if root?.standardizedFileURL != folder.standardizedFileURL { preferences.lastNotePath = nil }
        activate(folder)
        storeBookmark(for: folder)
    }

    /// Opens a folder macOS hands to the app: from the Finder, the Dock or the `ancla` command. The folder already
    /// open comes forward as it is. Anything that is not a folder opens nothing: with no folder open the welcome page
    /// says the folder could not be read, otherwise the app beeps.
    func openHandedOver(_ url: URL) {
        guard Self.isFolder(url) else {
            if root == nil { showWelcome(.unreadable) } else { NSSound.beep() }
            return
        }
        if let root, !isFolderUnavailable, Self.sameFolder(root, url) {
            bringForward()
            return
        }
        open(folder: url)
    }

    static func isFolder(_ url: URL) -> Bool {
        (try? url.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true
    }

    private static func sameFolder(_ a: URL, _ b: URL) -> Bool {
        a.resolvingSymlinksInPath().standardizedFileURL.path == b.resolvingSymlinksInPath().standardizedFileURL.path
    }

    /// Brings the frontmost note window forward; with none, shows what the folder opens on.
    private func bringForward() {
        let note = NSApp.orderedWindows.first { $0.windowController is NoteWindowController && $0.isVisible }
            ?? windows.values.compactMap(\.window).first
        if let note {
            note.makeKeyAndOrderFront(nil)
        } else if let welcome, welcome.window.isVisible {
            welcome.window.makeKeyAndOrderFront(nil)
        } else {
            showWelcomeIfNoWindow()
        }
    }

    /// Remembers `folder` for the next launch. When no bookmark can be made the stored one is kept.
    private func storeBookmark(for folder: URL) {
        do {
            preferences.folderBookmark = try FolderAccess.bookmark(for: folder)
        } catch {
            Self.log.error("No bookmark for the open folder: \(error.localizedDescription, privacy: .private)")
        }
    }

    private func activate(_ folder: URL) {
        saveCacheNow()
        watcher?.stop()
        watcher = nil
        isFolderUnavailable = false
        // The previous folder's access lasts until its repository is released: an operation still running there
        // reads and writes the folder until it notices it was cancelled.
        let previousFolder = accessedFolder
        accessedFolder = nil
        if let previous = git {
            git = nil
            // With automatic saving on, the folder's changes are committed before it is let go, as at quit; the
            // repository is released only once that save has run.
            let saving = savesOnItsOwn(previous) ? previous.saveBeforeLeaving(limit: Self.quitLimit) {} : nil
            Task {
                await saving?.value
                await previous.close()
                previousFolder?.stopAccessingSecurityScopedResource()
            }
        } else {
            previousFolder?.stopAccessingSecurityScopedResource()
        }
        if folder.startAccessingSecurityScopedResource() { accessedFolder = folder }
        root = folder
        files = RepositoryFiles(root: folder)
        images = ImageCache(files: RepositoryFiles(root: folder))
        index = nil
        imageCheckNotes = []
        changedSinceBuild = []
        needsFullScan = false
        recentPaths = []
        generation += 1
        buildTask?.cancel()
        choosesNoteAfterBuild = true
        rebuildIndex()
        // Started while the security-scoped access is active, which the sandbox requires.
        watcher = FolderWatcher(root: folder) { [weak self] batch in self?.filesChanged(batch) }
        let git = GitController(root: folder, credentials: credentials)
        git.onFilesChanged = { [weak self, weak git] paths in
            guard let self, let git, self.git === git else { return }
            self.filesChanged(FolderWatcher.Batch(changed: paths))
        }
        git.appIdentity = { [weak self] in self?.storedIdentity }
        git.onIdentityNeeded = { [weak self, weak git] in
            guard let self, let git, self.git === git else { return }
            self.present(.identity, on: self.sheetParent)
        }
        git.onCommitted = { [weak self, weak git] paths in
            guard let self, let git, self.git === git else { return }
            self.imageCheckNotes.formUnion(paths.filter(LinkResolver.isMarkdown))
            self.checkUnusedImages()
        }
        git.onIdentityFound = { [weak self, weak git] in
            // Automatic saves that waited for a name commit what they could not.
            guard let self, let git, self.git === git, self.allowsAutomaticSaving, git.autoSave.isEnabled else { return }
            git.save(reason: .automatic)
        }
        self.git = git
        restoreKeptImages(into: git)
        applySavingPreferences()
        startPullTimer()
        Task {
            await git.open()
            // The pull due on opening.
            if self.git === git { self.considerPull() }
        }
    }

    // MARK: - Pulling

    /// Whether any open note has edits not written to its file. A pull waits until none has.
    var hasEditedNotes: Bool { !editedNotes.isEmpty }

    private func startPullTimer() {
        guard pullTimer == nil else { return }
        pullTimer = Timer.scheduledTimer(withTimeInterval: Self.pullCheckInterval, repeats: true) { [weak self] _ in
            // Scheduled on the main run loop.
            MainActor.assumeIsolated { self?.considerPull() }
        }
        pullTimer?.tolerance = 5
    }

    /// Starts a pull in the open folder when one is due; see `GitController.pullIfDue`.
    private func considerPull(becameActive: Bool = false) {
        git?.pullIfDue(isActive: NSApp.isActive, becameActive: becameActive, hasUnwrittenEdits: hasEditedNotes)
    }

    /// The app became active: the repository's state is read again, and the remote's changes are brought in when
    /// the app was away long enough.
    func appBecameActive() {
        considerPull(becameActive: true)
        git?.retryAfterActivation()
        git?.refreshStatus()
    }

    func appResignedActive() {
        git?.appResignedActive()
    }

    // MARK: - Saving on its own

    /// Re-armed after each change: observation reports one change and stops.
    private func observeSavingPreferences() {
        withObservationTracking {
            _ = preferences.autoSave
            _ = preferences.historyIdleMinutes
        } onChange: { [weak self] in
            // Called before the new value is stored.
            Task { @MainActor in
                self?.applySavingPreferences()
                self?.observeSavingPreferences()
            }
        }
    }

    /// Tells the open folder's controller when the name and email address in Settings change. Re-armed after each
    /// change.
    private func observeIdentityPreferences() {
        withObservationTracking {
            _ = preferences.commitName
            _ = preferences.commitEmail
        } onChange: { [weak self] in
            // Called before the new value is stored.
            Task { @MainActor in
                self?.git?.identityMayHaveChanged()
                self?.observeIdentityPreferences()
            }
        }
    }

    /// Gives the open folder's schedule the settings' choice, and arms the timer again for it.
    private func applySavingPreferences() {
        guard let git else { return }
        git.autoSave.isEnabled = preferences.autoSave
        git.autoSave.idlePeriod = .seconds(preferences.historyIdleMinutes * 60)
        armAutoSave()
    }

    /// Whether closing a window, showing another note and quitting commit and sync too, beyond writing the note.
    private var savesOnItsOwn: Bool {
        git.map(savesOnItsOwn) ?? false
    }

    private func savesOnItsOwn(_ git: GitController) -> Bool {
        allowsAutomaticSaving && git.autoSave.savesOnClose
    }

    /// The text of a note in the open folder changed: the automatic write and commit wait from now.
    func noteTextChanged() {
        guard allowsAutomaticSaving, let git, git.autoSave.isEnabled else { return }
        git.autoSave.edited(at: Date())
        armAutoSave()
    }

    /// Sets the timer for the moment the open folder's next automatic write or commit is due; none when nothing waits.
    private func armAutoSave() {
        autoSaveTimer?.invalidate()
        autoSaveTimer = nil
        guard allowsAutomaticSaving, let due = git?.autoSave.dueDate() else { return }
        let timer = Timer(fire: max(due, Date()), interval: 0, repeats: false) { [weak self] _ in
            // Scheduled on the main run loop.
            MainActor.assumeIsolated { self?.saveOnItsOwn() }
        }
        timer.tolerance = 0.5
        RunLoop.main.add(timer, forMode: .common)
        autoSaveTimer = timer
    }

    /// Something the schedule waits for is due: the edited notes are written once typing stopped, and committed and
    /// synced after the longer pause or the ceiling. While another program holds the repository nothing happens, and
    /// it is tried again later.
    private func saveOnItsOwn() {
        autoSaveTimer = nil
        guard allowsAutomaticSaving, let git else { return }
        let now = Date()
        let heldElsewhere = if case .other? = git.status?.state { true } else { false }
        if heldElsewhere, git.autoSave.isWriteDue(now: now) || git.autoSave.isCommitDue(now: now) {
            git.autoSave.repositoryHeld(at: now)
        } else if git.autoSave.isCommitDue(now: now) {
            commitOnItsOwn(git)
        } else if git.autoSave.isWriteDue(now: now) {
            writeOnItsOwn(git)
        }
        armAutoSave()
    }

    /// Writes every edited note of the folder that can be, without alerts. A note that cannot be written keeps its
    /// edits and waits for the next edit, so a failing note is not tried again and again. Returns the edit count the
    /// writes saw.
    @discardableResult
    private func writeOnItsOwn(_ git: GitController) -> Int {
        let generation = git.autoSave.generation
        for controller in Array(windows.values) where controller.session.files.root == files?.root {
            controller.writeOnItsOwn()
        }
        git.autoSave.written(upTo: generation)
        return generation
    }

    /// Writes every edited note, then commits and syncs the folder.
    private func commitOnItsOwn(_ git: GitController) {
        let generation = writeOnItsOwn(git)
        git.autoSave.committed(upTo: generation)
        git.save(reason: .automatic)
    }

    /// A window closed or moved to another note, after writing its edits. With automatic saving on, the edits made in
    /// the app since the last commit, this note's or others', are committed and synced.
    func noteLeft(wasEdited: Bool) {
        guard savesOnItsOwn, let git, wasEdited || git.autoSave.hasUncommittedEdits else { return }
        commitOnItsOwn(git)
        armAutoSave()
    }

    /// Every edit is in the files and a commit was asked for: nothing waits for an automatic write or commit.
    private func allNotesWritten() {
        guard let git, !hasEditedNotes else { return }
        git.autoSave.committed(upTo: git.autoSave.generation)
        armAutoSave()
    }

    /// With automatic saving on, commits the folder's changes and pushes them as the app quits; the notes must be
    /// written first. Calls `done` once that ends or after `quitLimit`. Returns false, without calling `done`, when
    /// the app can quit at once.
    func saveBeforeQuit(done: @escaping @MainActor () -> Void) -> Bool {
        autoSaveTimer?.invalidate()
        autoSaveTimer = nil
        pullTimer?.invalidate()
        pullTimer = nil
        guard savesOnItsOwn, let git else { return false }
        return git.saveBeforeLeaving(limit: Self.quitLimit, done: done) != nil
    }

    // MARK: - Identity and accounts

    /// The name and email address saved in Settings, when both are.
    var storedIdentity: GitIdentity? {
        guard let name = preferences.commitName, let email = preferences.commitEmail else { return nil }
        let identity = GitIdentity(name: name, email: email)
        return identity.isValid ? identity.trimmed : nil
    }

    /// The branch a history started in the app begins on: the one in Settings when it is a legal branch name,
    /// otherwise `GitRepository.defaultInitialBranch`.
    var initialBranch: String {
        let typed = preferences.initialBranch?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return GitRepository.isValidBranchName(typed) ? typed : GitRepository.defaultInitialBranch
    }

    /// Saves `identity` for commits in repositories that have none of their own.
    func storeIdentity(_ identity: GitIdentity) {
        let trimmed = identity.trimmed
        preferences.commitName = trimmed.name
        preferences.commitEmail = trimmed.email
    }

    /// The window a sheet the app shows on its own attaches to: the key note window, or any note window.
    private var sheetParent: NSWindow? {
        (NSApp.keyWindow?.windowController as? NoteWindowController)?.window ?? windows.values.first?.window
    }

    /// Shows `sheet` on `window`, unless another one shows already.
    func present(_ kind: AccountSheet.Kind, on window: NSWindow?) {
        guard sheet?.window?.isVisible != true, let window, let git else { return }
        let shown = AccountSheet(kind: kind, workspace: self, git: git)
        sheet = shown
        shown.present(on: window) { [weak self, weak shown] in
            if let self, self.sheet === shown { self.sheet = nil }
        }
    }

    /// A remote was just added to the open folder: when no credential is saved for its host, the user is asked to
    /// sign in or paste a token, which syncs once saved; otherwise the folder syncs at once.
    func remoteConnected(on window: NSWindow?) {
        guard let git, let host = git.remoteHost else { return }
        Task {
            await git.refreshAccount()
            guard self.git === git else { return }
            if git.account == .none {
                let gitHub = host == "github.com" && canSignInToGitHub
                present(gitHub ? .signIn(host: host) : .token(host: host), on: window ?? sheetParent)
            } else {
                git.syncNow()
            }
        }
    }

    /// Closes the sheet shown now, if any.
    func dismissSheet() {
        sheet?.close()
    }

    // MARK: - Changes on disk

    /// Files of the open folder changed on disk. Open notes whose file (or a folder on its way) changed are compared
    /// with it; the index is rebuilt unless every change was a note's own save.
    func filesChanged(_ batch: FolderWatcher.Batch) {
        guard let root else { return }
        git?.folderChanged()
        var checkAll = batch.mustScanAll
        if batch.rootChanged {
            let exists = FileManager.default.fileExists(atPath: root.path)
            if !exists {
                guard !isFolderUnavailable else { return }
                isFolderUnavailable = true
                for controller in windows.values { controller.folderBecameUnavailable() }
                return
            }
            if isFolderUnavailable {
                isFolderUnavailable = false
                for controller in windows.values { controller.folderBecameAvailable() }
            }
            checkAll = true
        }
        guard !isFolderUnavailable else { return }
        var onlyOwnSaves = !checkAll
        var unmatched = batch.paths
        for controller in Array(windows.values) {
            let path = controller.session.path
            // Compared without letter case, so a rename that changes only case reaches the note.
            let folded = path.lowercased()
            let affected = batch.paths.filter {
                let changed = $0.lowercased()
                return changed == folded || folded.hasPrefix(changed + "/")
            }
            guard checkAll || !affected.isEmpty else { continue }
            unmatched.subtract(affected)
            let unchanged = controller.fileChangedOnDisk()
            if !unchanged || affected.contains(where: { $0 != path }) { onlyOwnSaves = false }
        }
        if !unmatched.isEmpty { onlyOwnSaves = false }
        // A save already asked for a rebuild; its own event needs none. Other files change only what links to them
        // resolve to, which the next rebuild picks up.
        if !onlyOwnSaves, checkAll || batch.touchesNotesOrFolders {
            rebuildIndex(changed: checkAll ? nil : batch.paths)
        }
    }

    // MARK: - Changes from the note list

    /// Runs `body`, which changes files of the open folder, while no update from the remote writes the folder.
    func changingFiles<T>(_ body: () throws -> T) rethrows -> T {
        guard let git else { return try body() }
        return try git.folderLock.withLock(body)
    }

    /// The app created, renamed, rewrote or removed `paths` of the open folder: open notes compare themselves with
    /// their files, the index and the lists are built again, the indicator shows the change as unsaved, and
    /// the automatic commit waits from now as after an edit.
    func itemsChanged(_ paths: [String]) {
        var batch = FolderWatcher.Batch(changed: paths)
        batch.touchesNotesOrFolders = true
        filesChanged(batch)
        rebuildIndex(changed: Set(paths))
        noteTextChanged()
    }

    /// Windows showing a note at a renamed or moved item, or inside it, follow it to its new path, and the
    /// remembered paths move with it. `moved` gives a path's new place.
    func itemsMoved(_ moved: (String) -> String) {
        for controller in Array(windows.values) where controller.session.files.root == files?.root {
            controller.itemsMoved(moved)
        }
        recentPaths = recentPaths.map(moved)
        if let last = preferences.lastNotePath { preferences.lastNotePath = moved(last) }
    }

    func presentOpenPanel() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = String(localized: "Open")
        panel.begin { [weak self] response in
            guard response == .OK, let url = panel.url else { return }
            MainActor.assumeIsolated { self?.open(folder: url) }
        }
    }

    // MARK: - Index

    /// Rebuilds the index off the main thread. With `changed`, the paths known to have changed, only those are
    /// looked at again on disk; without, the whole folder is listed again. Notes whose files changed since the
    /// current index (or, for the folder's first index, since its cache file) are read again, those at or inside
    /// `changed` among them. One build runs at a time; requests made meanwhile are folded into one more build that
    /// starts when it finishes.
    func rebuildIndex(changed: Set<String>? = nil) {
        guard let files else { return }
        if let changed { changedSinceBuild.formUnion(changed) } else { needsFullScan = true }
        if isIndexing {
            needsAnotherBuild = true
            return
        }
        isIndexing = true
        isUpdatingNotes = false
        needsAnotherBuild = false
        // The full build reads written notes again too.
        let changed = changedSinceBuild.union(writtenNotes)
        let fullScan = needsFullScan || changed.count > Self.changedPathLimit
        writtenNotes = []
        changedSinceBuild = []
        needsFullScan = false
        let generation = self.generation
        let previous = index
        let cache = previous == nil ? indexCache : nil
        buildTask = Task.detached(priority: .utility) {
            let result: Result<RepositoryIndex, any Error>
            do {
                result = .success(try await Self.buildIndex(
                    files, previous: previous, changed: changed, fullScan: fullScan, cache: cache))
            } catch {
                result = .failure(error)
            }
            await self.finishBuild(result, generation: generation)
        }
    }

    /// Writes the index to its cache file once it has not changed for `cacheSaveDelay`, at background priority.
    private func scheduleCacheSave() {
        guard let indexCache, let root = files?.root else { return }
        cacheSaveTask?.cancel()
        let generation = self.generation
        cacheSaveTask = Task { [weak self] in
            try? await Task.sleep(for: Self.cacheSaveDelay)
            guard let self, !Task.isCancelled, generation == self.generation, let index = self.index else { return }
            self.cacheSaveTask = nil
            Self.save(index, root: root, in: indexCache)
        }
    }

    /// Writes a cache save still waiting for its delay now, before the folder's index is let go.
    private func saveCacheNow() {
        guard let task = cacheSaveTask else { return }
        task.cancel()
        cacheSaveTask = nil
        guard let indexCache, let root = files?.root, let index else { return }
        Self.save(index, root: root, in: indexCache)
    }

    private static func save(_ index: RepositoryIndex, root: URL, in cache: RepositoryIndexCache) {
        let log = Self.log
        Task.detached(priority: .background) {
            do {
                try cache.save(index, root: root)
            } catch {
                log.error("The link index was not cached: \(error.localizedDescription, privacy: .public)")
            }
        }
    }

    /// The app wrote the note at `path` in the open folder. A note the index holds is read again into it alone;
    /// anything else, or a write while a full build runs, rebuilds the whole index.
    func noteWritten(_ path: String) {
        guard files != nil else { return }
        guard let index, index.notes[path] != nil else {
            rebuildIndex(changed: [path])
            return
        }
        writtenNotes.insert(path)
        if isIndexing {
            // An update running now is followed by another for this note; a full build, by another full build.
            if !isUpdatingNotes { needsAnotherBuild = true }
            return
        }
        updateWrittenNotes()
    }

    /// Reads the written notes again into the current index, off the main thread.
    private func updateWrittenNotes() {
        guard let files, let base = index, !isIndexing, !writtenNotes.isEmpty else { return }
        let paths = writtenNotes
        writtenNotes = []
        isIndexing = true
        isUpdatingNotes = true
        needsAnotherBuild = false
        let generation = self.generation
        buildTask = Task.detached(priority: .utility) {
            let result = Result { try Self.updateIndex(base, notes: paths, files: files) }
            await self.finishBuild(result, generation: generation)
        }
    }

    /// Thrown when written notes cannot be read into the index on their own.
    private struct NeedsFullBuild: Error {}

    private nonisolated static func updateIndex(
        _ base: RepositoryIndex, notes paths: Set<String>, files: RepositoryFiles
    ) throws -> RepositoryIndex {
        let updated = base.updating(notes: paths, stamp: { NoteStamp.of($0, root: files.root) }) { path in
            try Task.checkCancellation()
            do {
                return try files.read(path, maxSize: RepositoryIndex.defaultMaxFileSize)
            } catch RepositoryFileError.tooLarge {
                throw RepositoryIndex.FileTooLarge()
            }
        }
        try Task.checkCancellation()
        guard let updated else { throw NeedsFullBuild() }
        return updated
    }

    /// Finds the folder's files, by listing it whole (on `fullScan` or without `previous`) or by looking at the
    /// `changed` paths of `previous`'s snapshot again, then reads through `files`, so a symbolic link inside the
    /// folder is never followed, the notes it cannot take from `previous` or, without one, from `cache`: those whose
    /// stamps differ and those at or inside `changed`. Notes are read several at once at background priority within
    /// `IndexBuildOptions`' limits. A cancelled build reads nothing more and throws.
    private nonisolated static func buildIndex(
        _ files: RepositoryFiles, previous: RepositoryIndex?, changed: Set<String>, fullScan: Bool,
        cache: RepositoryIndexCache?
    ) async throws -> RepositoryIndex {
        let known = fullScan ? nil : previous?.snapshot.updating(changed: changed, root: files.root)
        let snapshot = try known ?? RepositorySnapshot.scan(files.root)
        try Task.checkCancellation()
        let reusable = previous?.notes ?? cache?.load(root: files.root) ?? [:]
        try Task.checkCancellation()
        let flag = IndexCancellation()
        let root = files.root
        let index = await withTaskCancellationHandler {
            RepositoryIndex.build(
                snapshot: snapshot, options: IndexBuildOptions(isCancelled: { flag.isCancelled }), reusing: reusable,
                changed: changed, stamp: { NoteStamp.of($0, root: root) }
            ) { path in
                do {
                    return try files.read(path, maxSize: RepositoryIndex.defaultMaxFileSize)
                } catch RepositoryFileError.tooLarge {
                    throw RepositoryIndex.FileTooLarge()
                }
            }
        } onCancel: {
            flag.cancel()
        }
        try Task.checkCancellation()
        guard let index else { throw CancellationError() }
        return index
    }

    private func finishBuild(_ result: Result<RepositoryIndex, any Error>, generation: Int) {
        let wasUpdate = isUpdatingNotes
        isIndexing = false
        isUpdatingNotes = false
        buildTask = nil
        if generation == self.generation {
            switch result {
            case .success(let built):
                index = built
                scheduleCacheSave()
                for controller in Array(windows.values) where controller.session.files.root == files?.root {
                    if case .caseMismatch(let actual, let entry) = built.snapshot.lookup(controller.session.path),
                       !entry.isDirectory, windows[actual] == nil
                    {
                        controller.noteRenamed(to: actual)
                    }
                }
                for controller in windows.values where controller.session.files.root == files?.root {
                    controller.indexDidChange(built)
                }
                if choosesNoteAfterBuild {
                    choosesNoteAfterBuild = false
                    showInitialNote(in: built.snapshot)
                }
            case .failure:
                // The paths this work was told about are not in the index: the next build lists the whole folder.
                needsFullScan = true
                // Notes that could not be read on their own are read by a full build.
                if wasUpdate { needsAnotherBuild = true }
                if choosesNoteAfterBuild {
                    choosesNoteAfterBuild = false
                    showWelcome(.unreadable)
                }
            }
        } else {
            needsAnotherBuild = true
        }
        if needsAnotherBuild {
            rebuildIndex(changed: [])
        } else {
            updateWrittenNotes()
        }
        checkUnusedImages()
    }

    // MARK: - Images no note links to

    /// What a look at the images is for.
    private enum ImageLook {
        /// After a save: the saved notes' folders, and what was offered before.
        case offer
        /// Before the popover shows the offer: the images offered, again.
        case recheck
        /// The images offered, again, then deleted.
        case delete
    }

    /// The key the folder's kept images are stored under.
    private var keptImagesKey: String? { root?.standardizedFileURL.path }

    /// The current text of every open note of the folder, by path.
    private func openTexts() -> [String: String] {
        guard let root = files?.root else { return [:] }
        var texts: [String: String] = [:]
        for (path, controller) in windows where controller.session.files.root == root {
            texts[path] = controller.editor.textView.string
        }
        return texts
    }

    /// Looks at the image folders of the notes saved since the last look, once an index exists.
    private func checkUnusedImages() {
        guard !imageCheckNotes.isEmpty, index != nil, git != nil else { return }
        let notes = imageCheckNotes.sorted()
        imageCheckNotes = []
        lookAtImages(notes: notes, for: .offer)
    }

    /// Looks again at the images offered before the popover shows them; the popover lists them once the look ends.
    func recheckUnusedImages() {
        guard let git, !git.unusedImages.isEmpty else { return }
        lookAtImages(notes: [], for: .recheck)
    }

    /// Deletes the images offered that still no note links to, and each image folder left empty. The deletion is
    /// a change like any other, committed by the next save.
    func deleteUnusedImages() {
        guard let git, !git.unusedImages.isEmpty else { return }
        lookAtImages(notes: [], for: .delete)
    }

    /// Keeps the images offered, for this folder from now on.
    func keepUnusedImages() {
        guard let git, let key = keptImagesKey else { return }
        git.keepUnusedImages()
        preferences.setKeptImages(git.keptImages, in: key)
    }

    /// The images kept in earlier sessions of the folder that are still there; the others are forgotten.
    private func restoreKeptImages(into git: GitController) {
        guard let key = keptImagesKey, let files else { return }
        let stored = preferences.keptImages(in: key)
        guard !stored.isEmpty else { return }
        let left = UnusedImages.existing(stored, files: files)
        if left != stored { preferences.setKeptImages(left, in: key) }
        git.restoreKeptImages(left)
    }

    /// Runs one look after those already asked for, off the main thread at the index's priority: the folder is
    /// listed again and the notes changed since the index read again before anything is offered, so nothing is
    /// offered on an index that lags behind the disk. When the look cannot be sure, nothing is offered.
    private func lookAtImages(notes: [String], for look: ImageLook) {
        guard let git else { return }
        switch look {
        case .offer: break
        case .recheck: git.setImageCheck(.checking)
        case .delete: git.setImageCheck(.deleting)
        }
        let previous = imageTask
        let generation = self.generation
        imageTask = Task { [weak self, weak git] in
            await previous?.value
            guard let self, let git, self.generation == generation, self.git === git else { return }
            defer { if look != .offer { git.setImageCheck(.idle) } }
            guard let base = self.index, let files = self.files else {
                git.offerUnusedImages([])
                return
            }
            let request = UnusedImages.Request(
                notes: notes, earlier: git.unusedImages, placement: self.preferences.imagePlacement,
                kept: git.keptImages, openTexts: self.openTexts())
            let lock = git.folderLock
            let result: (offered: [String], removed: [String]) = await Task.detached(priority: .utility) {
                guard let found = UnusedImages.find(request, base: base, files: files) else { return ([], []) }
                guard look == .delete else { return (found, []) }
                return ([], lock.withLock { UnusedImages.remove(found, files: files) })
            }.value
            guard self.generation == generation, self.git === git else { return }
            git.offerUnusedImages(result.offered)
            if !result.removed.isEmpty { self.itemsChanged(result.removed) }
        }
    }

    // MARK: - Notes

    private func showInitialNote(in snapshot: RepositorySnapshot) {
        guard let path = InitialNote.choose(in: snapshot, last: preferences.lastNotePath) else {
            showWelcome(.noNotes)
            return
        }
        openNote(path: path)
    }

    /// Shows the note at `path`, bringing its window forward when it is already open, and remembers it for the next
    /// launch. Scrolls to `target` when given.
    func openNote(path: String, scrollingTo target: EditorViewController.ScrollTarget? = nil) {
        guard let files else { return }
        guard !isFolderUnavailable else {
            NSSound.beep()
            return
        }
        preferences.lastNotePath = path
        noteWasOpened(path)
        if let open = windows[path] {
            open.showWindow(nil)
            if let target { open.editor.scroll(to: target) }
            return
        }
        let session = NoteSession(path: path, files: files)
        session.load()
        let previous = (NSApp.keyWindow?.windowController as? NoteWindowController)?.window
            ?? windows.values.first?.window
        let controller = NoteWindowController(session: session, workspace: self, cascadeFrom: previous)
        windows[path] = controller
        controller.showWindow(nil)
        if let target { controller.editor.scroll(to: target) }
        welcome?.window.orderOut(nil)
    }

    /// Writes every note with unsaved edits, then, in a repository, commits the folder's changes and syncs them.
    /// Nothing reaches git when a note cannot be written. `anyway` commits files that hold conflict markers.
    func saveAndSync(anyway: Bool = false) {
        guard saveAllNotes() else { return }
        allNotesWritten()
        git?.save(reason: anyway ? .anyway : .manual)
    }

    /// Saves every note with unsaved edits. On the first failure shows why and returns false.
    func saveAllNotes() -> Bool {
        windows.values.allSatisfy { $0.saveIfEdited() }
    }

    /// Saves and closes every note window. Returns false, leaving the windows open, when a note cannot be saved.
    func closeAllNotes() -> Bool {
        guard saveAllNotes() else { return false }
        for controller in Array(windows.values) { controller.window?.close() }
        return true
    }

    func noteWindowWillClose(_ controller: NoteWindowController) {
        if windows[controller.session.path] === controller { windows[controller.session.path] = nil }
    }

    /// A window now shows another note, after following a link or going back or forward.
    func noteWindow(_ controller: NoteWindowController, movedFrom previous: String) {
        if windows[previous] === controller { windows[previous] = nil }
        windows[controller.session.path] = controller
        preferences.lastNotePath = controller.session.path
        noteWasOpened(controller.session.path)
    }

    private func noteWasOpened(_ path: String) {
        recentPaths.removeAll { $0 == path }
        recentPaths.insert(path, at: 0)
        if recentPaths.count > Self.recentLimit { recentPaths.removeLast(recentPaths.count - Self.recentLimit) }
    }

    /// The notes quick open searches, in the order listed before anything is typed: the recently opened ones,
    /// latest first, then every other note by path; never `current`.
    func quickOpenPaths(excluding current: String) -> [String] {
        guard let index else { return [] }
        return QuickOpenList.paths(notes: QuickOpenList.notes(in: index.snapshot), recent: recentPaths, current: current)
    }

    /// The texts of the open folder's notes with unsaved edits, by path, as their windows hold them.
    func unsavedTexts() -> [String: String] {
        var texts: [String: String] = [:]
        for (path, controller) in windows where controller.session.isEdited && controller.session.files.root == files?.root {
            texts[path] = controller.editor.textView.string
        }
        return texts
    }

    /// A panel was pinned, let float or resized: every window moves its panels.
    func panelPreferencesDidChange() {
        for controller in windows.values { controller.panels.update(animated: false) }
    }

    func noteWindowDidBecomeKey(_ controller: NoteWindowController) {
        preferences.lastNotePath = controller.session.path
    }

    func noteEditedDidChange(path: String, edited: Bool) {
        let wasEmpty = editedNotes.isEmpty
        if edited { editedNotes.insert(path) } else { editedNotes.remove(path) }
        if wasEmpty, !editedNotes.isEmpty {
            ProcessInfo.processInfo.disableSuddenTermination()
        } else if !wasEmpty, editedNotes.isEmpty {
            ProcessInfo.processInfo.enableSuddenTermination()
        }
    }

    // MARK: - Look

    /// The variant the notes show: the appearance setting, or the system's when it follows the system.
    private(set) var variant: Variant = .day
    /// The system asks for more contrast (Accessibility ▸ Display ▸ Increase contrast).
    private(set) var increasedContrast = false
    @ObservationIgnored private var appearanceObservation: NSKeyValueObservation?
    @ObservationIgnored private var contrastObserver: (any NSObjectProtocol)?

    /// Applies the appearance setting and keeps every note window in step with the theme, appearance and text size
    /// settings, the system's appearance and its contrast setting.
    func followLook() {
        applyAppearance()
        restyle()
        observeLookPreferences()
        appearanceObservation = NSApp.observe(\.effectiveAppearance) { [weak self] _, _ in
            MainActor.assumeIsolated { self?.restyle() }
        }
        contrastObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.restyle() }
        }
    }

    /// Re-armed after each change: observation reports one change and stops.
    private func observeLookPreferences() {
        withObservationTracking {
            _ = preferences.theme
            _ = preferences.appearance
            _ = preferences.textScale
        } onChange: { [weak self] in
            // Called before the new value is stored.
            Task { @MainActor in
                self?.applyAppearance()
                self?.restyle()
                self?.observeLookPreferences()
            }
        }
    }

    private func applyAppearance() {
        let wanted: NSAppearance? = switch preferences.appearance {
        case .system: nil
        case .day: NSAppearance(named: .aqua)
        case .night: NSAppearance(named: .darkAqua)
        }
        if NSApp.appearance?.name != wanted?.name { NSApp.appearance = wanted }
    }

    /// Restyles every note window whose look differs from the settings'.
    func restyle() {
        let theme = ThemeAttributes.current(preferences)
        if variant != theme.variant { variant = theme.variant }
        let contrast = NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast
        if increasedContrast != contrast { increasedContrast = contrast }
        for controller in windows.values where !controller.editor.applier.theme.looksLike(theme) {
            controller.editor.setTheme(theme)
        }
    }

    // MARK: - Welcome page

    func showWelcome(_ message: WelcomeViewController.Message) {
        if welcome == nil {
            let controller = WelcomeViewController { [weak self] in self?.presentOpenPanel() }
            welcome = (controller, WelcomeViewController.makeWindow(controller: controller))
        }
        guard let welcome else { return }
        welcome.controller.message = message
        welcome.window.makeKeyAndOrderFront(nil)
    }

    /// The welcome page's window, once it was shown.
    var welcomeWindow: NSWindow? { welcome?.window }

    /// When no window is visible, shows the note the open folder opens on, or the welcome page when there is none:
    /// asking for a folder when none is open, saying so when the folder holds no notes or could not be read. A
    /// folder still being read shows its note once read.
    func showWelcomeIfNoWindow() {
        guard !NSApp.windows.contains(where: \.isVisible) else { return }
        guard root != nil else { return showWelcome(.start) }
        guard !isFolderUnavailable else { return showWelcome(.unreadable) }
        guard let index else {
            if welcome?.controller.message == .unreadable {
                showWelcome(.unreadable)
            } else {
                choosesNoteAfterBuild = true
            }
            return
        }
        showInitialNote(in: index.snapshot)
    }
}
