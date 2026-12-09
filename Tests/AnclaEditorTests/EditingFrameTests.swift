import AnclaCore
import Foundation
import Testing
@testable import AnclaEditor

@Suite struct EditingFrameTests {
    func plan(_ markdown: String) -> StylePlan {
        let source = SourceText(markdown)
        let tree = MarkdownParser().parse(source)
        let document = MarkdownDocument(text: source, tree: tree)
        return StylePlanner().plan(document, tree: tree)
    }

    /// The framed blocks with the caret at the first occurrence of `marker` in `markdown`.
    func framed(_ markdown: String, caretAt marker: String, drawn: Bool = true) -> [(String, FramedBlock.Kind)] {
        let text = markdown as NSString
        let caret = text.range(of: marker).location
        let line = UTF16Range(text.lineRange(for: NSRange(location: caret, length: 0)))
        let blocks = EditingFrame.blocks(
            in: plan(markdown), text: text, revealed: RevealedLines([line]), isDrawn: { _ in drawn })
        return blocks.map { (text.substring(with: $0.lines.nsRange), $0.kind) }
    }

    @Test func aTableIsFramedWhileTheCaretIsInIt() {
        let markdown = "intro\n\n| a | b |\n|---|---|\n| 1 | 2 |\n\nafter\n"
        let inside = framed(markdown, caretAt: "| 1")
        let texts = inside.map(\.0)
        let kinds = inside.map(\.1)
        #expect(texts == ["| a | b |\n|---|---|\n| 1 | 2 |"])
        #expect(kinds == [.table])
        let outside = framed(markdown, caretAt: "after")
        #expect(outside.isEmpty)
    }

    @Test func aFencedCodeBlockIsFramedWithItsFences() {
        let markdown = "text\n\n```swift\nlet x = 1\n```\n\nmore\n"
        let inside = framed(markdown, caretAt: "let x")
        let texts = inside.map(\.0)
        let kinds = inside.map(\.1)
        #expect(texts == ["```swift\nlet x = 1\n```"])
        #expect(kinds == [.code])
        let above = framed(markdown, caretAt: "text")
        #expect(above.isEmpty)
    }

    @Test func frontMatterIsFramed() {
        let markdown = "---\ntitle: Invented\n---\n\nbody\n"
        let inside = framed(markdown, caretAt: "title")
        let texts = inside.map(\.0)
        let kinds = inside.map(\.1)
        #expect(texts == ["---\ntitle: Invented\n---"])
        #expect(kinds == [.frontMatter])
    }

    @Test func displayMathOnItsOwnLinesIsFramedAndInlineMathIsNot() {
        let display = framed("before\n\n$$\nx^2\n$$\n\nafter\n", caretAt: "x^2")
        let kinds = display.map(\.1)
        #expect(kinds == [.math])
        let inline = framed("a sum $$x$$ in a sentence\n", caretAt: "sum")
        #expect(inline.isEmpty)
    }

    @Test func anImageAloneOnItsLineIsFramedOnlyWhenItIsDrawn() {
        let markdown = "text\n\n![a lake](lake.png)\n\nmore\n"
        let drawn = framed(markdown, caretAt: "lake")
        let texts = drawn.map(\.0)
        #expect(texts == ["![a lake](lake.png)"])
        let shownAsText = framed(markdown, caretAt: "lake", drawn: false)
        #expect(shownAsText.isEmpty)
    }

    @Test func paragraphsHeadingsAndListsAreNeverFramed() {
        let markdown = "# Title\n\nsome *words*\n\n- one\n- two\n"
        let heading = framed(markdown, caretAt: "Title")
        let paragraph = framed(markdown, caretAt: "words")
        let list = framed(markdown, caretAt: "two")
        #expect(heading.isEmpty)
        #expect(paragraph.isEmpty)
        #expect(list.isEmpty)
    }

