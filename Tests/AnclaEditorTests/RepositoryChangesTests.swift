import AnclaCore
import AnclaEditor
import Foundation
import Testing

@Suite struct RepositoryChangesTests {
    private func folder(_ files: [String: String] = ["a/note.md": "# Note\n", "top.md": "top\n"]) throws
        -> (TemporaryFolder, RepositoryFiles)
    {
        let folder = try TemporaryFolder(files: files)
        return (folder, RepositoryFiles(root: folder.url))
    }

    private func exists(_ folder: TemporaryFolder, _ path: String) -> Bool {
        FileManager.default.fileExists(atPath: folder.url.appendingPathComponent(path).path)
    }

    @Test func renamesAFileAndAFolder() throws {
        let (temporary, files) = try folder()
        defer { temporary.remove() }
        try files.rename("a/note.md", to: "renamed.md")
        let renamed = try files.read("a/renamed.md")
        #expect(renamed == Data("# Note\n".utf8))
        try files.rename("a", to: "b")
        let moved = exists(temporary, "b/renamed.md")
        #expect(moved)
    }

    @Test func renameRefusesATakenName() throws {
        let (temporary, files) = try folder(["x.md": "x", "y.md": "y"])
        defer { temporary.remove() }
        #expect(throws: RepositoryFileError.alreadyExists) { try files.rename("x.md", to: "y.md") }
        let kept = try files.read("y.md")
        #expect(kept == Data("y".utf8))
    }

    @Test func renameChangesLetterCaseOnly() throws {
        let (temporary, files) = try folder(["note.md": "n"])
        defer { temporary.remove() }
        try files.rename("note.md", to: "Note.md")
        let names = try files.names(in: "")
        #expect(names.contains("Note.md"))
    }

