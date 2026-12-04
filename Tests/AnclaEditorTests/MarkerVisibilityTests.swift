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
}
