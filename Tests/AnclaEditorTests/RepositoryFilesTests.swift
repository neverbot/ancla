import Darwin
import Foundation
import Testing
@testable import AnclaEditor

@Suite struct RepositoryFilesTests {
    @Test func writesAndReadsBack() throws {
        let folder = try TemporaryFolder(files: ["a/note.md": "old"])
        defer { folder.remove() }
        let files = RepositoryFiles(root: folder.url)
        try files.write(Data("new\r\n".utf8), to: "a/note.md")
        let back = try files.read("a/note.md")
        #expect(back == Data("new\r\n".utf8))
    }

    @Test func readsAnEmptyFile() throws {
        let folder = try TemporaryFolder(files: ["empty.md": ""])
        defer { folder.remove() }
        let back = try RepositoryFiles(root: folder.url).read("empty.md")
        #expect(back == Data())
    }

    @Test func keepsPermissions() throws {
        let folder = try TemporaryFolder(files: ["note.md": "x", "script.md": "x"])
        defer { folder.remove() }
        let note = folder.url.appendingPathComponent("note.md")
        let script = folder.url.appendingPathComponent("script.md")
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: note.path)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: script.path)
        let files = RepositoryFiles(root: folder.url)
        try files.write(Data("y".utf8), to: "note.md")
        try files.write(Data("y".utf8), to: "script.md")
        let noteMode = try FileManager.default.attributesOfItem(atPath: note.path)[.posixPermissions] as? Int
        let scriptMode = try FileManager.default.attributesOfItem(atPath: script.path)[.posixPermissions] as? Int
        #expect(noteMode == 0o600)
        #expect(scriptMode == 0o755)
    }

    @Test func writesAFileThatIsNotReadable() throws {
        let folder = try TemporaryFolder(files: ["note.md": "x"])
        defer { folder.remove() }
        let url = folder.url.appendingPathComponent("note.md")
        try FileManager.default.setAttributes([.posixPermissions: 0o200], ofItemAtPath: url.path)
        try RepositoryFiles(root: folder.url).write(Data("y".utf8), to: "note.md")
        let mode = try FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? Int
        #expect(mode == 0o200)
    }

    @Test func refusesASymbolicLinkAsTheFile() throws {
        let folder = try TemporaryFolder(files: ["real.md": "x"])
        defer { folder.remove() }
        let link = folder.url.appendingPathComponent("link.md")
        try FileManager.default.createSymbolicLink(atPath: link.path, withDestinationPath: "real.md")
        let files = RepositoryFiles(root: folder.url)
        #expect(throws: RepositoryFileError.notARegularFile) { try files.read("link.md") }
        #expect(throws: RepositoryFileError.notARegularFile) { try files.write(Data(), to: "link.md") }
        let untouched = try String(contentsOf: folder.url.appendingPathComponent("real.md"), encoding: .utf8)
        #expect(untouched == "x")
        let destination = try FileManager.default.destinationOfSymbolicLink(atPath: link.path)
        #expect(destination == "real.md")
    }

    @Test func refusesASymbolicLinkThatLeavesTheFolder() throws {
        let outside = try TemporaryFolder(files: ["secret.md": "outside"])
        defer { outside.remove() }
        let folder = try TemporaryFolder(files: [:])
        defer { folder.remove() }
        let target = outside.url.appendingPathComponent("secret.md").path
        try FileManager.default.createSymbolicLink(
            atPath: folder.url.appendingPathComponent("note.md").path, withDestinationPath: target)
        try FileManager.default.createSymbolicLink(
            atPath: folder.url.appendingPathComponent("away").path, withDestinationPath: outside.url.path)
        let files = RepositoryFiles(root: folder.url)
        #expect(throws: RepositoryFileError.notARegularFile) { try files.read("note.md") }
        #expect(throws: RepositoryFileError.notARegularFile) { try files.write(Data("y".utf8), to: "note.md") }
        #expect(throws: RepositoryFileError.notARegularFile) { try files.read("away/secret.md") }
        #expect(throws: RepositoryFileError.notARegularFile) { try files.write(Data("y".utf8), to: "away/secret.md") }
        #expect(throws: RepositoryFileError.notARegularFile) { try files.write(Data("y".utf8), to: "away/new.md") }
        let untouched = try String(contentsOfFile: target, encoding: .utf8)
        #expect(untouched == "outside")
        let names = try FileManager.default.contentsOfDirectory(atPath: outside.url.path)
        #expect(names == ["secret.md"])
    }

    @Test func refusesASymbolicLinkOnTheWay() throws {
        let folder = try TemporaryFolder(files: ["real/note.md": "x"])
        defer { folder.remove() }
        try FileManager.default.createSymbolicLink(
            atPath: folder.url.appendingPathComponent("link").path, withDestinationPath: "real")
        let files = RepositoryFiles(root: folder.url)
        #expect(throws: RepositoryFileError.notARegularFile) { try files.write(Data("y".utf8), to: "link/note.md") }
        #expect(throws: RepositoryFileError.notARegularFile) { try files.read("link/note.md") }
        let untouched = try String(contentsOf: folder.url.appendingPathComponent("real/note.md"), encoding: .utf8)
        #expect(untouched == "x")
    }

    @Test func refusesASymbolicLinkDeeperOnTheWay() throws {
        let folder = try TemporaryFolder(files: ["a/real/note.md": "x"])
        defer { folder.remove() }
        try FileManager.default.createSymbolicLink(
            atPath: folder.url.appendingPathComponent("a/link").path, withDestinationPath: "real")
        let files = RepositoryFiles(root: folder.url)
        #expect(throws: RepositoryFileError.notARegularFile) { try files.read("a/link/note.md") }
        #expect(throws: RepositoryFileError.notARegularFile) { try files.write(Data("y".utf8), to: "a/link/note.md") }
    }

    @Test func refusesAFileOnTheWay() throws {
        let folder = try TemporaryFolder(files: ["a.md": "x"])
        defer { folder.remove() }
        let files = RepositoryFiles(root: folder.url)
        #expect(throws: RepositoryFileError.notARegularFile) { try files.read("a.md/b.md") }
        #expect(throws: RepositoryFileError.notARegularFile) { try files.write(Data("y".utf8), to: "a.md/b.md") }
    }

    @Test func refusesPathsThatLeaveTheFolder() throws {
        let folder = try TemporaryFolder(files: [:])
        defer { folder.remove() }
        let files = RepositoryFiles(root: folder.url)
        for path in ["../x.md", "a/../../x.md", "/etc/hosts", "", "a//b.md", "./x.md", "a/", "..", "x\0.md"] {
            #expect(throws: RepositoryFileError.invalidPath) { try files.read(path) }
            #expect(throws: RepositoryFileError.invalidPath) { try files.write(Data("y".utf8), to: path) }
        }
    }

    @Test func refusesTheGitFolderInAnyCase() throws {
        let folder = try TemporaryFolder(files: [".git/config": "x", "a/.git/HEAD": "x", "sub/.gitignore": "x"])
        defer { folder.remove() }
        let files = RepositoryFiles(root: folder.url)
        for path in [".git/config", ".GIT/config", ".Git/hooks/pre-commit", "a/.git/HEAD", "a/.gIt/new", ".git"] {
            #expect(throws: RepositoryFileError.gitMetadata) { try files.read(path) }
            #expect(throws: RepositoryFileError.gitMetadata) { try files.write(Data("y".utf8), to: path) }
        }
        let config = try String(contentsOf: folder.url.appendingPathComponent(".git/config"), encoding: .utf8)
        #expect(config == "x")
        let hooks = FileManager.default.fileExists(atPath: folder.url.appendingPathComponent(".git/hooks").path)
        #expect(hooks == false)
        let names = try FileManager.default.contentsOfDirectory(atPath: folder.url.appendingPathComponent(".git").path)
        #expect(names == ["config"])
    }

    @Test func allowsNamesThatOnlyStartWithGit() throws {
        let folder = try TemporaryFolder(files: ["sub/.gitignore": "x"])
        defer { folder.remove() }
        let files = RepositoryFiles(root: folder.url)
        try files.write(Data("y".utf8), to: "sub/.gitignore")
        try files.write(Data("z".utf8), to: ".github.md")
        let back = try files.read("sub/.gitignore")
        #expect(back == Data("y".utf8))
    }

    @Test func refusesFoldersFifosAndLargeFiles() throws {
        let folder = try TemporaryFolder(files: ["dir/x.md": "x", "big.md": String(repeating: "a", count: 100)])
        defer { folder.remove() }
        let made = mkfifo(folder.url.appendingPathComponent("pipe.md").path, 0o644)
        #expect(made == 0)
        let files = RepositoryFiles(root: folder.url)
        #expect(throws: RepositoryFileError.notARegularFile) { try files.read("dir") }
        #expect(throws: RepositoryFileError.notARegularFile) { try files.read("pipe.md") }
        #expect(throws: RepositoryFileError.notARegularFile) { try files.write(Data("y".utf8), to: "dir") }
        #expect(throws: RepositoryFileError.notARegularFile) { try files.write(Data("y".utf8), to: "pipe.md") }
        #expect(throws: RepositoryFileError.tooLarge) { try files.read("big.md", maxSize: 10) }
        let exact = try files.read("big.md", maxSize: 100)
        #expect(exact.count == 100)
    }

    @Test func reportsAMissingFile() throws {
        let folder = try TemporaryFolder(files: [:])
        defer { folder.remove() }
        let files = RepositoryFiles(root: folder.url)
        #expect(throws: RepositoryFileError.system(ENOENT)) { try files.read("missing.md") }
        #expect(throws: RepositoryFileError.system(ENOENT)) { try files.write(Data("y".utf8), to: "missing/new.md") }
    }

    @Test func leavesNoTemporaryFileBehind() throws {
        let folder = try TemporaryFolder(files: ["note.md": "x"])
        defer { folder.remove() }
        try RepositoryFiles(root: folder.url).write(Data("y".utf8), to: "note.md")
        let names = try FileManager.default.contentsOfDirectory(atPath: folder.url.path)
        #expect(names == ["note.md"])
    }

    @Test func createsANewFileWithDefaultPermissions() throws {
        let folder = try TemporaryFolder(files: [:])
        defer { folder.remove() }
        try RepositoryFiles(root: folder.url).write(Data("z".utf8), to: "new.md")
        let mode = try FileManager.default.attributesOfItem(
            atPath: folder.url.appendingPathComponent("new.md").path)[.posixPermissions] as? Int
        #expect(mode == 0o644)
    }

    @Test func writesANoteWithAVeryLongName() throws {
        let folder = try TemporaryFolder(files: [:])
        defer { folder.remove() }
        let name = String(repeating: "é", count: 124) + ".md"
        let files = RepositoryFiles(root: folder.url)
        try files.write(Data("z".utf8), to: name)
        let back = try files.read(name)
        #expect(back == Data("z".utf8))
    }

    @Test func readsTheModificationDate() throws {
        let folder = try TemporaryFolder(files: ["img/a.png": "x"])
        defer { folder.remove() }
        let url = folder.url.appendingPathComponent("img/a.png")
        let date = Date(timeIntervalSince1970: 1_700_000_000)
        try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: url.path)
        let read = try RepositoryFiles(root: folder.url).modificationDate("img/a.png")
        #expect(read == date)
    }

    @Test func refusesTheModificationDateOfASymbolicLink() throws {
        let folder = try TemporaryFolder(files: ["real/a.png": "x"])
        defer { folder.remove() }
        try FileManager.default.createSymbolicLink(
            atPath: folder.url.appendingPathComponent("link.png").path, withDestinationPath: "real/a.png")
        try FileManager.default.createSymbolicLink(
            atPath: folder.url.appendingPathComponent("away").path, withDestinationPath: "real")
        let files = RepositoryFiles(root: folder.url)
        #expect(throws: RepositoryFileError.notARegularFile) { try files.modificationDate("link.png") }
        #expect(throws: RepositoryFileError.notARegularFile) { try files.modificationDate("away/a.png") }
        #expect(throws: RepositoryFileError.notARegularFile) { try files.modificationDate("real") }
    }
}

