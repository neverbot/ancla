import Foundation
import Testing
@testable import AnclaCore

@Suite struct FrontMatterTagsTests {
    /// The tags of a note whose front matter is `yaml`.
    func tags(_ yaml: String) -> [String] {
        NoteSummary(MarkdownDocument("---\n" + yaml + "---\n\n# Title\n")).tags
    }

    @Test func flowList() {
        let plain = tags("tags: [garden, kitchen]\n")
        let quoted = tags("tags: [\"rainy day\", 'it''s', \"say \\\"hi\\\"\"]\n")
        let spread = tags("title: x\ntags: [one,\n  two,\n  three]\nother: y\n")
        #expect(plain == ["garden", "kitchen"])
        #expect(quoted == ["rainy day", "it's", "say \"hi\""])
        #expect(spread == ["one", "two", "three"])
    }

    @Test func blockList() {
        let indented = tags("tags:\n  - garden\n  - \"kitchen\"\n# note\n\n  - shed  \ndate: 2026-01-01\n")
        let flush = tags("tags:\n- one\n- two\ntitle: x\n")
        #expect(indented == ["garden", "kitchen", "shed"])
        #expect(flush == ["one", "two"])
    }

    @Test func scalars() {
        let single = tags("tags: garden\n")
        let commas = tags("tags: garden, kitchen ,shed\n")
        let quoted = tags("tags: \"garden, kitchen\"\n")
        let commented = tags("tags: garden # the plot\n")
        let singular = tags("tag: shed\n")
        #expect(single == ["garden"])
        #expect(commas == ["garden", "kitchen", "shed"])
        #expect(quoted == ["garden", "kitchen"])
        #expect(commented == ["garden"])
        #expect(singular == ["shed"])
    }

    @Test func emptyEntriesRepeatsAndHashes() {
        let found = tags("tags: [Garden, , garden, \"\", #shed, GARDEN, ~, null]\n")
        let both = tags("tags: [a]\ntag: A\n")
        #expect(found == ["Garden", "shed"])
        #expect(both == ["a"])
    }

    @Test func garbageIsSkipped() {
        let nested = tags("tags: [[a, b], {c: d}, e]\n")
        let mapping = tags("tags:\n  - name: a\n  - [b]\n  - c\n  deep:\n    - d\n")
        let block = tags("tags: |\n  a\n  b\n")
        let object = tags("tags: {a: b}\n")
        let unclosed = tags("tags: [a, b\n")
        let otherKeys = tags("keywords: [a]\ncategories: [b]\nmytags: c\n  tags: d\n")
        let noSpace = tags("tags:a\n")
        let empty = tags("tags:\n")
        #expect(nested == ["e"])
        #expect(mapping == ["c"])
        #expect(block.isEmpty)
        #expect(object.isEmpty)
        #expect(unclosed == ["a"])
        #expect(otherKeys.isEmpty)
        #expect(noSpace.isEmpty)
        #expect(empty.isEmpty)
    }

    @Test func onlyFrontMatterGivesTags() {
        let body = NoteSummary(MarkdownDocument("# Title\n\ntags: [a]\n\nA #word in the text.\n")).tags
        #expect(body.isEmpty)
    }

    @Test func crlfLines() {
        let found = NoteSummary(MarkdownDocument("---\r\ntags:\r\n  - a\r\n  - b\r\n---\r\n\r\nText\r\n")).tags
        #expect(found == ["a", "b"])
    }

    @Test func toml() {
        let list = NoteSummary(MarkdownDocument("+++\ntitle = \"x\"\ntags = [\"a\", 'b']\n+++\n\nText\n")).tags
        let single = FrontMatterTags.toml("+++\ntags = \"a\"\n+++\n")
        let inTable = FrontMatterTags.toml("+++\n[extra]\ntags = [\"a\"]\n+++\n")
        #expect(list == ["a", "b"])
        #expect(single == ["a"])
        #expect(inTable.isEmpty)
    }

    @Test func limits() {
        let many = (0..<300).map { "t\($0)" }.joined(separator: ", ")
        let long = String(repeating: "x", count: FrontMatterTags.maxLength + 1)
        let capped = tags("tags: [\(many)]\n").count
        let found = tags("tags: [\(long), ok]\n")
        #expect(capped == FrontMatterTags.maxCount)
        #expect(found == ["ok"])
    }
}

@Suite struct TagIndexTests {
    static func build(_ files: [String: String]) -> RepositoryIndex {
        RepositoryIndexUpdateTests.build(files)
    }

    @Test func tagsWithCountsAndNotes() {
        let index = Self.build([
            "b/plum.md": "---\ntags: [Fruit, tree]\n---\n",
            "a/apple.md": "---\ntags: [fruit]\n---\n",
            "carrot.md": "---\ntags: root, item10, item9\n---\n",
            "plain.md": "# Plain\n",
        ])
        let names = index.tags.tags.map(\.name)
        let counts = index.tags.tags.map(\.count)
        let fruit = index.tags.notes(tagged: "FRUIT")
        let none = index.tags.notes(tagged: "nothing")
        let named = index.tags.tag(named: "TREE")
        // The spelling of the first note in path order; names sorted with numbers by value.
        #expect(names == ["fruit", "item9", "item10", "root", "tree"])
        #expect(counts == [2, 1, 1, 1, 1])
        #expect(fruit == ["a/apple.md", "b/plum.md"])
        #expect(none.isEmpty)
        #expect(named == TagCount(name: "tree", count: 1))
    }

    @Test func noTags() {
        let index = Self.build(["a.md": "# A\n", "b.md": "---\ntitle: b\n---\n"])
        #expect(index.tags.isEmpty)
    }

    @Test func updatesFollowEdits() {
        let before = ["a.md": "---\ntags: [x]\n---\n", "b.md": "# B\n"]
        let (updated, built) = RepositoryIndexUpdateTests.both(before, edits: ["b.md": "---\ntags: [x, y]\n---\n"])
        let tags = updated?.tags
        let x = updated?.tags.notes(tagged: "x")
        #expect(tags == built.tags)
        #expect(x == ["a.md", "b.md"])
    }

    @Test func cachedTagsLoadAsTheyWere() throws {
        let folder = try TemporaryFolder(files: [
            "a.md": "---\ntags: [garden, shed]\n---\n# A\n", "b.md": "# B\n",
        ])
        let caches = try TemporaryFolder(files: [:])
        defer { folder.remove(); caches.remove() }
        let index = RepositoryIndex.build(snapshot: try RepositorySnapshot.scan(folder.url), root: folder.url)
        let stamped = index.notes.mapValues { $0.with(stamp: NoteStamp.of($0.path, root: folder.url)) }
        let cache = RepositoryIndexCache(directory: caches.url)
        try cache.save(RepositoryIndex.assemble(snapshot: index.snapshot, notes: stamped, unreadable: []), root: folder.url)
        let loaded = cache.load(root: folder.url)
        let tags = loaded["a.md"]?.summary.tags
        #expect(tags == ["garden", "shed"])
        // Tags that a read could not give mean the entry does not hold together.
        let file = cache.file(for: folder.url)
        let saved = try String(contentsOf: file, encoding: .utf8)
        try Data(saved.replacingOccurrences(of: "\"garden\"", with: "\"#garden\"").utf8).write(to: file)
        let kept = cache.load(root: folder.url).keys.sorted()
        #expect(kept == ["b.md"])
    }
}
