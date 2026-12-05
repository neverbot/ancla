@testable import AnclaGit
import Foundation
import Testing

@Suite struct SafeWriterTests {
    @Test func writesReadsAndRemoves() throws {
        let scratch = try Scratch()
        try FileManager.default.createDirectory(at: scratch.path("folder"), withIntermediateDirectories: true)
        try SafeWriter.write(Data("Lorem.\n".utf8), to: "folder/alpha.md", under: scratch.url)
        #expect(try SafeWriter.read("folder/alpha.md", under: scratch.url) == Data("Lorem.\n".utf8))
        #expect(SafeWriter.exists("folder/alpha.md", under: scratch.url))
        let entries = try FileManager.default.contentsOfDirectory(atPath: scratch.path("folder").path)
        #expect(entries == ["alpha.md"])
        try SafeWriter.remove("folder/alpha.md", under: scratch.url)
        #expect(try SafeWriter.read("folder/alpha.md", under: scratch.url) == nil)
        try SafeWriter.remove("folder/alpha.md", under: scratch.url)
        #expect(try SafeWriter.read("missing/alpha.md", under: scratch.url) == nil)
    }

    @Test func linkedFolderIsRefused() throws {
        let scratch = try Scratch()
        let outside = scratch.path("outside")
        let root = scratch.path("root")
        try FileManager.default.createDirectory(at: outside, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: root.appendingPathComponent("folder"), withDestinationURL: outside)
        #expect(throws: GitError.self) {
            try SafeWriter.write(Data("Lorem.\n".utf8), to: "folder/alpha.md", under: root)
        }
        let written = try FileManager.default.contentsOfDirectory(atPath: outside.path)
        #expect(written == [])
    }

    @Test func linkedFileIsNotReadOrReplaced() throws {
        let scratch = try Scratch()
        try Data("Outside.\n".utf8).write(to: scratch.path("outside.md"))
        try FileManager.default.createSymbolicLink(at: scratch.path("link.md"), withDestinationURL: scratch.path("outside.md"))
        #expect(throws: GitError.self) { try SafeWriter.read("link.md", under: scratch.url) }
        #expect(throws: GitError.self) { try SafeWriter.write(Data(), to: "../outside.md", under: scratch.url) }
        #expect(try Fixture.read("outside.md", in: scratch.url) == "Outside.\n")
    }
}
