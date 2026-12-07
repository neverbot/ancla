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

    /// UTF-16 offset of every byte offset, plus the end, worked out scalar by scalar.
    static func expectedUTF16Offsets(_ string: String) -> [Int] {
        var offsets: [Int] = []
        var utf16 = 0
        for scalar in string.unicodeScalars {
            for _ in 0..<UTF8.width(scalar) { offsets.append(utf16) }
            utf16 += UTF16.width(scalar)
        }
        offsets.append(utf16)
        return offsets
    }

    /// Lines of mixed scripts and lengths, so scalars of every width fall on and across any internal boundary.
    static let mixedText: String = {
        let pieces = ["plain ascii", "café crème", "😀🎉 pair", "漢字かな交じり", "Ωμέγα", "a\u{301}", "🇪🇸", "\t$x$"]
        var lines: [String] = []
        for index in 0..<120 {
            let count = index % 17
            var line = String(repeating: "-", count: index % 5)
            for step in 0..<count { line += pieces[(index + step) % pieces.count] }
            lines.append(line)
        }
        let breaks = ["\n", "\r\n", "\r"]
        return lines.enumerated().map { $0.element + breaks[$0.offset % breaks.count] }.joined() + "tail 😀"
    }()

    @Test func everyByteOfMixedTextMapsToUTF16() {
        let string = Self.mixedText
        let text = SourceText(string)
        let expected = Self.expectedUTF16Offsets(string)
        let actual = (0...text.bytes.count).map { text.utf16Range(ByteRange($0, $0)).location }
        #expect(actual == expected)
        let whole = text.utf16Range(ByteRange(0, text.bytes.count))
        let length = (string as NSString).length
        #expect(whole == NSRange(location: 0, length: length))
    }

    @Test func rangesOfMixedTextMatchTheirSubstrings() {
        let string = Self.mixedText
        let text = SourceText(string)
        let nsString = string as NSString
        var boundaries: [Int] = []
        var offset = 0
        for scalar in string.unicodeScalars {
            boundaries.append(offset)
            offset += UTF8.width(scalar)
        }
        boundaries.append(offset)
        for (position, start) in boundaries.enumerated() where position % 7 == 0 {
            let end = boundaries[min(position + position % 23 + 1, boundaries.count - 1)]
            let range = ByteRange(start, end)
            let utf16 = text.utf16Range(range)
            let viaUTF16 = nsString.substring(with: utf16)
            let viaBytes = text.substring(range)
            #expect(viaUTF16 == viaBytes)
        }
    }

    @Test func linesOfMixedTextFollowTheirBreaks() {
        let string = Self.mixedText
        let text = SourceText(string)
        var expected: [Int] = []
        var line = 1
        let bytes = Array(string.utf8)
        for (index, byte) in bytes.enumerated() {
            expected.append(line)
            let isLineFeed = byte == UInt8(ascii: "\n")
            let isBareReturn = byte == UInt8(ascii: "\r") && (index + 1 == bytes.count || bytes[index + 1] != UInt8(ascii: "\n"))
            if isLineFeed || isBareReturn { line += 1 }
        }
        expected.append(line)
        let actual = (0...text.bytes.count).map { text.line(ofByte: $0) }
        #expect(actual == expected)
        #expect(line == 121)
    }

    @Test func longLineOfWideScalarsMapsToUTF16() {
        let string = String(repeating: "x😀漢é", count: 3000)
        let text = SourceText(string)
        let expected = Self.expectedUTF16Offsets(string)
        let actual = (0...text.bytes.count).map { text.utf16Range(ByteRange($0, $0)).location }
        #expect(actual == expected)
    }

    @Test func endOfTextOnACheckpointMapsToUTF16() {
        let string = String(repeating: "aé😀漢", count: 64)
        let text = SourceText(string)
        let byteCount = text.bytes.count
        let remainder = byteCount % 64
        #expect(remainder == 0)
        let end = text.utf16Range(ByteRange(byteCount, byteCount))
        let whole = text.utf16Range(ByteRange(0, byteCount))
        let length = (string as NSString).length
        #expect(end == NSRange(location: length, length: 0))
        #expect(whole == NSRange(location: 0, length: length))
    }

    @Test func scalarAcrossTheFirstCheckpointMapsToUTF16() {
        let string = String(repeating: "x", count: 62) + "😀" + "y"
        let text = SourceText(string)
        let expected = Self.expectedUTF16Offsets(string)
        let actual = (0...text.bytes.count).map { text.utf16Range(ByteRange($0, $0)).location }
        #expect(actual == expected)
    }

    @Test func rangeStartingBeforeTheTextTraps() async {
        await #expect(processExitsWith: .failure) {
            _ = SourceText("abc").utf16Range(ByteRange(-1, 0))
        }
    }

    @Test func stringIsTheTextAsWritten() {
        let string = "a\r\nb😀\n"
        let text = SourceText(string)
        #expect(text.string == string)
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

@Suite struct ByteRangeSetTests {
    @Test func overlapsAsTheRangesItWasBuiltFrom() {
        var all: [ByteRange] = []
        for start in 0..<6 {
            for end in start..<6 { all.append(ByteRange(start, end)) }
        }
        var mismatches = 0
        for first in all.indices {
            for second in first..<all.count {
                let ranges = [all[second], all[first], ByteRange(3, 3)]
                let set = ByteRangeSet(ranges)
                for query in all where query.count > 0 {
                    let expected = ranges.contains { $0.overlaps(query) }
                    if set.overlaps(query) != expected { mismatches += 1 }
                }
            }
        }
        #expect(mismatches == 0)
    }
}
