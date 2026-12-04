import Foundation
import Testing
import AnclaEditor

@Suite struct TextRangesTests {
    @Test func rangeAfterAnEditMoves() {
        let moved = UTF16Range(location: 10, length: 5).adjusted(forEdit: UTF16Range(location: 2, length: 3), delta: 3)
        #expect(moved == UTF16Range(location: 13, length: 5))
    }

    @Test func rangeBeforeAnEditStays() {
        let kept = UTF16Range(location: 0, length: 5).adjusted(forEdit: UTF16Range(location: 5, length: 2), delta: 2)
        #expect(kept == UTF16Range(location: 0, length: 5))
    }

    @Test func rangeOverADeletionShrinks() {
        // Characters 6..<8 deleted: the edit is empty at 6 in the new text.
        let shrunk = UTF16Range(location: 4, length: 4).adjusted(forEdit: UTF16Range(location: 6, length: 0), delta: -2)
        #expect(shrunk == UTF16Range(location: 4, length: 2))
    }

    @Test func rangeOverAnInsertionStretches() {
        let stretched = UTF16Range(location: 4, length: 4).adjusted(forEdit: UTF16Range(location: 6, length: 3), delta: 3)
        #expect(stretched == UTF16Range(location: 4, length: 7))
    }

    @Test func rangeStartingAtTheEditMoves() {
        let moved = UTF16Range(location: 6, length: 2).adjusted(forEdit: UTF16Range(location: 6, length: 1), delta: 1)
        #expect(moved == UTF16Range(location: 7, length: 2))
    }

    @Test func union() {
        let joined = UTF16Range(location: 8, length: 2).union(UTF16Range(location: 3, length: 1))
        let inside = UTF16Range(location: 2, length: 10).union(UTF16Range(location: 4, length: 1))
        #expect(joined == UTF16Range(location: 3, length: 7))
        #expect(inside == UTF16Range(location: 2, length: 10))
    }

    @Test func paragraphsCoverWholeLinesAndMerge() {
        let text = "a\nbb\nccc\ndd" as NSString
        let paragraphs = ParagraphRanges.covering(
            [UTF16Range(location: 3, length: 0), UTF16Range(location: 0, length: 1), UTF16Range(location: 10, length: 1)],
            in: text)
        #expect(paragraphs == [NSRange(location: 0, length: 5), NSRange(location: 9, length: 2)])
    }

    @Test func paragraphsClampToTheText() {
        let text = "ab\ncd" as NSString
        let paragraphs = ParagraphRanges.covering([UTF16Range(location: 4, length: 20)], in: text)
        let none = ParagraphRanges.covering([], in: text)
        #expect(paragraphs == [NSRange(location: 3, length: 2)])
        #expect(none.isEmpty)
    }
}
