import AnclaCore
import AnclaEditor
import Foundation
import Testing

@Suite struct NoteMoveTests {
    private func folder(_ files: [String: String]) throws -> (TemporaryFolder, RepositoryFiles) {
        let folder = try TemporaryFolder(files: files)
        return (folder, RepositoryFiles(root: folder.url))
    }

    private func text(_ files: RepositoryFiles, _ path: String) -> String? {
        (try? files.read(path)).map { String(decoding: $0, as: UTF8.self) }
    }

    @Test func refusesTheSameFolderAndMovesIntoItself() {
        #expect(NoteMove.problem(moving: "garden/beans.md", to: "garden") == .sameFolder)
        #expect(NoteMove.problem(moving: "beans.md", to: "") == .sameFolder)
        #expect(NoteMove.problem(moving: "garden", to: "garden") == .intoItself)
        #expect(NoteMove.problem(moving: "garden", to: "garden/sub") == .intoItself)
        #expect(NoteMove.problem(moving: "garden", to: "gardens") == nil)
        #expect(NoteMove.problem(moving: "garden/sub", to: "") == nil)
    }

    @Test func destinationsLeaveOutTheCurrentFolderAndTheItemsOwn() {
        let folders = ["", "garden", "garden/beds", "journal", "journal/2026"]
        let forNote = NoteMove.destinations(moving: "garden/beans.md", among: folders)
        #expect(forNote == ["", "garden/beds", "journal", "journal/2026"])
        let forFolder = NoteMove.destinations(moving: "garden", among: folders)
        #expect(forFolder == ["journal", "journal/2026"])
        let filtered = NoteMove.destinations(moving: "garden/beans.md", among: folders, filter: "JOUR", rootName: "x")
        #expect(filtered == ["journal", "journal/2026"])
        let root = NoteMove.destinations(moving: "garden/beans.md", among: folders, filter: "notés", rootName: "My Notes")
        #expect(root == [""])
    }

    @Test func refusesATakenNameIgnoringCase() throws {
        let (temporary, files) = try folder(["a/Beans.md": "x", "b/beans.md": "y"])
        defer { temporary.remove() }
        #expect(throws: NoteMove.Problem.exists("Beans.md")) { try NoteMove.plan(moving: "a/Beans.md", to: "b", files: files) }
    }

    @Test func aNoteTakesItsImageFolderAlong() throws {
        let (temporary, files) = try folder([
            "garden/beans.md": "![p](beans/photo.png)\n", "garden/beans/photo.png": "png", "archive/keep.md": "",
        ])
        defer { temporary.remove() }
        let plan = try NoteMove.plan(moving: "garden/beans.md", to: "archive", files: files)
        let paths = plan.move.items.map(\.newPath)
        #expect(paths == ["archive/beans.md", "archive/beans"])
        let record = try plan.run(rewriting: ["garden/beans.md"], files: files)
        #expect(text(files, "archive/beans.md") == "![p](beans/photo.png)\n")
        #expect(text(files, "archive/beans/photo.png") == "png")
        #expect(record.rewrites.isEmpty)
    }

    @Test func aNoteTakesItsFolderAlongWhateverItHolds() throws {
        let (temporary, files) = try folder([
            "readme.md": "[p](projects.md) [a](projects/a.md)\n",
            "projects.md": "[a](projects/a.md) [home](readme.md)\n",
            "projects/a.md": "[up](../projects.md) [b](b/c.md) [home](../readme.md)\n",
            "projects/b/c.md": "c",
            "archive/keep.md": "",
        ])
        defer { temporary.remove() }
        let plan = try NoteMove.plan(moving: "projects.md", to: "archive", files: files)
        let paths = plan.move.items.map(\.newPath)
        #expect(paths == ["archive/projects.md", "archive/projects"])
        let record = try plan.run(
            rewriting: ["readme.md", "projects.md", "projects/a.md", "projects/b/c.md"], files: files)
        #expect(text(files, "readme.md") == "[p](archive/projects.md) [a](archive/projects/a.md)\n")
        #expect(text(files, "archive/projects.md") == "[a](projects/a.md) [home](../readme.md)\n")
        #expect(text(files, "archive/projects/a.md") == "[up](../projects.md) [b](b/c.md) [home](../../readme.md)\n")
        #expect(text(files, "archive/projects/b/c.md") == "c")
        #expect(text(files, "projects/a.md") == nil)

        let skipped = try record.undo(files: files)
        #expect(skipped == 0)
        #expect(text(files, "readme.md") == "[p](projects.md) [a](projects/a.md)\n")
        #expect(text(files, "projects.md") == "[a](projects/a.md) [home](readme.md)\n")
        #expect(text(files, "projects/a.md") == "[up](../projects.md) [b](b/c.md) [home](../readme.md)\n")
        #expect(text(files, "projects/b/c.md") == "c")
        #expect(text(files, "archive/projects.md") == nil)
    }

