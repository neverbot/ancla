import AnclaCore
import AnclaEditor
import AppKit

/// Moving notes and folders of the note list into other folders, by dragging their rows or with Move to…. When
/// other notes link to what moves, the user chooses whether their links follow it; the relative links inside what
/// moves are always written from its new place, so they keep reaching their targets. A note and the folder named
/// after it beside it always move together, whichever of them is moved. One Undo takes the whole move back, Redo
/// makes it again. Nothing is committed: the move is a change to the folder's files like any other.
extension NoteWindowController {
    /// Whether the items of a plan go to another folder or get new names in their own.
    enum ItemChange {
        case move, rename

        var actionName: String {
            self == .rename ? String(localized: "Rename") : String(localized: "Move")
        }

        func failure(_ name: String) -> String {
            self == .rename
                ? String(format: String(localized: "“%@” could not be renamed."), name)
                : String(format: String(localized: "“%@” could not be moved."), name)
        }

        func backFailure(_ name: String) -> String {
            self == .rename
                ? String(format: String(localized: "“%@” could not get its name back."), name)
                : String(format: String(localized: "“%@” could not be moved back."), name)
        }
    }

    /// Moves the item at `path` into `folder` (`""` is the root), asking first when other notes link to it.
    func move(_ path: String, to folder: String) {
        guard let workspace, let files = workspace.files, !workspace.isFolderUnavailable else { return }
        let failure = String(format: String(localized: "“%@” could not be moved."), Self.shownName(path))
        let isFolder: Bool
        let plan: NoteMove
        do {
            isFolder = try files.kind(of: path) == .folder
            let note = isFolder ? try NoteMove.companionNote(of: path, files: files) : path
            let readmeOf = note.flatMap { note in workspace.index.flatMap { Self.folderOpening(note, in: $0) } }
            plan = try NoteMove.plan(moving: path, to: folder, readmeOf: readmeOf, files: files)
        } catch NoteMove.Problem.exists(let name) {
            showNameProblem(.exists, name: name, detail: String(localized: "Choose another folder.")) {}
            return
        } catch is NoteMove.Problem {
            NSSound.beep()
            return
        } catch {
            showError(failure, error)
            return
        }
        askAboutLinks(plan, change: .move) { [weak self] count in
            let companion = plan.move.items.count > 1 ? plan.move.items[1].path : nil
            return self?.moveQuestion(path, isFolder: isFolder, companion: companion, count: count) ?? NSAlert()
        }
    }

    /// Carries out `plan` after asking with `question`, given how many notes link to what changes, whether their
    /// links follow it. Nothing is asked when no other note's links would change.
    func askAboutLinks(_ plan: NoteMove, change: ItemChange, question: (Int) -> NSAlert) {
        guard let workspace, let files = workspace.files else { return }
        let move = plan.move
        let sources = workspace.index.map { LinkRewriter.sources(in: $0, linkingTo: move) } ?? []
        let linking = sources.filter { source in
            guard let bytes = try? files.read(source) else { return false }
            return (LinkRewriter.rewrite(bytes, notePath: source, move: move)?.changes ?? 0) > 0
        }
        guard !linking.isEmpty, let window else {
            performMove(plan, updating: [], change: change)
            return
        }
        let alert = question(linking.count)
        window.makeKeyAndOrderFront(nil)
        alert.beginSheetModal(for: window) { [weak self] response in
            MainActor.assumeIsolated {
                switch response {
                case .alertFirstButtonReturn: self?.performMove(plan, updating: linking, change: change)
                case .alertSecondButtonReturn: self?.performMove(plan, updating: [], change: change)
                default: break
                }
            }
        }
    }

    /// The question asked before a move when `count` notes link to the item, or to `companion`, the folder that
    /// moves with the note or the note that moves with the folder.
    func moveQuestion(_ path: String, isFolder: Bool, companion: String? = nil, count: Int) -> NSAlert {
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
        let own = if isFolder, let companion {
            String(format: String(localized: "Its note “%@” moves with it, and the links in that note and in the folder are updated either way."),
                   Self.shownName(companion))
        } else if isFolder {
            String(localized: "The links in the notes it holds are updated either way.")
        } else if let companion {
            String(format: String(localized: "Its folder “%@” moves with it, and the links in both are updated either way."),
                   Self.shownName(companion))
        } else {
            String(localized: "Its own links are updated either way.")
        }
        alert.informativeText = links + " "
            + String(localized: "Their links can point to its new place. Nothing else in those notes changes.") + " "
            + own
        alert.addButton(withTitle: String(localized: "Update Links"))
        alert.addButton(withTitle: String(localized: "Don’t Update"))
        alert.addButton(withTitle: String(localized: "Cancel"))
        return alert
    }

