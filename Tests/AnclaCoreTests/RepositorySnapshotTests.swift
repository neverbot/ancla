import Foundation
import Testing
@testable import AnclaCore

@Suite struct RepositorySnapshotTests {
    let snapshot = RepositorySnapshot(files: ["readme.md", "notes/Ideas.md", "notes/img/a.png"], directories: ["empty"])

    @Test func filesAreListedInOrder() {
        #expect(snapshot.files == ["notes/Ideas.md", "notes/img/a.png", "readme.md"])
    }

    @Test func exactLookups() {
        #expect(snapshot.lookup("notes/Ideas.md") == .exact(.init(name: "Ideas.md", isDirectory: false)))
        #expect(snapshot.lookup("notes/img") == .exact(.init(name: "img", isDirectory: true)))
        #expect(snapshot.lookup("empty") == .exact(.init(name: "empty", isDirectory: true)))
        #expect(snapshot.lookup("") == .exact(.init(name: "", isDirectory: true)))
    }

    @Test func caseMismatchesReportTheRealPath() {
        #expect(snapshot.lookup("Notes/ideas.md") == .caseMismatch(actualPath: "notes/Ideas.md",
                                                                   .init(name: "Ideas.md", isDirectory: false)))
    }

    @Test func missingPaths() {
        #expect(snapshot.lookup("notes/none.md") == .missing)
        #expect(snapshot.lookup("readme.md/inside") == .missing)
    }

    @Test func decomposedNamesMatchComposedOnes() {
        let decomposed = RepositorySnapshot(files: ["cafe\u{301}.md"], directories: [])
        #expect(decomposed.lookup("caf\u{E9}.md") == .exact(.init(name: "cafe\u{301}.md", isDirectory: false)))
    }

    @Test func decomposedNamesOnDiskMatchComposedLookups() throws {
        let folder = try TemporaryFolder(files: ["cafe\u{301}/n\u{303}io.md": ""])
        defer { folder.remove() }
        let scanned = try RepositorySnapshot.scan(folder.url)
        let result = scanned.lookup("caf\u{E9}/\u{F1}io.md")
        guard case .exact(let entry) = result else {
            Issue.record("expected an exact match, got \(result)")
            return
        }
        #expect(entry.isDirectory == false)
        #expect(entry.name == "\u{F1}io.md")
    }

    @Test func scanSkipsHiddenEntriesAndSymbolicLinks() throws {
        let folder = try TemporaryFolder(files: ["a.md": "", "sub/b.md": "", ".git/config": "", ".hidden.md": ""])
        defer { folder.remove() }
        try FileManager.default.createSymbolicLink(at: folder.url.appendingPathComponent("link.md"),
                                                   withDestinationURL: folder.url.appendingPathComponent("a.md"))
        let scanned = try RepositorySnapshot.scan(folder.url)
        #expect(scanned.files == ["a.md", "sub/b.md"])
    }
}
