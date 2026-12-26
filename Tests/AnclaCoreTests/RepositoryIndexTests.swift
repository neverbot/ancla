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

    /// The context of `link` read from `text`.
    func context(_ link: RepositoryIndex.ResolvedLink, _ text: String) -> RepositoryIndex.LinkContext? {
        RepositoryIndex.contexts(of: [link], in: SourceText(text))[0]
    }

    @Test func notesAreParsed() {
        let index = index()
        let notes = index.notes.keys.sorted()
        #expect(notes == ["guides/setup.md", "readme.md"])
        let unreadable = index.unreadable.map(\.path)
        let reasons = index.unreadable.map(\.reason)
        #expect(unreadable == ["latin1.md", "locked.md"])
        #expect(reasons == [.notUTF8, .readFailed])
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

    @Test func htmlLinksAreResolvedAndReported() {
        let snapshot = RepositorySnapshot(files: ["a.md", "b.md", "img/p.png"], directories: [])
        let markdown = "<img src=\"img/p.png\"> <a href=\"b.md\">b</a> <img src=\"gone.png\"> <img src=\"https://example.com/r.png\">\n"
        let index = RepositoryIndex.build(snapshot: snapshot) { path in Data((path == "a.md" ? markdown : "# B\n").utf8) }
        let resolutions = index.links.map(\.resolution)
        let problems = index.links.map(\.problem)
        #expect(resolutions == [.file(path: "img/p.png"), .note(path: "b.md", fragment: nil), .missing(path: "gone.png")])
        #expect(problems == [nil, nil, .missing])
        let backlinks = index.backlinks(to: "b.md").map(\.source)
        #expect(backlinks == ["a.md"])
    }

    @Test func linksBetweenDollarsAreIndexed() {
        let snapshot = RepositorySnapshot(files: ["a.md", "b.md", "c.md"], directories: [])
        let markdown = "# A\n\nUse $HOME, $[b](b.md)$ and [c $x](c.md) y$, then $z$.\n"
        let index = RepositoryIndex.build(snapshot: snapshot) { path in Data((path == "a.md" ? markdown : "# N\n").utf8) }
        let toB = index.backlinks(to: "b.md").map(\.source)
        let toC = index.backlinks(to: "c.md").map(\.source)
        let math = index.notes["a.md"]?.summary.mathCount
        #expect(toB == ["a.md"])
        #expect(toC == ["a.md"])
        #expect(math == 1)
    }

    @Test func linksWithUnescapedSpacesAreReported() {
        let snapshot = RepositorySnapshot(files: ["a.md", "other note.md"], directories: [])
        let markdown = "# A\n\nSee [Other note](./other note.md) and [b](b.md).\n"
        let index = RepositoryIndex.build(snapshot: snapshot) { path in Data((path == "a.md" ? markdown : "# O\n").utf8) }
        let found = index.unescapedSpaces
        let destinations = found.map(\.link.destination)
        let problems = found.map(\.problem)
        let lines = found.map(\.line)
        let contexts = found.map { context($0, markdown)?.text }
        let columns = found.map(\.column)
        let resolutions = found.map(\.resolution)
        #expect(destinations == ["./other note.md"])
        #expect(problems == [.unescapedSpace])
        #expect(lines == [3])
        #expect(contexts == ["See [Other note](./other note.md) and [b](b.md)."])
        #expect(columns == [4])
        #expect(resolutions == [.note(path: "other note.md", fragment: nil)])
        let linked = index.links.map(\.link.destination)
        #expect(linked == ["b.md"])
        let backlinks = index.backlinks(to: "other note.md").count
        #expect(backlinks == 0)
    }

    @Test func backlinks() {
        let sources = index().backlinks(to: "guides/setup.md").map(\.source)
        #expect(sources == ["guides/setup.md", "readme.md", "readme.md"])
    }

    @Test func keepsAByteOrderMark() {
        let snapshot = RepositorySnapshot(files: ["a.md"], directories: [])
        let bytes: [UInt8] = [0xEF, 0xBB, 0xBF] + Array("# A\n".utf8)
        let index = RepositoryIndex.build(snapshot: snapshot) { _ in Data(bytes) }
        let summary = index.notes["a.md"]?.summary
        let byteCount = summary?.byteCount
        let headingStart = summary?.headings.first?.range.start
        #expect(byteCount == bytes.count)
        #expect(headingStart == 3)
    }

    @Test func notesKeepWhatTheirTextHolds() {
        let snapshot = RepositorySnapshot(files: ["a.md"], directories: [])
        let markdown = "---\nt: 1\n---\n# Café 😀\r\n\n- [x] done\r[b](b.md) $x$\n\n```swift\nlet a = 1\n```\n"
        let index = RepositoryIndex.build(snapshot: snapshot) { _ in Data(markdown.utf8) }
        let document = MarkdownDocument(markdown)
        guard let summary = index.notes["a.md"]?.summary else {
            Issue.record("a.md is not indexed")
            return
        }
        #expect(summary.byteCount == markdown.utf8.count)
        #expect(summary.frontMatter == document.frontMatter)
        #expect(summary.headings == document.headings)
        #expect(summary.links == document.links)
        #expect(summary.taskCount == document.tasks.count)
        #expect(summary.codeBlockCount == document.codeBlocks.count)
        #expect(summary.mathCount == document.math.count)
        let linkPlaces = summary.linkPlaces
        #expect(linkPlaces == [NoteSummary.Place(line: 7, column: 0)])
    }

    @Test func contextsFollowLinksTheirFileMoved() {
        let snapshot = RepositorySnapshot(files: ["a.md", "b.md", "c.md"], directories: [])
        let before = "one [b](b.md)\ntwo [c](c.md) and [b](b.md)\n"
        let index = RepositoryIndex.build(snapshot: snapshot) { path in Data((path == "a.md" ? before : "").utf8) }
        let links = index.links
        let unchanged = RepositoryIndex.contexts(of: links, in: SourceText(before)).map { $0?.line }
        #expect(unchanged == [1, 2, 2])
        // Lines added above: each link is found again at its new line.
        let moved = "new\n\nnew\n" + before
        let found = RepositoryIndex.contexts(of: links, in: SourceText(moved))
        let lines = found.map { $0?.line }
        let texts = found.map { $0?.text }
        #expect(lines == [4, 5, 5])
        #expect(texts == ["one [b](b.md)", "two [c](c.md) and [b](b.md)", "two [c](c.md) and [b](b.md)"])
        // A link the file no longer holds has no context; the others keep theirs.
        let removed = "one\ntwo [c](c.md) and [b](b.md)\n"
        let left = RepositoryIndex.contexts(of: links, in: SourceText(removed)).map { $0?.line }
        #expect(left == [nil, 2, 2])
        let none = RepositoryIndex.contexts(of: links, in: SourceText("nothing\n")).map { $0?.line }
        #expect(none == [nil, nil, nil])
    }

    @Test func contextsOfAFileThatIsNoLongerTextAreMissing() {
        let snapshot = RepositorySnapshot(files: ["a.md", "b.md"], directories: [])
        let index = RepositoryIndex.build(snapshot: snapshot) { path in Data((path == "a.md" ? "[b](b.md)\n" : "").utf8) }
        let found = RepositoryIndex.contexts(of: index.links, inFile: Data([0x63, 0xE9])).map { $0?.line }
        #expect(found == [nil])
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

    static let problemFiles = [
        "readme.md": """
            [a](Guides/setup.md)
            [b](../up.md)
            [[list]]
            [c](empty/)
            [d](guides#install)
            [e](guides#nope)
            [f](notes.md#a-1)
            [g](notes.md#a-2)
            [[notes#^block]]
            [h](notes.md#^block)
            [[guides/readme#Install#Child]]
            [[guides/readme#Install#Nope]]
            [i](broken.md#anything)

            """,
        "guides/readme.md": "# Guides\n\n## Install\n\n### Child\n",
        "guides/setup.md": "# Setup\n",
        "notes.md": "## A\n\n## A\n",
        "one/list.md": "",
        "two/list.md": "",
        "broken.md": "",
    ]

    func problemIndex() -> RepositoryIndex {
        let snapshot = RepositorySnapshot(files: Array(Self.problemFiles.keys), directories: ["empty"])
        return RepositoryIndex.build(snapshot: snapshot) { path in
            path == "broken.md" ? Data([0xFF, 0xFE]) : Data(Self.problemFiles[path]!.utf8)
        }
    }

    @Test func everyProblemKind() {
        let links = problemIndex().links.filter { $0.source == "readme.md" }
        let problems = links.map(\.problem)
        let expected: [LinkProblem?] = [
            .caseMismatch, .outsideRepository, .ambiguous, nil, nil, .missingAnchor, nil, .missingAnchor,
            nil, nil, nil, .missingAnchor, nil,
        ]
        #expect(problems == expected)
        let lines = links.map(\.line)
        #expect(lines == Array(1...13))
    }

    @Test func folderLinkWithFragmentOpensItsReadme() {
        let link = problemIndex().links.first { $0.link.destination == "guides#install" }
        let resolution = link?.resolution
        #expect(resolution == .note(path: "guides/readme.md", fragment: "install"))
    }

    @Test func folderWithoutReadmeIsADirectory() {
        let link = problemIndex().links.first { $0.link.destination == "empty/" }
        let resolution = link?.resolution
        #expect(resolution == .directory(path: "empty"))
    }

    /// The anchors of a note that could not be read are unknown, so a fragment pointing at it is not reported.
    @Test func fragmentOfAnUnreadableNoteIsNotChecked() {
        let link = problemIndex().links.first { $0.link.destination == "broken.md#anything" }
        let resolution = link?.resolution
        let problem = link?.problem
        #expect(resolution == .note(path: "broken.md", fragment: "anything"))
        #expect(problem == nil)
    }

    @Test func filesOverTheSizeCapAreNotRead() throws {
        let folder = try TemporaryFolder(files: ["big.md": "# Big note of some length\n", "small.md": "# S\n"])
        defer { folder.remove() }
        let index = try RepositoryIndex.build(root: folder.url, maxFileSize: 10)
        let notes = index.notes.keys.sorted()
        let unreadable = index.unreadable
        #expect(notes == ["small.md"])
        #expect(unreadable == [RepositoryIndex.UnreadableFile(path: "big.md", reason: .tooLarge)])
    }

    @Test func readerDataOverTheSizeCapIsTooLarge() {
        let snapshot = RepositorySnapshot(files: ["a.md"], directories: [])
        let index = RepositoryIndex.build(snapshot: snapshot, maxFileSize: 3) { _ in Data("# A\n".utf8) }
        let unreadable = index.unreadable
        #expect(unreadable == [RepositoryIndex.UnreadableFile(path: "a.md", reason: .tooLarge)])
    }

    @Test func fileSwappedForASymlinkAfterTheScanIsRefused() throws {
        let folder = try TemporaryFolder(files: ["a.md": "# A\n", "b.md": "# B\n"])
        defer { folder.remove() }
        let snapshot = try RepositorySnapshot.scan(folder.url)
        let swapped = folder.url.appendingPathComponent("b.md")
        try FileManager.default.removeItem(at: swapped)
        try FileManager.default.createSymbolicLink(at: swapped, withDestinationURL: folder.url.appendingPathComponent("a.md"))
        let index = RepositoryIndex.build(snapshot: snapshot, root: folder.url)
        let notes = index.notes.keys.sorted()
        let unreadable = index.unreadable
        #expect(notes == ["a.md"])
        #expect(unreadable == [RepositoryIndex.UnreadableFile(path: "b.md", reason: .readFailed)])
    }

    @Test func wikiFragmentsWithHashes() {
        let note = "# C# tips\n\n## Parent\n\n### Child\n\n"
        let links = "[[n#C# tips]] [[n#Parent#Child]] [[n#Parent#^block]] [[n#Parent#]] [[n#Parent#Nope]]\n"
        let snapshot = RepositorySnapshot(files: ["n.md"], directories: [])
        let index = RepositoryIndex.build(snapshot: snapshot) { _ in Data((note + links).utf8) }
        let problems = index.links.map(\.problem)
        let expected: [LinkProblem?] = [nil, nil, nil, nil, .missingAnchor]
        #expect(problems == expected)
    }

    @Test func checksALinkOfUnsavedText() {
        let index = index()
        let good = MarkdownDocument("[s](guides/setup.md#install)\n").links[0]
        let bad = MarkdownDocument("[s](guides/setup.md#nope)\n").links[0]
        let goodCheck = index.check(good, from: "readme.md")
        let badCheck = index.check(bad, from: "readme.md")
        #expect(goodCheck.problem == nil)
        #expect(goodCheck.resolution == .note(path: "guides/setup.md", fragment: "install"))
        #expect(badCheck.problem == .missingAnchor)
    }

    @Test func checksAnchorsToTheSameNoteAgainstItsCurrentText() {
        let snapshot = RepositorySnapshot(files: ["a.md", "b.md"], directories: [])
        let index = RepositoryIndex.build(snapshot: snapshot) { path in Data((path == "b.md" ? "# Old\n" : "").utf8) }
        let current = MarkdownDocument("# Fresh\n\n[x](#fresh) [y](a.md#fresh) [z](b.md#fresh) [w](#gone)\n")
        let problems = current.links.map { index.check($0, from: "a.md", current: current.summary).problem }
        let expected: [LinkProblem?] = [nil, nil, .missingAnchor, .missingAnchor]
        #expect(problems == expected)
    }

    @Test func backlinksCarryTheirLine() {
        let backlinks = index().backlinks(to: "guides/setup.md")
        let contexts = backlinks.map { context($0, Self.files[$0.source]!)?.text }
        let line = "See [setup](guides/setup.md#install), [gone](gone.md) and [[Setup#Nope]]."
        #expect(contexts == ["Back [home](../readme.md) or [here](#install).", line, line])
    }

    @Test func contextLinesEndAtAnyLineBreakAndAreTrimmed() {
        let snapshot = RepositorySnapshot(files: ["a.md", "b.md"], directories: [])
        let text = "first\r\n  \t[x](b.md) one\t\r[y](b.md)\r\n> [z](b.md)"
        let index = RepositoryIndex.build(snapshot: snapshot) { path in Data((path == "a.md" ? text : "").utf8) }
        let contexts = index.links.map { context($0, text)?.text }
        #expect(contexts == ["[x](b.md) one", "[y](b.md)", "> [z](b.md)"])
    }

    @Test func excerptsCarryTheLinksOfTheirLineAndTableRows() {
        let text = "| a | [x](b.md) [y](c.md) |\n|---|---|\n\n[z](b.md) [w][r] [y](c.md)\n\n[r]: c.md\n"
        let snapshot = RepositorySnapshot(files: ["a.md", "b.md", "c.md"], directories: [])
        let index = RepositoryIndex.build(snapshot: snapshot) { path in Data((path == "a.md" ? text : "").utf8) }
        let toB = index.backlinks(to: "b.md").map { context($0, text)?.excerpt }
        let rows = toB.map { $0?.isTableRow }
        let links = toB.map { $0?.links }
        #expect(rows == [true, false])
        #expect(links == [[6..<15, 16..<25], [0..<9, 10..<16, 17..<26]])
    }

    @Test func longContextLinesAreCut() {
        let line = String(repeating: "word ", count: 100) + "[x](b.md)"
        let snapshot = RepositorySnapshot(files: ["a.md", "b.md"], directories: [])
        let index = RepositoryIndex.build(snapshot: snapshot) { path in Data((path == "a.md" ? line : "").utf8) }
        let found = context(index.links[0], line)?.text ?? ""
        let length = found.count
        #expect(length == 161)
        #expect(found.hasSuffix("…"))
    }

    @Test func linksCarryTheirColumnAndExcerpt() {
        let links = index().backlinks(to: "guides/setup.md")
        let columns = links.map(\.column)
        let excerpts = links.map { context($0, Self.files[$0.source]!)!.excerpt }
        let contextColumns = links.map { context($0, Self.files[$0.source]!)?.column }
        let texts = excerpts.map(\.text)
        let marked = excerpts.map { excerpt in
            let utf16 = Array(excerpt.text.utf16)
            return String(decoding: utf16[excerpt.link], as: UTF16.self)
        }
        let line = "See [setup](guides/setup.md#install), [gone](gone.md) and [[Setup#Nope]]."
        #expect(columns == [29, 4, 58])
        #expect(contextColumns == [29, 4, 58])
        #expect(texts == ["Back [home](../readme.md) or [here](#install).", line, line])
        #expect(marked == ["[here](#install)", "[setup](guides/setup.md#install)", "[[Setup#Nope]]"])
        let cut = excerpts.map { $0.isCutBefore || $0.isCutAfter }
        #expect(cut == [false, false, false])
    }

    @Test func columnsCountUTF16AfterAnyLineBreak() {
        let snapshot = RepositorySnapshot(files: ["a.md", "b.md"], directories: [])
        let text = "x\r\n  🌱é [x](b.md) and [y](b.md)"
        let index = RepositoryIndex.build(snapshot: snapshot) { path in Data((path == "a.md" ? text : "").utf8) }
        let columns = index.links.map(\.column)
        let ranges = index.links.map { context($0, text)?.excerpt.link }
        #expect(columns == [6, 20])
        #expect(ranges == [6..<15, 20..<29])
    }

    @Test func excerptsOfLongLinesAreWindowsAroundTheLink() {
        let before = String(repeating: "a", count: 1000)
        let after = String(repeating: "é", count: 1000)
        let snapshot = RepositorySnapshot(files: ["a.md", "b.md"], directories: [])
        let text = before + " [x](b.md) " + after
        let index = RepositoryIndex.build(snapshot: snapshot) { path in Data((path == "a.md" ? text : "").utf8) }
        let link = index.links[0]
        guard let excerpt = context(link, text)?.excerpt else {
            Issue.record("no context")
            return
        }
        let utf16 = Array(excerpt.text.utf16)
        let marked = String(decoding: utf16[excerpt.link], as: UTF16.self)
        let length = excerpt.text.utf8.count
        #expect(link.column == 1001)
        #expect(marked == "[x](b.md)")
        #expect(excerpt.isCutBefore)
        #expect(excerpt.isCutAfter)
        #expect(length <= 2 * RepositoryIndex.excerptRadius + 9)
        #expect(!excerpt.text.contains("\u{FFFD}"))
    }
}
