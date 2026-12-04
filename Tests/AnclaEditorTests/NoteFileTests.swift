import AppKit
import Foundation
import Testing
@testable import AnclaEditor

@Suite struct NoteFileTests {
    static let unusual = "\u{FEFF}---\r\ntitle: x\r\n---\r\n# A  \r\n\rb\u{2028}c\u{2029}d e\u{301} 👩‍👩‍👧\t\n[[w]] <x> \\* "

    @Test func loadsUTF8AndItsLineEnding() throws {
        let folder = try TemporaryFolder(files: ["a.md": "# A\r\n\r\nline\r\n"])
        defer { folder.remove() }
        let note = try NoteFile.load("a.md", from: RepositoryFiles(root: folder.url))
        #expect(note.text == "# A\r\n\r\nline\r\n")
        #expect(note.lineEnding == .crlf)
        #expect(note.problem == nil)
        #expect(note.onDisk == Data("# A\r\n\r\nline\r\n".utf8))
    }

    @Test func refusesANoteThatIsTooLarge() throws {
        let folder = try TemporaryFolder(files: ["big.md": String(repeating: "a", count: 100)])
        defer { folder.remove() }
        let note = try NoteFile.load("big.md", from: RepositoryFiles(root: folder.url), maxSize: 10)
        #expect(note.problem == .tooLarge)
        #expect(note.text == "")
    }

    @Test func readsANoteInAnotherEncoding() {
        let note = NoteFile(onDisk: Data([0x63, 0x61, 0x66, 0xE9, 0x0A]))
        #expect(note.problem == .otherEncoding(.other(.windowsCP1252)))
        #expect(note.text == "café\n")
        #expect(note.lineEnding == .lf)
    }

    @Test func savingUnchangedTextLeavesTheFileUntouched() throws {
        let folder = try TemporaryFolder(files: ["a.md": Self.unusual])
        defer { folder.remove() }
        let files = RepositoryFiles(root: folder.url)
        let url = folder.url.appendingPathComponent("a.md")
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: 1_000_000)], ofItemAtPath: url.path)
        var note = try NoteFile.load("a.md", from: files)
        let written = try note.save(text: note.text, to: "a.md", in: files)
        #expect(written == nil)
        let date = try FileManager.default.attributesOfItem(atPath: url.path)[.modificationDate] as? Date
        #expect(date == Date(timeIntervalSince1970: 1_000_000))
    }

    @Test func savingChangedTextWritesExactlyIt() throws {
        let folder = try TemporaryFolder(files: ["a.md": "x\r\n"])
        defer { folder.remove() }
        let files = RepositoryFiles(root: folder.url)
        var note = try NoteFile.load("a.md", from: files)
        let written = try note.save(text: "x\r\ny\r\n", to: "a.md", in: files)
        let back = try files.read("a.md")
        #expect(written == Data("x\r\ny\r\n".utf8))
        #expect(back == Data("x\r\ny\r\n".utf8))
        let again = try note.save(text: "x\r\ny\r\n", to: "a.md", in: files)
        #expect(again == nil)
    }

    /// The editor shows the text in a TextKit 2 text view; what it gives back must be the file's bytes.
    @Test @MainActor func textKit2ViewGivesBackEveryByte() throws {
        let note = NoteFile(onDisk: Data(Self.unusual.utf8))
        let content = NSTextContentStorage()
        let layout = NSTextLayoutManager()
        let container = NSTextContainer(size: NSSize(width: 400, height: CGFloat.greatestFiniteMagnitude))
        layout.textContainer = container
        content.addTextLayoutManager(layout)
        let view = NSTextView(frame: NSRect(x: 0, y: 0, width: 400, height: 400), textContainer: container)
        view.isRichText = false
        view.string = note.text
        view.font = .monospacedSystemFont(ofSize: 16, weight: .regular)
        let bytes = NoteBytes.toWrite(text: view.string, onDisk: note.onDisk)
        let usesTextKit2 = view.textLayoutManager != nil
        #expect(bytes == nil)
        #expect(usesTextKit2)
    }
}

