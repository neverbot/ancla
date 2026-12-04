import AnclaEditor
import Testing

@Suite struct LineOffsetTests {
    @Test func everyLineBreak() {
        let text = "ab\ncd\r\nef\rgh"
        let offsets = (1...4).map { LineOffset.utf16Offset(ofLine: $0, in: text) }
        #expect(offsets == [0, 3, 7, 10])
    }

    @Test func beyondTheLastLineIsTheEnd() {
        let offset = LineOffset.utf16Offset(ofLine: 9, in: "a\nb")
        #expect(offset == 3)
    }

    @Test func firstLineAndBelow() {
        let first = LineOffset.utf16Offset(ofLine: 1, in: "a\nb")
        let zero = LineOffset.utf16Offset(ofLine: 0, in: "a\nb")
        #expect(first == 0)
        #expect(zero == 0)
    }

    @Test func countsUTF16() {
        let offset = LineOffset.utf16Offset(ofLine: 2, in: "🌱é\nx")
        #expect(offset == 4)
    }
}
