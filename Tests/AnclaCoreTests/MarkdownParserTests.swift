import Testing
@testable import AnclaCore

@Suite struct MarkdownParserTests {
    let parser = MarkdownParser()

    func parse(_ string: String) -> (SourceText, SyntaxTree) {
        let text = SourceText(string)
        return (text, parser.parse(text))
    }

    @Test func blockAndInlineTreesAreMerged() {
        let (_, tree) = parse("# Hello *world*\n")
        #expect(tree.root.sExpression ==
            "(document (section (atx_heading (atx_h1_marker) (inline (emphasis (emphasis_delimiter) (emphasis_delimiter))))))")
        #expect(!tree.hasError)
    }

    @Test func emphasisInsideBracketsThatAreNotALinkIsKept() {
        let (text, tree) = parse("(x[) and **Two** (y])\n")
        let strong = tree.root.descendants(ofKind: "strong_emphasis").map { text.substring($0.range) }
        #expect(strong == ["**Two**"])
    }

    @Test func emptyTextIsAnEmptyDocument() {
        let (_, tree) = parse("")
        #expect(tree.root.sExpression == "(document)")
    }

    @Test func blockQuoteContinuationsAreCutOutOfInlineContent() {
        let (text, tree) = parse("> first [one](a.md)\n> second [two](b.md)\n")
        let destinations = tree.root.descendants(ofKind: "link_destination").map { text.substring($0.range) }
        #expect(destinations == ["a.md", "b.md"])
    }

    @Test func tableCellsAreParsedAsInlineContent() {
        let (text, tree) = parse("| a | [t](t.md) |\n|---|---|\n| 1 | 2 |\n")
        let destinations = tree.root.descendants(ofKind: "link_destination").map { text.substring($0.range) }
        #expect(destinations == ["t.md"])
    }

    @Test func rangesAreUTF8ByteOffsets() {
        let (text, tree) = parse("é [x](y.md)\n")
        let link = tree.root.descendants(ofKind: "inline_link").first
        #expect(link?.range == ByteRange(3, 12))
        #expect(link.map { text.substring($0.range) } == "[x](y.md)")
    }

    @Test func oneParserParsesDifferentDocumentsInSequence() {
        let (tableText, table) = parse("| a | [t](t.md) |\n|---|---|\n")
        #expect(table.root.descendants(ofKind: "link_destination").map { tableText.substring($0.range) } == ["t.md"])
        let (quoteText, quote) = parse("> q [l](l.md)\n> more\n")
        #expect(quote.root.descendants(ofKind: "link_destination").map { quoteText.substring($0.range) } == ["l.md"])
        let (_, plain) = parse("plain `code`\n")
        #expect(plain.root.descendants(ofKind: "code_span").count == 1)
    }

    @Test func deeplyNestedInlineContentIsTruncated() {
        let input = String(repeating: "*a ", count: 5000) + "x" + String(repeating: " b*", count: 5000)
        let (_, tree) = parse(input)
        #expect(tree.isTruncated)
        #expect(!tree.root.sExpression.isEmpty)
        #expect(!tree.root.descendants(ofKind: "emphasis").isEmpty)
    }

    @Test func ordinaryDocumentsAreNotTruncated() {
        let (_, tree) = parse("# Title\n\ntext *a **b** c*\n")
        #expect(!tree.isTruncated)
    }

    @Test func malformedInputReportsErrors() {
        let (_, tree) = parse("\0\0")
        #expect(tree.hasError)
        #expect(!tree.root.descendants(ofKind: "ERROR").isEmpty)
    }
}
