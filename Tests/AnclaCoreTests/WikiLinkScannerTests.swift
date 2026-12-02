import Testing
@testable import AnclaCore

@Suite struct WikiLinkScannerTests {
    func scan(_ string: String, excluding excluded: [ByteRange] = []) -> [WikiLink] {
        let bytes = Array(string.utf8)
        return WikiLinkScanner.scan(bytes, in: ByteRange(0, bytes.count), excluding: excluded)
    }

    @Test func findsTargetsAndAliases() {
        let links = scan("see [[Some Note]] and [[folder/other#Part|the other]]")
        #expect(links.map(\.target) == ["Some Note", "folder/other#Part"])
        #expect(links.map(\.alias) == [nil, "the other"])
        #expect(links.first?.range == ByteRange(4, 17))
    }

    @Test func findsEmbeds() {
        let links = scan("![[picture.png]]")
        #expect(links.first?.isEmbed == true)
        #expect(links.first?.range == ByteRange(0, 16))
    }

    @Test func ignoresEmptyUnclosedAndMultilineBrackets() {
        #expect(scan("[[]] [[open and [[a\nb]]").isEmpty)
    }

    @Test func skipsExcludedRanges() {
        #expect(scan("`[[code]]`", excluding: [ByteRange(0, 10)]).isEmpty)
    }
}
