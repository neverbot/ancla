@testable import AnclaCore
import Foundation
import Testing
@testable import AnclaEditor

@Suite struct StylePlannerTests {
    func plan(_ markdown: String) -> (StylePlan, NSString) {
        let text = SourceText(markdown)
        let tree = MarkdownParser().parse(text)
        let document = MarkdownDocument(text: text, tree: tree)
        let plan = StylePlanner().plan(document, tree: tree)
        return (plan, markdown as NSString)
    }

    func strings(_ ranges: [UTF16Range], in text: NSString) -> [String] {
        ranges.map { text.substring(with: $0.nsRange) }
    }

    @Test func headingMarkersHide() {
        let (hiding, text) = plan("# Title\n")
        let hidden = strings(hiding.markers.map(\.range), in: text)
        let hiddenVisibility = hiding.markers.map(\.offCaret)
        #expect(hidden == ["# "])
        #expect(hiddenVisibility == [.hidden])
        let roles = hiding.runs.map(\.role)
        #expect(roles.contains(.heading(level: 1)))
        let slugs = hiding.headings.map(\.slug)
        #expect(slugs == ["title"])
    }

    @Test func closingHashesAreMarkers() {
        let (plan, text) = plan("## Title ##\n")
        let markers = strings(plan.markers.map(\.range), in: text)
        #expect(markers == ["## ", " ##"])
    }

    @Test func hashesThatAreTextStay() {
        let (plan, text) = plan("# C# \\##\n")
        let markers = strings(plan.markers.filter { $0.kind == .heading }.map(\.range), in: text)
        #expect(markers == ["# "])
    }

    @Test func setextUnderlineDims() {
        let (plan, text) = plan("Title\n-----\nnext\n")
        let markers = plan.markers.filter { $0.kind == .heading }
        let lines = strings(markers.map(\.range), in: text)
        let visibility = markers.map(\.offCaret)
        #expect(lines == ["-----\n"])
        #expect(visibility == [.dimmed])
        let roles = plan.runs.map(\.role)
        #expect(roles.contains(.heading(level: 2)))
    }

    @Test func emphasisDelimitersHide() {
        let (plan, text) = plan("a *b* **c** ~~d~~ `e`\n")
        let markers = strings(plan.markers.map(\.range), in: text)
        let visibility = Set(plan.markers.map(\.offCaret))
        #expect(markers == ["*", "*", "**", "**", "~~", "~~", "`", "`"])
        #expect(visibility == [.hidden])
        let styled = plan.runs.filter { [.emphasis, .strong, .strikethrough, .codeSpan].contains($0.role) }
        let texts = strings(styled.map(\.range), in: text)
        #expect(texts == ["*b*", "**c**", "d", "`e`"])
    }

    @Test func inlineMarkupDimsOnTheCaretLine() {
        let (plan, _) = plan("a *b* **c** ~~d~~ `e` \\*\n")
        let caretLine = RevealedLines([UTF16Range(location: 0, length: 24)])
        let otherLine = RevealedLines([UTF16Range(location: 25, length: 0)])
        let onCaret = Set(plan.markers.map { MarkerVisibility.visibility(of: $0, revealed: caretLine) })
        let offCaret = Set(plan.markers.map { MarkerVisibility.visibility(of: $0, revealed: otherLine) })
        #expect(onCaret == [.dimmed])
        #expect(offCaret == [.hidden])
    }

    @Test func codeSpanOfABlankHidesItsBackticks() {
        let (plan, text) = plan("a ` ` b\n")
        let codeMarkers = plan.markers.filter { $0.kind == .code }
        let shown = strings(codeMarkers.map(\.range), in: text)
        let visibility = Set(codeMarkers.map(\.offCaret))
        #expect(shown == ["`", "`"])
        #expect(visibility == [.hidden])
    }

