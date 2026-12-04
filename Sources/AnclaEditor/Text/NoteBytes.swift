import Foundation

public enum NoteBytes {
    /// The UTF-8 bytes to write for `text`, or nil when they equal what is on disk.
    public static func toWrite(text: String, onDisk: Data) -> Data? {
        let bytes = Data(text.utf8)
        return bytes == onDisk ? nil : bytes
    }
}
