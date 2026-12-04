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

    /// The bytes last read or written.
    public private(set) var onDisk: Data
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

    /// Writes `text` to `path` when its bytes differ from `onDisk`, and returns what was written; nil when nothing
    /// needed writing.
    public mutating func save(text: String, to path: String, in files: RepositoryFiles) throws -> Data? {
        guard let bytes = NoteBytes.toWrite(text: text, onDisk: onDisk) else { return nil }
        try files.write(bytes, to: path)
        onDisk = bytes
        return bytes
    }
}
