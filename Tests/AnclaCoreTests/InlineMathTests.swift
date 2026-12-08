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

    @Test func anEscapedDollarAfterValidMathDoesNotDropIt() {
        #expect(mathRanges("$5 $x$ \\$") == [ByteRange(3, 6)])
        #expect(mathRanges("From $5 to $a+b$, write \\$ for dollars") == [ByteRange(11, 16)])
        #expect(mathRanges("Pay $5 for $x$ (not \\$6)") == [ByteRange(11, 14)])
    }

    @Test func dollarsInsideCodeAndLinkDestinationsDoNotPair() {
        #expect(mathRanges("`$a` b$ and $c$").count == 1)
        #expect(mathRanges("[l](a$b.md) c$ and $d$").count == 1)
    }

    @Test func dollarPairsSkipAnOpeningWithoutAValidClosing() {
        let bytes = Array("$ a $b$ $$c$$".utf8)
        let pairs = MarkdownParser.dollarMathPairs([0..<1, 4..<5, 6..<7, 8..<10, 11..<13, 13..<13],
                                                   length: bytes.count) { bytes[$0] }
        let openings = pairs.map(\.opening)
        let closings = pairs.map(\.closing)
        #expect(openings == [4..<5, 8..<10])
        #expect(closings == [6..<7, 11..<13])
    }

    @Test func aRegionIsParsedAtMostThreeTimes() {
        let parser = MarkdownParser()
        let tree = parser.parse(SourceText(String(repeating: "$a$ $", count: 4000)))
        let parses = parser.mostInlineParses
        let math = tree.root.descendants(ofKind: "latex_block").count
        #expect(parses <= 3)
        #expect(math > 0)
    }

    @Test func aRegionWithoutDollarsIsParsedOnce() {
        let parser = MarkdownParser()
        _ = parser.parse(SourceText("plain [a](a.md) text\n\nmore *text*\n"))
        let parses = parser.mostInlineParses
        #expect(parses == 1)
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

    @Test func aSpanAroundALinkWithValidDelimitersIsNotMath() {
        let document = MarkdownDocument("$[x](u)$")
        #expect(document.math.isEmpty)
        #expect(document.links == [Link(kind: .inline, destination: "u", range: ByteRange(1, 7))])
    }

    @Test func dollarsAroundALinkInProseAreNotMath() {
        let document = MarkdownDocument("use $HOME and then [this note](x.md) with $PATH")
        #expect(document.math.isEmpty)
        #expect(document.links == [Link(kind: .inline, destination: "x.md", range: ByteRange(19, 36))])
    }

    @Test func aDollarInLinkTextDoesNotPairWithOneOutside() {
        let document = MarkdownDocument("[a $x](u) b$")
        #expect(document.math.isEmpty)
        #expect(document.links == [Link(kind: .inline, destination: "u", range: ByteRange(0, 9))])
    }

    @Test func mathOnBothSidesOfALinkIsKept() {
        let document = MarkdownDocument("$x$ and [l](u) and $y$")
        let math = document.math.map(\.range)
        #expect(math == [ByteRange(0, 3), ByteRange(19, 22)])
        #expect(document.links == [Link(kind: .inline, destination: "u", range: ByteRange(8, 14))])
    }

    @Test func mathInsideLinkTextIsKept() {
        let document = MarkdownDocument("[a $x$ b](u)")
        let math = document.math.map(\.range)
        #expect(math == [ByteRange(3, 6)])
        #expect(document.links == [Link(kind: .inline, destination: "u", range: ByteRange(0, 12))])
    }

    @Test func aSpanAroundAnImageAutolinkOrWikiLinkIsNotMath() {
        let image = MarkdownDocument("$![i](p.png)$")
        let autolink = MarkdownDocument("$<https://example.com>$")
        let wiki = MarkdownDocument("$[[Guide]]$")
        let display = MarkdownDocument("$$[x](u)$$")
        #expect(image.math.isEmpty)
        #expect(autolink.math.isEmpty)
        #expect(wiki.math.isEmpty)
        #expect(display.math.isEmpty)
        #expect(image.links == [Link(kind: .image, destination: "p.png", range: ByteRange(1, 12))])
        #expect(autolink.links == [Link(kind: .autolink, destination: "https://example.com", range: ByteRange(1, 22))])
        #expect(wiki.links == [Link(kind: .wiki, destination: "Guide", range: ByteRange(1, 10))])
        #expect(display.links == [Link(kind: .inline, destination: "u", range: ByteRange(2, 8))])
    }

    @Test func aSpanAroundADefinedReferenceIsNotMath() {
        let document = MarkdownDocument("$a [r] b$ and $[s][r]$\n\n[r]: r.md\n")
        #expect(document.math.isEmpty)
        let links = document.links.map { document.text.substring($0.range) }
        #expect(links == ["[r]", "[s][r]"])
    }

    @Test func bracketsWithoutADefinitionStayInMath() {
        #expect(mathRanges("$a [r] b$") == [ByteRange(0, 9)])
        #expect(mathRanges("$f[x]$") == [ByteRange(0, 6)])
    }

    @Test func aCodeSpanWinsOverAnEarlierDollar() {
        let parser = MarkdownParser()
        let text = SourceText("$a `b$ c` $d$")
        let root = parser.parse(text).root
        let math = root.descendants(ofKind: "latex_block").map { text.substring($0.range) }
        let code = root.descendants(ofKind: "code_span").map { text.substring($0.range) }
        #expect(math == ["$d$"])
        #expect(code == ["`b$ c`"])
    }

    @Test func runsOfThreeOrMoreDollarsNeverOpen() {
        #expect(mathRanges("$$$x$$$").isEmpty)
        #expect(mathRanges("$$$x$").isEmpty)
        #expect(mathRanges("$$$$x$$$$").isEmpty)
    }

    @Test func dollarsInsideAWikiLinkAreNotMath() {
        let document = MarkdownDocument("[[a $x$ b]]")
        #expect(document.math.isEmpty)
        #expect(document.links == [Link(kind: .wiki, destination: "a $x$ b", range: ByteRange(0, 11))])
    }

    @Test func aRejectedSpanDoesNotLendItsClosingDollarToTheNextPair() {
        // The run `$$` between the link and `y` is one delimiter of length two, with no partner of that length.
        let document = MarkdownDocument("$[x](u)$$y$")
        #expect(document.math.isEmpty)
        #expect(document.links == [Link(kind: .inline, destination: "u", range: ByteRange(1, 7))])
    }

    @Test func anUndefinedLabelNextToADefinedOneKeepsOnlyTheLink() {
        let around = MarkdownDocument("$[u] [r]$\n\n[r]: r.md\n")
        let beside = MarkdownDocument("$[u]$ [r]\n\n[r]: r.md\n")
        let aroundLinks = around.links.map { around.text.substring($0.range) }
        let besideLinks = beside.links.map { beside.text.substring($0.range) }
        let besideMath = beside.math.map(\.range)
        #expect(around.math.isEmpty)
        #expect(aroundLinks == ["[r]"])
        #expect(besideMath == [ByteRange(0, 5)])
        #expect(besideLinks == ["[r]"])
    }

    @Test func aLinkInATableCellBetweenDollarsIsKept() {
        let document = MarkdownDocument("| a |\n|---|\n| $x [l](u) y$ |\n")
        #expect(document.math.isEmpty)
        #expect(document.links.map(\.destination) == ["u"])
    }

    @Test func aPairOverTwoLinesWithALinkIsNotMath() {
        let document = MarkdownDocument("$a [l](u)\nb$\n")
        #expect(document.math.isEmpty)
        #expect(document.links == [Link(kind: .inline, destination: "u", range: ByteRange(3, 9))])
    }

    @Test func aLinkWithATitleOrADollarInItsDestinationIsKept() {
        let titled = MarkdownDocument("$[l](u \"t\")$")
        let dollar = MarkdownDocument("$a [l](p$q.md) b$ and $x$")
        let dollarMath = dollar.math.map(\.range)
        #expect(titled.math.isEmpty)
        #expect(titled.links == [Link(kind: .inline, destination: "u", range: ByteRange(1, 11))])
        #expect(dollarMath == [ByteRange(22, 25)])
        #expect(dollar.links == [Link(kind: .inline, destination: "p$q.md", range: ByteRange(3, 14))])
    }

    func parseTime(repeating count: Int) -> (elapsed: Duration, math: Int, links: Int) {
        let markdown = String(repeating: "$a [l](u) b$ [c $d](u) e$ $[[w]]$ $x$ ", count: count)
        let clock = ContinuousClock()
        var document: MarkdownDocument?
        let elapsed = clock.measure { document = MarkdownDocument(markdown) }
        return (elapsed, document?.math.count ?? 0, document?.links.count ?? 0)
    }

    @Test func manyDollarsAroundLinksParseInLinearTime() {
        _ = parseTime(repeating: 100)
        // The fastest of three runs at each size: a busy machine slows single runs, not all three.
        let small = (0..<3).map { _ in parseTime(repeating: 1_000) }.min { $0.elapsed < $1.elapsed }!
        let large = (0..<3).map { _ in parseTime(repeating: 2_000) }.min { $0.elapsed < $1.elapsed }!
        let ratio = large.elapsed / small.elapsed
        #expect(small.math == 1_000)
        #expect(large.math == 2_000)
        #expect(large.links == 6_000)
        #expect(ratio < 3.5)
        #expect(large.elapsed < .seconds(8))
    }
}
