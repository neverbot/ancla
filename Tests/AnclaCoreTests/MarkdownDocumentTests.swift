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
}
