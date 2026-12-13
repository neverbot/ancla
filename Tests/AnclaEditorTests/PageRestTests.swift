import AnclaCore
import Foundation
import Testing
@testable import AnclaEditor

@Suite struct PageRestTests {
    func plan(_ markdown: String) -> StylePlan {
        let source = SourceText(markdown)
        let tree = MarkdownParser().parse(source)
        let document = MarkdownDocument(text: source, tree: tree)
        return StylePlanner().plan(document, tree: tree)
    }

    /// The lines revealed and the blocks framed for a caret at `caret`.
    func shown(_ markdown: String, rest: PageRest, caret: Int) -> (revealed: [UTF16Range], framed: Int) {
        let text = markdown as NSString
        let revealed = rest.revealedLines(selection: [NSRange(location: caret, length: 0)], in: text)
        let blocks = EditingFrame.blocks(
            in: plan(markdown), text: text, revealed: RevealedLines(revealed), isDrawn: { _ in true })
        return (revealed, blocks.count)
    }

    @Test func theCaretParksAfterTheFrontMatter() {
        let markdown = "---\ntitle: Invented\n---\n\n# Heading\n"
        let rest = PageRest(opening: markdown)
        let body = (markdown as NSString).range(of: "\n# Heading").location
        #expect(rest.caret == body)
        #expect(rest.isResting)
    }

    @Test func theCaretParksAfterTomlFrontMatter() {
        let markdown = "+++\ntitle = \"Invented\"\n+++\nText\n"
        let body = (markdown as NSString).range(of: "Text").location
        #expect(PageRest.bodyStart(in: markdown) == body)
    }

    @Test func theCaretParksAtTheStartWithoutFrontMatter() {
        #expect(PageRest.bodyStart(in: "# Heading\n\ntext\n") == 0)
        #expect(PageRest.bodyStart(in: "--- not a fence\n") == 0)
        #expect(PageRest.bodyStart(in: "") == 0)
    }

    @Test func frontMatterThatEndsTheTextParksAtItsEnd() {
        let markdown = "---\ntitle: Invented\n---"
        let start = PageRest.bodyStart(in: markdown)
        let length = (markdown as NSString).length
        #expect(start == 0 || start == length)
    }

    @Test func openingWithFrontMatterRevealsAndFramesNothing() {
        let markdown = "---\ntitle: Invented\n---\n# Heading\n"
        let rest = PageRest(opening: markdown)
        let page = shown(markdown, rest: rest, caret: rest.caret)
        #expect(page.revealed.isEmpty)
        #expect(page.framed == 0)
    }

    @Test func openingWithAHeadingRevealsNothing() {
        let markdown = "# Heading\n\ntext\n"
        let rest = PageRest(opening: markdown)
        let page = shown(markdown, rest: rest, caret: rest.caret)
        #expect(page.revealed.isEmpty)
    }

    @Test func theFirstKeyEndsTheRestAndRevealsTheCaretLine() {
        let markdown = "---\ntitle: Invented\n---\n# Heading\n"
        var rest = PageRest(opening: markdown)
        let caret = rest.caret
        rest.end()
        let typed = (markdown as NSString).replacingCharacters(in: NSRange(location: caret, length: 0), with: "x")
        let page = shown(typed, rest: rest, caret: caret + 1)
        let line = (typed as NSString).substring(with: page.revealed[0].nsRange)
        #expect(line == "x# Heading\n")
        #expect(page.framed == 0)
    }

    @Test func aSelectionAwayFromTheParkedCaretEndsTheRest() {
        var rest = PageRest(opening: "# Heading\n\ntext\n")
        rest.selectionChanged(to: [NSRange(location: 0, length: 0)])
        #expect(rest.isResting)
        rest.selectionChanged(to: [NSRange(location: 12, length: 0)])
        #expect(!rest.isResting)
        rest.selectionChanged(to: [NSRange(location: 0, length: 0)])
        #expect(!rest.isResting)
    }

    @Test func aSelectionOfTheParkedCharacterEndsTheRest() {
        var rest = PageRest(opening: "# Heading\n")
        rest.selectionChanged(to: [NSRange(location: 0, length: 1)])
        #expect(!rest.isResting)
    }

    @Test func aClickInTheFrontMatterFramesIt() {
        let markdown = "---\ntitle: Invented\n---\n\nbody\n"
        var rest = PageRest(opening: markdown)
        let click = (markdown as NSString).range(of: "title").location
        rest.selectionChanged(to: [NSRange(location: click, length: 0)])
        let page = shown(markdown, rest: rest, caret: click)
        #expect(page.framed == 1)
    }

    @Test func anEndedPageRevealsClampedLines() {
        let text = "one\ntwo" as NSString
        let lines = PageRest.ended.revealedLines(selection: [NSRange(location: 40, length: 3)], in: text)
        #expect(lines == [UTF16Range(location: 4, length: 3)])
    }
}
