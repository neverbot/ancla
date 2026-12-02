import Foundation
import Testing
@testable import AnclaCore

@Suite struct SourceTextTests {
    @Test func bytesFollowUTF8() {
        let text = SourceText("aé😀b")
        #expect(text.bytes.count == 8)
        #expect(text.substring(ByteRange(1, 3)) == "é")
    }

    @Test func byteRangesMapToUTF16() {
        let text = SourceText("aé😀b")
        #expect(text.utf16Range(ByteRange(1, 3)) == NSRange(location: 1, length: 1))
        #expect(text.utf16Range(ByteRange(3, 7)) == NSRange(location: 2, length: 2))
        #expect(text.utf16Range(ByteRange(7, 8)) == NSRange(location: 4, length: 1))
        #expect(text.utf16Range(ByteRange(8, 8)) == NSRange(location: 5, length: 0))
    }

    @Test func carriageReturnsCountAsTheirOwnUnits() {
        let text = SourceText("a\r\nb")
        #expect(text.utf16Range(ByteRange(3, 4)) == NSRange(location: 3, length: 1))
    }

    @Test func linesAreNumberedFromOne() {
        let text = SourceText("a\nb\n\nc")
        #expect(text.line(ofByte: 0) == 1)
        #expect(text.line(ofByte: 2) == 2)
        #expect(text.line(ofByte: 4) == 3)
        #expect(text.line(ofByte: 5) == 4)
    }

    @Test func rangesOverlapOnlyWhenTheyShareBytes() {
        #expect(ByteRange(0, 3).overlaps(ByteRange(2, 5)))
        #expect(!ByteRange(0, 3).overlaps(ByteRange(3, 5)))
    }
}
