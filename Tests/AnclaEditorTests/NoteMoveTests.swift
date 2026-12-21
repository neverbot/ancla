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

    @Test func aNoteRenamesItsFolderAlong() throws {
        let readme = "[b](garden/beans.md) [p](garden/beans/photo.png) [d](garden/beans/)\n"
        let note = "[p](beans/photo.png) [n](./beans/notes.md) [home](../readme.md)\n"
        let inside = "[up](../beans.md) [p](photo.png)\n"
        let (temporary, files) = try folder([
            "readme.md": readme, "garden/beans.md": note, "garden/beans/notes.md": inside,
            "garden/beans/photo.png": "png",
        ])
        defer { temporary.remove() }
        let plan = try NoteMove.plan(renaming: "garden/beans.md", to: "peas.md", files: files)
        let paths = plan.move.items.map(\.newPath)
        #expect(paths == ["garden/peas.md", "garden/peas"])
        let record = try plan.run(
            rewriting: ["readme.md", "garden/beans.md", "garden/beans/notes.md"], files: files)
        #expect(text(files, "readme.md") == "[b](garden/peas.md) [p](garden/peas/photo.png) [d](garden/peas/)\n")
        #expect(text(files, "garden/peas.md") == "[p](peas/photo.png) [n](./peas/notes.md) [home](../readme.md)\n")
        #expect(text(files, "garden/peas/notes.md") == "[up](../peas.md) [p](photo.png)\n")
        #expect(text(files, "garden/peas/photo.png") == "png")
        #expect(text(files, "garden/beans.md") == nil)

        let skipped = try record.undo(files: files)
        #expect(skipped == 0)
        #expect(text(files, "readme.md") == readme)
        #expect(text(files, "garden/beans.md") == note)
        #expect(text(files, "garden/beans/notes.md") == inside)
        #expect(text(files, "garden/peas.md") == nil)

        let again = try record.redo(files: files)
        #expect(again == 0)
        #expect(text(files, "garden/peas/notes.md") == "[up](../peas.md) [p](photo.png)\n")
    }

    @Test func aFolderRenamesItsNoteAlongKeepingItsExtension() throws {
        let (temporary, files) = try folder([
            "beans.markdown": "[x](beans/x.md)\n", "beans/x.md": "[up](../beans.markdown)\n",
        ])
        defer { temporary.remove() }
        let plan = try NoteMove.plan(renaming: "beans", to: "peas", files: files)
        let paths = plan.move.items.map(\.newPath)
        #expect(paths == ["peas", "peas.markdown"])
        _ = try plan.run(rewriting: ["beans.markdown", "beans/x.md"], files: files)
        #expect(text(files, "peas.markdown") == "[x](peas/x.md)\n")
        #expect(text(files, "peas/x.md") == "[up](../peas.markdown)\n")
    }

    @Test func aLoneItemRenamesAlone() throws {
        let (temporary, files) = try folder(["beans.md": "", "Beans/x.md": "", "peas/x.md": ""])
        defer { temporary.remove() }
        let note = try NoteMove.plan(renaming: "beans.md", to: "corn.md", files: files)
        let folder = try NoteMove.plan(renaming: "peas", to: "corn", files: files)
        let noteCount = note.move.items.count
        let folderCount = folder.move.items.count
        #expect(noteCount == 1)
        #expect(folderCount == 1)
    }

    @Test func aTakenOrUnusableNameForEitherRenamesNothing() throws {
        let (temporary, files) = try folder([
            "beans.md": "b", "beans/x.md": "x", "PEAS/y.md": "", "corn.md": "",
            "rye.markdown": "", "rye/w.md": "",
        ])
        defer { temporary.remove() }
        #expect(throws: NoteMove.Problem.exists("peas")) {
            try NoteMove.plan(renaming: "beans.md", to: "peas.md", files: files)
        }
        #expect(throws: NoteMove.Problem.exists("corn.md")) {
            try NoteMove.plan(renaming: "beans", to: "corn", files: files)
        }
        let long = String(repeating: "a", count: 250)
        #expect(throws: ItemName.Problem.tooLong) { try NoteMove.plan(renaming: "rye", to: long, files: files) }
        #expect(text(files, "beans.md") == "b")
        #expect(text(files, "beans/x.md") == "x")
    }

    @Test func aPairTakesANewLetterCase() throws {
        let (temporary, files) = try folder(["beans.md": "[x](beans/x.md)\n", "beans/x.md": "x"])
        defer { temporary.remove() }
        let plan = try NoteMove.plan(renaming: "beans.md", to: "Beans.md", files: files)
        let record = try plan.run(rewriting: ["beans.md"], files: files)
        let renamed = Set(try files.names(in: ""))
        #expect(renamed == ["Beans.md", "Beans"])
        #expect(text(files, "Beans.md") == "[x](Beans/x.md)\n")
        _ = try record.undo(files: files)
        let back = Set(try files.names(in: ""))
        #expect(back == ["beans.md", "beans"])
        #expect(text(files, "beans.md") == "[x](beans/x.md)\n")
    }

    @Test func aLoneNoteRenameIsUndoneAndRedone() throws {
        let readme = "[a](guides/setup.md#install) [b](<./guides/setup.md>) [c](/guides/setup.md?x=1)\n"
        let setup = "[self](setup.md#top) [tips](tips.md)\n"
        let tips = "[back](../guides/setup.md) [s](setup.md)\n"
        let (temporary, files) = try folder(["readme.md": readme, "guides/setup.md": setup, "guides/tips.md": tips])
        defer { temporary.remove() }
        let plan = try NoteMove.plan(renaming: "guides/setup.md", to: "planting notes.md", files: files)
        let count = plan.move.items.count
        #expect(count == 1)
        let record = try plan.run(rewriting: ["readme.md", "guides/setup.md", "guides/tips.md"], files: files)
        let renamedReadme = "[a](guides/planting%20notes.md#install) [b](<./guides/planting notes.md>) "
            + "[c](/guides/planting%20notes.md?x=1)\n"
        #expect(text(files, "readme.md") == renamedReadme)
        #expect(text(files, "guides/planting notes.md") == "[self](planting%20notes.md#top) [tips](tips.md)\n")
        #expect(text(files, "guides/tips.md") == "[back](../guides/planting%20notes.md) [s](planting%20notes.md)\n")
        #expect(text(files, "guides/setup.md") == nil)

        let skipped = try record.undo(files: files)
        #expect(skipped == 0)
        #expect(text(files, "readme.md") == readme)
        #expect(text(files, "guides/setup.md") == setup)
        #expect(text(files, "guides/tips.md") == tips)
        #expect(text(files, "guides/planting notes.md") == nil)

        let again = try record.redo(files: files)
        #expect(again == 0)
        #expect(text(files, "readme.md") == renamedReadme)
    }

    @Test func aLoneFolderRenameRewritesLinksNamingItFromInside() throws {
        let readme = "[s](guides/setup.md) [g](guides/)\n"
        let setup = "[t](tips.md) [named](../guides/tips.md) [home](../readme.md)\n"
        let (temporary, files) = try folder(["readme.md": readme, "guides/setup.md": setup, "guides/tips.md": ""])
        defer { temporary.remove() }
        let plan = try NoteMove.plan(renaming: "guides", to: "manuals", files: files)
        let record = try plan.run(rewriting: ["readme.md", "guides/setup.md", "guides/tips.md"], files: files)
        #expect(text(files, "readme.md") == "[s](manuals/setup.md) [g](manuals/)\n")
        #expect(text(files, "manuals/setup.md") == "[t](tips.md) [named](../manuals/tips.md) [home](../readme.md)\n")
        _ = try record.undo(files: files)
        #expect(text(files, "readme.md") == readme)
        #expect(text(files, "guides/setup.md") == setup)
    }

    @Test func aRenamedReadmeKeepsFolderLinksOpeningIt() throws {
        let readme = "[g](guides/) [h](guides#top) [r](guides/readme.md)\n"
        let (temporary, files) = try folder(["readme.md": readme, "guides/readme.md": "", "guides/x.md": ""])
        defer { temporary.remove() }
        let plan = try NoteMove.plan(renaming: "guides/readme.md", to: "intro.md", readmeOf: "guides", files: files)
        _ = try plan.run(rewriting: ["readme.md"], files: files)
        #expect(text(files, "readme.md") == "[g](guides/intro.md) [h](guides/intro.md#top) [r](guides/intro.md)\n")
    }

    @Test func newNamesNeverMakeAPair() throws {
        let (temporary, files) = try folder([
            "Untitled/x.md": "", "untitled 2.md": "", "untitled folder.md": "", "untitled folder 2/y.md": "",
            "untitled folder 3.txt": "",
        ])
        defer { temporary.remove() }
        let note = try NoteMove.newNoteName("Untitled", in: "", files: files)
        #expect(note == "Untitled 3.md")
        let folder = try NoteMove.newFolderName("untitled folder", in: "", files: files)
        #expect(folder == "untitled folder 3")
        let plain = try NoteMove.newNoteName("Untitled", in: "Untitled", files: files)
        #expect(plain == "Untitled.md")
    }
}