    @Test func heldTablesKeepTheirLook() {
        let markdown = "| a |\n|---|\n| 1 |\n\nafter\n"
        let text = markdown as NSString
        let caret = text.range(of: "after").location
        let line = UTF16Range(text.lineRange(for: NSRange(location: caret, length: 0)))
        let blocks = EditingFrame.blocks(
            in: plan(markdown), text: text, revealed: RevealedLines([line]), heldTables: [0], isDrawn: { _ in true })
        let kinds = blocks.map(\.kind)
        #expect(kinds == [.table])
    }

    /// The blocks framed for a selection of `selected`, ranges of `markdown`, as `updateEditingFrame` asks for them.
    func editing(_ markdown: String, selected: [NSRange]) -> [String] {
        let text = markdown as NSString
        let lines = selected.map { UTF16Range(text.lineRange(for: $0)) }
        let shown = EditingFrame.blocks(
            in: plan(markdown), text: text, revealed: RevealedLines(lines), isDrawn: { _ in true })
        return EditingFrame.editing(shown, selected: lines, text: text).map { text.substring(with: $0.lines.nsRange) }
    }

    let twoBlocks = "intro\n\n| a | b |\n|---|---|\n| 1 | 2 |\n\n```\ncode\n\nmore\n```\n\nafter\n"

    @Test func aSelectionOverEveryBlockFramesNone() {
        let all = NSRange(location: 0, length: (twoBlocks as NSString).length)
        let framed = editing(twoBlocks, selected: [all])
        #expect(framed.isEmpty)
    }

    @Test func aSelectionFromABlockIntoTheTextAroundItFramesNone() {
        let text = twoBlocks as NSString
        let start = text.range(of: "| 1").location
        let end = text.range(of: "after").location
        let framed = editing(twoBlocks, selected: [NSRange(location: start, length: end - start)])
        #expect(framed.isEmpty)
    }

    @Test func aSelectionInsideOneBlockFramesIt() {
        let text = twoBlocks as NSString
        let start = text.range(of: "code").location
        let end = NSMaxRange(text.range(of: "more"))
        let framed = editing(twoBlocks, selected: [NSRange(location: start, length: end - start)])
        #expect(framed == ["```\ncode\n\nmore\n```"])
    }

    @Test func aCaretFramesTheBlockItIsIn() {
        let text = twoBlocks as NSString
        let table = editing(twoBlocks, selected: [NSRange(location: text.range(of: "| 1").location, length: 0)])
        #expect(table == ["| a | b |\n|---|---|\n| 1 | 2 |"])
        // The empty line inside the code block.
        let blank = NSMaxRange(text.range(of: "code\n"))
        let code = editing(twoBlocks, selected: [NSRange(location: blank, length: 0)])
        #expect(code == ["```\ncode\n\nmore\n```"])
        let outside = editing(twoBlocks, selected: [NSRange(location: text.range(of: "after").location, length: 0)])
        #expect(outside.isEmpty)
    }

    @Test func aReturnInsideABlockGrowsItsFrameAndMovesTheOnesAfter() {
        let blocks = [
            FramedBlock(lines: UTF16Range(location: 0, length: 10), kind: .code),
            FramedBlock(lines: UTF16Range(location: 20, length: 5), kind: .table),
        ]
        // A line break typed at offset 4.
        let typed = EditingFrame.adjusted(blocks, forEdit: UTF16Range(location: 4, length: 1), delta: 1)
        let lines = typed.map(\.lines)
        #expect(lines == [UTF16Range(location: 0, length: 11), UTF16Range(location: 21, length: 5)])
    }

    @Test func aLineBreakTypedAfterABlockLeavesItsFrame() {
        let blocks = [FramedBlock(lines: UTF16Range(location: 0, length: 10), kind: .code)]
        let typed = EditingFrame.adjusted(blocks, forEdit: UTF16Range(location: 10, length: 1), delta: 1)
        let lines = typed.map(\.lines)
        #expect(lines == [UTF16Range(location: 0, length: 10)])
    }

    @Test func aBlockTheEditRemovesIsDropped() {
        let blocks = [FramedBlock(lines: UTF16Range(location: 5, length: 10), kind: .table)]
        let deleted = EditingFrame.adjusted(blocks, forEdit: UTF16Range(location: 2, length: 0), delta: -15)
        #expect(deleted.isEmpty)
    }
}
