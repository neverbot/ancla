import AnclaEditor
import Foundation
import Testing

@Suite struct TextChangeTests {
    func change(_ old: String, _ new: String) -> TextChange {
        TextChange(from: old as NSString, to: new as NSString)
    }

    @Test func findsTheChangedPart() {
        let found = change("one two three", "one 2 three")
        #expect(found.location == 4)
        #expect(found.oldLength == 3)
        #expect(found.newLength == 1)
    }

    @Test func offsetsBeforeTheChangeStay() {
        let mapped = change("one two three", "one 2 three").map(2)
        #expect(mapped == 2)
    }

    @Test func offsetsAfterTheChangeMoveWithIt() {
        // "three" starts at 8 and now at 6.
        let mapped = change("one two three", "one 2 three").map(8)
        #expect(mapped == 6)
    }

    @Test func offsetsInsideTheChangeGoToItsStart() {
        let mapped = change("one two three", "one 2 three").map(5)
        #expect(mapped == 4)
    }

    @Test func anInsertionAboveMovesEverythingAfterIt() {
        let found = change("b\nc\n", "a\nb\nc\n")
        let mapped = found.map(2)
        #expect(found.location == 0)
        #expect(mapped == 4)
    }

    @Test func identicalTextsChangeNothing() {
        let found = change("same", "same")
        let mapped = found.map(3)
        #expect(found.oldLength == 0)
        #expect(found.newLength == 0)
        #expect(mapped == 3)
    }

    @Test func repeatedCharactersAreNotCountedTwice() {
        let found = change("aaa", "aa")
        #expect(found.location == 2)
        #expect(found.oldLength == 1)
        #expect(found.newLength == 0)
    }
}
