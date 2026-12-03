import Testing
@testable import AnclaCore

@Suite struct InlineMathTests {
    func mathRanges(_ string: String) -> [ByteRange] {
        MarkdownDocument(string).math.map(\.range)
    }

    @Test func dollarsAroundALinkAreNotMath() {
        let document = MarkdownDocument("Set $USER then open [guide](./guide.md) and $HOME")
        #expect(document.math.isEmpty)
        #expect(document.links == [Link(kind: .inline, destination: "./guide.md", range: ByteRange(20, 39))])
    }

    @Test func dollarsAroundAWikiLinkAreNotMath() {
        let document = MarkdownDocument("Set $USER then open [[Guide]] and $HOME")
        #expect(document.math.isEmpty)
        #expect(document.links == [Link(kind: .wiki, destination: "Guide", range: ByteRange(20, 29))])
    }

    @Test func pricesAreNotMath() {
        #expect(mathRanges("It costs $5 and the other costs $10").isEmpty)
        #expect(mathRanges("$5 and $10").isEmpty)
    }

    @Test func spacedDollarsAreNotMath() {
        #expect(mathRanges("A $ b c $ d").isEmpty)
    }

    @Test func validInlineMathIsKept() {
        #expect(mathRanges("$x^2$") == [ByteRange(0, 5)])
        #expect(mathRanges("Area is $\\pi r^2$.") == [ByteRange(8, 17)])
        #expect(mathRanges("$`a+b`$") == [ByteRange(0, 7)])
    }

    @Test func closingDollarFollowedByADigitIsNotMath() {
        #expect(mathRanges("$x$5").isEmpty)
    }

    @Test func escapedDelimitersAreNotMath() {
        #expect(mathRanges("\\$x$").isEmpty)
        let document = MarkdownDocument("$x\\$")
        #expect(document.math.isEmpty)
        #expect(!document.hasSyntaxErrors)
    }

    @Test func anEscapedDollarInsideMathStaysInIt() {
        #expect(mathRanges("$x\\$y$") == [ByteRange(0, 6)])
    }

    @Test func emptyDelimitersAreNotMath() {
        #expect(mathRanges("$$").isEmpty)
        #expect(mathRanges("a $$ b").isEmpty)
    }

    @Test func aDollarInsideARejectedSpanPairsWithALaterOne() {
        #expect(mathRanges("$5 and $x$") == [ByteRange(7, 10)])
        #expect(mathRanges("$5 and $10 and $x$") == [ByteRange(15, 18)])
    }

    @Test func validMathAfterARejectedPairIsKept() {
        #expect(mathRanges("Pay $5 then $a$, $b$, $c$.") == [ByteRange(12, 15), ByteRange(17, 20), ByteRange(22, 25)])
        #expect(mathRanges("Price $5, formula $x$ and $y$.") == [ByteRange(18, 21), ByteRange(26, 29)])
        #expect(mathRanges("$5 $x$ $y$") == [ByteRange(3, 6), ByteRange(7, 10)])
    }

    @Test func validMathAndLinksAfterARejectedPairAreKept() {
        let document = MarkdownDocument("From $5 to $x$ and $y$ via [a](a.md)")
        #expect(document.math.map(\.range) == [ByteRange(11, 14), ByteRange(19, 22)])
        #expect(document.links == [Link(kind: .inline, destination: "a.md", range: ByteRange(27, 36))])
    }

    @Test func emptyDelimiterRunsAreNeverRejected() {
        let bytes = Array("$ a $".utf8)
        let rejected = MarkdownParser.rejectedDollarRuns(
            [0..<0, 0..<1, 4..<4, 4..<5], unclosed: [2..<2], regionStart: 0, length: bytes.count) { bytes[$0] }
        #expect(rejected == [0..<1])
    }

    @Test func emphasisAndCodeInsideARejectedSpanComeBack() {
        let parser = MarkdownParser()
        let text = SourceText("$a *b* c `d` $")
        let root = parser.parse(text).root
        let emphasis = root.descendants(ofKind: "emphasis").map { text.substring($0.range) }
        let code = root.descendants(ofKind: "code_span").map { text.substring($0.range) }
        #expect(root.descendants(ofKind: "latex_block").isEmpty)
        #expect(emphasis == ["*b*"])
        #expect(code == ["`d`"])
    }

    @Test func mathMayCrossLines() {
        #expect(mathRanges("$a\nb$") == [ByteRange(0, 5)])
        #expect(mathRanges("$a\r\nb$") == [ByteRange(0, 6)])
    }

    @Test func aRejectedSpanAcrossCRLFLinesRestoresLinksOnBothLines() {
        let document = MarkdownDocument("$a [one](one.md)\r\n[two](two.md) $\r\n")
        #expect(document.math.isEmpty)
        #expect(document.links.map(\.destination) == ["one.md", "two.md"])
        #expect(document.links.map(\.range) == [ByteRange(3, 16), ByteRange(18, 31)])
    }

    @Test func aRejectedSpanInABlockQuoteRestoresLinks() {
        let document = MarkdownDocument("> $5 [a](a.md)\n> and [b](b.md) $10\n")
        #expect(document.math.isEmpty)
        #expect(document.links.map(\.destination) == ["a.md", "b.md"])
    }

    @Test func aRejectedSpanInATableCellRestoresLinks() {
        let document = MarkdownDocument("| a |\n|---|\n| $5 [a](a.md) $10 |\n")
        #expect(document.math.isEmpty)
        #expect(document.links.map(\.destination) == ["a.md"])
    }

    @Test func aRejectedSpanInsideEmphasisRestoresLinks() {
        let document = MarkdownDocument("**from $5 to [a](a.md) $10**")
        #expect(document.math.isEmpty)
        #expect(document.links.map(\.destination) == ["a.md"])
    }

    @Test func displayMathKeepsItsLineBreaks() {
        let math = MarkdownDocument("$$\nx^2\n$$\n").math
        #expect(math == [MathSpan(isDisplay: true, range: ByteRange(0, 9))])
    }
}
