import Foundation
import Testing
@testable import AnclaCore

@Suite struct RepositoryIndexTests {
    struct ReadFailure: Error {}

    static let files = [
        "readme.md": "# Home\n\nSee [setup](guides/setup.md#install), [gone](gone.md) and [[Setup#Nope]].\n",
        "guides/setup.md": "# Setup\n\n## Install\n\nBack [home](../readme.md) or [here](#install).\n",
        "latin1.md": "",
        "locked.md": "",
        "picture.png": "",
    ]

    func index() -> RepositoryIndex {
        let snapshot = RepositorySnapshot(files: Array(Self.files.keys), directories: [])
        return RepositoryIndex.build(snapshot: snapshot) { path in
            if path == "locked.md" { throw ReadFailure() }
            if path == "latin1.md" { return Data([0x63, 0x61, 0x66, 0xE9]) }
            return Data(Self.files[path]!.utf8)
        }
    }

    @Test func notesAreParsed() {
        let index = index()
        let notes = index.notes.keys.sorted()
        #expect(notes == ["guides/setup.md", "readme.md"])
        #expect(index.unreadable == ["latin1.md", "locked.md"])
    }

    @Test func brokenLinksAndMissingAnchors() {
        let broken = index().links.filter { $0.problem != nil }
        let destinations = broken.map(\.link.destination)
        let problems = broken.map(\.problem)
        let lines = broken.map(\.line)
        #expect(destinations == ["gone.md", "Setup#Nope"])
        #expect(problems == [.missing, .missingAnchor])
        #expect(lines == [3, 3])
    }

    @Test func backlinks() {
        let sources = index().backlinks(to: "guides/setup.md").map(\.source)
        #expect(sources == ["guides/setup.md", "readme.md", "readme.md"])
    }

    @Test func keepsAByteOrderMark() {
        let snapshot = RepositorySnapshot(files: ["a.md"], directories: [])
        let bytes: [UInt8] = [0xEF, 0xBB, 0xBF] + Array("# A\n".utf8)
        let index = RepositoryIndex.build(snapshot: snapshot) { _ in Data(bytes) }
        let stored = index.notes["a.md"]?.document.text.bytes
        #expect(stored == bytes)
    }

    @Test func buildsFromAFolder() throws {
        let folder = try TemporaryFolder(files: ["a.md": "[b](b.md)\n", "b.md": "# B\n"])
        defer { folder.remove() }
        let index = try RepositoryIndex.build(root: folder.url)
        let count = index.links.count
        let problem = index.links.first?.problem
        #expect(count == 1)
        #expect(problem == nil)
    }
}
