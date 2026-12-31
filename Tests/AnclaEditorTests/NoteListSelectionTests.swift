import AnclaCore
import AnclaEditor
import Testing

@Suite struct NoteListSelectionTests {
    @Test func oneClickOpensANoteAndSelectsAFile() {
        let note = NoteListClick.action(for: .note, clickCount: 1)
        let file = NoteListClick.action(for: .file, clickCount: 1)
        let folder = NoteListClick.action(for: .folder, clickCount: 1)
        #expect(note == .openNote)
        #expect(file == .select)
        #expect(folder == .toggleFolder)
    }

    @Test func doubleClickOpensAFile() {
        let file = NoteListClick.action(for: .file, clickCount: 2)
        let triple = NoteListClick.action(for: .file, clickCount: 3)
        let note = NoteListClick.action(for: .note, clickCount: 2)
        let folder = NoteListClick.action(for: .folder, clickCount: 2)
        #expect(file == .openFile)
        #expect(triple == .openFile)
        #expect(note == .openNote)
        #expect(folder == .toggleFolder)
    }

    private func rows() -> [FolderTree.Row] {
        let snapshot = RepositorySnapshot(
            files: ["a/one.md", "a/one/photo.png", "b.md", "data.json"], directories: ["a", "a/one"])
        let tree = FolderTree.build(snapshot, showingAllFiles: true)
        return FolderTree.rows(tree, expanded: ["a", "a/one"])
    }

    @Test func arrowsMoveThroughEveryShownRow() {
        let rows = rows()
        let paths = rows.map(\.node.path)
        #expect(paths == ["a", "a/one", "a/one/photo.png", "a/one.md", "b.md", "data.json"])
        let down = NoteListSelection.moved("a/one/photo.png", by: 1, in: rows)
        let up = NoteListSelection.moved("a/one/photo.png", by: -1, in: rows)
        #expect(down == "a/one.md")
        #expect(up == "a/one")
    }

    @Test func arrowsStopAtTheEnds() {
        let rows = rows()
        let past = NoteListSelection.moved("data.json", by: 1, in: rows)
        let before = NoteListSelection.moved("a", by: -1, in: rows)
        #expect(past == "data.json")
        #expect(before == "a")
    }

    @Test func aRowNoLongerShownMovesNowhere() {
        let rows = rows()
        let gone = NoteListSelection.moved("c/gone.png", by: 1, in: rows)
        #expect(gone == nil)
    }
}