    @Test func refusesSymbolicLinks() throws {
        let (temporary, files) = try folder(["real/x.md": "x"])
        defer { temporary.remove() }
        try FileManager.default.createSymbolicLink(
            at: temporary.url.appendingPathComponent("link"), withDestinationURL: temporary.url.appendingPathComponent("real"))
        try FileManager.default.createSymbolicLink(
            at: temporary.url.appendingPathComponent("file.md"),
            withDestinationURL: temporary.url.appendingPathComponent("real/x.md"))
        #expect(throws: RepositoryFileError.notARegularFile) { try files.rename("link", to: "other") }
        #expect(throws: RepositoryFileError.notARegularFile) { try files.rename("link/x.md", to: "y.md") }
        #expect(throws: RepositoryFileError.notARegularFile) { try files.create(Data(), at: "link/new.md") }
        #expect(throws: RepositoryFileError.notARegularFile) { try files.createFolder("link/new") }
        #expect(throws: RepositoryFileError.notARegularFile) { try files.copyFile("file.md", to: "copy.md") }
        var discarded: [URL] = []
        #expect(throws: RepositoryFileError.notARegularFile) { try files.trash("link", using: { discarded.append($0) }) }
        #expect(throws: RepositoryFileError.notARegularFile) {
            try files.trash("link/x.md", using: { discarded.append($0) })
        }
        #expect(discarded.isEmpty)
    }

    @Test func refusesPathsOutsideTheFolderAndGit() throws {
        let (temporary, files) = try folder()
        defer { temporary.remove() }
        #expect(throws: RepositoryFileError.invalidPath) { try files.rename("../x", to: "y") }
        #expect(throws: RepositoryFileError.invalidPath) { try files.rename("top.md", to: "a/b.md") }
        #expect(throws: RepositoryFileError.invalidPath) { try files.rename("top.md", to: "..") }
        #expect(throws: RepositoryFileError.gitMetadata) { try files.createFolder(".git") }
        #expect(throws: RepositoryFileError.gitMetadata) { try files.create(Data(), at: ".GIT/x") }
    }

    @Test func createsFilesAndFoldersOnlyUnderNewNames() throws {
        let (temporary, files) = try folder()
        defer { temporary.remove() }
        try files.create(Data("new".utf8), at: "a/new.md")
        let created = try files.read("a/new.md")
        #expect(created == Data("new".utf8))
        #expect(throws: RepositoryFileError.alreadyExists) { try files.create(Data("again".utf8), at: "a/new.md") }
        let kept = try files.read("a/new.md")
        #expect(kept == Data("new".utf8))
        try files.createFolder("a/inner")
        let kind = try files.kind(of: "a/inner")
        #expect(kind == .folder)
        #expect(throws: RepositoryFileError.alreadyExists) { try files.createFolder("a/inner") }
        let names = try files.names(in: "a").sorted()
        #expect(names == ["inner", "new.md", "note.md"])
    }

    @Test func copiesAFile() throws {
        let (temporary, files) = try folder()
        defer { temporary.remove() }
        try files.copyFile("a/note.md", to: "a/note copy.md")
        let copy = try files.read("a/note copy.md")
        #expect(copy == Data("# Note\n".utf8))
    }

    @Test func trashHandsOverTheItem() throws {
        let (temporary, files) = try folder()
        defer { temporary.remove() }
        var discarded: [URL] = []
        try files.trash("a", using: { discarded.append($0) })
        let paths = discarded.map(\.lastPathComponent)
        #expect(paths == ["a"])
        #expect(throws: RepositoryFileError.system(ENOENT)) { try files.trash("missing.md", using: { _ in }) }
    }

    @Test func noteNames() {
        #expect(ItemName.note(" plan ") == "plan.md")
        #expect(ItemName.note("plan.MD") == "plan.MD")
        #expect(ItemName.note("plan.markdown") == "plan.markdown")
        #expect(ItemName.note("v1.2") == "v1.2.md")
        #expect(ItemName.note("plan", fileExtension: "markdown") == "plan.markdown")
        #expect(ItemName.folder(" docs ") == "docs")
    }

    @Test func nameProblems() {
        let siblings = ["plan.md", "Docs"]
        #expect(ItemName.problem("", siblings: siblings) == .empty)
        #expect(ItemName.problem("a/b.md", siblings: siblings) == .forbiddenCharacter)
        #expect(ItemName.problem("a:b.md", siblings: siblings) == .forbiddenCharacter)
        #expect(ItemName.problem(".hidden.md", siblings: siblings) == .startsWithDot)
        #expect(ItemName.problem(String(repeating: "x", count: 256), siblings: siblings) == .tooLong)
        #expect(ItemName.problem("PLAN.md", siblings: siblings) == .exists)
        #expect(ItemName.problem("docs", siblings: siblings) == .exists)
        #expect(ItemName.problem("Plan.md", siblings: siblings, current: "plan.md") == nil)
        #expect(ItemName.problem("other.md", siblings: siblings) == nil)
    }

    @Test func uniqueNames() {
        #expect(ItemName.unique("Untitled", fileExtension: "md", among: ["a.md"]) == "Untitled.md")
        #expect(ItemName.unique("Untitled", fileExtension: "md", among: ["untitled.md", "Untitled 2.md"]) == "Untitled 3.md")
        #expect(ItemName.unique("untitled folder", among: ["untitled folder"]) == "untitled folder 2")
        let avoided = ItemName.unique("Untitled", fileExtension: "md", among: ["untitled"], avoidingStems: ["untitled"])
        #expect(avoided == "Untitled 2.md")
        let folder = ItemName.unique("new", among: ["new.md"], avoidingStems: ["New", "new 2"])
        #expect(folder == "new 3")
    }

    @Test func copyNames() {
        #expect(ItemName.copy(of: "plan.md", word: "copy", among: ["plan.md"]) == "plan copy.md")
        #expect(ItemName.copy(of: "plan.md", word: "copy", among: ["plan.md", "plan copy.md"]) == "plan copy 2.md")
        #expect(ItemName.copy(of: "plan copy.md", word: "copy", among: ["plan copy.md"]) == "plan copy 2.md")
        #expect(ItemName.copy(of: "plan copy 2.md", word: "copy", among: ["plan copy 2.md"]) == "plan copy 3.md")
        #expect(ItemName.copy(of: "plan.md", word: "copia", among: []) == "plan copia.md")
    }
}