extension NoteFileTests {
    @Test func textFollowsTheLastSave() throws {
        let folder = try TemporaryFolder(files: ["a.md": "old\n"])
        defer { folder.remove() }
        let files = RepositoryFiles(root: folder.url)
        var note = try NoteFile.load("a.md", from: files)
        _ = try note.save(text: "new\n", to: "a.md", in: files)
        #expect(note.text == "new\n")
    }

    @Test func savesAgainstTheBytesLastSeenOnDisk() throws {
        let folder = try TemporaryFolder(files: ["a.md": "one\n"])
        defer { folder.remove() }
        let files = RepositoryFiles(root: folder.url)
        var note = try NoteFile.load("a.md", from: files)
        try files.write(Data("two\n".utf8), to: "a.md")
        note.fileChanged(to: Data("two\n".utf8))
        let written = try note.save(text: "one\n", to: "a.md", in: files)
        #expect(written == Data("one\n".utf8))
        #expect(try files.read("a.md") == Data("one\n".utf8))
    }

    @Test func writesUnchangedTextAgainAfterTheFileWasRemoved() throws {
        let folder = try TemporaryFolder(files: ["a.md": "one\n"])
        defer { folder.remove() }
        let files = RepositoryFiles(root: folder.url)
        var note = try NoteFile.load("a.md", from: files)
        try FileManager.default.removeItem(at: folder.url.appendingPathComponent("a.md"))
        note.fileChanged(to: nil)
        #expect(note.onDisk == Data("one\n".utf8))
        let written = try note.save(text: "one\n", to: "a.md", in: files)
        #expect(written == Data("one\n".utf8))
        #expect(try files.read("a.md") == Data("one\n".utf8))
        let again = try note.save(text: "one\n", to: "a.md", in: files)
        #expect(again == nil)
    }
}

extension NoteFileTests {
    static let macRoman = Data([0x61, 0x96, 0x6F, 0x0D, 0x0A, 0x8E, 0x0D, 0x0A])   // año, é, CRLF

    @Test func neverSavesANoteInAnotherEncoding() throws {
        let folder = try TemporaryFolder(files: [:])
        defer { folder.remove() }
        let files = RepositoryFiles(root: folder.url)
        try files.write(Self.macRoman, to: "a.md")
        var note = try NoteFile.load("a.md", from: files)
        let written = try note.save(text: "changed", to: "a.md", in: files)
        let back = try files.read("a.md")
        #expect(written == nil)
        #expect(back == Self.macRoman)
    }

    @Test func convertsANoteToUTF8() throws {
        let folder = try TemporaryFolder(files: [:])
        defer { folder.remove() }
        let files = RepositoryFiles(root: folder.url)
        try files.write(Self.macRoman, to: "a.md")
        let note = try NoteFile.load("a.md", from: files)
        let converted = try note.convertedToUTF8(at: "a.md", in: files)
        let back = try files.read("a.md")
        #expect(back == Data("año\r\né\r\n".utf8))
        #expect(converted.problem == nil)
        #expect(converted.onDisk == back)
        #expect(converted.lineEnding == .crlf)
    }