    /// The grammar reads no emphasis or code span with nothing between its delimiters, so the trees are built here.
    @Test func markupAroundNothingStaysDimmed() {
        func node(_ kind: String, _ start: Int, _ end: Int, _ children: [SyntaxNode] = []) -> SyntaxNode {
            SyntaxNode(kind: kind, range: ByteRange(start, end), children: children)
        }
        let cases: [(String, SyntaxNode)] = [
            ("**", node("strong_emphasis", 0, 2, [node("emphasis_delimiter", 0, 1), node("emphasis_delimiter", 1, 2)])),
            ("``", node("code_span", 0, 2, [node("code_span_delimiter", 0, 1), node("code_span_delimiter", 1, 2)])),
        ]
        for (markdown, inline) in cases {
            let text = SourceText(markdown)
            let root = node("document", 0, 2, [node("paragraph", 0, 2, [inline])])
            let tree = SyntaxTree(root: root, hasError: false, isTruncated: false)
            let plan = StylePlanner().plan(MarkdownDocument(text: text, tree: tree), tree: tree)
            let visibility = plan.markers.map(\.offCaret)
            #expect(visibility == [.dimmed])
        }
    }

    @Test func escapeBackslashHides() {
        let (plan, text) = plan("a \\* b\n")
        let escapes = plan.markers.filter { $0.kind == .escape }
        let shown = strings(escapes.map(\.range), in: text)
        let visibility = escapes.map(\.offCaret)
        #expect(shown == ["\\"])
        #expect(visibility == [.hidden])
    }

    @Test func bulletsAreReplacedAndNumbersDim() {
        let (plan, text) = plan("- a\n* b\n+ c\n\n1. d\n")
        let lists = plan.markers.filter { $0.kind == .list }
        let shown = strings(lists.map(\.range), in: text).map { $0.trimmingCharacters(in: .whitespaces) }
        let visibility = lists.map(\.offCaret)
        #expect(shown == ["-", "*", "+", "1."])
        #expect(visibility == [.replaced, .replaced, .replaced, .dimmed])
        let bulletLengths = lists.prefix(3).map(\.range.length)
        #expect(bulletLengths == [1, 1, 1])
    }

    @Test func bulletDimsOnTheCaretLine() {
        let (plan, _) = plan("- a\n")
        let bullet = plan.markers.first { $0.kind == .list }
        let onCaret = bullet.map { MarkerVisibility.visibility(of: $0, revealed: [UTF16Range(location: 2, length: 0)]) }
        let offCaret = bullet.map { MarkerVisibility.visibility(of: $0, revealed: [UTF16Range(location: 4, length: 0)]) }
        #expect(onCaret == .dimmed)
        #expect(offCaret == .replaced)
    }

    @Test func linkReferenceDefinitionIsDimmed() {
        let (plan, text) = plan("See [log].\n\n[log]: https://example.org/log \"Log\"\n\nAfter.\n")
        let definitions = plan.markers.filter { $0.kind == .definition }
        let lines = strings(definitions.map(\.range), in: text)
        let visibility = definitions.map(\.offCaret)
        #expect(lines == ["[log]: https://example.org/log \"Log\""])
        #expect(visibility == [.dimmed])
    }

    @Test func strikethroughLeavesItsDelimitersUnstruck() {
        let (plan, text) = plan("~~a *b* c~~ and ~d~\n")
        let struck = strings(plan.runs.filter { $0.role == .strikethrough }.map(\.range), in: text)
        #expect(struck == ["a *b* c", "d"])
    }

    @Test func inlineLinkKeepsOnlyItsText() {
        let (plan, text) = plan("see [the text](a.md \"t\") end\n")
        let visible = strings(plan.links.map(\.textRange), in: text)
        let markers = strings(plan.markers.map(\.range), in: text)
        let kinds = plan.markers.map(\.kind)
        #expect(visible == ["the text"])
        #expect(markers == ["[", "](a.md \"t\")"])
        #expect(kinds == [.link, .link])
    }

    @Test func undefinedReferenceIsPlainText() {
        let (plan, _) = plan("[x] and [y][z]\n")
        #expect(plan.links.isEmpty)
        #expect(plan.markers.isEmpty)
    }

    @Test func undefinedReferenceKeepsItsInlineStyles() {
        let (plan, text) = plan("(x[) and **Two** (y])\n")
        let strong = strings(plan.runs.filter { $0.role == .strong }.map(\.range), in: text)
        #expect(strong == ["**Two**"])
        #expect(plan.links.isEmpty)
    }

    @Test func referenceLinkHidesItsLabel() {
        let (plan, text) = plan("[x][r]\n\n[r]: b.md\n")
        let visible = strings(plan.links.map(\.textRange), in: text)
        let markers = strings(plan.markers.map(\.range), in: text)
        #expect(visible == ["x"])
        #expect(markers == ["[", "][r]", "[r]: b.md"])
    }

