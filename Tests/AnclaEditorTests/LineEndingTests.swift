import Testing
@testable import AnclaEditor

@Suite struct LineEndingTests {
    @Test func dominantEnding() {
        let lf = LineEnding.dominant(in: "a\nb\n")
        let crlf = LineEnding.dominant(in: "a\r\nb\r\nc\n")
        let cr = LineEnding.dominant(in: "a\rb\r")
        let none = LineEnding.dominant(in: "abc")
        let tie = LineEnding.dominant(in: "a\r\nb\n")
        #expect(lf == .lf)
        #expect(crlf == .crlf)
        #expect(cr == .cr)
        #expect(none == .lf)
        #expect(tie == .lf)
    }

    @Test func normalisesPastedText() {
        let crlf = LineEnding.crlf.normalize("a\nb\r\nc\rd")
        let lf = LineEnding.lf.normalize("a\nb\r\nc\rd\r\n")
        let cr = LineEnding.cr.normalize("a\nb\r\n")
        #expect(crlf == "a\r\nb\r\nc\r\nd")
        #expect(lf == "a\nb\nc\nd\n")
        #expect(cr == "a\rb\r")
    }
}
