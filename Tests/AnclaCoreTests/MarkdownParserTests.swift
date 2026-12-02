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

    @Test func oneParserParsesManyDocuments() {
        for _ in 0..<3 {
            let (_, tree) = parse("text with `code`\n")
            #expect(tree.root.descendants(ofKind: "code_span").count == 1)
        }
    }
}