    @Test func collapsedAndShortcutReferences() {
        let (plan, text) = plan("[c][] [c]\n\n[c]: d.md\n")
        let visible = strings(plan.links.map(\.textRange), in: text)
        let markers = strings(plan.markers.map(\.range), in: text)
        #expect(visible == ["c", "c"])
        #expect(markers == ["[", "][]", "[", "]", "[c]: d.md"])
    }

    @Test func autolinkAndWikiLink() {
        let (plan, text) = plan("<https://example.org> [[Note|alias]] [[Other]]\n")
        let visible = strings(plan.links.map(\.textRange), in: text)
        let markers = strings(plan.markers.map(\.range), in: text)
        #expect(visible == ["https://example.org", "alias", "Other"])
        #expect(markers == ["<", ">", "[[Note|", "]]", "[[", "]]"])
    }

    @Test func linkRunsPointAtTheirLinks() {
        let (plan, text) = plan("[[Wiki]] then [b](b.md)\n")
        let pairs = plan.runs.compactMap { run -> String? in
            guard case .link(let index) = run.role else { return nil }
            let runText = text.substring(with: run.range.nsRange)
            let linkText = text.substring(with: plan.links[index].textRange.nsRange)
            return runText == linkText ? runText : nil
        }
        #expect(pairs == ["Wiki", "b"])
    }

    @Test func imageHidesItsSource() {
        let (plan, text) = plan("![a cat](img/cat.png)\n\ntext ![x](y.png) more\n")
        let alts = strings(plan.images.map(\.altRange), in: text)
        let alone = plan.images.map(\.isAlone)
        #expect(alts == ["a cat", "x"])
        #expect(alone == [true, false])
        let markers = strings(plan.markers.filter { $0.kind == .image }.map(\.range), in: text)
        #expect(markers == ["![", "](img/cat.png)", "![", "](y.png)"])
        let wholes = plan.runs.compactMap { run -> String? in
            if case .image = run.role { return text.substring(with: run.range.nsRange) } else { return nil }
        }
        #expect(wholes == ["![a cat](img/cat.png)", "![x](y.png)"])
    }

    @Test func fenceLinesHideWithTheirLineBreak() {
        let (plan, text) = plan("```swift\nlet a = 1\n```\nafter\n")
        let fences = plan.markers.filter { $0.kind == .fence }
        let lines = strings(fences.map(\.range), in: text)
        let owners = strings(fences.map(\.owner), in: text)
        #expect(lines == ["```swift\n", "```\n"])
        #expect(owners.allSatisfy { $0.hasPrefix("```swift\nlet a = 1\n```") })
        let roles = plan.runs.map(\.role)
        #expect(roles.contains(.codeBlock(language: "swift")))
    }

    @Test func fenceInsideAQuoteLeavesTheQuoteMarker() {
        let (plan, text) = plan("> ```\n> x\n> ```\n")
        let fences = strings(plan.markers.filter { $0.kind == .fence }.map(\.range), in: text)
        let quotes = plan.markers.filter { $0.kind == .quote }.count
        #expect(fences == ["```\n", "```\n"])
        #expect(quotes == 3)
    }

    @Test func fenceInsideAQuoteEndsWithItsClosingLine() {
        let (plan, text) = plan("> ```\n> x\n> ```\n> After.\n")
        let code = plan.runs.filter { $0.role == .codeBlock(language: nil) }
        let covered = strings(code.map(\.range), in: text)
        #expect(covered == ["```\n> x\n> ```\n"])
    }

    @Test func fenceInsideAListHidesItsIndentation() {
        let (plan, text) = plan("- a\n  ```\n  x\n  ```\n")
        let fences = strings(plan.markers.filter { $0.kind == .fence }.map(\.range), in: text)
        #expect(fences == ["  ```\n", "  ```\n"])
    }

    @Test func hiddenLinesKeepCRLFTogether() {
        let (plan, text) = plan("```\r\nx\r\n```\r\n\r\n| a |\r\n|---|\r\n| 1 |\r\n")
        let hidden = strings(plan.markers.filter { $0.offCaret == .hidden }.map(\.range), in: text)
        #expect(hidden == ["```\r\n", "```\r\n", "|---|\r\n"])
    }

