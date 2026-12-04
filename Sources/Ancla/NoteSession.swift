import AnclaEditor
import Foundation
import Observation

/// The note shown in one window: what was read from disk and whether the text has changed since.
@Observable @MainActor
final class NoteSession {
    enum Notice: Equatable {
        /// The file is over the size limit; the page stays empty.
        case tooLarge
        /// The file is not UTF-8 text; it is shown read-only.
        case notUTF8
        /// The file could not be read; the page stays empty.
        case unreadable(String)

        var text: String {
            switch self {
            case .tooLarge: String(localized: "This note is too large to open here.")
            case .notUTF8: String(localized: "This note is not UTF-8 text. It opens read-only.")
            case .unreadable(let reason): String(localized: "This note could not be read. \(reason)")
            }
        }

        /// True when the page shows nothing but the notice.
        var hidesText: Bool { self != .notUTF8 }
    }

    /// Changes when the window follows a link to another note.
    private(set) var path: String
    /// The places this window left, for Back and Forward.
    var history = NavigationHistory()
    /// The folder the note was read from; saves always go back to it.
    let files: RepositoryFiles
    private(set) var file: NoteFile?
    var notice: Notice?

    var isEdited = false {
        didSet {
            if isEdited != oldValue { onEditedChange?(isEdited) }
        }
    }

    /// Called when `isEdited` changes.
    @ObservationIgnored var onEditedChange: ((Bool) -> Void)?

    var lineEnding: LineEnding { file?.lineEnding ?? .lf }
    /// The text of the file as last read or written.
    var text: String { file?.text ?? "" }
    var isReadOnly: Bool { notice != nil }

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
            let loaded = try NoteFile.load(path, from: files)
            file = loaded
            switch loaded.problem {
            case .tooLarge: notice = .tooLarge
            case .notUTF8: notice = .notUTF8
            case nil: notice = nil
            }
        } catch {
            file = nil
            notice = .unreadable(Self.describe(error))
        }
        isEdited = false
    }

    /// Writes `text` when it differs from the file on disk. Returns true when the file was written.
    func save(text: String) throws -> Bool {
        guard !isReadOnly, var file else { return false }
        let written = try file.save(text: text, to: path, in: files)
        self.file = file
        isEdited = false
        return written != nil
    }

    static func describe(_ error: any Error) -> String {
        switch error as? RepositoryFileError {
        case .invalidPath?: String(localized: "The path is not valid inside the folder.")
        case .notARegularFile?: String(localized: "It is a link, a folder or a special file.")
        case .tooLarge?: String(localized: "The file is too large.")
        case .gitMetadata?: String(localized: "The file belongs to git.")
        case .system(let code)?: String(cString: strerror(code))
        case nil: error.localizedDescription
        }
    }
}