    /// Moves the items of `plan`, after writing every note's edits, and rewrites the links of `sources` (paths
    /// before the move) and of every note that moves. Windows showing a note that moves follow it.
    func performMove(_ plan: NoteMove, updating sources: [String], change: ItemChange = .move) {
        guard let workspace, let files = workspace.files else { return }
        guard workspace.saveAllNotes() else { return }
        let move = plan.move
        var moving = Set(workspace.index.map { index in index.notes.keys.filter(move.contains) } ?? [])
        moving.formUnion(move.items.map(\.path).filter(LinkResolver.isMarkdown))
        let record: NoteMove.Record
        do {
            record = try workspace.changingFiles { try plan.run(rewriting: sources + moving, files: files) }
        } catch {
            showError(change.failure(Self.shownName(move.items.first?.path ?? "")), error)
            return
        }
        workspace.itemsMoved(move.moved)
        if record.rewrites.contains(where: { $0.path == session.path }) {
            // The text shown changed under the Undo history, which cannot reach back past this point.
            adoptRewrite()
            editor.textView.undoManager?.removeAllActions()
        }
        workspace.itemsChanged(record.changedPaths)
        if let undo = editor.textView.undoManager {
            undo.beginUndoGrouping()
            registerMoveUndo(record, change)
            undo.endUndoGrouping()
        }
        if let item = move.items.first {
            panels.model.expand(Self.parent(of: item.newPath))
            mark(item.newPath)
        }
        if record.failed > 0 { showLinksNotUpdated(record.failed, change) }
    }

    private func registerMoveUndo(_ record: NoteMove.Record, _ change: ItemChange) {
        guard let undo = editor.textView.undoManager else { return }
        undo.registerUndo(withTarget: self) { controller in
            MainActor.assumeIsolated { controller.undoMove(record, change) }
        }
        undo.setActionName(change.actionName)
    }

    private func registerMoveRedo(_ record: NoteMove.Record, _ change: ItemChange) {
        guard let undo = editor.textView.undoManager else { return }
        undo.registerUndo(withTarget: self) { controller in
            MainActor.assumeIsolated { controller.redoMove(record, change) }
        }
        undo.setActionName(change.actionName)
    }

    /// Takes the move back: the items go back to their folders, and the notes it rewrote get their bytes back
    /// unless they changed since.
    private func undoMove(_ record: NoteMove.Record, _ change: ItemChange) {
        guard let workspace, let files = workspace.files, workspace.saveAllNotes() else { return }
        let back = record.move.reversed
        do {
            _ = try workspace.changingFiles { try record.undo(files: files) }
        } catch {
            showError(change.backFailure(Self.shownName(back.items.first?.path ?? "")), error)
            return
        }
        workspace.itemsMoved(back.moved)
        adoptRewrite()
        registerMoveRedo(record, change)
        workspace.itemsChanged(record.changedPaths + record.rewrites.map { back.moved($0.path) })
        if let item = back.items.last { mark(item.newPath) }
    }

    /// Makes the move again after an Undo.
    private func redoMove(_ record: NoteMove.Record, _ change: ItemChange) {
        guard let workspace, let files = workspace.files, workspace.saveAllNotes() else { return }
        do {
            _ = try workspace.changingFiles { try record.redo(files: files) }
        } catch {
            showError(change.failure(Self.shownName(record.move.items.first?.path ?? "")), error)
            return
        }
        workspace.itemsMoved(record.move.moved)
        adoptRewrite()
        registerMoveUndo(record, change)
        workspace.itemsChanged(record.changedPaths + record.rewrites.map { record.move.reversed.moved($0.path) })
        if let item = record.move.items.first {
            panels.model.expand(Self.parent(of: item.newPath))
            mark(item.newPath)
        }
    }

    private func showLinksNotUpdated(_ failed: Int, _ change: ItemChange) {
        guard let window else { return }
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = change == .rename
            ? String(localized: "Some links still point to the old name.")
            : String(localized: "Some links still point to the old place.")
        alert.informativeText = failed == 1
            ? String(localized: "One note could not be read or written, so its links were not updated.")
            : String(format: String(localized: "%lld notes could not be read or written, so their links were not updated."), failed)
        alert.beginSheetModal(for: window) { _ in }
    }

    // MARK: - Move to…

    /// Shows the folders the item at `path` can move to, in a sheet; the chosen one gets it.
    func chooseFolder(moving path: String) {
        guard let window, let workspace, let files = workspace.files else { return }
        let folders = FolderTree.folders(panels.model.tree)
        let sheet = MoveToSheet(
            moving: path, shownName: Self.shownName(path), rootName: files.root.lastPathComponent, folders: folders)
        sheet.onChoose = { [weak self] folder in self?.move(path, to: folder) }
        sheet.begin(on: window)
    }
}
