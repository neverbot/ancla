import Testing
@testable import AnclaCore

@Suite struct WikiLinkScannerTests {
    func scan(_ string: String, in range: ByteRange? = nil, excluding excluded: [ByteRange] = []) -> [WikiLink] {
        let bytes = Array(string.utf8)
        return WikiLinkScanner.scan(bytes, in: range ?? ByteRange(0, bytes.count), excluding: excluded)
    }

    @Test func findsTargets() {
        let links = scan("see [[Some Note]] and [[folder/other#Part|the other]]")
        #expect(links.map(\.target) == ["Some Note", "folder/other#Part"])
    }

    @Test func findsAliases() {
        let links = scan("see [[Some Note]] and [[folder/other#Part|the other]]")
        #expect(links.map(\.alias) == [nil, "the other"])
    }

    @Test func reportsRanges() {
        let links = scan("see [[Some Note]] and [[folder/other#Part|the other]]")
        #expect(links.first?.range == ByteRange(4, 17))
    }

    @Test func findsEmbeds() {
        let links = scan("![[picture.png]]")
        #expect(links.first?.isEmbed == true)
        #expect(links.first?.range == ByteRange(0, 16))
    }

    @Test func ignoresEmptyBrackets() {
        #expect(scan("[[]]").isEmpty)
    }

    @Test func ignoresUnclosedBrackets() {
        #expect(scan("[[open and [[a").isEmpty)
    }

    @Test func ignoresMultilineBrackets() {
        #expect(scan("[[a\nb]]").isEmpty)
    }

    @Test func skipsExcludedRanges() {
        #expect(scan("`[[code]]`", excluding: [ByteRange(0, 10)]).isEmpty)
    }

    @Test func skipsPartlyExcludedLinks() {
        #expect(scan("[[abc]]", excluding: [ByteRange(5, 9)]).isEmpty)
    }

    @Test func oddBracketRunKeepsInnerLink() {
        let links = scan("[[[a]]")
        #expect(links.map(\.target) == ["a"])
        #expect(links.first?.range == ByteRange(1, 6))
    }

    @Test func oddBracketRunAfterBangKeepsInnerLink() {
        let links = scan("![[[a]]")
        #expect(links.map(\.target) == ["a"])
    }

    @Test func emptyAliasIsNil() {
        #expect(scan("[[a|]]").first?.alias == nil)
    }

    @Test func blankAliasIsNil() {
        #expect(scan("[[a| ]]").first?.alias == nil)
    }

    @Test func emptyTargetYieldsNothing() {
        #expect(scan("[[|b]]").isEmpty)
    }

    @Test func aliasKeepsLaterPipes() {
        let links = scan("[[a|b|c]]")
        #expect(links.first?.target == "a")
        #expect(links.first?.alias == "b|c")
    }

    @Test func escapedOpeningIsNotALink() {
        #expect(scan("\\[[a]]").isEmpty)
    }

    @Test func escapedEmbedIsNotALink() {
        #expect(scan("\\![[a]]").isEmpty)
    }

    @Test func escapedBackslashDoesNotEscape() {
        #expect(scan("\\\\[[a]]").map(\.target) == ["a"])
    }

    @Test func carriageReturnEndsLink() {
        #expect(scan("[[a\rb]]").isEmpty)
    }

    @Test func crlfAfterLinkIsFine() {
        #expect(scan("[[a]]\r\n").map(\.target) == ["a"])
    }

    @Test func escapedPipeIsDroppedFromTarget() {
        let links = scan("[[a\\|b]]")
        #expect(links.first?.target == "a")
        #expect(links.first?.alias == "b")
    }

    @Test func combiningMarkAfterPipeStaysInAlias() {
        let links = scan("[[a|\u{301}b]]")
        #expect(links.first?.target == "a")
    }

    @Test func extraClosingBracketsAreIgnored() {
        #expect(scan("]]]").isEmpty)
    }

    @Test func trailingClosingBracketsAreLeftOver() {
        let links = scan("[[a]]]]")
        #expect(links.count == 1)
        #expect(links.first?.range == ByteRange(0, 5))
    }

    @Test func scansSubRange() {
        let links = scan("xx[[a]]", in: ByteRange(2, 7))
        #expect(links.first?.range == ByteRange(2, 7))
    }

    @Test func rangeEndingAfterOpeningBrackets() {
        #expect(scan("x[[", in: ByteRange(0, 3)).isEmpty)
    }

    @Test func bangAtRangeStartIsEmbed() {
        let links = scan("x![[a]]", in: ByteRange(1, 7))
        #expect(links.first?.isEmbed == true)
        #expect(links.first?.range == ByteRange(1, 7))
    }

    @Test func bangBeforeRangeStartIsNotRead() {
        let links = scan("x![[a]]", in: ByteRange(2, 7))
        #expect(links.first?.isEmbed == false)
        #expect(links.first?.range == ByteRange(2, 7))
    }

    @Test func multibyteTarget() {
        let links = scan("[[café]]")
        #expect(links.first?.target == "café")
        #expect(links.first?.range == ByteRange(0, 9))
    }

    @Test func longBracketRunCompletes() {
        #expect(scan(String(repeating: "[", count: 100_000)).isEmpty)
    }
}
