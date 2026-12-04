import Foundation

/// What an open note does when its file changes on disk outside the editor.
public enum ExternalChange: Equatable, Sendable {
    /// The bytes on disk are the ones the editor last read or wrote, its own saves included.
    case none
    /// The note has no unsaved edits: show the new bytes.
    case reload(Data)
    /// The note has unsaved edits: keep them and tell the user the file changed.
    case changedWhileEditing(Data)
    /// The file is gone; the text stays and saving writes it again.
    case removed

    /// Compares `disk` (nil when no file is there) with `known`, the bytes last read or written.
    public static func classify(disk: Data?, known: Data, hasUnsavedEdits: Bool) -> ExternalChange {
        guard let disk else { return .removed }
        if disk == known { return .none }
        return hasUnsavedEdits ? .changedWhileEditing(disk) : .reload(disk)
    }
}
