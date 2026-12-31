import Foundation

/// What a click on a note-list row does.
public enum NoteListClick: Equatable, Sendable {
    /// Opens or closes the folder.
    case toggleFolder
    /// Shows the note in the window.
    case openNote
    /// Selects the row and gives the list the keyboard.
    case select
    /// Opens the file outside the app.
    case openFile

    /// What a click on a row of `kind` does, `clickCount` being the click's place in a run of clicks: a note
    /// opens with one click; another file is selected by one and opened by a double click.
    public static func action(for kind: FolderNode.Kind, clickCount: Int) -> NoteListClick {
        switch kind {
        case .folder: .toggleFolder
        case .note: .openNote
        case .file: clickCount >= 2 ? .openFile : .select
        }
    }
}

/// The keys the note list answers while it holds the keyboard.
public enum NoteListKey: Equatable, Sendable {
    case up
    case down
    /// Return: opens the selected row.
    case open
    /// Escape: ends the selection; the keyboard goes back to the text.
    case end
}

/// The row of the note list chosen with a click on a file or with the arrow keys.
public enum NoteListSelection {
    /// The row `delta` rows away from `selected` in `rows`, held at the first and the last row; nil when `selected`
    /// is not one of `rows`.
    public static func moved(_ selected: String, by delta: Int, in rows: [FolderTree.Row]) -> String? {
        guard let index = rows.firstIndex(where: { $0.node.path == selected }) else { return nil }
        let target = min(max(index + delta, 0), rows.count - 1)
        return rows[target].node.path
    }
}