    @Test func refusesToConvertAFileChangedOnDisk() throws {
        let folder = try TemporaryFolder(files: [:])
        defer { folder.remove() }
        let files = RepositoryFiles(root: folder.url)
        try files.write(Self.macRoman, to: "a.md")
        let note = try NoteFile.load("a.md", from: files)
        try files.write(Data([0x62, 0xE9]), to: "a.md")
        #expect(throws: NoteFile.ChangedOnDisk(bytes: Data([0x62, 0xE9]))) {
            try note.convertedToUTF8(at: "a.md", in: files)
        }
        #expect(try files.read("a.md") == Data([0x62, 0xE9]))
    }

    @Test func refusesToConvertARemovedFile() throws {
        let folder = try TemporaryFolder(files: [:])
        defer { folder.remove() }
        let files = RepositoryFiles(root: folder.url)
        try files.write(Self.macRoman, to: "a.md")
        let note = try NoteFile.load("a.md", from: files)
        try FileManager.default.removeItem(at: folder.url.appendingPathComponent("a.md"))
        #expect(throws: NoteFile.ChangedOnDisk(bytes: nil)) {
            try note.convertedToUTF8(at: "a.md", in: files)
        }
        let back = FileManager.default.fileExists(atPath: folder.url.appendingPathComponent("a.md").path)
        #expect(!back)
    }

    @Test func bytesThatAreNotTextAreNeitherShownNorSaved() throws {
        let folder = try TemporaryFolder(files: [:])
        defer { folder.remove() }
        let files = RepositoryFiles(root: folder.url)
        let bytes = Data([0x61, 0x00, 0x00, 0xE9, 0xFF, 0x62])
        try files.write(bytes, to: "a.md")
        var note = try NoteFile.load("a.md", from: files)
        let written = try note.save(text: "x", to: "a.md", in: files)
        #expect(note.problem == .notText)
        #expect(note.text == "")
        #expect(written == nil)
        #expect(try files.read("a.md") == bytes)
    }

    @Test func convertingDropsTheByteOrderMarkOfUTF16() throws {
        let folder = try TemporaryFolder(files: [:])
        defer { folder.remove() }
        let files = RepositoryFiles(root: folder.url)
        try files.write(Data([0xFF, 0xFE, 0x68, 0x00, 0x69, 0x00]), to: "a.md")
        let note = try NoteFile.load("a.md", from: files)
        _ = try note.convertedToUTF8(at: "a.md", in: files)
        #expect(try files.read("a.md") == Data("hi".utf8))
    }

    @Test func refusesToSaveOverBytesWrittenByOthers() throws {
        let folder = try TemporaryFolder(files: ["a.md": "one\n"])
        defer { folder.remove() }
        let files = RepositoryFiles(root: folder.url)
        var note = try NoteFile.load("a.md", from: files)
        try files.write(Data("theirs\n".utf8), to: "a.md")
        #expect(throws: NoteFile.ChangedOnDisk(bytes: Data("theirs\n".utf8))) {
            try note.save(text: "mine\n", to: "a.md", in: files)
        }
        #expect(try files.read("a.md") == Data("theirs\n".utf8))
    }

    @Test func refusesToSaveOverAFileTooLargeToCompare() throws {
        let folder = try TemporaryFolder(files: ["a.md": "one\n"])
        defer { folder.remove() }
        let files = RepositoryFiles(root: folder.url)
        var note = try NoteFile.load("a.md", from: files, maxSize: 10)
        try files.write(Data(String(repeating: "x", count: 20).utf8), to: "a.md")
        #expect(throws: NoteFile.ChangedOnDisk(bytes: nil)) {
            try note.save(text: "mine\n", to: "a.md", in: files, maxSize: 10)
        }
    }

    @Test func savesOverOtherBytesOnceTheUserKeepsTheText() throws {
        let folder = try TemporaryFolder(files: ["a.md": "one\n"])
        defer { folder.remove() }
        let files = RepositoryFiles(root: folder.url)
        var note = try NoteFile.load("a.md", from: files)
        try files.write(Data(String(repeating: "x", count: 20).utf8), to: "a.md")
        note.allowOverwrite()
        let written = try note.save(text: "mine\n", to: "a.md", in: files, maxSize: 10)
        #expect(written == Data("mine\n".utf8))
        #expect(try files.read("a.md") == Data("mine\n".utf8))
    }

    @Test func refusesToSaveOverARemovedFileThatCameBackDifferent() throws {
        let folder = try TemporaryFolder(files: ["a.md": "one\n"])
        defer { folder.remove() }
        let files = RepositoryFiles(root: folder.url)
        var note = try NoteFile.load("a.md", from: files)
        note.fileChanged(to: nil)
        try files.write(Data("theirs\n".utf8), to: "a.md")
        #expect(throws: NoteFile.ChangedOnDisk(bytes: Data("theirs\n".utf8))) {
            try note.save(text: "one\n", to: "a.md", in: files)
        }
    }

    @Test func savesANoteWhoseFileWasRemovedUnnoticed() throws {
        let folder = try TemporaryFolder(files: ["a.md": "one\n"])
        defer { folder.remove() }
        let files = RepositoryFiles(root: folder.url)
        var note = try NoteFile.load("a.md", from: files)
        try FileManager.default.removeItem(at: folder.url.appendingPathComponent("a.md"))
        let written = try note.save(text: "two\n", to: "a.md", in: files)
        #expect(written == Data("two\n".utf8))
    }
}