    @Test func aTakenNameForTheNoteOrItsFolderMovesNothing() throws {
        let (temporary, files) = try folder([
            "beans.md": "b", "beans/photo.png": "png", "one/Beans/x.md": "", "two/BEANS.md": "",
        ])
        defer { temporary.remove() }
        #expect(throws: NoteMove.Problem.exists("beans")) { try NoteMove.plan(moving: "beans.md", to: "one", files: files) }
        #expect(throws: NoteMove.Problem.exists("beans.md")) { try NoteMove.plan(moving: "beans.md", to: "two", files: files) }
        #expect(text(files, "beans.md") == "b")
        #expect(text(files, "beans/photo.png") == "png")
    }

    @Test func aNoteCannotMoveIntoItsOwnFolder() throws {
        #expect(NoteMove.problem(moving: "garden/beans.md", to: "garden/beans") == .intoItself)
        #expect(NoteMove.problem(moving: "garden/beans.md", to: "garden/beans/old") == .intoItself)
        #expect(NoteMove.problem(moving: "garden/beans.md", to: "garden/beanstalk") == nil)
        #expect(NoteMove.problem(moving: "beans.md", to: "beans") == .intoItself)
        let folders = ["", "beans", "beans/old", "garden"]
        let kept = NoteMove.destinations(moving: "beans.md", among: folders)
        #expect(kept == ["garden"])
        let (temporary, files) = try folder(["beans.md": "![p](beans/photo.png)\n", "beans/photo.png": "png"])
        defer { temporary.remove() }
        #expect(throws: NoteMove.Problem.intoItself) { try NoteMove.plan(moving: "beans.md", to: "beans", files: files) }
    }

    @Test func onlyAFolderWithTheExactNameMoves() throws {
        let (temporary, files) = try folder(["beans.md": "b", "Beans/x.md": "", "peas.md": "p", "peas": "", "c/k.md": ""])
        defer { temporary.remove() }
        let beans = try NoteMove.plan(moving: "beans.md", to: "c", files: files)
        #expect(beans.move.items.count == 1)
        let peas = try NoteMove.plan(moving: "peas.md", to: "c", files: files)
        #expect(peas.move.items.count == 1)
    }

    @Test func aFolderTakesItsNoteAlong() throws {
        let (temporary, files) = try folder([
            "readme.md": "[p](projects.md) [a](projects/a.md)\n",
            "projects.md": "[a](projects/a.md) [home](readme.md)\n",
            "projects/a.md": "[up](../projects.md) [b](b/c.md) [home](../readme.md)\n",
            "projects/b/c.md": "c",
            "archive/keep.md": "",
        ])
        defer { temporary.remove() }
        let plan = try NoteMove.plan(moving: "projects", to: "archive", files: files)
        let paths = plan.move.items.map(\.newPath)
        #expect(paths == ["archive/projects", "archive/projects.md"])
        let record = try plan.run(
            rewriting: ["readme.md", "projects.md", "projects/a.md", "projects/b/c.md"], files: files)
        #expect(text(files, "readme.md") == "[p](archive/projects.md) [a](archive/projects/a.md)\n")
        #expect(text(files, "archive/projects.md") == "[a](projects/a.md) [home](../readme.md)\n")
        #expect(text(files, "archive/projects/a.md") == "[up](../projects.md) [b](b/c.md) [home](../../readme.md)\n")
        #expect(text(files, "archive/projects/b/c.md") == "c")
        #expect(text(files, "projects.md") == nil)
        #expect(text(files, "projects/a.md") == nil)

        let skipped = try record.undo(files: files)
        #expect(skipped == 0)
        #expect(text(files, "readme.md") == "[p](projects.md) [a](projects/a.md)\n")
        #expect(text(files, "projects.md") == "[a](projects/a.md) [home](readme.md)\n")
        #expect(text(files, "projects/a.md") == "[up](../projects.md) [b](b/c.md) [home](../readme.md)\n")
        #expect(text(files, "archive/projects.md") == nil)
        #expect(text(files, "archive/projects/a.md") == nil)

        let again = try record.redo(files: files)
        #expect(again == 0)
        #expect(text(files, "readme.md") == "[p](archive/projects.md) [a](archive/projects/a.md)\n")
        #expect(text(files, "archive/projects.md") == "[a](projects/a.md) [home](../readme.md)\n")
    }

