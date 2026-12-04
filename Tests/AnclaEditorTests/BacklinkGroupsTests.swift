import AnclaCore
import AnclaEditor
import Foundation
import Testing

@Suite struct BacklinkGroupsTests {
    private func index(_ texts: [String: String], directories: [String] = []) -> RepositoryIndex {
        let snapshot = RepositorySnapshot(files: Array(texts.keys), directories: directories)
        return RepositoryIndex.build(snapshot: snapshot) { Data(texts[$0]!.utf8) }
    }

    @Test func groupedBySourceInPathOrder() {
        let built = index(
            ["t.md": "# T\n", "z.md": "[t](t.md)\nand [t](t.md)\n", "a/y.md": "[t](../t.md)\n"], directories: ["a"])
        let groups = BacklinkGroups.build(built, target: "t.md")
        let sources = groups.map(\.source)
        let lines = groups.map { $0.entries.map(\.line) }
        #expect(sources == ["a/y.md", "z.md"])
        #expect(lines == [[1], [1, 2]])
    }

    @Test func contextLines() {
        let built = index(["t.md": "# T\n", "z.md": "Intro\n  see [the target](t.md) here\n"])
        let groups = BacklinkGroups.build(built, target: "t.md")
        let contexts = groups.flatMap { $0.entries.map(\.context) }
        #expect(contexts == ["see [the target](t.md) here"])
    }

    @Test func linksToItselfAreLeftOut() {
        let built = index(["t.md": "# T\n\n[up](#t) and [me](t.md)\n", "z.md": "[t](t.md)\n"])
        let sources = BacklinkGroups.build(built, target: "t.md").map(\.source)
        #expect(sources == ["z.md"])
    }

    @Test func byteOrderMarkIsStrippedFromContext() {
        let built = index(["t.md": "# T\n", "z.md": "\u{FEFF}[t](t.md) first\n"])
        let contexts = BacklinkGroups.build(built, target: "t.md").flatMap { $0.entries.map(\.context) }
        #expect(contexts == ["[t](t.md) first"])
    }

    @Test func noLinks() {
        let built = index(["t.md": "# T\n", "z.md": "nothing\n"])
        let groups = BacklinkGroups.build(built, target: "t.md")
        #expect(groups.isEmpty)
    }
}