@Suite struct RepositoryFilesExecutableTests {
    @Test func tellsExecutableFiles() throws {
        let folder = try TemporaryFolder(files: ["tool": "x", "doc.txt": "x"])
        defer { folder.remove() }
        try FileManager.default.setAttributes(
            [.posixPermissions: 0o744], ofItemAtPath: folder.url.appendingPathComponent("tool").path)
        try FileManager.default.setAttributes(
            [.posixPermissions: 0o644], ofItemAtPath: folder.url.appendingPathComponent("doc.txt").path)
        let files = RepositoryFiles(root: folder.url)
        let tool = try files.isExecutable("tool")
        let doc = try files.isExecutable("doc.txt")
        #expect(tool)
        #expect(!doc)
    }

    @Test func refusesLinksAndFolders() throws {
        let folder = try TemporaryFolder(files: ["doc.txt": "x", "sub/a.md": "x"])
        defer { folder.remove() }
        try FileManager.default.createSymbolicLink(
            atPath: folder.url.appendingPathComponent("link.txt").path, withDestinationPath: "doc.txt")
        let files = RepositoryFiles(root: folder.url)
        #expect(throws: RepositoryFileError.notARegularFile) { try files.isExecutable("link.txt") }
        #expect(throws: RepositoryFileError.notARegularFile) { try files.isExecutable("sub") }
    }
}