    @Test func indentedCodeIsACodeBlock() {
        let (plan, _) = plan("    let a = 1\n")
        let roles = plan.runs.map(\.role)
        #expect(roles == [.codeBlock(language: nil)])
        let kinds = plan.markers.map(\.kind)
        #expect(kinds == [.codeIndent])
    }

    @Test func indentOfIndentedCodeHidesOnEachLine() {
        let (plan, text) = plan("    let a = 1\n\n        nested\n\tlet c = 3\n")
        let indents = plan.markers.filter { $0.kind == .codeIndent }
        let marks = strings(indents.map(\.range), in: text)
        #expect(marks == ["    ", "    ", "\t"])
        let visibility = Set(indents.map(\.offCaret))
        #expect(visibility == [.hidden])
        let owners = Set(indents.map(\.owner))
        let block = UTF16Range(location: 0, length: (text.length - 1))
        #expect(owners == [block])
    }

    @Test func indentOfCodeInsideAListOrQuoteFollowsTheContainer() {
        let (list, listText) = plan("- item\n\n      code\n        more\n")
        let listMarks = strings(list.markers.filter { $0.kind == .codeIndent }.map(\.range), in: listText)
        let listLocations = list.markers.filter { $0.kind == .codeIndent }.map(\.range.location)
        #expect(listMarks == ["    ", "    "])
        #expect(listLocations == [10, 21])
        let (quote, _) = plan("> q\n>\n>     code\n>     more\n")
        let quoteIndents = quote.markers.filter { $0.kind == .codeIndent }
        let quoteLocations = quoteIndents.map(\.range.location)
        let quoteLengths = quoteIndents.map(\.range.length)
        #expect(quoteLocations == [8, 19])
        #expect(quoteLengths == [4, 4])
    }

    @Test func indentedCodeEndsBeforeTheBlankLinesAfterIt() {
        let (plan, text) = plan("    a\n    b\n\n\nAfter.\n")
        let code = plan.runs.filter { $0.role == .codeBlock(language: nil) }
        let covered = strings(code.map(\.range), in: text)
        #expect(covered == ["    a\n    b\n"])
    }

    func codeIndents(_ markdown: String) -> (locations: [Int], marks: [String]) {
        let (plan, text) = plan(markdown)
        let indents = plan.markers.filter { $0.kind == .codeIndent }
        return (indents.map(\.range.location), strings(indents.map(\.range), in: text))
    }

    @Test func tabThatFillsAListIndentHides() {
        let (locations, marks) = codeIndents("- item\n\n\t  code\n\t  more\n")
        #expect(locations == [8, 16])
        #expect(marks == ["\t  ", "\t  "])
    }

    @Test func tabsInsideAQuoteHide() {
        let (locations, marks) = codeIndents("> q\n>\n>\t\tcode\n")
        #expect(locations == [8])
        #expect(marks == ["\t"])
    }

    @Test func aTabTheQuoteMarkerHoldsIsNotPartOfTheCodeIndent() {
        let (plan, _) = plan("> q\n>\n>\t\tcode\n")
        let ranges = plan.markers.filter { $0.kind == .quote || $0.kind == .codeIndent }.map(\.range)
        let markersAreDisjoint = !ranges.indices.contains { first in
            ranges.indices.contains { second in
                second > first && ranges[first].intersects(ranges[second])
            }
        }
        #expect(markersAreDisjoint)
    }

    @Test func mixedSpacesAndTabsHideFourColumns() {
        let (_, marks) = codeIndents("  \tlet a\n \t  let b\n")
        #expect(marks == ["  \t", " \t"])
    }

    @Test func nestedQuotesTakeTheirPrefixPerLine() {
        let (locations, marks) = codeIndents(">>     code\n> >     more\n")
        #expect(locations == [3, 16])
        #expect(marks == ["    ", "    "])
    }

    @Test func codeInAQuoteInAnOrderedItem() {
        let (locations, marks) = codeIndents("1. x\n\n   >     deep\n   >     deeper\n")
        #expect(locations == [11, 25])
        #expect(marks == ["    ", "    "])
    }

    @Test func quoteMarkersHide() {
        let (plan, text) = plan("> a\n> b\n")
        let quotes = plan.markers.filter { $0.kind == .quote }
        let marks = strings(quotes.map(\.range), in: text).map { $0.trimmingCharacters(in: .whitespaces) }
        #expect(marks == [">", ">"])
        let visibility = Set(quotes.map(\.offCaret))
        #expect(visibility == [.hidden])
    }

