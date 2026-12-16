import AnclaCore
import AnclaEditor
import AppKit

/// A menu item that runs a closure.
@MainActor
final class ActionMenuItem: NSMenuItem {
    private let run: @MainActor () -> Void

    init(_ title: String, enabled: Bool = true, _ run: @escaping @MainActor () -> Void) {
        self.run = run
        super.init(title: title, action: #selector(runAction), keyEquivalent: "")
        target = self
        isEnabled = enabled
    }

    @available(*, unavailable)
    required init(coder: NSCoder) { fatalError("init(coder:) is not used") }

    @objc private func runAction() { run() }
}

/// A menu that tells when it closes.
@MainActor
final class NoteListMenu: NSMenu, NSMenuDelegate {
    var onClose: (@MainActor () -> Void)?

    init() {
        super.init(title: "")
        autoenablesItems = false
        delegate = self
    }

    @available(*, unavailable)
    required init(coder: NSCoder) { fatalError("init(coder:) is not used") }

    func menuDidClose(_ menu: NSMenu) {
        onClose?()
    }
}

/// The note list's row menu and what its items do. Every change is a plain change to the folder's files: nothing is
/// staged or committed here, the indicator shows it as unsaved, and saving records it as any other change.
extension NoteWindowController {
    /// How long an item just made stays outlined in the list.
    static let markDuration: Duration = .milliseconds(1500)

    func setUpNoteListActions() {
        let model = panels.model
        model.onMenu = { [weak self] node in self?.noteListMenu(for: node) }
        model.onRowsChange = { [weak self] in self?.startPendingRename() }
        model.onMove = { [weak self] path, folder in self?.move(path, to: folder) }
    }

    // MARK: - Menu

    /// The menu of the note-list row of `node`; the row is outlined while it shows.
    func noteListMenu(for node: FolderNode) -> NSMenu? {
        guard let workspace, workspace.files != nil else { return nil }
        let path = node.path
        let canChange = !workspace.isFolderUnavailable
        let parent = Self.parent(of: path)
        let menu = NoteListMenu()
        func add(_ title: String, enabled: Bool = true, _ run: @escaping @MainActor (NoteWindowController) -> Void) {
            menu.addItem(ActionMenuItem(title, enabled: enabled) { [weak self] in
                guard let self else { return }
                run(self)
            })
        }
        if node.isFolder {
            add(String(localized: "New Note"), enabled: canChange) { $0.newNote(in: path) }
            add(String(localized: "New Folder"), enabled: canChange) { $0.newFolder(in: path) }
            menu.addItem(.separator())
            add(String(localized: "Rename…"), enabled: canChange) { $0.beginRename(path, isFolder: true) }
            add(String(localized: "Move to…"), enabled: canChange) { $0.chooseFolder(moving: path) }
            add(String(localized: "Show in Finder")) { $0.revealInFinder(path) }
            menu.addItem(.separator())
            add(String(localized: "Copy Path")) { $0.copyPath(path) }
        } else {
            add(String(localized: "Open in New Window")) { $0.open(path, scrollingTo: nil, newWindow: true) }
            add(String(localized: "Show in Finder")) { $0.revealInFinder(path) }
            menu.addItem(.separator())
            add(String(localized: "Rename…"), enabled: canChange) { $0.beginRename(path, isFolder: false) }
            add(String(localized: "Move to…"), enabled: canChange) { $0.chooseFolder(moving: path) }
            add(String(localized: "Duplicate"), enabled: canChange) { $0.duplicate(path) }
            menu.addItem(.separator())
            add(String(localized: "New Note"), enabled: canChange) { $0.newNote(in: parent) }
            add(String(localized: "New Folder"), enabled: canChange) { $0.newFolder(in: parent) }
            menu.addItem(.separator())
            add(String(localized: "Copy Markdown Link")) { $0.copyMarkdownLink(path) }
            add(String(localized: "Copy Path")) { $0.copyPath(path) }
        }
        menu.addItem(.separator())
        add(String(localized: "Move to Trash"), enabled: canChange) { $0.confirmTrash(path, isFolder: node.isFolder) }
        let model = panels.model
        model.marked = path
        menu.onClose = { [weak model] in
            if model?.marked == path { model?.marked = nil }
        }
        return menu
    }

