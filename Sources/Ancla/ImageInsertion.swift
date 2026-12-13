import AnclaEditor
import AppKit

/// Images dropped or pasted on the page: written into the folder where Settings ▸ Editor says, or linked where
/// they are when they are already inside it, and a link to each inserted where they landed. One Undo removes the
/// links and what was written; Redo puts them back. The new files are plain changes to the folder: the indicator
/// shows them as unsaved and saving records them as any other change.
extension NoteWindowController {
    func setUpImageInsertion() {
        editor.textView.onImages = { [weak self] content, receivers, range in
            self?.insertImages(content, receivers: receivers, at: range)
        }
    }

    func insertImages(_ content: PasteboardImages.Content, receivers: [NSFilePromiseReceiver], at range: NSRange) {
        guard editor.textView.isEditable, !session.isReadOnly else { return }
        switch content {
        case .files(let urls):
            insertImages(urls.map(ImageItem.file), at: range)
        case .data(let data, let fileExtension):
            insertImages([.data(data, fileExtension: fileExtension)], at: range)
        case .promisedFiles:
            receive(receivers, at: range)
        case .linkOnly:
            editor.showPassingNotice(String(localized: "This is a link to an image, not the image. Copy the image itself (Copy Image) and paste it here."))
        case .none:
            break
        }
    }

    /// Writes `items` and inserts their links at `range`, as one undoable step.
    func insertImages(_ items: [ImageItem], at range: NSRange) {
        guard !items.isEmpty, let workspace, let files = workspace.files, files.root == session.files.root else {
            NSSound.beep()
            return
        }
        let textView = editor.textView
        guard textView.isEditable else { return }
        let imported: ImageImport
        do {
            imported = try workspace.changingFiles {
                try ImageImport.run(items, notePath: session.path, placement: workspace.preferences.imagePlacement,
                                    files: files)
            }
        } catch {
            showImageError(error)
            return
        }
        let length = (textView.string as NSString).length
        let location = min(range.location, length)
        let target = NSRange(location: location, length: min(range.length, length - location))
        if textView.hasMarkedText() { textView.unmarkText() }
        editor.endRest(reveal: true)
        textView.breakUndoCoalescing()
        let undo = textView.undoManager
        undo?.beginUndoGrouping()
        registerImageUndo(imported)
        let text = textView.string as NSString
        let previous = target.location > 0
            ? text.substring(with: text.rangeOfComposedCharacterSequence(at: target.location - 1)).first : nil
        let next = NSMaxRange(target) < text.length
            ? text.substring(with: text.rangeOfComposedCharacterSequence(at: NSMaxRange(target))).first : nil
        let lineEnding = session.lineEnding.rawValue
        let inserted = ImageImport.standingAlone(
            imported.markdown(lineEnding: lineEnding), after: previous, before: next, lineEnding: lineEnding)
        textView.insertText(inserted, replacementRange: target)
        undo?.endUndoGrouping()
        undo?.setActionName(items.count == 1 ? String(localized: "Add Image") : String(localized: "Add Images"))
        textView.breakUndoCoalescing()
        if !imported.createdFiles.isEmpty { workspace.itemsChanged(imported.createdFiles.map(\.path)) }
    }

    /// On Undo, removes what `imported` created, and registers the Redo that makes it again.
    private func registerImageUndo(_ imported: ImageImport) {
        guard !imported.createdFiles.isEmpty, let undo = editor.textView.undoManager else { return }
        undo.registerUndo(withTarget: self) { controller in
            MainActor.assumeIsolated { controller.undoImages(imported) }
        }
    }

    private func undoImages(_ imported: ImageImport) {
        guard let workspace, let files = workspace.files else { return }
        let note = session.path
        let index = workspace.index
        let removed = workspace.changingFiles {
            imported.undo(files: files) { path in
                index?.notesLinking(into: path).contains { $0 != note } ?? false
            }
        }
        workspace.itemsChanged(imported.createdFiles.map(\.path))
        guard !removed.createdFiles.isEmpty, let undo = editor.textView.undoManager else { return }
        undo.registerUndo(withTarget: self) { controller in
            MainActor.assumeIsolated { controller.redoImages(removed) }
        }
    }

    private func redoImages(_ removed: ImageImport) {
        guard let workspace, let files = workspace.files else { return }
        do {
            try workspace.changingFiles { try removed.restore(files: files) }
        } catch {
            showImageError(error)
        }
        workspace.itemsChanged(removed.createdFiles.map(\.path))
        registerImageUndo(removed)
    }

    private func showImageError(_ error: any Error) {
        let message = String(localized: "The image could not be added.")
        switch error {
        case ImageImportError.fileInPlaceOfFolder(let path):
            showMessage(message, String(format: String(localized: "“%@” is in the way of the folder images go to."), path))
        case ImageImportError.tooLarge:
            showMessage(message, String(localized: "The image is too large."))
        case ImageImportError.unreadable:
            showMessage(message, String(localized: "The image could not be read."))
        default:
            showError(message, error)
        }
    }

    private func showMessage(_ message: String, _ detail: String) {
        guard let window else { return }
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = message
        alert.informativeText = detail
        alert.addButton(withTitle: String(localized: "Keep Editing"))
        window.makeKeyAndOrderFront(nil)
        alert.beginSheetModal(for: window)
    }

    // MARK: - Promised files

    /// Receives the files a browser promised into a new folder of the app's temporary directory, then adds the
    /// images among them. Nothing is downloaded by the app: the source writes the files.
    private func receive(_ receivers: [NSFilePromiseReceiver], at range: NSRange) {
        let expected = receivers.reduce(0) { $0 + max(1, $1.fileTypes.count) }
        guard expected > 0 else { return }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("received-\(UUID().uuidString)")
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        } catch {
            showImageError(error)
            return
        }
        let batch = PromiseBatch(expected: expected) { [weak self] urls in
            defer { try? FileManager.default.removeItem(at: folder) }
            let images = urls.filter { ImageNaming.isImage($0.lastPathComponent) }
            guard let self, !images.isEmpty else {
                if !urls.isEmpty { NSSound.beep() }
                return
            }
            self.insertImages(images.map(ImageItem.file), at: range)
        }
        let queue = OperationQueue()
        for receiver in receivers {
            receiver.receivePromisedFiles(atDestination: folder, options: [:], operationQueue: queue) { url, error in
                Task { @MainActor in batch.received(error == nil ? url : nil) }
            }
        }
        Task { @MainActor in
            try? await Task.sleep(for: PromiseBatch.timeout)
            batch.finish()
        }
    }
}

/// Collects the files of one drop's promises; calls `done` once, when all arrived or at the timeout.
@MainActor
private final class PromiseBatch {
    static let timeout: Duration = .seconds(30)
    private var remaining: Int
    private var urls: [URL] = []
    private var done: (@MainActor ([URL]) -> Void)?

    init(expected: Int, done: @escaping @MainActor ([URL]) -> Void) {
        remaining = expected
        self.done = done
    }

    func received(_ url: URL?) {
        if let url { urls.append(url) }
        remaining -= 1
        if remaining <= 0 { finish() }
    }

    func finish() {
        guard let done else { return }
        self.done = nil
        done(urls)
    }
}