    @Test func aTakenNameForTheFolderOrItsNoteMovesNothing() throws {
        let (temporary, files) = try folder([
            "beans.md": "b", "beans/photo.png": "png", "one/BEANS.md": "", "two/Beans/x.md": "",
        ])
        defer { temporary.remove() }
        #expect(throws: NoteMove.Problem.exists("beans.md")) { try NoteMove.plan(moving: "beans", to: "one", files: files) }
        #expect(throws: NoteMove.Problem.exists("beans")) { try NoteMove.plan(moving: "beans", to: "two", files: files) }
        #expect(throws: NoteMove.Problem.intoItself) { try NoteMove.plan(moving: "beans", to: "beans", files: files) }
        #expect(text(files, "beans.md") == "b")
        #expect(text(files, "beans/photo.png") == "png")
    }

    @Test func onlyANoteWithTheExactNameMovesWithAFolder() throws {
        let (temporary, files) = try folder([
            "beans/x.md": "", "Beans.md": "", "beans.txt": "", "peas/x.md": "", "peas.md/y.md": "",
            "corn/x.md": "", ".corn.md": "", "c/k.md": "",
        ])
        defer { temporary.remove() }
        for folder in ["beans", "peas", "corn"] {
            let plan = try NoteMove.plan(moving: folder, to: "c", files: files)
            let count = plan.move.items.count
            #expect(count == 1, "\(folder)")
        }
    }

    @Test func aFolderPrefersTheMdNoteNamedAfterIt() throws {
        let (temporary, files) = try folder(["beans/x.md": "", "beans.markdown": "", "beans.md": ""])
        defer { temporary.remove() }
        let note = try NoteMove.companionNote(of: "beans", files: files)
        #expect(note == "beans.md")
        let (other, otherFiles) = try folder(["garden/beans/x.md": "", "garden/beans.markdown": ""])
        defer { other.remove() }
        let only = try NoteMove.companionNote(of: "garden/beans", files: otherFiles)
        #expect(only == "garden/beans.markdown")
    }

    @Test func runRewritesLinkingNotesAndUndoAndRedoRestoreBytes() throws {
        let (temporary, files) = try folder([
            "readme.md": "See [beans](garden/beans.md).\n",
            "garden/beans.md": "[home](../readme.md) [peas](peas.md)\n",
            "garden/peas.md": "[beans](beans.md)\n",
            "archive/keep.md": "",
        ])
        defer { temporary.remove() }
        let plan = try NoteMove.plan(moving: "garden/beans.md", to: "archive", files: files)
        let record = try plan.run(rewriting: ["readme.md", "garden/peas.md", "garden/beans.md"], files: files)
        #expect(text(files, "readme.md") == "See [beans](archive/beans.md).\n")
        #expect(text(files, "garden/peas.md") == "[beans](../archive/beans.md)\n")
        #expect(text(files, "archive/beans.md") == "[home](../readme.md) [peas](../garden/peas.md)\n")
        #expect(record.rewrites.count == 3)
        #expect(record.failed == 0)

        let skipped = try record.undo(files: files)
        #expect(skipped == 0)
        #expect(text(files, "readme.md") == "See [beans](garden/beans.md).\n")
        #expect(text(files, "garden/beans.md") == "[home](../readme.md) [peas](peas.md)\n")
        #expect(text(files, "archive/beans.md") == nil)

        let again = try record.redo(files: files)
        #expect(again == 0)
        #expect(text(files, "archive/beans.md") == "[home](../readme.md) [peas](../garden/peas.md)\n")
        #expect(text(files, "garden/peas.md") == "[beans](../archive/beans.md)\n")
    }

    @Test func undoLeavesANoteChangedSince() throws {
        let (temporary, files) = try folder(["readme.md": "[b](b/x.md)\n", "b/x.md": "x", "c/keep.md": ""])
        defer { temporary.remove() }
        let record = try NoteMove.plan(moving: "b", to: "c", files: files).run(rewriting: ["readme.md"], files: files)
        #expect(text(files, "readme.md") == "[b](c/b/x.md)\n")
        try files.write(Data("[b](c/b/x.md) more\n".utf8), to: "readme.md")
        let skipped = try record.undo(files: files)
        #expect(skipped == 1)
        #expect(text(files, "readme.md") == "[b](c/b/x.md) more\n")
        #expect(text(files, "b/x.md") == "x")
    }

    @Test func moveRefusesSymbolicLinksAndATakenName() throws {
        let (temporary, files) = try folder(["a.md": "a", "b/a.md": "b", "real/x.md": ""])
        defer { temporary.remove() }
        try FileManager.default.createSymbolicLink(
            at: temporary.url.appendingPathComponent("link"), withDestinationURL: temporary.url.appendingPathComponent("real"))
        #expect(throws: RepositoryFileError.alreadyExists) { try files.move("a.md", to: "b/a.md") }
        #expect(throws: (any Error).self) { try files.move("a.md", to: "link/a.md") }
        #expect(throws: (any Error).self) { try files.move("b", to: "b/c/b") }
        try files.move("a.md", to: "real/a.md")
        #expect(text(files, "real/a.md") == "a")
    }
}
