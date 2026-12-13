import AnclaEditor
import Foundation
import Observation

/// The note shown in one window: what was read from disk and whether the text has changed since.
@Observable @MainActor
final class NoteSession {
    enum Notice: Equatable {
        /// The file is over the size limit; the page stays empty.
        case tooLarge
        /// The file is not UTF-8 text; it is shown read-only, in a bar that offers to convert it.
        case otherEncoding(NoteEncoding)
        /// The file could not be read; the page stays empty.
        case unreadable(String)

        var text: String {
            switch self {
            case .tooLarge: String(localized: "This note is too large to open here.")
            case .otherEncoding: String(localized: "This note uses another encoding.")
            case .unreadable(let reason): String(format: String(localized: "This note could not be read. %@"), reason)
            }
        }

        /// True when the page shows nothing but the notice.
        var hidesText: Bool {
            if case .otherEncoding = self { return false }
            return true
        }
    }

    /// What happened to the file on disk outside the editor, shown in a bar under the title bar.
    enum DiskNotice: Equatable {
        /// The file changed while the note had unsaved edits; it now holds these bytes, nil when they could not be
        /// read (too large, unreadable).
        case changedOnDisk(Data?)
        /// The file is gone; the text stays and saving writes it again.
        case removed
        /// The folder was moved or removed; the note is read-only.
        case folderUnavailable

        var text: String {
            switch self {
            case .changedOnDisk: String(localized: "This note changed on disk.")
            case .removed: String(localized: "This note is no longer in the folder.")
            case .folderUnavailable: String(localized: "The folder is no longer available.")
            }
        }
    }

    /// The note is in conflict in a merge from the remote, shown in the bar under the title bar while no notice
    /// about the file on disk shows.
    enum ConflictNotice: Equatable {
        /// The file holds both sides' changes between conflict markers.
        case unresolved
        /// The note was saved with conflict markers still in it.
        case stillMarked
        /// No merge is in progress, but the note's conflict markers kept the last save from committing.
        case markersLeft

        var text: String {
            switch self {
            case .unresolved:
                String(localized: "This note has changes from both sides. Edit it to keep what you want, then save.")
            case .stillMarked, .markersLeft:
                String(localized: "This note still has conflict markers.")
            }
        }

        /// Whether one side can be kept: only while the merge is in progress.
        var canKeepSide: Bool { self != .markersLeft }

        /// The bar's tooltip: rename detection is off, so a note renamed on one side shows under both names.
        static var detail: String {
            String(localized: "A note renamed on one side and changed on the other shows twice, under its old and new names. Keep the one you want and remove the other.")
        }
    }

    /// Changes when the window follows a link to another note.
    private(set) var path: String
    /// The places this window left, for Back and Forward.
    var history = NavigationHistory()
    /// The folder the note was read from; saves always go back to it.
    let files: RepositoryFiles
    private(set) var file: NoteFile?
    var notice: Notice?
    var diskNotice: DiskNotice? {
        didSet {
            if diskNotice != oldValue { onNoticeBarChange?() }
        }
    }
    var conflict: ConflictNotice? {
        didSet {
            if conflict != oldValue { onNoticeBarChange?() }
        }
    }

    /// Called when `diskNotice` or `conflict` changes.
    @ObservationIgnored var onNoticeBarChange: (() -> Void)?

    var isEdited = false {
        didSet {
            if isEdited != oldValue { onEditedChange?(isEdited) }
        }
    }

    /// Called when `isEdited` changes.
    @ObservationIgnored var onEditedChange: ((Bool) -> Void)?

    /// The text changed to `text`. An undo or redo that brings back the bytes on disk leaves the note unedited,
    /// unless a notice about the file is open; any other change marks it edited.
    func textChanged(to text: @autoclosure () -> String, byUndo: Bool) {
        if byUndo, notice == nil, diskNotice == nil, let onDisk, NoteBytes.matches(text: text(), onDisk: onDisk) {
            isEdited = false
        } else {
            isEdited = true
        }
    }

    var lineEnding: LineEnding { file?.lineEnding ?? .lf }
    /// The text of the file as last read or written.
    var text: String { file?.text ?? "" }
    var isReadOnly: Bool { notice != nil || diskNotice == .folderUnavailable }
    /// The bytes last read or written, or last seen on disk; nil when the file could not be read.
    var onDisk: Data? { file?.onDisk }

    init(path: String, files: RepositoryFiles) {
        self.path = path
        self.files = files
    }

    /// Shows the note at `path` instead, read from the same folder. The caller saves the current text first.
    func open(path: String) {
        self.path = path
        load()
    }

    func load() {
        do {
            adopt(try NoteFile.load(path, from: files))
        } catch {
            file = nil
            notice = .unreadable(Self.describe(error))
            isEdited = false
            diskNotice = nil
        }
    }

    /// Shows `bytes`, found on disk, as the note's file: the text the editor shows becomes theirs.
    func adopt(_ bytes: Data) {
        adopt(NoteFile(onDisk: bytes))
    }

    private func adopt(_ loaded: NoteFile) {
        file = loaded
        switch loaded.problem {
        case .tooLarge: notice = .tooLarge
        case .otherEncoding(let encoding): notice = .otherEncoding(encoding)
        case .notText: notice = .unreadable(String(localized: "It holds bytes that are not text."))
        case nil: notice = nil
        }
        isEdited = false
        diskNotice = nil
    }

    /// Rewrites a note in another encoding as UTF-8 and shows it, editable. Does nothing for any other note.
    func convertToUTF8() throws {
        guard let file, case .otherEncoding = file.problem else { return }
        adopt(try file.convertedToUTF8(at: path, in: files))
    }

    /// The file is gone or holds other bytes than the ones last seen; the unsaved text stays.
    func fileChanged(to bytes: Data?) {
        file?.fileChanged(to: bytes)
    }

    /// Dismisses the notice about a change on disk. The next save replaces the file with the text.
    func keepText() {
        if case .changedOnDisk(let bytes) = diskNotice {
            if let bytes { file?.fileChanged(to: bytes) } else { file?.allowOverwrite() }
        }
        diskNotice = nil
    }

    /// Writes `text` when it differs from the file on disk, or when the file was removed since it was read. Returns
    /// true when the file was written. When someone else wrote the file since, nothing is written: the notice about
    /// the change shows and `NoteFile.ChangedOnDisk` is thrown.
    func save(text: String) throws -> Bool {
        guard !isReadOnly, var file else { return false }
        let written: Data?
        do {
            written = try file.save(text: text, to: path, in: files)
        } catch let changed as NoteFile.ChangedOnDisk {
            diskNotice = .changedOnDisk(changed.bytes)
            throw changed
        }
        self.file = file
        isEdited = false
        diskNotice = nil
        return written != nil
    }

    /// The window shows the same file under the name now on disk, after a rename that changed only letter case.
    func renamed(to path: String) {
        self.path = path
    }

    static func describe(_ error: any Error) -> String {
        switch error as? RepositoryFileError {
        case .invalidPath?: String(localized: "The path is not valid inside the folder.")
        case .notARegularFile?: String(localized: "It is a link, a folder or a special file.")
        case .tooLarge?: String(localized: "The file is too large.")
        case .gitMetadata?: String(localized: "The file belongs to git.")
        case .alreadyExists?: String(localized: "Something with that name is already in the folder.")
        case .system(let code)?: String(cString: strerror(code))
        case nil: error.localizedDescription
        }
    }
}
