import AnclaCore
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

    @Test func wholeNameMatchBeatsALongerName() {
        let ranked = QuickOpenMatcher.rank("setup", paths: ["setups.md", "guides/setup.md"]).map(\.path)
        #expect(ranked == ["guides/setup.md", "setups.md"])
    }

    @Test func wholeNameWithExtensionCountsToo() {
        let ranked = QuickOpenMatcher.rank("setup.md", paths: ["setups.md", "guides/setup.md"]).map(\.path)
        let first = ranked.first
        #expect(first == "guides/setup.md")
    }

    @Test func prefersWordStartsAfterSeparators() {
        let ranked = QuickOpenMatcher.rank("tn", paths: ["tinnotes.md", "tank-notes.md"]).map(\.path)
        #expect(ranked == ["tank-notes.md", "tinnotes.md"])
    }

    @Test func prefersWordStartsAtCamelCase() {
        let ranked = QuickOpenMatcher.rank("gn", paths: ["garnish.md", "gardenNotes.md"]).map(\.path)
        #expect(ranked == ["gardenNotes.md", "garnish.md"])
    }

    @Test func preparedCandidatesRankLikePaths() {
        let candidates = QuickOpenMatcher.prepare(paths)
        let fromCandidates = QuickOpenMatcher.rank("setup", candidates: candidates).map(\.path)
        let fromPaths = QuickOpenMatcher.rank("setup", paths: paths).map(\.path)
        #expect(fromCandidates == fromPaths)
    }
}

@Suite struct QuickOpenListTests {
    @Test func recentFirstThenTheRestByPathWithoutTheCurrentNote() {
        let notes = ["b.md", "a/z.md", "readme.md", "c 10.md", "c 2.md"]
        let list = QuickOpenList.paths(notes: notes, recent: ["readme.md", "c 2.md", "gone.md"], current: "readme.md")
        #expect(list == ["c 2.md", "a/z.md", "b.md", "c 10.md"])
    }

    @Test func currentNoteLeftOutWhenNotRecent() {
        let list = QuickOpenList.paths(notes: ["a.md", "b.md"], recent: [], current: "b.md")
        #expect(list == ["a.md"])
    }

    /// Every markdown file in the folder, notes that could not be indexed (another encoding) included.
    @Test func notesAreTheMarkdownFilesOfTheFolder() {
        let snapshot = RepositorySnapshot(files: ["a.md", "b/c.MARKDOWN", "img/x.png", "legacy.md"], directories: ["b", "img"])
        let notes = QuickOpenList.notes(in: snapshot).sorted()
        #expect(notes == ["a.md", "b/c.MARKDOWN", "legacy.md"])
    }
}
