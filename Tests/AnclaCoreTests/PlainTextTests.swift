import Testing
@testable import AnclaCore

@Suite struct PlainTextTests {
    func headingText(_ markdown: String) -> String {
        let text = SourceText(markdown)
        let tree = MarkdownParser().parse(text)
        guard let inline = tree.root.descendants(ofKind: "inline").first else { return "" }
        return PlainText.headingTitle(of: inline, in: text)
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

    @Test func closingSequenceIsFoundInTheSource() {
        #expect(headingText("## Use `#`\n") == "Use #")
        #expect(headingText("# foo \\#\n") == "foo #")
        #expect(headingText("# \\#\\#\n") == "##")
        #expect(headingText("# Title ##\n") == "Title")
        #expect(headingText("# ##\n") == "")
        #expect(headingText("# #\n") == "")
    }

    @Test func referencesAreDecoded() {
        #expect(headingText("# Tom &amp; Jerry\n") == "Tom & Jerry")
        #expect(headingText("# A &#35; B &#x41;\n") == "A # B A")
        #expect(headingText("# &unknown;\n") == "&unknown;")
        #expect(headingText("# a &#0; b\n") == "a \u{FFFD} b")
    }

    @Test func lineEndingsAreJoined() {
        #expect(PlainText.firstLine("a\r\nb") == "a")
        #expect(PlainText.firstLine("  a  \nb") == "a")
        #expect(headingText("a\r\nb\r\n===\r\n") == "a b")
        #expect(headingText("foo\\\nbar\n===\n") == "foo bar")
    }

    @Test func tagsAndNestedImages() {
        #expect(headingText("# a <b>c</b>\n") == "a c")
        #expect(headingText("# [![alt](i.png)](u.md)\n") == "alt")
    }
}
