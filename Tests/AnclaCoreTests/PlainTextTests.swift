import Testing
@testable import AnclaCore

@Suite struct PlainTextTests {
    func headingText(_ markdown: String) -> String {
        let text = SourceText(markdown)
        let tree = MarkdownParser().parse(text)
        let inline = tree.root.descendants(ofKind: "inline").first!
        return PlainText.headingTitle(PlainText.of(inline, in: text))
    }

    @Test func markupIsDropped() {
        #expect(headingText("# Some *emphasis* and **strong** and `code`\n") == "Some emphasis and strong and code")
    }

    @Test func linksKeepOnlyTheirText() {
        #expect(headingText("# See [the docs](./docs.md \"title\") now\n") == "See the docs now")
    }

    @Test func imagesKeepTheirDescription() {
        #expect(headingText("# An ![icon](i.png) here\n") == "An icon here")
    }

    @Test func escapesLoseTheirBackslash() {
        #expect(headingText("# Not \\*emphasis\\*\n") == "Not *emphasis*")
    }

    @Test func closingHashesAreDropped() {
        #expect(headingText("## Title ##\n") == "Title")
        #expect(headingText("## C# notes\n") == "C# notes")
    }
}
