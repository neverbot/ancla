import Foundation

/// A note as read from disk: the bytes, their text and the line ending typed into it. Saving writes only when the
/// text's UTF-8 differs from the bytes last read or written, so an unedited note is never rewritten. A note in another
/// encoding is never saved: it can only be converted to UTF-8 as a whole.
public struct NoteFile: Sendable {
    public enum Problem: Equatable, Sendable {
        /// Larger than `RepositoryFiles.defaultMaxSize`: nothing is shown.
        case tooLarge
        /// The bytes are not valid UTF-8: the text is the best reading of them and is never saved as it is.
        case otherEncoding(NoteEncoding)
        /// The bytes are not text (NUL bytes outside UTF-8 and UTF-16): nothing is shown.
        case notText
    }

    /// Thrown by `save` when the file holds bytes other than `onDisk`: someone else wrote it. `bytes` is nil when they
    /// could not be read (too large, unreadable).
    public struct ChangedOnDisk: Error, Equatable {
        public let bytes: Data?
        public init(bytes: Data?) { self.bytes = bytes }
    }

    /// The bytes last read or written, or last seen on disk after a change made outside the editor.
    public private(set) var onDisk: Data
    /// False after the file was removed outside the editor: the next save writes the text whatever it holds.
    public private(set) var isOnDisk = true
    /// The user chose to replace whatever the file holds: the next save writes without comparing.
    public private(set) var overwritesDisk = false
    public let lineEnding: LineEnding
    public let problem: Problem?
    /// The text of the bytes last read or written. For a UTF-8 note it is decoded on each call; for a note in
    /// another encoding it is the text read when the note was loaded.
    public var text: String { otherText ?? String(decoding: onDisk, as: UTF8.self) }
    private let otherText: String?

    /// Decodes `onDisk`: UTF-8 byte for byte (byte order mark included in the text), or the best guess at another
    /// encoding, with `problem == .otherEncoding`; bytes that are not text give an empty text and `.notText`.
    public init(onDisk: Data) {
        self.onDisk = onDisk
        guard let decoded = EncodingGuess.decode(onDisk) else {
            lineEnding = .lf
            problem = .notText
            otherText = ""
            return
        }
        lineEnding = .dominant(in: decoded.text)
        if decoded.encoding == .utf8 {
            problem = nil
            otherText = nil
        } else {
            problem = .otherEncoding(decoded.encoding)
            otherText = decoded.text
        }
    }

    private init(tooLarge: Void) {
        onDisk = Data()
        lineEnding = .lf
        problem = .tooLarge
        otherText = nil
    }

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
    /// written; nil when nothing needed writing. A note with a problem is never written. Before writing, the file is
    /// read again: when it holds bytes other than `onDisk` (or, after it was removed, any file is back) it throws
    /// `ChangedOnDisk` and writes nothing, unless `allowOverwrite()` was called. A missing file is written.
    public mutating func save(
        text: String, to path: String, in files: RepositoryFiles, maxSize: Int = RepositoryFiles.defaultMaxSize
    ) throws -> Data? {
        guard problem == nil else { return nil }
        let bytes: Data
        if let changed = NoteBytes.toWrite(text: text, onDisk: onDisk) {
            bytes = changed
        } else if !isOnDisk {
            bytes = onDisk
        } else {
            return nil
        }
        if !overwritesDisk { try checkDisk(at: path, in: files, maxSize: maxSize) }
        try files.write(bytes, to: path)
        onDisk = bytes
        isOnDisk = true
        overwritesDisk = false
        return bytes
    }

    /// Throws `ChangedOnDisk` when the file holds bytes other than `onDisk`; a missing file passes unless
    /// `requireFile`, which rethrows the error reading it.
    private func checkDisk(at path: String, in files: RepositoryFiles, maxSize: Int, requireFile: Bool = false) throws {
        let current: Data
        do {
            current = try files.read(path, maxSize: maxSize)
        } catch RepositoryFileError.system(let code) where !requireFile && (code == ENOENT || code == ENOTDIR) {
            return
        } catch RepositoryFileError.tooLarge {
            throw ChangedOnDisk(bytes: nil)
        }
        if current != onDisk { throw ChangedOnDisk(bytes: current) }
    }

    /// Lets the next save replace the file whatever it holds, after the user chose to keep the text.
    public mutating func allowOverwrite() {
        overwritesDisk = true
    }

    /// Writes the text as UTF-8 to `path` and returns the note as now on disk. The text is the one shown, so a UTF-16
    /// byte order mark is dropped and line endings stay as they were. Throws `ChangedOnDisk`, writing nothing, when
    /// the file no longer holds `onDisk` or is gone.
    public func convertedToUTF8(
        at path: String, in files: RepositoryFiles, maxSize: Int = RepositoryFiles.defaultMaxSize
    ) throws -> NoteFile {
        do {
            try checkDisk(at: path, in: files, maxSize: maxSize, requireFile: true)
        } catch RepositoryFileError.system(let code) where code == ENOENT || code == ENOTDIR {
            throw ChangedOnDisk(bytes: nil)
        }
        let bytes = Data(text.utf8)
        try files.write(bytes, to: path)
        return NoteFile(onDisk: bytes)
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
