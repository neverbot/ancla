import Testing
@testable import AnclaEditor

@Suite struct MarkerVisibilityTests {
    let marker = Marker(kind: .link, range: UTF16Range(location: 4, length: 1),
                        owner: UTF16Range(location: 4, length: 10), offCaret: .hidden)

    @Test func hiddenAwayFromTheCaret() {
        let line = UTF16Range(location: 20, length: 5)
        #expect(MarkerVisibility.visibility(of: marker, revealed: [line]) == .hidden)
    }

    @Test func dimmedOnTheCaretLine() {
        let line = UTF16Range(location: 0, length: 15)
        #expect(MarkerVisibility.visibility(of: marker, revealed: [line]) == .dimmed)
    }

    @Test func theNextLineDoesNotReveal() {
        // The owner ends where the next line starts.
        let next = UTF16Range(location: 14, length: 6)
        #expect(MarkerVisibility.visibility(of: marker, revealed: [next]) == .hidden)
    }

    @Test func anEmptyLastLineAtTheOwnersEndReveals() {
        let empty = UTF16Range(location: 14, length: 0)
        #expect(MarkerVisibility.visibility(of: marker, revealed: [empty]) == .dimmed)
    }

    @Test func revealedLinesAreMergedAndSearched() {
        let lines = RevealedLines([UTF16Range(location: 30, length: 5), UTF16Range(location: 0, length: 10),
                                   UTF16Range(location: 5, length: 10), UTF16Range(location: 40, length: 0)])
        let far = Marker(kind: .link, range: UTF16Range(location: 20, length: 1),
                         owner: UTF16Range(location: 20, length: 5), offCaret: .hidden)
        let touchingEmpty = Marker(kind: .link, range: UTF16Range(location: 40, length: 1),
                                   owner: UTF16Range(location: 40, length: 3), offCaret: .hidden)
        let touchingEnd = Marker(kind: .link, range: UTF16Range(location: 35, length: 1),
                                 owner: UTF16Range(location: 35, length: 3), offCaret: .hidden)
        #expect(MarkerVisibility.visibility(of: marker, revealed: lines) == .dimmed)
        #expect(MarkerVisibility.visibility(of: far, revealed: lines) == .hidden)
        #expect(MarkerVisibility.visibility(of: touchingEmpty, revealed: lines) == .dimmed)
        #expect(MarkerVisibility.visibility(of: touchingEnd, revealed: lines) == .hidden)
    }

    @Test func revealedLinesMatchThePlainRule() {
        let ranges = [UTF16Range(location: 3, length: 4), UTF16Range(location: 7, length: 0),
                      UTF16Range(location: 12, length: 3), UTF16Range(location: 9, length: 0),
                      UTF16Range(location: 20, length: 0), UTF16Range(location: 13, length: 6)]
        let lines = RevealedLines(ranges)
        for location in 0..<26 {
            for length in 0..<5 {
                let owner = UTF16Range(location: location, length: length)
                let expected = ranges.contains { owner.intersects($0) }
                let found = lines.intersects(owner)
                #expect(found == expected, "owner \(location)+\(length)")
            }
        }
    }
}
