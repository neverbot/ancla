import Foundation
import Testing
@testable import AnclaEditor

@Suite struct TextRangeTests {
    @Test func endAndIntersection() {
        let a = TextRange(location: 2, length: 3)
        let b = TextRange(location: 5, length: 1)
        let c = TextRange(location: 6, length: 2)
        let empty = TextRange(location: 5, length: 0)
        let end = a.end
        #expect(end == 5)
        #expect(!a.intersects(b))      // only shares the boundary 5
        #expect(a.intersects(TextRange(location: 4, length: 3)))
        #expect(!a.intersects(c))
        #expect(a.intersects(empty))   // an empty range at the end still touches
    }

    @Test func convertsToNSRange() {
        let range = TextRange(location: 4, length: 2).nsRange
        #expect(range.location == 4)
        #expect(range.length == 2)
    }
}
