import Foundation
import Testing
@testable import AnclaEditor

@Suite struct UTF16RangeTests {
    @Test func endAndIntersection() {
        let a = UTF16Range(location: 2, length: 3)
        let b = UTF16Range(location: 5, length: 1)
        let c = UTF16Range(location: 6, length: 2)
        let end = a.end
        #expect(end == 5)
        #expect(!a.intersects(b))      // only shares the boundary 5
        #expect(!b.intersects(a))
        #expect(a.intersects(UTF16Range(location: 4, length: 3)))
        #expect(UTF16Range(location: 4, length: 3).intersects(a))
        #expect(!a.intersects(c))
        #expect(!c.intersects(a))
    }

    @Test func emptyRangesTouchInBothDirections() {
        let a = UTF16Range(location: 2, length: 3)
        for location in [2, 3, 5] {
            let caret = UTF16Range(location: location, length: 0)
            #expect(a.intersects(caret))
            #expect(caret.intersects(a))
        }
        for location in [1, 6] {
            let caret = UTF16Range(location: location, length: 0)
            #expect(!a.intersects(caret))
            #expect(!caret.intersects(a))
        }
        let here = UTF16Range(location: 5, length: 0)
        let there = UTF16Range(location: 6, length: 0)
        #expect(here.intersects(here))
        #expect(!here.intersects(there))
    }

    @Test func convertsToNSRange() {
        let range = UTF16Range(location: 4, length: 2).nsRange
        #expect(range.location == 4)
        #expect(range.length == 2)
    }
}
