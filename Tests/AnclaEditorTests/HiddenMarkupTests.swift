import AnclaCore
import AnclaEditor
import AppKit
import Foundation
import Testing

/// Lines laid out by TextKit 2 with the markup hidden as the styled view hides it: they wrap where the visible text
/// alone would wrap.
@MainActor
@Suite struct HiddenMarkupTests {
    final class BreakDelegate: NSObject, NSTextLayoutManagerDelegate {
        func textLayoutManager(
            _ textLayoutManager: NSTextLayoutManager, shouldBreakLineBefore location: any NSTextLocation,
            hyphenating: Bool
        ) -> Bool {
            HiddenMarkup.allowsLineBreak(before: location, in: textLayoutManager)
        }
    }

    static let font = NSFont.monospacedSystemFont(ofSize: 12, weight: .regular)
    static let hiddenFont = NSFont.monospacedSystemFont(ofSize: 0.01, weight: .regular)
    static let advance = ("0" as NSString).size(withAttributes: [.font: font]).width

    /// The note with every marker that hides off the caret hidden.
    func styled(_ markdown: String) -> NSAttributedString {
        let text = SourceText(markdown)
        let tree = MarkdownParser().parse(text)
        let plan = StylePlanner().plan(MarkdownDocument(text: text, tree: tree), tree: tree)
        let storage = NSMutableAttributedString(string: markdown, attributes: [.font: Self.font])
        for marker in plan.markers where marker.offCaret == .hidden {
            storage.addAttributes(
                [.font: Self.hiddenFont, .foregroundColor: NSColor.clear, .anclaHidden: true],
                range: marker.range.nsRange)
        }
        return storage
    }

    /// The visible text of each line of `markdown` laid out in a column `columns` characters wide.
    func lines(_ markdown: String, columns: Double) -> [String] {
        let styled = styled(markdown)
        let content = NSTextContentStorage()
        let layout = NSTextLayoutManager()
        let delegate = BreakDelegate()
        layout.delegate = delegate
        let container = NSTextContainer(size: NSSize(width: columns * Self.advance, height: 10_000))
        container.lineFragmentPadding = 0
        layout.textContainer = container
        content.addTextLayoutManager(layout)
        content.textStorage?.setAttributedString(styled)
        layout.ensureLayout(for: layout.documentRange)
        var result: [String] = []
        layout.enumerateTextLayoutFragments(from: layout.documentRange.location, options: []) { fragment in
            let start = layout.offset(from: layout.documentRange.location, to: fragment.rangeInElement.location)
            for line in fragment.textLineFragments {
                let range = NSRange(location: start + line.characterRange.location, length: line.characterRange.length)
                var visible = ""
                styled.enumerateAttribute(.anclaHidden, in: range) { hidden, part, _ in
                    if hidden == nil { visible += (styled.string as NSString).substring(with: part) }
                }
                result.append(visible)
            }
            return true
        }
        _ = delegate
        return result
    }

    @Test func textAfterALinkStaysOnItsLineWhenItFits() {
        let wrapped = lines("Feed the [compost](beds/compost.md), turn it every week.", columns: 21.5)
        #expect(wrapped == ["Feed the compost, ", "turn it every week."])
    }

    @Test func punctuationAfterALinkStaysWithTheLinkText() {
        let wrapped = lines("Feed the [compost](beds/compost.md), turn it every week.", columns: 16.5)
        #expect(wrapped == ["Feed the ", "compost, turn it ", "every week."])
    }

    @Test func aLinkWithATitleWrapsAsItsText() {
        let wrapped = lines("Feed the [compost](compost.md \"the heap by the shed\"); turn it.", columns: 16.5)
        #expect(wrapped == ["Feed the ", "compost; turn ", "it."])
    }

    @Test func punctuationAfterAWikiLinkStaysWithItsLabel() {
        let wrapped = lines("Read the [[garden plan/beds|bed plan]], then sow.", columns: 16.5)
        #expect(wrapped == ["Read the bed ", "plan, then sow."])
    }

    @Test func punctuationAfterAnImageStaysWithItsAltText() {
        // Lines never break before a `!`, so the image's own `!` keeps it with the word before.
        let wrapped = lines("See the ![shed](images/shed.png), by the gate.", columns: 12.5)
        #expect(wrapped == ["See ", "the shed, by ", "the gate."])
    }

    @Test func emphasisAndCodeWrapAsTheirText() {
        let wrapped = lines("Water the **beans**, then the `tomatoes`; rest.", columns: 16.5)
        #expect(wrapped == ["Water the beans, ", "then the ", "tomatoes; rest."])
    }

    @Test func aLineStillBreaksBeforeHiddenMarkup() {
        let breaks = HiddenMarkup.allowsLineBreak(before: 4, in: styled("See [a](b), c."))
        let inside = HiddenMarkup.allowsLineBreak(before: 7, in: styled("See [a](b), c."))
        let after = HiddenMarkup.allowsLineBreak(before: 10, in: styled("See [a](b), c."))
        #expect(breaks)
        #expect(!inside)
        #expect(!after)
    }
}
