import AnclaCore
import AnclaEditor
import Testing

@Suite struct BacklinkContextTests {
    /// The excerpt of `line` whose link is the first occurrence of `link`.
    private func context(
        _ line: String, link: String, cutBefore: Bool = false, cutAfter: Bool = false, width: Int = 90
    ) -> BacklinkContext {
        let utf16 = Array(line.utf16)
        let target = Array(link.utf16)
        var start = 0
        while start + target.count <= utf16.count, Array(utf16[start..<start + target.count]) != target { start += 1 }
        let excerpt = RepositoryIndex.LinkExcerpt(
            text: line, link: start..<start + target.count, isCutBefore: cutBefore, isCutAfter: cutAfter)
        return BacklinkContext.make(excerpt, parser: MarkdownParser(), width: width)
    }

    private func underlined(_ context: BacklinkContext) -> String? {
        guard let range = context.underline else { return nil }
        return String(decoding: Array(context.text.utf16)[range], as: UTF16.self)
    }

    @Test func linksBecomeTheirTextAndMarkersGo() {
        let result = context("## See [the setup](guides/setup.md) for *more* details", link: "[the setup](guides/setup.md)")
        let marked = underlined(result)
        #expect(result.text == "See the setup for more details")
        #expect(marked == "the setup")
    }

    @Test func otherLinksAreTextWithoutUnderline() {
        let result = context("- [a](x.md) and [b](t.md), `code` and **c**", link: "[b](t.md)")
        let marked = underlined(result)
        #expect(result.text == "a and b, code and c")
        #expect(marked == "b")
    }

    @Test func wikiLinksShowTheirAlias() {
        let result = context("- [ ] buy [[Seeds|seed packets]] today", link: "[[Seeds|seed packets]]")
        let marked = underlined(result)
        #expect(result.text == "buy seed packets today")
        #expect(marked == "seed packets")
    }

    @Test func quotesAndByteOrderMark() {
        let result = context("\u{FEFF}> see [x](t.md)", link: "[x](t.md)")
        let marked = underlined(result)
        #expect(result.text == "see x")
        #expect(marked == "x")
    }

    @Test func cutExcerptsGetEllipses() {
        let result = context("words [x](t.md) words", link: "[x](t.md)", cutBefore: true, cutAfter: true)
        let marked = underlined(result)
        #expect(result.text == "…words x words…")
        #expect(marked == "x")
    }

    @Test func longLinesAreCutAroundTheLink() {
        let before = Array(repeating: "early", count: 40).joined(separator: " ")
        let after = Array(repeating: "late", count: 40).joined(separator: " ")
        let result = context(before + " [middle](t.md) " + after, link: "[middle](t.md)", width: 60)
        let marked = underlined(result)
        let length = result.text.count
        #expect(marked == "middle")
        #expect(result.text.hasPrefix("…"))
        #expect(result.text.hasSuffix("…"))
        #expect(length <= 62)
        #expect(!result.text.contains("… "))
        #expect(!result.text.contains(" …"))
    }

    @Test func shortLinesStayWhole() {
        let result = context("Back to [home](t.md).", link: "[home](t.md)")
        #expect(result.text == "Back to home.")
    }
}