    @Test func lazyQuoteLinesHaveNoMarker() {
        let (plan, text) = plan("> a\nb\n> c\n")
        let quotes = plan.markers.filter { $0.kind == .quote }
        let locations = quotes.map(\.range.location)
        let marks = strings(quotes.map(\.range), in: text)
        #expect(locations == [0, 6])
        #expect(marks == ["> ", "> "])
    }

    @Test func nestedQuotesMarkEachLevelOnce() {
        let (plan, text) = plan("> > a\n> > b\n")
        let marks = strings(plan.markers.filter { $0.kind == .quote }.map(\.range), in: text)
        #expect(marks == ["> ", "> ", "> ", "> "])
        let starts = plan.markers.filter { $0.kind == .quote }.map(\.range.location)
        #expect(starts == [0, 2, 6, 8])
    }

    @Test func tasksBecomeBoxes() {
        let (plan, text) = plan("- [ ] a\n- [x] b\n- c\n")
        let boxes = plan.runs.compactMap { run -> String? in
            if case .taskBox = run.role { return text.substring(with: run.range.nsRange) } else { return nil }
        }
        #expect(boxes == ["[ ]", "[x]"])
        let taskMarkers = plan.markers.filter { $0.kind == .task }
        let visibility = taskMarkers.map(\.offCaret)
        #expect(visibility == [.hidden, .replaced, .hidden, .replaced])
        let listMarkers = strings(plan.markers.filter { $0.kind == .list }.map(\.range), in: text)
        let trimmed = listMarkers.map { $0.trimmingCharacters(in: .whitespaces) }
        #expect(trimmed == ["-"])
        let done = plan.runs.filter { $0.role == .task(done: true) }
        let doneText = strings(done.map(\.range), in: text).map { $0.trimmingCharacters(in: .newlines) }
        #expect(doneText == ["b"])
    }

    @Test func listItemPrefixesReachTheContent() {
        let (plan, text) = plan("1. one\n- [ ] two\n")
        let prefixes = plan.runs.compactMap { run -> String? in
            if case .listItem(let prefix) = run.role { return text.substring(with: prefix.nsRange) } else { return nil }
        }
        #expect(prefixes == ["1. ", "- [ ] "])
    }

    @Test func tablesKnowCellsPipesAndAlignment() {
        let (plan, text) = plan("| a | b |\n|---|:-:|\n| 1 | 22 |\n")
        let table = plan.tables[0]
        #expect(table.alignments == [.left, .center])
        let cells = table.cells.map { strings($0, in: text).map { $0.trimmingCharacters(in: .whitespaces) } }
        #expect(cells == [["a", "b"], ["1", "22"]])
        let pipes = plan.markers.filter { $0.kind == .tablePipe }.count
        #expect(pipes == 6)
        let delimiter = strings(plan.markers.filter { $0.kind == .tableDelimiter }.map(\.range), in: text)
        #expect(delimiter == ["|---|:-:|\n"])
        let rows = strings(plan.runs.filter { $0.role == .tableRow(table: 0) }.map(\.range), in: text)
        #expect(rows == ["| a | b |", "| 1 | 22 |"])
        let planned = strings(table.rows, in: text)
        #expect(planned == rows)
    }

    /// Every pipe and the delimiter row are markers of their own row's line.
    @Test func tableMarkersLieOnTheirRowLines() {
        let (plan, text) = plan("| a | b |\n|---|:-:|\n| 1 | 22 |\n")
        let tableMarkers = plan.markers.filter { $0.kind == .tablePipe || $0.kind == .tableDelimiter }
        let lines = tableMarkers.map { text.lineRange(for: NSRange(location: $0.range.location, length: 0)) }
        let inside = zip(tableMarkers, lines).allSatisfy { NSMaxRange($0.0.range.nsRange) <= NSMaxRange($0.1) }
        let pipes = strings(plan.markers.filter { $0.kind == .tablePipe }.map(\.range), in: text)
        #expect(inside)
        #expect(pipes == Array(repeating: "|", count: 6))
    }

