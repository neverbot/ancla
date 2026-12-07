import AnclaEditor
import Testing

@Suite struct TableMatchingTests {
    func range(_ location: Int, _ length: Int) -> UTF16Range { UTF16Range(location: location, length: length) }

    @Test func unchangedTablesKeepTheirIndex() {
        let tables = [range(0, 10), range(20, 10)]
        let matched = TableMatching.previousIndices(old: tables, new: tables, lengthChange: 0)
        #expect(matched == [0, 1])
    }

    @Test func tablesAfterAnEditMoveWithIt() {
        let old = [range(0, 10), range(20, 10)]
        let new = [range(0, 10), range(23, 10)]
        let matched = TableMatching.previousIndices(old: old, new: new, lengthChange: 3)
        #expect(matched == [0, 1])
    }

    @Test func deletingAnEarlierTableKeepsTheLaterOne() {
        let old = [range(0, 10), range(20, 10), range(40, 10)]
        let new = [range(0, 10), range(25, 10)]
        let matched = TableMatching.previousIndices(old: old, new: new, lengthChange: -15)
        #expect(matched == [0, 2])
    }

    @Test func anEditedTableKeepsItsIndex() {
        let old = [range(0, 10), range(20, 10), range(40, 10)]
        let new = [range(0, 10), range(20, 11), range(41, 10)]
        let matched = TableMatching.previousIndices(old: old, new: new, lengthChange: 1)
        #expect(matched == [0, 1, 2])
    }

    @Test func aTableThatNowStartsElsewhereHasNoPreviousIndex() {
        let old = [range(0, 10), range(20, 10), range(40, 10)]
        let new = [range(0, 10), range(18, 13), range(41, 10)]
        let matched = TableMatching.previousIndices(old: old, new: new, lengthChange: 1)
        #expect(matched == [0, nil, 2])
    }

    @Test func aNewTableHasNoPreviousIndex() {
        let old = [range(20, 10)]
        let new = [range(0, 5), range(26, 10)]
        let matched = TableMatching.previousIndices(old: old, new: new, lengthChange: 6)
        #expect(matched == [nil, 0])
    }

    @Test func noTables() {
        let matched = TableMatching.previousIndices(old: [], new: [], lengthChange: 4)
        #expect(matched.isEmpty)
    }
}
