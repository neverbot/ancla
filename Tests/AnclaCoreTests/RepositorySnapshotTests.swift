import Foundation
import Testing
import Darwin
@testable import AnclaCore

@Suite struct RepositorySnapshotTests {
    let snapshot = RepositorySnapshot(files: ["readme.md", "notes/Ideas.md", "notes/img/a.png"], directories: ["empty"])

    @Test func filesAreListedInOrder() {
        #expect(snapshot.files == ["notes/Ideas.md", "notes/img/a.png", "readme.md"])
    }

    @Test func exactLookups() {
        #expect(snapshot.lookup("notes/Ideas.md") == .exact(path: "notes/Ideas.md", .init(name: "Ideas.md", isDirectory: false)))
        #expect(snapshot.lookup("notes/img") == .exact(path: "notes/img", .init(name: "img", isDirectory: true)))
        #expect(snapshot.lookup("empty") == .exact(path: "empty", .init(name: "empty", isDirectory: true)))
        #expect(snapshot.lookup("") == .exact(path: "", .init(name: "", isDirectory: true)))
    }

    @Test func caseMismatchesReportTheRealPath() {
        #expect(snapshot.lookup("Notes/ideas.md") == .caseMismatch(actualPath: "notes/Ideas.md",
                                                                   .init(name: "Ideas.md", isDirectory: false)))
    }

    @Test func missingPaths() {
        #expect(snapshot.lookup("notes/none.md") == .missing)
        #expect(snapshot.lookup("readme.md/inside") == .missing)
    }

    @Test func aSlashBeforeACombiningMarkSeparatesComponents() {
        let marked = RepositorySnapshot(files: ["a/\u{301}b.md"], directories: [])
        let rootNames = (marked.entries[""] ?? []).map(\.name)
        let folderNames = (marked.entries["a"] ?? []).map(\.name)
        #expect(rootNames == ["a"])
        #expect(folderNames == ["\u{301}b.md"])
        #expect(marked.lookup("a/\u{301}b.md") == .exact(path: "a/\u{301}b.md", .init(name: "\u{301}b.md", isDirectory: false)))
        #expect(marked.lookup("a/") == .exact(path: "a", .init(name: "a", isDirectory: true)))
    }

    @Test func decomposedNamesMatchComposedOnes() {
        let decomposed = RepositorySnapshot(files: ["cafe\u{301}.md"], directories: [])
        #expect(decomposed.lookup("caf\u{E9}.md") == .exact(path: "cafe\u{301}.md", .init(name: "cafe\u{301}.md", isDirectory: false)))
    }

    @Test func decomposedNamesOnDiskMatchComposedLookups() throws {
        let folder = try TemporaryFolder(files: ["cafe\u{301}/n\u{303}io.md": ""])
        defer { folder.remove() }
        let scanned = try RepositorySnapshot.scan(folder.url)
        let result = scanned.lookup("caf\u{E9}/\u{F1}io.md")
        guard case .exact(let path, let entry) = result else {
            Issue.record("expected an exact match, got \(result)")
            return
        }
        let storedScalars = Array(entry.name.unicodeScalars)
        let expectedScalars = Array("n\u{303}io.md".unicodeScalars)
        let storedPathScalars = Array(path.unicodeScalars)
        let expectedPathScalars = Array("cafe\u{301}/n\u{303}io.md".unicodeScalars)
        #expect(entry.isDirectory == false)
        #expect(storedScalars == expectedScalars)
        #expect(storedPathScalars == expectedPathScalars)
    }

    @Test func scanSkipsHiddenEntriesAndSymbolicLinks() throws {
        let folder = try TemporaryFolder(files: ["a.md": "", "sub/b.md": "", ".git/config": "", ".hidden.md": ""])
        defer { folder.remove() }
        try FileManager.default.createSymbolicLink(at: folder.url.appendingPathComponent("link.md"),
                                                   withDestinationURL: folder.url.appendingPathComponent("a.md"))
        let scanned = try RepositorySnapshot.scan(folder.url)
        #expect(scanned.files == ["a.md", "sub/b.md"])
    }

    @Test func scanSkipsNamesWhoseFirstScalarIsADot() throws {
        let folder = try TemporaryFolder(files: ["a.md": "", ".\u{301}git/config": "", ".\u{301}x.md": ""])
        defer { folder.remove() }
        let scanned = try RepositorySnapshot.scan(folder.url)
        #expect(scanned.files == ["a.md"])
    }

    @Test func scanSkipsUnreadableFolders() throws {
        let folder = try TemporaryFolder(files: ["a.md": "", "locked/x.md": "", "open/y.md": ""])
        let locked = folder.url.appendingPathComponent("locked").path
        chmod(locked, 0o000)
        defer {
            chmod(locked, 0o700)
            folder.remove()
        }
        let scanned = try RepositorySnapshot.scan(folder.url)
        #expect(scanned.files == ["a.md", "open/y.md"])
    }

    @Test func scanKeepsOnlyRegularFilesAndFolders() throws {
        let folder = try TemporaryFolder(files: ["a.md": ""])
        defer { folder.remove() }
        let result = mkfifo(folder.url.appendingPathComponent("pipe").path, 0o600)
        #expect(result == 0)
        let scanned = try RepositorySnapshot.scan(folder.url)
        #expect(scanned.files == ["a.md"])
        #expect(scanned.lookup("pipe") == .missing)
    }

    @Test func scanDoesNotFollowLinksOutsideTheRoot() throws {
        let folder = try TemporaryFolder(files: ["sub/b.md": ""])
        defer { folder.remove() }
        try FileManager.default.createSymbolicLink(at: folder.url.appendingPathComponent("sub/escape"),
                                                   withDestinationURL: folder.url.deletingLastPathComponent())
        let scanned = try RepositorySnapshot.scan(folder.url)
        #expect(scanned.files == ["sub/b.md"])
        #expect(scanned.lookup("sub/escape") == .missing)
    }

    @Test func scanFindsEmptyFolders() throws {
        let folder = try TemporaryFolder(files: ["a.md": ""])
        defer { folder.remove() }
        try FileManager.default.createDirectory(at: folder.url.appendingPathComponent("empty"), withIntermediateDirectories: true)
        let scanned = try RepositorySnapshot.scan(folder.url)
        #expect(scanned.lookup("empty") == .exact(path: "empty", .init(name: "empty", isDirectory: true)))
    }

    @Test func caseInsensitiveMatchOfPlainNames() {
        let names = RepositorySnapshot(files: ["readme.md"], directories: [])
        #expect(names.lookup("README.md") == .caseMismatch(actualPath: "readme.md",
                                                           .init(name: "readme.md", isDirectory: false)))
    }

    @Test func caseFoldingMatchesSharpS() {
        let names = RepositorySnapshot(files: ["Stra\u{DF}e.md"], directories: [])
        #expect(names.lookup("STRASSE.md") == .caseMismatch(actualPath: "Stra\u{DF}e.md",
                                                            .init(name: "Stra\u{DF}e.md", isDirectory: false)))
    }

    @Test func ambiguousCaseMatchIsMissing() {
        let both = RepositorySnapshot(files: ["Ideas.md", "ideas.md"], directories: [])
        #expect(both.lookup("IDEAS.md") == .missing)
        #expect(both.lookup("ideas.md") == .exact(path: "ideas.md", .init(name: "ideas.md", isDirectory: false)))
    }

    @Test func trailingSlashOnlyAfterFolders() {
        #expect(snapshot.lookup("readme.md/") == .missing)
        #expect(snapshot.lookup("notes/") == .exact(path: "notes", .init(name: "notes", isDirectory: true)))
    }
}
