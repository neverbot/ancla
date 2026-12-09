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
        let contexts = groups.flatMap { $0.entries.map(\.context.text) }
        #expect(contexts == ["see the target here"])
    }

    @Test func contextsReadAsThePageShowsThem() {
        let text = """
            | Bed | Plants |
            |-----|--------|
            | South | [Tulips](t.md) \\| *bulbs* |

            See the [log][t] and [other][o].

            [t]: t.md
            [o]: o.md

            """
        let built = index(["t.md": "# T\n", "o.md": "# O\n", "z.md": text])
        let contexts = BacklinkGroups.build(built, target: "t.md").flatMap { $0.entries.map(\.context.text) }
        #expect(contexts == ["South · Tulips | bulbs", "See the log and other."])
    }

    @Test func linksToItselfAreLeftOut() {
        let built = index(["t.md": "# T\n\n[up](#t) and [me](t.md)\n", "z.md": "[t](t.md)\n"])
        let sources = BacklinkGroups.build(built, target: "t.md").map(\.source)
        #expect(sources == ["z.md"])
    }

    @Test func byteOrderMarkIsStrippedFromContext() {
        let built = index(["t.md": "# T\n", "z.md": "\u{FEFF}[t](t.md) first\n"])
        let contexts = BacklinkGroups.build(built, target: "t.md").flatMap { $0.entries.map(\.context.text) }
        #expect(contexts == ["t first"])
    }

    @Test func noLinks() {
        let built = index(["t.md": "# T\n", "z.md": "nothing\n"])
        let groups = BacklinkGroups.build(built, target: "t.md")
        #expect(groups.isEmpty)
    }

    @Test func identicalContextsCountOnce() {
        let built = index(["t.md": "# T\n", "z.md": "- [t](t.md)\n- [t](t.md)\n* [t](t.md)\nother [t](t.md)\n"])
        let lines = BacklinkGroups.build(built, target: "t.md").flatMap { $0.entries.map(\.line) }
        #expect(lines == [1, 4])
    }

    @Test func atMostThreeShownThenTheRest() {
        let text = (1...5).map { "line \($0) [t](t.md)" }.joined(separator: "\n")
        let built = index(["t.md": "# T\n", "z.md": text])
        let group = BacklinkGroups.build(built, target: "t.md")[0]
        let shown = group.shown.map(\.line)
        #expect(shown == [1, 2, 3])
        #expect(group.hiddenCount == 2)
        #expect(group.nextHiddenLine == 4)
    }

    @Test func fewEntriesHideNothing() {
        let built = index(["t.md": "# T\n", "z.md": "[t](t.md)\n"])
        let group = BacklinkGroups.build(built, target: "t.md")[0]
        #expect(group.hiddenCount == 0)
        #expect(group.nextHiddenLine == nil)
    }
}