    // MARK: - Finder and pasteboard

    func revealInFinder(_ path: String) {
        guard let root = workspace?.files?.root else { return }
        NSWorkspace.shared.activateFileViewerSelecting([root.appendingPathComponent(path)])
    }

    func copyPath(_ path: String) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(path, forType: .string)
    }

    /// Puts a link to the note at `path`, written from this window's note, on the pasteboard. Its text is the note's
    /// first heading, or its file name without the extension.
    func copyMarkdownLink(_ path: String) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(markdownLink(to: path), forType: .string)
    }

    /// The link Copy Markdown Link puts on the pasteboard.
    func markdownLink(to path: String) -> String {
        let heading = workspace?.index?.notes[path]?.summary.headings.first?.title
        let stem = ((path as NSString).lastPathComponent as NSString).deletingPathExtension
        let title = heading.flatMap { $0.isEmpty ? nil : $0 } ?? stem
        let from = workspace?.files?.root == session.files.root ? session.path : nil
        return LinkFormat.link(title: title, from: from, to: path)
    }

    // MARK: - New notes and folders

    /// Makes an empty note in `folder`, shows it in this window and starts editing its name in the list.
    func newNote(in folder: String) {
        guard let workspace, let files = workspace.files else { return }
        do {
            let name = ItemName.unique(
                String(localized: "Untitled"), fileExtension: "md", among: try files.names(in: folder))
            let path = Self.join(folder, name)
            try workspace.changingFiles { try files.create(Data(), at: path) }
            workspace.itemsChanged([path])
            panels.model.expand(folder)
            panels.model.pendingRename = path
            open(path, scrollingTo: nil, newWindow: false)
            startPendingRename()
        } catch {
            showError(String(localized: "The note could not be created."), error)
        }
    }

    /// Makes an empty folder in `folder` and starts editing its name in the list.
    func newFolder(in folder: String) {
        guard let workspace, let files = workspace.files else { return }
        do {
            let name = ItemName.unique(String(localized: "untitled folder"), among: try files.names(in: folder))
            let path = Self.join(folder, name)
            try workspace.changingFiles { try files.createFolder(path) }
            workspace.itemsChanged([path])
            panels.model.expand(folder)
            panels.model.pendingRename = path
            startPendingRename()
        } catch {
            showError(String(localized: "The folder could not be created."), error)
        }
    }

    /// Starts editing the name of the item made last, once the list shows it.
    func startPendingRename() {
        let model = panels.model
        guard let path = model.pendingRename, let node = model.node(path) else { return }
        model.pendingRename = nil
        model.expand(Self.parent(of: path))
        beginRename(path, isFolder: node.isFolder)
    }

    // MARK: - Duplicate

    /// Copies the note at `path` next to it, named as macOS names a copy, and outlines the copy in the list.
    func duplicate(_ path: String) {
        guard let workspace, let files = workspace.files else { return }
        let folder = Self.parent(of: path)
        let name = (path as NSString).lastPathComponent
        do {
            let copyName = ItemName.copy(of: name, word: String(localized: "copy"), among: try files.names(in: folder))
            let copy = Self.join(folder, copyName)
            try workspace.changingFiles { try files.copyFile(path, to: copy) }
            workspace.itemsChanged([copy])
            panels.model.expand(folder)
            mark(copy)
        } catch {
            showError(String(format: String(localized: "“%@” could not be duplicated."), Self.shownName(path)), error)
        }
    }

    /// Outlines the row of `path` for a moment.
    func mark(_ path: String) {
        let model = panels.model
        model.marked = path
        Task { @MainActor [weak model] in
            try? await Task.sleep(for: Self.markDuration)
            if model?.marked == path { model?.marked = nil }
        }
    }

    // MARK: - Rename

    /// Edits the name of the item at `path` in its row. A note's name shows without its extension, which it keeps
    /// unless the typed name ends in `.md` or `.markdown`. `text` is shown in place of the name, after a refused name.
    func beginRename(_ path: String, isFolder: Bool, text: String? = nil) {
        let name = (path as NSString).lastPathComponent
        let shown = text ?? (isFolder ? name : (name as NSString).deletingPathExtension)
        panels.beginRename(path, text: shown, selection: NSRange(location: 0, length: (shown as NSString).length)) {
            [weak self] typed in
            guard let self, let typed else { return }
            self.rename(path, isFolder: isFolder, typed: typed)
        }
    }

    /// Renames the item at `path` to the typed name. When other notes link to it, asks first whether their links
    /// should follow. A note and the folder named after it beside it are renamed together, whichever of them is
    /// renamed; their links to each other always follow, and one Undo gives both their names back.
    func rename(_ path: String, isFolder: Bool, typed: String) {
        guard let workspace, let files = workspace.files else { return }
        let oldName = (path as NSString).lastPathComponent
        let name = isFolder
            ? ItemName.folder(typed)
            : ItemName.note(typed, fileExtension: (oldName as NSString).pathExtension)
        guard name != oldName else { return }
        let siblings: [String]
        do {
            siblings = try files.names(in: Self.parent(of: path))
        } catch {
            showError(String(format: String(localized: "“%@” could not be renamed."), Self.shownName(path)), error)
            return
        }
        if let problem = ItemName.problem(name, siblings: siblings, current: oldName) {
            showNameProblem(problem, name: name) { [weak self] in self?.beginRename(path, isFolder: isFolder, text: typed) }
            return
        }
        let index = workspace.index
        let plan: NoteMove
        do {
            let note = isFolder ? try NoteMove.companionNote(of: path, files: files) : path
            let readmeOf = note.flatMap { note in index.flatMap { Self.folderOpening(note, in: $0) } }
            plan = try NoteMove.plan(renaming: path, to: name, readmeOf: readmeOf, files: files)
        } catch NoteMove.Problem.exists(let taken) {
            showNameProblem(.exists, name: taken) { [weak self] in self?.beginRename(path, isFolder: isFolder, text: typed) }
            return
        } catch let problem as ItemName.Problem {
            showNameProblem(problem, name: name) { [weak self] in self?.beginRename(path, isFolder: isFolder, text: typed) }
            return
        } catch {
            showError(String(format: String(localized: "“%@” could not be renamed."), Self.shownName(path)), error)
            return
        }
        if plan.move.items.count > 1 {
            // A note and the folder named after it beside it get their new names together, as one change.
            let companion = plan.move.items[1].path
            askAboutLinks(plan, change: .rename) { [weak self] count in
                self?.linkQuestion(for: path, isFolder: isFolder, companion: companion, count: count) ?? NSAlert()
            }
            return
        }
        let rename = LinkRewriter.Rename(
            path: path, newName: name, readmeOf: isFolder ? nil : index.flatMap { Self.folderOpening(path, in: $0) })
        let sources = index.map { LinkRewriter.sources(in: $0, linkingTo: path) } ?? []
        let linking = sources.filter { source in
            guard let bytes = try? files.read(source) else { return false }
            return (LinkRewriter.rewrite(bytes, notePath: source, rename: rename)?.changes ?? 0) > 0
        }
        guard !linking.isEmpty, let window else {
            performRename(rename, updating: [])
            return
        }
        let alert = linkQuestion(for: path, isFolder: isFolder, count: linking.count)
        window.makeKeyAndOrderFront(nil)
        alert.beginSheetModal(for: window) { [weak self] response in
            MainActor.assumeIsolated {
                switch response {
                case .alertFirstButtonReturn: self?.performRename(rename, updating: linking)
                case .alertSecondButtonReturn: self?.performRename(rename, updating: [])
                default: break
                }
            }
        }
    }

    /// The question asked before a rename when `count` notes link to the item, or to `companion`, the folder renamed
    /// with the note or the note renamed with the folder.
    func linkQuestion(for path: String, isFolder: Bool, companion: String? = nil, count: Int) -> NSAlert {
        let alert = NSAlert()
        alert.messageText = String(format: String(localized: "Update the links to “%@”?"), Self.shownName(path))
        let links: String = switch (isFolder, count) {
        case (false, 1) where companion != nil: String(localized: "One note links to it or to its folder.")
        case (false, _) where companion != nil:
            String(format: String(localized: "%lld notes link to it or to its folder."), count)
        case (false, 1): String(localized: "One note links to it.")
        case (false, _): String(format: String(localized: "%lld notes link to it."), count)
        case (true, 1) where companion != nil: String(localized: "One note links to it, to what it holds or to its note.")
        case (true, _) where companion != nil:
            String(format: String(localized: "%lld notes link to it, to what it holds or to its note."), count)
        case (true, 1): String(localized: "One note links to it or to what it holds.")
        case (true, _): String(format: String(localized: "%lld notes link to it or to what it holds."), count)
        }
        var text = links + " "
            + String(localized: "Their links can point to the new name. Nothing else in those notes changes.")
        if let companion {
            text += " " + (isFolder
                ? String(format: String(localized: "Its note “%@” is renamed with it, and the links in that note and in the folder are updated either way."),
                         Self.shownName(companion))
                : String(format: String(localized: "Its folder “%@” is renamed with it, and the links in both are updated either way."),
                         Self.shownName(companion)))
        }
        alert.informativeText = text
        alert.addButton(withTitle: String(localized: "Update Links"))
        alert.addButton(withTitle: String(localized: "Don’t Update"))
        alert.addButton(withTitle: String(localized: "Cancel"))
        return alert
    }

    /// Renames the item, after writing every note's edits, then rewrites the links in `sources` (paths before the
    /// rename). Windows showing the item, or notes inside it, follow it.
    func performRename(_ rename: LinkRewriter.Rename, updating sources: [String]) {
        guard let workspace, let files = workspace.files else { return }
        guard workspace.saveAllNotes() else { return }
        do {
            try workspace.changingFiles { try files.rename(rename.path, to: rename.newName) }
        } catch {
            showError(String(format: String(localized: "“%@” could not be renamed."), Self.shownName(rename.path)), error)
            return
        }
        workspace.itemsMoved(rename.moved)
        var changed = [rename.path, rename.newPath]
        var failed = 0
        let parser = MarkdownParser()
        workspace.changingFiles {
            for source in sources {
                let path = rename.moved(source)
                do {
                    let bytes = try files.read(path)
                    guard let result = LinkRewriter.rewrite(bytes, notePath: source, rename: rename, parser: parser) else {
                        failed += 1
                        continue
                    }
                    guard result.changes > 0 else { continue }
                    try files.write(result.bytes, to: path)
                    changed.append(path)
                } catch {
                    failed += 1
                }
            }
        }
        workspace.itemsChanged(changed)
        if failed > 0, let window {
            let alert = NSAlert()
            alert.alertStyle = .warning
            alert.messageText = String(localized: "Some links still point to the old name.")
            alert.informativeText = failed == 1
                ? String(localized: "One note could not be read or written, so its links were not updated.")
                : String(format: String(localized: "%lld notes could not be read or written, so their links were not updated."), failed)
            alert.beginSheetModal(for: window) { _ in }
        }
    }

    /// The window follows a rename or move of its note or of a folder holding it; its history and open folders
    /// move along. `moved` gives a path's new place.
    func itemsMoved(_ moved: (String) -> String) {
        session.history.movePaths(moved)
        panels.model.moveExpanded(moved)
        let path = moved(session.path)
        if path != session.path { noteRenamed(to: path) }
        if let marked = panels.model.marked { panels.model.marked = moved(marked) }
        updateNavigation()
    }

    /// The folder whose links open the note at `path` as its readme; nil when there is none.
    static func folderOpening(_ path: String, in index: RepositoryIndex) -> String? {
        let folder = Self.parent(of: path)
        let reference = LinkReference.local(path: folder.isEmpty ? "/" : "/" + folder + "/", fragment: nil)
        guard case .note(let readme, _) = index.resolver.resolve(reference, from: path), readme == path else {
            return nil
        }
        return folder
    }

    func showNameProblem(
        _ problem: ItemName.Problem, name: String, detail: String = String(localized: "Choose another name."),
        then retry: @escaping @MainActor () -> Void
    ) {
        guard let window else { return }
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = switch problem {
        case .empty: String(localized: "A name cannot be empty.")
        case .forbiddenCharacter: String(localized: "A name cannot contain “/” or “:”.")
        case .startsWithDot: String(localized: "A name cannot start with a dot.")
        case .tooLong: String(localized: "The name is too long.")
        case .exists: String(format: String(localized: "The name “%@” is already taken."), name)
        }
        alert.informativeText = detail
        window.makeKeyAndOrderFront(nil)
        alert.beginSheetModal(for: window) { _ in MainActor.assumeIsolated { retry() } }
    }

    // MARK: - Move to Trash

    /// Asks before moving the item at `path` to the Trash, saying how many notes link to it and, for a folder, how
    /// many notes it holds.
    func confirmTrash(_ path: String, isFolder: Bool) {
        guard let window else { return }
        let alert = trashQuestion(path, isFolder: isFolder)
        window.makeKeyAndOrderFront(nil)
        alert.beginSheetModal(for: window) { [weak self] response in
            guard response == .alertFirstButtonReturn else { return }
            MainActor.assumeIsolated { self?.moveToTrash(path) }
        }
    }

    func trashQuestion(_ path: String, isFolder: Bool) -> NSAlert {
        let index = workspace?.index
        let linking = index?.notesLinking(into: path).count ?? 0
        var lines: [String] = []
        if isFolder {
            let held = index?.notes.keys.filter { $0.hasPrefix(path + "/") }.count ?? 0
            lines.append(held == 1
                ? String(localized: "It holds one note.")
                : String(format: String(localized: "It holds %lld notes."), held))
            if linking == 1 {
                lines.append(String(localized: "One note outside it links to it or to what it holds."))
            } else if linking > 1 {
                lines.append(String(format: String(localized: "%lld notes outside it link to it or to what it holds."), linking))
            }
        } else if linking == 1 {
            lines.append(String(localized: "One note links to it."))
        } else if linking > 1 {
            lines.append(String(format: String(localized: "%lld notes link to it."), linking))
        }
        if linking > 0 { lines.append(String(localized: "Those links will be broken.")) }
        lines.append(String(localized: "You can bring it back from the Trash."))
        let alert = NSAlert()
        alert.messageText = String(format: String(localized: "Move “%@” to the Trash?"), Self.shownName(path))
        alert.informativeText = lines.joined(separator: " ")
        alert.addButton(withTitle: String(localized: "Move to Trash"))
        alert.addButton(withTitle: String(localized: "Cancel"))
        return alert
    }

    /// Moves the item at `path` to the Trash, after writing every note's edits. Windows showing it, or a note inside
    /// it, show the next note in the list, or close when no note is left.
    func moveToTrash(_ path: String, using discard: ((URL) throws -> Void)? = nil) {
        guard let workspace, let files = workspace.files else { return }
        guard workspace.saveAllNotes() else { return }
        let tree = panels.model.tree
        do {
            try workspace.changingFiles {
                if let discard { try files.trash(path, using: discard) } else { try files.trash(path) }
            }
        } catch {
            showError(String(format: String(localized: "“%@” could not be moved to the Trash."), Self.shownName(path)), error)
            return
        }
        let affected = workspace.windows.filter { $0.key == path || $0.key.hasPrefix(path + "/") }
        for (_, controller) in affected.sorted(by: { $0.key < $1.key }) {
            let open = Set(workspace.windows.keys)
            controller.leaveRemovedNote(showing: FolderTree.note(replacing: path, in: tree, excluded: open))
        }
        workspace.itemsChanged([path])
        if workspace.windows.isEmpty { workspace.showWelcome(.noNotes) }
    }

    /// The window's note is gone: shows `next` in its place, or closes when there is none.
    func leaveRemovedNote(showing next: String?) {
        if session.isEdited { session.isEdited = false }
        guard let next else {
            window?.close()
            return
        }
        show(next, scrollingTo: nil)
    }

    // MARK: - Helpers

    /// The folder holding `path`, `""` for the root.
    static func parent(of path: String) -> String {
        guard let slash = path.unicodeScalars.lastIndex(of: "/") else { return "" }
        return String(String.UnicodeScalarView(path.unicodeScalars[..<slash]))
    }

    static func join(_ folder: String, _ name: String) -> String {
        folder.isEmpty ? name : folder + "/" + name
    }

    /// The name the list shows for the item at `path`: a note's without its extension.
    static func shownName(_ path: String) -> String {
        let name = (path as NSString).lastPathComponent
        return LinkResolver.isMarkdown(name) ? (name as NSString).deletingPathExtension : name
    }
}
