import AnclaCore
import AnclaEditor
import AppKit
import Observation

/// The open notes folder: access to it, its index, and the welcome page shown while no note is open.
@Observable @MainActor
final class Workspace {
    let preferences: Preferences
    private(set) var root: URL?
    private(set) var files: RepositoryFiles?
    private(set) var index: RepositoryIndex?
    private(set) var isIndexing = false

    /// The folder whose security-scoped access was started, stopped when another folder opens.
    @ObservationIgnored private var accessedFolder: URL?
    /// Bumped on every folder change, so a build of the previous folder is dropped when it finishes.
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private var needsAnotherBuild = false
    /// The folder was just opened: the first index built for it chooses the note to show.
    @ObservationIgnored private var choosesNoteAfterBuild = false
    @ObservationIgnored private var welcome: (controller: WelcomeViewController, window: NSWindow)?

    init(preferences: Preferences) {
        self.preferences = preferences
    }

    // MARK: - Folder

    /// Opens the folder saved at the last launch; shows the welcome page when there is none or it cannot be found.
    func restore() {
        guard let data = preferences.folderBookmark, let (url, refreshed) = FolderAccess.resolve(data) else {
            showWelcome(.start)
            return
        }
        if let refreshed { preferences.folderBookmark = refreshed }
        activate(url)
    }

    /// Opens `folder`, a folder the user picked, and remembers it for the next launch.
    func open(folder: URL) {
        if root?.standardizedFileURL != folder.standardizedFileURL { preferences.lastNotePath = nil }
        preferences.folderBookmark = try? FolderAccess.bookmark(for: folder)
        activate(folder)
    }

    private func activate(_ folder: URL) {
        if let accessedFolder {
            accessedFolder.stopAccessingSecurityScopedResource()
            self.accessedFolder = nil
        }
        if folder.startAccessingSecurityScopedResource() { accessedFolder = folder }
        root = folder
        files = RepositoryFiles(root: folder)
        index = nil
        generation += 1
        choosesNoteAfterBuild = true
        rebuildIndex()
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

    /// Rebuilds the index off the main thread. One build runs at a time; requests made meanwhile are folded into
    /// one more build that starts when it finishes.
    func rebuildIndex() {
        guard let files else { return }
        if isIndexing {
            needsAnotherBuild = true
            return
        }
        isIndexing = true
        needsAnotherBuild = false
        let generation = self.generation
        Task.detached(priority: .utility) {
            let result = Result { try Self.buildIndex(files) }
            await self.finishBuild(result, generation: generation)
        }
    }

    /// Reads every note through `files`, so a symbolic link inside the folder is never followed.
    private nonisolated static func buildIndex(_ files: RepositoryFiles) throws -> RepositoryIndex {
        let snapshot = try RepositorySnapshot.scan(files.root)
        return RepositoryIndex.build(snapshot: snapshot) { path in
            do {
                return try files.read(path, maxSize: RepositoryIndex.defaultMaxFileSize)
            } catch RepositoryFileError.tooLarge {
                throw RepositoryIndex.FileTooLarge()
            }
        }
    }

    private func finishBuild(_ result: Result<RepositoryIndex, any Error>, generation: Int) {
        isIndexing = false
        if generation == self.generation {
            switch result {
            case .success(let built):
                index = built
                if choosesNoteAfterBuild {
                    choosesNoteAfterBuild = false
                    showInitialNote(in: built.snapshot)
                }
            case .failure:
                if choosesNoteAfterBuild {
                    choosesNoteAfterBuild = false
                    showWelcome(.unreadable)
                }
            }
        } else {
            needsAnotherBuild = true
        }
        if needsAnotherBuild { rebuildIndex() }
    }

    // MARK: - Notes

    private func showInitialNote(in snapshot: RepositorySnapshot) {
        guard let path = InitialNote.choose(in: snapshot, last: preferences.lastNotePath) else {
            showWelcome(.noNotes)
            return
        }
        openNote(path: path)
    }

    /// Shows the note at `path` and remembers it for the next launch.
    func openNote(path: String) {
        preferences.lastNotePath = path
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

    /// Shows the welcome page again, with the message that fits the open folder, when no window is visible.
    func showWelcomeIfNoWindow() {
        guard !NSApp.windows.contains(where: \.isVisible) else { return }
        let isEmpty = index.map { InitialNote.choose(in: $0.snapshot, last: nil) == nil } ?? false
        showWelcome(isEmpty ? .noNotes : .start)
    }
}
