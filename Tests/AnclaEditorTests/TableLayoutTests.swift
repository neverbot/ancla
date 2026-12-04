import AnclaEditor
import Testing

@Suite struct TableLayoutTests {
    @Test func padsEveryColumnToItsWidest() {
        let padding = TableLayout.padding(widths: [[10, 30], [20, 10]], alignments: [.left, .right])
        #expect(padding[0][0] == CellPadding(before: 0, after: 10))
        #expect(padding[1][0] == CellPadding(before: 0, after: 0))
        #expect(padding[0][1] == CellPadding(before: 0, after: 0))
        #expect(padding[1][1] == CellPadding(before: 20, after: 0))
    }

    @Test func centresSplitTheSpace() {
        let padding = TableLayout.padding(widths: [[10], [20]], alignments: [.center])
        #expect(padding[0][0] == CellPadding(before: 5, after: 5))
    }

    @Test func shortRowsAndMissingAlignments() {
        let padding = TableLayout.padding(widths: [[10, 10], [20]], alignments: [.left])
        let counts = padding.map(\.count)
        #expect(counts == [2, 1])
        #expect(padding[0][1] == CellPadding(before: 0, after: 0))
    }

    @Test func emptyTable() {
        let padding = TableLayout.padding(widths: [], alignments: [.left])
        #expect(padding.isEmpty)
    }
}
