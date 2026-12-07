import Testing
@testable import AnclaCore

@Suite struct MarkdownDocumentTests {
    @Test func headingsHaveLevelsTitlesAndAnchors() {
        let document = MarkdownDocument("# One\n\n## Two `x` ##\n\nThree\n-----\n\n# One\n")
        #expect(document.headings.map(\.level) == [1, 2, 2, 1])
        #expect(document.headings.map(\.title) == ["One", "Two x", "Three", "One"])
        #expect(document.headings.map(\.slug) == ["one", "two-x", "three", "one-1"])
    }

    @Test func frontMatterIsRecognised() {
        let document = MarkdownDocument("---\ntitle: x\n---\n# Body\n")
        #expect(document.frontMatter?.format == .yaml)
        let source = document.frontMatter.map { document.text.substring($0.range) }
        #expect(source?.hasPrefix("---\ntitle: x\n---") == true)
        #expect(document.headings.map(\.title) == ["Body"])
    }

    @Test func linksOfEveryKindInDocumentOrder() {
        let markdown = """
        See [a](./a.md), ![pic](img/p.png), <https://example.com>, [b][ref], [ref][], [ref] and [[Wiki Note|alias]].
        Not links: [unknown], [ ] and `[[code]]`.

        [ref]: <./b c.md> "title"
        """
        let document = MarkdownDocument(markdown)
        #expect(document.links.map(\.kind) == [.inline, .image, .autolink, .reference, .reference, .reference, .wiki])
        #expect(document.links.map(\.destination) ==
            ["./a.md", "img/p.png", "https://example.com", "<./b c.md>", "<./b c.md>", "<./b c.md>", "Wiki Note"])
    }

    @Test func localPathsOfHTMLImagesAndAnchorsAreLinks() {
        let markdown = """
        <p align="center">
          <img src="./a b.png" width="10">
          <a href=b.md>B</a>
          <img src="https://example.com/x.png">
        </p>

        Text <IMG SRC='c.png'/> and <a title="x" href="d.md#Part">d</a>, <a href="mailto:x@example.com">m</a>.

        <!-- <img src="no.png"> -->

        `<img src="code.png">` <a name="top">t</a> <a href="">e</a>

        ```
        <img src="fenced.png">
        ```

        | <img src="cell.png"> |
        |---|

        <a href="e&amp;f.md">e</a> <img alt="src=x.png">
        """
        let document = MarkdownDocument(markdown)
        let html = document.links.filter { $0.kind == .html }
        let destinations = html.map(\.destination)
        let lines = html.map { document.text.line(ofByte: $0.range.start) }
        let starts = html.map { document.text.substring(ByteRange($0.range.start, $0.range.start + 4)) }
        #expect(destinations == ["./a b.png", "b.md", "c.png", "d.md#Part", "cell.png", "e&amp;f.md"])
        #expect(lines == [2, 3, 7, 7, 17, 20])
        #expect(starts == ["<img", "<a h", "<IMG", "<a t", "<img", "<a h"])
    }

    @Test func linksWithSpacesInTheirDestinationAreFound() {
        let markdown = """
        [Other note](./other note.md) and ![Shot 1](./Shot 1.png).
        Fine: [t](a.md "title") [u](<a b.md>) [v](a.md 'x') [w](a.md (x)) `[c](d e)` [ok](ok.md) $[m](a b)$
        \\[esc](a b) [x [y] z](q r) [more](a.md "t" more) [[wiki note]](a b) [tab](a\tb)

            [indented](a b)

        ```
        [fenced](a b)
        ```

        | [cell](c d) | <a title="[h](a b)">h</a> |
        |---|---|
        """
        let document = MarkdownDocument(markdown)
        let found = document.summary.unescapedSpaces
        let destinations = found.map(\.destination)
        let kinds = found.map(\.kind)
        let texts = found.map { document.text.substring($0.range) }
        let lines = found.map { document.text.line(ofByte: $0.range.start) }
        #expect(destinations == ["./other note.md", "./Shot 1.png", "q r", "a.md \"t\" more", "a\tb", "c d"])
        #expect(kinds == [.inline, .image, .inline, .inline, .inline, .inline])
        #expect(texts.first == "[Other note](./other note.md)")
        #expect(texts.dropFirst().first == "![Shot 1](./Shot 1.png)")
        #expect(lines == [1, 1, 3, 3, 3, 11])
        let linkDestinations = document.links.map(\.destination)
        let linksTheLostOne = linkDestinations.contains("./other note.md")
        #expect(linksTheLostOne == false)
    }

    @Test func aDefinedShortcutWithASpacedDestinationIsLinkedAndReported() {
        let document = MarkdownDocument("[ref](a b)\n\n[ref]: real.md\n")
        let links = document.links.map { [$0.kind.rawValue, $0.destination, document.text.substring($0.range)] }
        let lost = document.summary.unescapedSpaces.map { [$0.kind.rawValue, $0.destination, document.text.substring($0.range)] }
        #expect(links == [["reference", "real.md", "[ref]"]])
        #expect(lost == [["inline", "a b", "[ref](a b)"]])
    }

    @Test func manyOpeningBracketsScanInLinearTime() {
        let clock = ContinuousClock()
        let brackets = [UInt8](repeating: UInt8(ascii: "["), count: 100_000)
        let parentheses = Array(String(repeating: "[a](", count: 25_000).utf8)
        var found = 0
        let elapsed = clock.measure {
            found += UnescapedSpaceScanner.scan(brackets, in: ByteRange(0, brackets.count), excluding: []).count
            found += UnescapedSpaceScanner.scan(parentheses, in: ByteRange(0, parentheses.count), excluding: []).count
        }
        #expect(found == 0)
        #expect(elapsed < .seconds(2))
    }

    @Test func manyWikiLinksAndReferencesBuildInLinearTime() {
        let markdown = (0..<20_000).map { "[[n\($0)]] [r]\n" }.joined(separator: "\n") + "\n[r]: r.md\n"
        let clock = ContinuousClock()
        var document: MarkdownDocument?
        let elapsed = clock.measure { document = MarkdownDocument(markdown) }
        let count = document?.links.count ?? 0
        #expect(count == 40_000)
        #expect(elapsed < .seconds(8))
    }

    @Test func linksInsideHeadingsQuotesAndTablesAreFound() {
        let document = MarkdownDocument("# See [h](h.md)\n\n> [q](q.md)\n\n| [t](t.md) |\n|---|\n")
        #expect(document.links.map(\.destination) == ["h.md", "q.md", "t.md"])
    }

    @Test func tasksKnowWhetherTheyAreDone() {
        let document = MarkdownDocument("- [ ] write *it*\n- [x] read\n- plain item\n")
        #expect(document.tasks.map(\.title) == ["write it", "read"])
        #expect(document.tasks.map(\.isDone) == [false, true])
    }

    @Test func codeBlocksAndMath() {
        let document = MarkdownDocument("```swift\nlet a = \"[[no]]\"\n```\n\n    indented\n\nInline $x^2$ and $$y$$.\n")
        #expect(document.codeBlocks.map(\.language) == ["swift", nil])
        #expect(document.math.map(\.isDisplay) == [false, true])
        #expect(document.links.isEmpty)
    }

    @Test func wellFormedTextHasNoSyntaxErrors() {
        #expect(!MarkdownDocument("# Title\n\nText.\n").hasSyntaxErrors)
    }

    @Test func wikiEmbedsAreFoundInsideImageSyntax() {
        let document = MarkdownDocument("see ![[a.png]] here and ![[b|x]]")
        #expect(document.links.map(\.kind) == [.wikiEmbed, .wikiEmbed])
        #expect(document.links.map(\.destination) == ["a.png", "b"])
    }

    @Test func referenceImagesResolveThroughDefinitions() {
        let document = MarkdownDocument("![alt][r] ![r][] ![r]\n\n[r]: r.png")
        #expect(document.links.map(\.kind) == [.image, .image, .image])
        #expect(document.links.map(\.destination) == ["r.png", "r.png", "r.png"])
        #expect(MarkdownDocument("![nothing]").links.isEmpty)
    }

    @Test func referencesInsideWikiLinksAreNotLinks() {
        let document = MarkdownDocument("[[Note]]\n\n[Note]: n.md")
        #expect(document.links.map(\.kind) == [.wiki])
    }

    @Test func footnotesAreNotLinks() {
        #expect(MarkdownDocument("Text[^1]\n\n[^1]: note").links.isEmpty)
    }

    @Test func deepNestingDoesNotExhaustTheStack() {
        let quoted = MarkdownDocument(String(repeating: "> ", count: 100) + "[a](a.md)\n")
        #expect(quoted.links.map(\.destination) == ["a.md"])
        let emphasis = MarkdownDocument("# " + String(repeating: "*a ", count: 300) + "x" + String(repeating: " b*", count: 300))
        #expect(emphasis.headings.count == 1)
    }

    @Test func truncationIsReported() {
        #expect(MarkdownDocument(String(repeating: "> ", count: 300) + "x\n").isTruncated)
        #expect(!MarkdownDocument("# Title\n\n> quote\n").isTruncated)
    }

    @Test func linkTextWithBracketsIsAGrammarLimitation() {
        #expect(!MarkdownDocument("[see [b] c](z.md)").links.contains { $0.destination == "z.md" })
    }

    @Test func definitionLabeledXIsAGrammarLimitation() {
        let document = MarkdownDocument("[x]: y.md\n\nUse [x].")
        #expect(document.links.isEmpty)
    }

    @Test func labelsMatchByCaseFoldingAndWhitespaceCollapse() {
        #expect(MarkdownDocument("[STRASSE][]\n\n[Straße]: s.md").links.map(\.destination) == ["s.md"])
        #expect(MarkdownDocument("[a  b][]\n\n[A B]: ab.md").links.map(\.destination) == ["ab.md"])
    }

    @Test func firstDefinitionWins() {
        let document = MarkdownDocument("[r]\n\n[r]: one.md\n[r]: two.md")
        #expect(document.links.map(\.destination) == ["one.md"])
    }

    @Test func definitionsInQuotesAndListItemsApplyEverywhere() {
        let document = MarkdownDocument("Use [q] and [l].\n\n> [q]: q.md\n\n- [l]: l.md\n")
        #expect(document.links.map(\.destination) == ["q.md", "l.md"])
    }

    @Test func tasksNestedInListsAndQuotes() {
        let document = MarkdownDocument("- a\n  - [ ] inner\n\n> - [x] quoted\n")
        #expect(document.tasks.map(\.title) == ["inner", "quoted"])
        #expect(document.tasks.map(\.isDone) == [false, true])
    }

    @Test func tomlFrontMatter() {
        let document = MarkdownDocument("+++\ntitle = 'x'\n+++\n")
        #expect(document.frontMatter?.format == .toml)
    }

    @Test func malformedBytesReportSyntaxErrors() {
        #expect(MarkdownDocument("\0\0").hasSyntaxErrors)
    }

    @Test func veryDeepEmphasisInHeadingsAndTasks() {
        let deep = String(repeating: "*a ", count: 5000) + "x" + String(repeating: " b*", count: 5000)
        let heading = MarkdownDocument("# " + deep)
        #expect(heading.headings.count == 1)
        let headingTitle = heading.headings.first?.title ?? ""
        #expect(headingTitle.count > 0)
        let task = MarkdownDocument("- [ ] " + deep)
        #expect(task.tasks.count == 1)
        let taskTitle = task.tasks.first?.title ?? ""
        #expect(taskTitle.count > 0)
    }

    @Test func labelsCollapseCRLF() {
        let document = MarkdownDocument("[a b][]\r\n\r\n[a\r\nb]: ab.md\r\n")
        #expect(document.links.map(\.destination) == ["ab.md"])
    }

    @Test func documentFromAnExistingTree() {
        let text = SourceText("# Title\n\n[a](b.md)\n")
        let tree = MarkdownParser().parse(text)
        let document = MarkdownDocument(text: text, tree: tree)
        let titles = document.headings.map(\.title)
        let destinations = document.links.map(\.destination)
        #expect(titles == ["Title"])
        #expect(destinations == ["b.md"])
    }
}
