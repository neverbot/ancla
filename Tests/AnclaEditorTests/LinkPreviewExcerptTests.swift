import AnclaCore
import AnclaEditor
import Foundation
import Testing

@Suite struct LinkPreviewExcerptTests {
    private func excerpt(
        _ text: String, fragment: String? = nil, maxLines: Int = 16, maxBytes: Int = 2400
    ) -> LinkPreviewExcerpt {
        LinkPreviewExcerpt.make(text, fragment: fragment, parser: MarkdownParser(), maxLines: maxLines, maxBytes: maxBytes)
    }

    @Test func startsAtTheNote() {
        let found = excerpt("# Kettles\n\nBoil water.\n")
        #expect(found.text == "# Kettles\n\nBoil water.")
        #expect(found.isCut == false)
        #expect(found.startsAtHeading == false)
    }

    @Test func skipsFrontMatterAndBlankLines() {
        let found = excerpt("---\ntitle: Teapots\n---\n\n\n# Teapots\nPour slowly.\n")
        #expect(found.text == "# Teapots\nPour slowly.")
    }

    @Test func skipsTOMLFrontMatter() {
        let found = excerpt("+++\ntitle = \"Cups\"\n+++\nCups hold tea.\n")
        #expect(found.text == "Cups hold tea.")
    }

    @Test func skipsAByteOrderMark() {
        let found = excerpt("\u{FEFF}First line.\nSecond line.\n")
        #expect(found.text == "First line.\nSecond line.")
    }

    @Test func stopsAtTheLineCap() {
        let found = excerpt("one\ntwo\nthree\nfour\n", maxLines: 2)
        #expect(found.text == "one\ntwo")
        #expect(found.isCut)
    }

    @Test func stopsAtTheByteCapOnALineEnd() {
        let found = excerpt("aaaa\nbbbb\ncccc\n", maxBytes: 12)
        #expect(found.text == "aaaa\nbbbb")
        #expect(found.isCut)
    }

    @Test func cutsALongFirstLineBetweenCharacters() {
        // Each "é" takes two bytes: a cap of five bytes keeps two of them.
        let found = excerpt("éééééé\n", maxBytes: 5)
        #expect(found.text == "éé")
        #expect(found.isCut)
    }

    @Test func anchoredLinkStartsAtItsSection() {
        let text = "# Garden\n\nIntro.\n\n## Water\n\nEvery morning.\n\n### Cans\n\nA fine rose.\n\n## Soil\n\nLoam.\n"
        let found = excerpt(text, fragment: "water")
        #expect(found.text == "## Water\n\nEvery morning.\n\n### Cans\n\nA fine rose.")
        #expect(found.startsAtHeading)
        #expect(found.isCut == false)
    }

    @Test func lastSectionRunsToTheEnd() {
        let found = excerpt("# A\n\nx\n\n## B\n\ny\n", fragment: "b")
        #expect(found.text == "## B\n\ny")
    }

    @Test func anchorMatchesIgnoringCaseAndByTitle() {
        let text = "# Tea\n\n## Green Tea\n\nSteep briefly.\n"
        let byAnchor = excerpt(text, fragment: "Green-Tea")
        #expect(byAnchor.startsAtHeading)
        let byTitle = excerpt(text, fragment: "Green Tea")
        #expect(byTitle.text == "## Green Tea\n\nSteep briefly.")
        let byPath = excerpt(text, fragment: "Tea#Green Tea")
        #expect(byPath.text == "## Green Tea\n\nSteep briefly.")
    }

    @Test func unknownAnchorShowsTheStart() {
        let found = excerpt("Plain start.\n\n## Later\n", fragment: "nowhere")
        #expect(found.text == "Plain start.\n\n## Later")
        #expect(found.startsAtHeading == false)
    }

    @Test func emptyNoteGivesEmptyExcerpt() {
        let found = excerpt("---\na: 1\n---\n")
        #expect(found.text.isEmpty)
        #expect(found.isCut == false)
    }

    @Test func keepsCarriageReturnLines() {
        let found = excerpt("one\r\ntwo\r\nthree\r\n", maxLines: 2)
        #expect(found.text == "one\r\ntwo")
    }
}

@Suite struct LinkPreviewLoaderTests {
    @Test func readsTheFileAndStylesTheExcerpt() async throws {
        let folder = try TemporaryFolder(files: ["kettle.md": "# Kettle\n\nUse *fresh* water.\n"])
        defer { folder.remove() }
        let loader = LinkPreviewLoader()
        let files = RepositoryFiles(root: folder.url)
        let preview = await loader.preview(of: "kettle.md", fragment: nil, unsaved: nil, files: files, index: nil)
        let text = preview?.excerpt.text
        #expect(text == "# Kettle\n\nUse *fresh* water.")
        let length = preview?.rendering.utf16Length
        #expect(length == 28)
    }

    @Test func prefersUnsavedText() async throws {
        let folder = try TemporaryFolder(files: ["kettle.md": "On disk.\n"])
        defer { folder.remove() }
        let loader = LinkPreviewLoader()
        let files = RepositoryFiles(root: folder.url)
        let preview = await loader.preview(of: "kettle.md", fragment: nil, unsaved: "Typed.\n", files: files, index: nil)
        let text = preview?.excerpt.text
        #expect(text == "Typed.")
    }

    @Test func refusesMissingAndLinkedFiles() async throws {
        let folder = try TemporaryFolder(files: ["real.md": "Real.\n"])
        defer { folder.remove() }
        try FileManager.default.createSymbolicLink(
            at: folder.url.appendingPathComponent("alias.md"), withDestinationURL: folder.url.appendingPathComponent("real.md"))
        let loader = LinkPreviewLoader()
        let files = RepositoryFiles(root: folder.url)
        let missing = await loader.preview(of: "gone.md", fragment: nil, unsaved: nil, files: files, index: nil)
        #expect(missing == nil)
        let linked = await loader.preview(of: "alias.md", fragment: nil, unsaved: nil, files: files, index: nil)
        #expect(linked == nil)
    }

    @Test func readsAgainWhenTheFileChanges() async throws {
        let folder = try TemporaryFolder(files: ["pot.md": "First.\n"])
        defer { folder.remove() }
        let loader = LinkPreviewLoader()
        let files = RepositoryFiles(root: folder.url)
        _ = await loader.preview(of: "pot.md", fragment: nil, unsaved: nil, files: files, index: nil)
        let url = folder.url.appendingPathComponent("pot.md")
        try Data("Second.\n".utf8).write(to: url)
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSinceNow: 60)], ofItemAtPath: url.path)
        let preview = await loader.preview(of: "pot.md", fragment: nil, unsaved: nil, files: files, index: nil)
        let text = preview?.excerpt.text
        #expect(text == "Second.")
    }
}
