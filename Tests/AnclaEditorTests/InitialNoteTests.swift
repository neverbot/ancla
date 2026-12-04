import AnclaCore
import AnclaEditor
import Testing

@Suite struct InitialNoteTests {
    func snapshot(_ files: [String], directories: [String] = []) -> RepositorySnapshot {
        RepositorySnapshot(files: files, directories: directories)
    }

    @Test func prefersTheLastNote() {
        let folder = snapshot(["readme.md", "garden/roses.md"])
        #expect(InitialNote.choose(in: folder, last: "garden/roses.md") == "garden/roses.md")
    }

    @Test func ignoresALastNoteThatIsGone() {
        let folder = snapshot(["readme.md", "garden/roses.md"])
        #expect(InitialNote.choose(in: folder, last: "garden/tulips.md") == "readme.md")
    }

    @Test func ignoresALastPathThatIsAFolderOrNotANote() {
        let folder = snapshot(["readme.md", "garden/plan.txt"], directories: ["garden"])
        #expect(InitialNote.choose(in: folder, last: "garden") == "readme.md")
        #expect(InitialNote.choose(in: folder, last: "garden/plan.txt") == "readme.md")
    }

    @Test func ignoresALastPathSpelledInAnotherCase() {
        let folder = snapshot(["readme.md", "Garden.md"])
        #expect(InitialNote.choose(in: folder, last: "garden.md") == "readme.md")
    }

    @Test func takesTheRootReadmeInAnyCase() {
        let folder = snapshot(["Apple.md", "README.md", "garden/readme.md"])
        #expect(InitialNote.choose(in: folder, last: nil) == "README.md")
    }

    @Test func prefersTheLowercaseReadme() {
        let folder = snapshot(["README.md", "readme.md"])
        #expect(InitialNote.choose(in: folder, last: nil) == "readme.md")
    }

    @Test func fallsBackToTheFirstNoteInPathOrder() {
        let folder = snapshot(["zebra.md", "garden/roses.md", "notes.txt", "apple.markdown"])
        #expect(InitialNote.choose(in: folder, last: nil) == "apple.markdown")
    }

    @Test func findsNothingWithoutNotes() {
        let folder = snapshot(["notes.txt", "img/a.png"])
        #expect(InitialNote.choose(in: folder, last: "notes.txt") == nil)
    }
}
