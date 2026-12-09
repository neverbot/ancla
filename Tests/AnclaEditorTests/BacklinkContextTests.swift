import AnclaCore
import AnclaEditor
import Testing

@Suite struct BacklinkContextTests {
    /// The UTF-16 range of the first occurrence of `part` in `line`.
    private func range(of part: String, in line: String) -> Range<Int> {
        let utf16 = Array(line.utf16)
        let target = Array(part.utf16)
        var start = 0
        while start + target.count <= utf16.count, Array(utf16[start..<start + target.count]) != target { start += 1 }
        return start..<start + target.count
    }

    /// The excerpt of `line` whose link is the first occurrence of `link`, with the first occurrences of `others`
    /// as the other links of the line.
    private func context(
        _ line: String, link: String, others: [String] = [], tableRow: Bool = false, cutBefore: Bool = false,
        cutAfter: Bool = false, width: Int = 90
    ) -> BacklinkContext {
        let target = range(of: link, in: line)
        let links = ([target] + others.map { range(of: $0, in: line) }).sorted { $0.lowerBound < $1.lowerBound }
        let excerpt = RepositoryIndex.LinkExcerpt(
            text: line, link: target, isCutBefore: cutBefore, isCutAfter: cutAfter, links: links,
            isTableRow: tableRow)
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

    @Test func tableRowsShowTheirCellsWithoutPipes() {
        let result = context("| South | [Tulips](t.md) | bulbs | 12 |", link: "[Tulips](t.md)", tableRow: true)
        let marked = underlined(result)
        #expect(result.text == "South · Tulips · bulbs · 12")
        #expect(marked == "Tulips")
    }

    @Test func tableRowsKeepEscapedPipesAndDropInlineMarkers() {
        let line = "| South | [Tulips](t.md) \\| *bulbs* | `12` |"
        let result = context(line, link: "[Tulips](t.md)", tableRow: true)
        let marked = underlined(result)
        #expect(result.text == "South · Tulips | bulbs · 12")
        #expect(marked == "Tulips")
    }

    @Test func tableRowsWithoutOuterPipesInQuotesAndLists() {
        let quoted = context("> | March | Sow [peas](t.md) |", link: "[peas](t.md)", tableRow: true)
        let bare = context("  North | [Roses](t.md)", link: "[Roses](t.md)", tableRow: true)
        let marked = underlined(bare)
        #expect(quoted.text == "March · Sow peas")
        #expect(bare.text == "North · Roses")
        #expect(marked == "Roses")
    }

    @Test func pipesOutsideTablesStay() {
        let result = context("Either [this](t.md) | or that", link: "[this](t.md)")
        #expect(result.text == "Either this | or that")
    }

    @Test func longTableRowsAreCutAroundTheLink() {
        let cells = (1...20).map { "cell \($0)" }
        let line = "| " + cells.joined(separator: " | ") + " | [mid](t.md) | " + cells.joined(separator: " | ") + " |"
        let result = context(line, link: "[mid](t.md)", tableRow: true, width: 40)
        let marked = underlined(result)
        let length = result.text.count
        #expect(marked == "mid")
        #expect(result.text.hasPrefix("…"))
        #expect(result.text.hasSuffix("…"))
        #expect(length <= 42)
        #expect(!result.text.contains("|"))
    }

    @Test func referenceLinksShowTheirText() {
        let line = "See the [harvest log][log], the [shed][] and [tools] today."
        let full = context(line, link: "[harvest log][log]", others: ["[shed][]", "[tools]"])
        let collapsed = context(line, link: "[shed][]", others: ["[harvest log][log]", "[tools]"])
        let shortcut = context(line, link: "[tools]", others: ["[harvest log][log]", "[shed][]"])
        let fullMarked = underlined(full)
        let collapsedMarked = underlined(collapsed)
        let shortcutMarked = underlined(shortcut)
        #expect(full.text == "See the harvest log, the shed and tools today.")
        #expect(fullMarked == "harvest log")
        #expect(collapsedMarked == "shed")
        #expect(shortcutMarked == "tools")
    }

    @Test func bracketsThatAreNotLinksStay() {
        let result = context("A [note] next to [x](t.md).", link: "[x](t.md)")
        #expect(result.text == "A [note] next to x.")
    }

    @Test func imagesShowTheirAlt() {
        let result = context("![Beds from above](img/beds.png) and ![the plan][plan] by [x](t.md)", link: "[x](t.md)",
                             others: ["![Beds from above](img/beds.png)", "![the plan][plan]"])
        #expect(result.text == "Beds from above and the plan by x")
    }

    @Test func headingsListsAndQuotesLoseTheirMarkers() {
        let heading = context("### The [beds](t.md) ###", link: "[beds](t.md)")
        let ordered = context("12. Water the [beds](t.md)", link: "[beds](t.md)")
        let task = context("- [x] Dig the [bed](t.md)", link: "[bed](t.md)")
        let quote = context("> > Read [this](t.md)", link: "[this](t.md)")
        #expect(heading.text == "The beds")
        #expect(ordered.text == "Water the beds")
        #expect(task.text == "Dig the bed")
        #expect(quote.text == "Read this")
    }

    @Test func emphasisCodeAndStrikethroughLoseTheirMarkers() {
        let result = context("A *soft* and **firm** ~~old~~ `ph` and _x_ [y](t.md)", link: "[y](t.md)")
        #expect(result.text == "A soft and firm old ph and x y")
    }

    @Test func indentedLinesAreNotCode() {
        let result = context("        - deep [item](t.md) *here*", link: "[item](t.md)")
        let marked = underlined(result)
        #expect(result.text == "deep item here")
        #expect(marked == "item")
    }
}
