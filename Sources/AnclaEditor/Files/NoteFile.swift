import Foundation

/// A note as read from disk: the bytes and the line ending typed into it. Saving writes only when the text's UTF-8
/// differs from the bytes last read or written, so an unedited note is never rewritten.
public struct NoteFile: Sendable {
    public enum Problem: Equatable, Sendable {
        /// Larger than `RepositoryFiles.defaultMaxSize`: nothing is shown.
        case tooLarge
        /// The bytes are not valid UTF-8: the text shown is lossy and must not be saved.
        case notUTF8
    }

    /// The bytes last read or written, or last seen on disk after a change made outside the editor.
    public private(set) var onDisk: Data
    /// False after the file was removed outside the editor: the next save writes the text whatever it holds.
    public private(set) var isOnDisk = true
    public let lineEnding: LineEnding
    public let problem: Problem?

    /// Decodes `onDisk` as UTF-8, byte order mark included in the text.
    public init(onDisk: Data) {
        self.onDisk = onDisk
        let text = String(decoding: onDisk, as: UTF8.self)
        lineEnding = .dominant(in: text)
        problem = Data(text.utf8) == onDisk ? nil : .notUTF8
    }

    private init(tooLarge: Void) {
        onDisk = Data()
        lineEnding = .lf
        problem = .tooLarge
    }

    /// The text of the bytes last read or written, decoded on each call; lossy when `problem == .notUTF8`.
    public var text: String { String(decoding: onDisk, as: UTF8.self) }

    /// Reads the note at `path`. A note over `maxSize` comes back empty with `problem == .tooLarge`; any other
    /// failure to read is thrown.
    public static func load(
        _ path: String, from files: RepositoryFiles, maxSize: Int = RepositoryFiles.defaultMaxSize
    ) throws -> NoteFile {
        do {
            return NoteFile(onDisk: try files.read(path, maxSize: maxSize))
        } catch RepositoryFileError.tooLarge {
            return NoteFile(tooLarge: ())
        }
    }

    /// Writes `text` to `path` when its bytes differ from `onDisk` or the file was removed, and returns what was
    /// written; nil when nothing needed writing.
    public mutating func save(text: String, to path: String, in files: RepositoryFiles) throws -> Data? {
        let bytes: Data
        if let changed = NoteBytes.toWrite(text: text, onDisk: onDisk) {
            bytes = changed
        } else if !isOnDisk {
            bytes = onDisk
        } else {
            return nil
        }
        try files.write(bytes, to: path)
        onDisk = bytes
        isOnDisk = true
        return bytes
    }

    /// Records the bytes found on disk after a change made outside the editor; nil when the file is gone, which keeps
    /// `onDisk` and makes the next save write. The line ending and problem stay those of the text being edited.
    public mutating func fileChanged(to bytes: Data?) {
        if let bytes {
            onDisk = bytes
            isOnDisk = true
        } else {
            isOnDisk = false
        }
    }
}
