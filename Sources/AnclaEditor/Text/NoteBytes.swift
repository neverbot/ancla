import Foundation

public enum NoteBytes {
    /// The UTF-8 bytes to write for `text`, or nil when they equal what is on disk.
    public static func toWrite(text: String, onDisk: Data) -> Data? {
        let bytes = Data(text.utf8)
        return bytes == onDisk ? nil : bytes
    }

    /// True when `text` would write exactly `onDisk`. Compares lengths first and walks the UTF-8 without copying it.
    public static func matches(text: String, onDisk: Data) -> Bool {
        let utf8 = text.utf8
        guard utf8.count == onDisk.count else { return false }
        return utf8.elementsEqual(onDisk)
    }
}
