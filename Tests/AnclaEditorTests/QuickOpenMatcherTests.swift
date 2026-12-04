import AnclaEditor
import Testing

@Suite struct QuickOpenMatcherTests {
    let paths = ["guides/setup.md", "settings/up.md", "journal/2026/café.md", "readme.md", "projects/setup-notes.md"]

    @Test func nameMatchesRankFirst() {
        let ranked = QuickOpenMatcher.rank("setup", paths: paths).map(\.path)
        let first = ranked.first
        #expect(first == "guides/setup.md")
        #expect(ranked.contains("projects/setup-notes.md"))
        #expect(ranked.contains("settings/up.md"))
    }

    @Test func foldersAndSubsequences() {
        let ranked = QuickOpenMatcher.rank("gu/se", paths: paths).map(\.path)
        #expect(ranked == ["guides/setup.md"])
    }

    @Test func ignoresCaseAndAccents() {
        let ranked = QuickOpenMatcher.rank("CAFE", paths: paths).map(\.path)
        #expect(ranked == ["journal/2026/café.md"])
    }

    @Test func accentedQueryMatchesPlainPath() {
        let ranked = QuickOpenMatcher.rank("réadme", paths: paths).map(\.path)
        #expect(ranked == ["readme.md"])
    }

    @Test func whitespaceInTheQueryIsIgnored() {
        let ranked = QuickOpenMatcher.rank("gu se", paths: paths).map(\.path)
        #expect(ranked == ["guides/setup.md"])
    }

    @Test func noMatch() {
        let ranked = QuickOpenMatcher.rank("zzz", paths: paths)
        #expect(ranked.isEmpty)
    }

    @Test func emptyQueryKeepsTheGivenOrder() {
        let ranked = QuickOpenMatcher.rank("", paths: paths, limit: 2).map(\.path)
        #expect(ranked == ["guides/setup.md", "settings/up.md"])
    }

    @Test func blankQueryCountsAsEmpty() {
        let ranked = QuickOpenMatcher.rank("  ", paths: paths, limit: 1).map(\.path)
        #expect(ranked == ["guides/setup.md"])
    }

    @Test func fileNameBeatsAFolderOfTheSameName() {
        let ranked = QuickOpenMatcher.rank("plan", paths: ["plants/roses.md", "garden/plan.md"]).map(\.path)
        #expect(ranked == ["garden/plan.md", "plants/roses.md"])
    }

    @Test func matchInsideTheFileNameIsFoundPastAnEarlierFolderMatch() {
        // Read left to right, "note" first matches across the folder "notes"; anchored at the file name it lies
        // wholly in the name, which scores higher.
        let anchored = QuickOpenMatcher.rank("note", paths: ["notes/a/note.md"])
        let greedyOnly = QuickOpenMatcher.rank("note", paths: ["notes/a/other.md"])
        let anchoredScore = anchored.first?.score ?? 0
        let greedyScore = greedyOnly.first?.score ?? 0
        #expect(anchoredScore > greedyScore)
    }

    @Test func shorterPathWinsATie() {
        let ranked = QuickOpenMatcher.rank("a", paths: ["b/a.md", "a.md"]).map(\.path)
        #expect(ranked == ["a.md", "b/a.md"])
    }

    @Test func limitCapsTheResults() {
        let many = (1...80).map { "n\($0).md" }
        let ranked = QuickOpenMatcher.rank("n", paths: many)
        #expect(ranked.count == 50)
    }
}