    @Test func escapedPipesAreNotSeparators() {
        let (plan, _) = plan("| a | b |\n|---|--:|\n| \\| | c |\n")
        let table = plan.tables[0]
        let pipes = plan.markers.filter { $0.kind == .tablePipe }.count
        #expect(pipes == 6)
        #expect(table.alignments == [.left, .right])
    }

    @Test func thematicBreakIsReplaced() {
        let (plan, text) = plan("a\n\n---\n")
        let breaks = plan.markers.filter { $0.kind == .thematicBreak }
        let lines = strings(breaks.map(\.range), in: text)
        #expect(lines.first?.hasPrefix("---") == true)
        #expect(breaks.first?.offCaret == .replaced)
    }

    @Test func escapesMarkTheirBackslash() {
        let (plan, text) = plan("a \\* b $x$\n")
        let escapes = strings(plan.markers.filter { $0.kind == .escape }.map(\.range), in: text)
        #expect(escapes == ["\\"])
        let math = plan.runs.filter { $0.role == .math }
        let mathText = strings(math.map(\.range), in: text)
        #expect(mathText == ["$x$"])
    }

    @Test func dollarsAroundALinkStyleTheLink() {
        let (plan, text) = plan("$[x](u.md)$ and $y$\n")
        let links = strings(plan.links.map(\.textRange), in: text)
        let math = strings(plan.runs.filter { $0.role == .math }.map(\.range), in: text)
        #expect(links == ["x"])
        #expect(math == ["$y$"])
    }

    @Test func escapesInsideDestinationsAndTitlesAreHidden() {
        let (plan, text) = plan("[a](x\\_y.md \"t\\\"\") ![b](p\\_q.png)\n")
        let escapes = plan.markers.filter { $0.kind == .escape }.count
        let markers = strings(plan.markers.map(\.range), in: text)
        #expect(escapes == 0)
        #expect(markers == ["[", "](x\\_y.md \"t\\\"\")", "![", "](p\\_q.png)"])
    }

    @Test func emptyLinkTextKeepsItsMarkupDimmed() {
        let (plan, text) = plan("[](a.md) and ![](x.svg)\n")
        let markers = plan.markers.filter { $0.kind == .link || $0.kind == .image }
        let shown = strings(markers.map(\.range), in: text)
        let visibility = Set(markers.map(\.offCaret))
        #expect(shown == ["[](a.md)", "![](x.svg)"])
        #expect(visibility == [.dimmed])
    }

    @Test func manyImagesOnOneLineAreNotAlone() {
        let line = String(repeating: "![a](b.png) ", count: 3_000) + "\n"
        let text = SourceText(line)
        let tree = MarkdownParser().parse(text)
        let document = MarkdownDocument(text: text, tree: tree)
        let expected = document.links.filter { $0.kind == .image }.count
        let started = ContinuousClock.now
        let plan = StylePlanner().plan(document, tree: tree)
        let elapsed = ContinuousClock.now - started
        let count = plan.images.count
        let alone = plan.images.filter(\.isAlone).count
        #expect(expected > 1_000)
        #expect(count == expected)
        #expect(alone == 0)
        #expect(elapsed < .milliseconds(500))
    }

    @Test func anIndentedImageIsAlone() {
        let (plan, _) = plan("text\n  ![a](b.png)  \nmore\n")
        let alone = plan.images.map(\.isAlone)
        #expect(alone == [true])
    }

    @Test func rangesAreUTF16() {
        let (plan, _) = plan("é😀 *b*\n")
        let locations = plan.markers.map(\.range.location)
        #expect(locations == [4, 6])   // é is 1 UTF-16 unit, 😀 is 2, then a space
    }

    @Test func frontMatterIsMono() {
        let (plan, text) = plan("---\ntitle: x\n---\n# A\n")
        let front = plan.runs.filter { $0.role == .frontMatter }
        let body = strings(front.map(\.range), in: text)
        #expect(body.first?.hasPrefix("---\ntitle: x\n---") == true)
        let delimiters = strings(plan.markers.filter { $0.kind == .frontMatter }.map(\.range), in: text)
        #expect(delimiters == ["---", "---"])
    }

    @Test func deepNestingDoesNotOverflow() {
        let markdown = String(repeating: "> ", count: 300) + "a\n"
        let (plan, _) = plan(markdown)
        let quotes = plan.markers.filter { $0.kind == .quote }.count
        #expect(quotes > 0)
    }
}
