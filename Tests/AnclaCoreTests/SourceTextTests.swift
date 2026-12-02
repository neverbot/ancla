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
        #expect(text.utf16Range(ByteRange(1, 3)) == NSRange(location: 1, length: 2))
        #expect(text.line(ofByte: 1) == 1)
        #expect(text.line(ofByte: 3) == 2)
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

    @Test func emptyTextHasOneEmptyLine() {
        let text = SourceText("")
        #expect(text.bytes.isEmpty)
        #expect(text.utf16Range(ByteRange(0, 0)) == NSRange(location: 0, length: 0))
        #expect(text.line(ofByte: 0) == 1)
    }

    @Test func threeByteScalarIsOneUTF16Unit() {
        let text = SourceText("a€b")
        #expect(text.utf16Range(ByteRange(1, 4)) == NSRange(location: 1, length: 1))
    }

    @Test func byteInsideScalarMapsToScalarStart() {
        let text = SourceText("aé")
        #expect(text.utf16Range(ByteRange(2, 3)).location == 1)
    }

    @Test func newlineByteBelongsToItsLine() {
        let text = SourceText("a\nb")
        #expect(text.line(ofByte: 1) == 1)
        #expect(text.line(ofByte: text.bytes.count) == 2)
    }

    @Test func offsetAfterTrailingNewlineStartsANewLine() {
        let text = SourceText("a\n")
        #expect(text.line(ofByte: 1) == 1)
        #expect(text.line(ofByte: 2) == 2)
    }

    @Test func bareCarriageReturnEndsALine() {
        let text = SourceText("a\rb\r\nc\n\rd\r")
        let lines = (0...text.bytes.count).map { text.line(ofByte: $0) }
        #expect(lines == [1, 1, 2, 2, 2, 3, 3, 4, 5, 5, 6])
    }

    @Test func fullRangeRoundTripsTheString() {
        let string = "aé😀b\r\n€"
        let text = SourceText(string)
        #expect(text.substring(ByteRange(0, text.bytes.count)) == string)
    }

    @Test func decodingRejectsReversedRange() {
        let data = Data(#"{"start":3,"end":1}"#.utf8)
        #expect(throws: DecodingError.self) {
            try JSONDecoder().decode(ByteRange.self, from: data)
        }
        let valid = try? JSONDecoder().decode(ByteRange.self, from: Data(#"{"start":1,"end":3}"#.utf8))
        #expect(valid == ByteRange(1, 3))
    }
}
