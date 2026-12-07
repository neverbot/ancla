import AnclaEditor
import Foundation
import Testing

@Suite struct LineStartsTests {
    @Test func everyLineBreakStartsALine() {
        let starts = LineStarts("ab\ncd\r\nef\rgh" as NSString)
        #expect(starts.offsets == [0, 3, 7, 10])
    }

    @Test func aFinalLineBreakStartsAnEmptyLine() {
        let lf = LineStarts("a\n" as NSString)
        let cr = LineStarts("a\r" as NSString)
        let crlf = LineStarts("a\r\n" as NSString)
        #expect(lf.offsets == [0, 2])
        #expect(cr.offsets == [0, 2])
        #expect(crlf.offsets == [0, 3])
    }

    @Test func emptyTextHasOneLine() {
        let starts = LineStarts("" as NSString)
        #expect(starts.offsets == [0])
        #expect(starts.count == 1)
    }

    @Test func otherSeparatorsDoNotStartLines() {
        let starts = LineStarts("a\u{2029}b\u{2028}c\u{85}d" as NSString)
        #expect(starts.offsets == [0])
    }

    @Test func lineNumbersAreOneBased() {
        let starts = LineStarts("ab\ncd\r\nef\rgh" as NSString)
        let first = starts.line(containing: 0)
        let second = starts.line(containing: 3)
        let insideSecond = starts.line(containing: 5)
        let last = starts.line(containing: 12)
        #expect(first == 1)
        #expect(second == 2)
        #expect(insideSecond == 2)
        #expect(last == 4)
    }

    @Test func lineStartsAreFound() {
        let starts = LineStarts("ab\r\ncd" as NSString)
        let start = starts.isLineStart(4)
        let betweenCRAndLF = starts.isLineStart(3)
        let middle = starts.isLineStart(1)
        #expect(start)
        #expect(!betweenCRAndLF)
        #expect(!middle)
    }

    @Test func anLFTypedAfterACRJoinsThemIntoOneBreak() {
        var starts = LineStarts("a\rb" as NSString)
        let text = "a\r\nb" as NSString
        starts.apply(edit: UTF16Range(location: 2, length: 1), delta: 1, in: text)
        #expect(starts.offsets == [0, 3])
    }

    @Test func deletingTheLFOfACRLFLeavesABareCR() {
        var starts = LineStarts("a\r\nb" as NSString)
        let text = "a\rb" as NSString
        starts.apply(edit: UTF16Range(location: 2, length: 0), delta: -1, in: text)
        #expect(starts.offsets == [0, 2])
    }

    @Test func linesAfterAnEditMove() {
        var starts = LineStarts("a\nb\nc" as NSString)
        let text = "a\nxyb\nc" as NSString
        starts.apply(edit: UTF16Range(location: 2, length: 2), delta: 2, in: text)
        #expect(starts.offsets == [0, 2, 6])
    }

    @Test func anEditAtTheStart() {
        var starts = LineStarts("a\nb" as NSString)
        let text = "\nxa\nb" as NSString
        starts.apply(edit: UTF16Range(location: 0, length: 2), delta: 2, in: text)
        #expect(starts.offsets == [0, 1, 4])
    }

    @Test func deletingEverything() {
        var starts = LineStarts("a\r\nb\nc\r" as NSString)
        let text = "" as NSString
        starts.apply(edit: UTF16Range(location: 0, length: 0), delta: -7, in: text)
        #expect(starts.offsets == [0])
    }

    @Test func theEndAfterATrailingCRLFIsTheLastLine() {
        let starts = LineStarts("a\r\nb\r\n" as NSString)
        let line = starts.line(containing: 6)
        #expect(line == 3)
        #expect(starts.isLineStart(6))
    }

    @Test func incrementalEditsMatchACount() {
        let pieces = ["a", "\n", "\r", "\r\n", "bc", "", "\u{2029}", "é"]
        var generator = SeededGenerator(seed: 7)
        let text = NSMutableString(string: "one\ntwo\r\nthree\rfour\n")
        var starts = LineStarts(text)
        for _ in 0..<2000 {
            let location = Int.random(in: 0...text.length, using: &generator)
            let removed = Int.random(in: 0...min(3, text.length - location), using: &generator)
            let inserted = pieces.randomElement(using: &generator)!
            text.replaceCharacters(in: NSRange(location: location, length: removed), with: inserted)
            let length = (inserted as NSString).length
            starts.apply(edit: UTF16Range(location: location, length: length), delta: length - removed, in: text)
            let counted = LineStarts(text)
            #expect(starts == counted)
            if starts != counted { break }
        }
    }
}

/// A small deterministic generator, so a failure reproduces.
private struct SeededGenerator: RandomNumberGenerator {
    private var state: UInt64

    init(seed: UInt64) { state = seed }

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}
