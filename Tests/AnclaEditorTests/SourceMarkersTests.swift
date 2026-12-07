import AnclaCore
import Foundation
import Testing
import AnclaEditor

@Suite struct SourceMarkersTests {
    func muted(_ markdown: String) -> [String] {
        let text = SourceText(markdown)
        let tree = MarkdownParser().parse(text)
        let document = MarkdownDocument(text: text, tree: tree)
        let plan = StylePlanner(hidesHeadingMarkers: true).plan(document, tree: tree)
        let string = markdown as NSString
        return SourceMarkers.ranges(in: plan, text: string).map { string.substring(with: $0.nsRange) }
    }

    @Test func headingAndEmphasis() {
        let found = muted("# Title *one* **two** ~~three~~\n")
        #expect(found == ["# ", "*", "*", "**", "**", "~~", "~~"])
    }

    @Test func linkMarkupAndDestination() {
        let found = muted("See [text](a.md) and <https://example.org>.\n")
        let destination = found.joined().contains("](a.md)")
        #expect(destination)
        #expect(found.contains("["))
        #expect(found.contains("<"))
        #expect(found.contains(">"))
    }

    @Test func listsTasksQuotesAndBreaks() {
        let found = muted("- [ ] a\n1. b\n\n> c\n\n---\n")
        #expect(found.contains("- [ ]"))
        #expect(found.contains("1. "))
        #expect(found.contains("> "))
        #expect(found.contains("---"))
    }

    @Test func mathDollarsOnly() {
        let found = muted("Area $x^2$ here.\n")
        #expect(found == ["$", "$"])
    }

    @Test func displayMathDollars() {
        let found = muted("$$a+b$$\n")
        #expect(found == ["$$", "$$"])
    }

    @Test func escapesAndCode() {
        let found = muted("A \\* and `code`.\n\n```sh\nrun\n```\n")
        #expect(found.contains("\\"))
        #expect(found.contains("`"))
        let fences = found.filter { $0.hasPrefix("```") }
        #expect(fences.count == 2)
    }

    @Test func tablePipesAndDelimiterRow() {
        let found = muted("| a | b |\n|---|---|\n| 1 | 2 |\n")
        let pipes = found.joined().filter { $0 == "|" }.count
        let delimiterRow = found.joined().contains("|---|---|")
        #expect(pipes == 9)
        #expect(delimiterRow)
    }

    @Test func frontMatterFences() {
        let found = muted("---\ntitle: x\n---\n\nText\n")
        let fences = found.filter { $0.hasPrefix("---") }
        let content = found.joined().contains("title")
        #expect(fences.count == 2)
        #expect(!content)
    }

    @Test func sortedAndDisjoint() {
        let markdown = "# *a* [b](c) $d$\n"
        let text = SourceText(markdown)
        let tree = MarkdownParser().parse(text)
        let document = MarkdownDocument(text: text, tree: tree)
        let plan = StylePlanner(hidesHeadingMarkers: true).plan(document, tree: tree)
        let ranges = SourceMarkers.ranges(in: plan, text: markdown as NSString)
        let ordered = zip(ranges, ranges.dropFirst()).allSatisfy { $0.end <= $1.location }
        #expect(ordered)
    }
}
