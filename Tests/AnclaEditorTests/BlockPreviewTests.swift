import AnclaCore
import Foundation
import Testing
@testable import AnclaEditor

@Suite struct HeldCommandTests {
    let delay = HeldCommand.delay

    @Test func commandHeldAlonePastTheDelayShows() {
        var held = HeldCommand()
        held.modifiersChanged(command: true, others: false, at: 10)
        let early = held.tick(at: 10 + delay / 2)
        #expect(early == false)
        #expect(held.shows == false)
        let late = held.tick(at: 10 + delay)
        #expect(late == true)
        #expect(held.shows == true)
    }

    @Test func releasingCommandHidesAtOnce() {
        var held = HeldCommand()
        held.modifiersChanged(command: true, others: false, at: 0)
        _ = held.tick(at: delay)
        held.modifiersChanged(command: false, others: false, at: delay + 1)
        #expect(held.shows == false)
        #expect(held.phase == .idle)
    }

    @Test func releasingCommandBeforeTheDelayNeverShows() {
        var held = HeldCommand()
        held.modifiersChanged(command: true, others: false, at: 0)
        held.modifiersChanged(command: false, others: false, at: delay / 2)
        let shown = held.tick(at: delay * 2)
        #expect(shown == false)
        #expect(held.shows == false)
    }

    @Test func aShortcutKeyCancelsUntilCommandIsReleased() {
        var held = HeldCommand()
        held.modifiersChanged(command: true, others: false, at: 0)
        held.otherInput()
        let afterShortcut = held.tick(at: delay * 3)
        #expect(afterShortcut == false)
        #expect(held.phase == .spent)
        // Still holding ⌘ after ⌘S never shows; releasing and holding again does.
        held.modifiersChanged(command: false, others: false, at: delay * 4)
        held.modifiersChanged(command: true, others: false, at: delay * 5)
        let again = held.tick(at: delay * 7)
        #expect(again == true)
    }

    @Test func aClickWithCommandCancels() {
        var held = HeldCommand()
        held.modifiersChanged(command: true, others: false, at: 0)
        held.otherInput()
        let shown = held.tick(at: delay)
        #expect(shown == false)
    }

    @Test func typingWhileShowingHides() {
        var held = HeldCommand()
        held.modifiersChanged(command: true, others: false, at: 0)
        _ = held.tick(at: delay)
        held.otherInput()
        #expect(held.shows == false)
        #expect(held.phase == .spent)
    }

    @Test func commandWithAnotherModifierNeverShows() {
        var held = HeldCommand()
        held.modifiersChanged(command: true, others: true, at: 0)
        let together = held.tick(at: delay)
        #expect(together == false)
        // Another modifier added while waiting spends the press too.
        var later = HeldCommand()
        later.modifiersChanged(command: true, others: false, at: 0)
        later.modifiersChanged(command: true, others: true, at: delay / 2)
        later.modifiersChanged(command: true, others: false, at: delay / 2 + 0.01)
        let shown = later.tick(at: delay * 2)
        #expect(shown == false)
    }

    @Test func otherModifiersAloneDoNothing() {
        var held = HeldCommand()
        held.modifiersChanged(command: false, others: true, at: 0)
        let shown = held.tick(at: delay)
        #expect(shown == false)
        #expect(held.phase == .idle)
    }

    @Test func inputWithoutCommandLeavesItIdle() {
        var held = HeldCommand()
        held.otherInput()
        #expect(held.phase == .idle)
    }

    @Test func resetForgetsThePress() {
        var held = HeldCommand()
        held.modifiersChanged(command: true, others: false, at: 0)
        _ = held.tick(at: delay)
        held.reset()
        #expect(held.shows == false)
        #expect(held.phase == .idle)
    }

    @Test func theDelayCoversAShortcutChord() {
        let chord = 0.2
        let longest = 0.35
        #expect(delay > chord)
        #expect(delay < longest)
    }
}

@Suite struct BlockPreviewTests {
    func plan(_ markdown: String) -> StylePlan {
        let source = SourceText(markdown)
        let tree = MarkdownParser().parse(source)
        let document = MarkdownDocument(text: source, tree: tree)
        return StylePlanner().plan(document, tree: tree)
    }

    /// The framed block with the caret at the first occurrence of `marker`, and whether it can be previewed.
    func previewable(_ markdown: String, caretAt marker: String) -> Bool? {
        let text = markdown as NSString
        let caret = text.range(of: marker).location
        let line = UTF16Range(text.lineRange(for: NSRange(location: caret, length: 0)))
        let planned = plan(markdown)
        let blocks = EditingFrame.blocks(in: planned, text: text, revealed: RevealedLines([line]), isDrawn: { _ in true })
        guard let block = blocks.first else { return nil }
        return BlockPreview.isPreviewable(block, in: planned)
    }

    @Test func displayMathTablesAndDiagramsArePreviewable() {
        let display = previewable("a\n\n$$\nx^2\n$$\n\nb\n", caretAt: "x^2")
        #expect(display == true)
        let fenced = previewable("a\n\n```math\nx^2\n```\n\nb\n", caretAt: "x^2")
        #expect(fenced == true)
        let table = previewable("a\n\n| a | b |\n|---|---|\n| 1 | 2 |\n\nb\n", caretAt: "| 1")
        #expect(table == true)
        let diagram = previewable("a\n\n```mermaid\ngraph TD\n  A --> B\n```\n\nb\n", caretAt: "A -->")
        #expect(diagram == true)
    }

    @Test func otherCodeFrontMatterAndImagesAreNot() {
        let code = previewable("a\n\n```swift\nlet x = 1\n```\n\nb\n", caretAt: "let x")
        #expect(code == false)
        let plain = previewable("a\n\n```\nplain\n```\n\nb\n", caretAt: "plain")
        #expect(plain == false)
        let front = previewable("---\ntitle: Invented\n---\n\nbody\n", caretAt: "title")
        #expect(front == false)
        let image = previewable("a\n\n![pond](pond.png)\n\nb\n", caretAt: "pond]")
        #expect(image == false)
    }

    @Test func thePreviewedBlockRevealsNoLines() {
        let text = "a\n\n$$\nx^2\n$$\n\nb\n" as NSString
        let block = FramedBlock(lines: UTF16Range(location: 3, length: 9), kind: .math)
        let inside = UTF16Range(text.lineRange(for: NSRange(location: 6, length: 0)))
        let after = UTF16Range(text.lineRange(for: NSRange(location: 14, length: 0)))
        let hidden = BlockPreview.revealed([inside], previewing: block)
        #expect(hidden.isEmpty)
        let kept = BlockPreview.revealed([inside, after], previewing: block)
        #expect(kept == [after])
        let none = BlockPreview.revealed([inside], previewing: nil)
        #expect(none == [inside])
    }
}
