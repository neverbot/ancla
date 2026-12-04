import AnclaEditor
import Testing

@Suite struct RenderingDiffTests {
    func run(_ location: Int, _ length: Int) -> StyleRun {
        StyleRun(role: .emphasis, range: UTF16Range(location: location, length: length))
    }

    func marker(_ location: Int, _ length: Int, owner: UTF16Range) -> Marker {
        Marker(kind: .emphasis, range: UTF16Range(location: location, length: length), owner: owner, offCaret: .dimmed)
    }

    @Test func nothingChanged() {
        let runs = [run(0, 3), run(10, 3)]
        let changed = RenderingDiff.changedRange(old: runs, new: runs, oldLength: 20, newLength: 20)
        #expect(changed == nil)
    }

    @Test func insertionBeforeARunShiftsIt() {
        // One character typed at 5: the run at 10 moves to 11 and is not a change.
        let changed = RenderingDiff.changedRange(old: [run(0, 3), run(10, 3)], new: [run(0, 3), run(11, 3)],
                                                 oldLength: 20, newLength: 21)
        #expect(changed == nil)
    }

    @Test func aRunThatGrewIsTheChange() {
        let changed = RenderingDiff.changedRange(old: [run(0, 3), run(10, 3)], new: [run(0, 4), run(11, 3)],
                                                 oldLength: 20, newLength: 21)
        #expect(changed == UTF16Range(location: 0, length: 4))
    }

    @Test func aNewRunIsTheChange() {
        let changed = RenderingDiff.changedRange(old: [run(0, 3)], new: [run(0, 3), run(5, 3)],
                                                 oldLength: 20, newLength: 20)
        #expect(changed == UTF16Range(location: 5, length: 3))
    }

    @Test func aRemovedRunAfterTheEditIsCountedWhereItNowLies() {
        // Two characters deleted before a run at 10 that also disappeared: the old run now lies at 8.
        let changed = RenderingDiff.changedRange(old: [run(0, 3), run(10, 3)], new: [run(0, 3)],
                                                 oldLength: 20, newLength: 18)
        #expect(changed == UTF16Range(location: 8, length: 5))
    }

    @Test func theChangeIsClampedToTheNewText() {
        let changed = RenderingDiff.changedRange(old: [run(10, 10)], new: [], oldLength: 20, newLength: 12)
        #expect(changed == UTF16Range(location: 2, length: 10))
    }

    @Test func listPrefixesShiftWithTheirRuns() {
        let old = [StyleRun(role: .listItem(prefix: UTF16Range(location: 10, length: 2)),
                            range: UTF16Range(location: 10, length: 5))]
        let new = [StyleRun(role: .listItem(prefix: UTF16Range(location: 11, length: 2)),
                            range: UTF16Range(location: 11, length: 5))]
        let changed = RenderingDiff.changedRange(old: old, new: new, oldLength: 20, newLength: 21)
        #expect(changed == nil)
    }

    @Test func markersShiftTheirOwners() {
        let old = [marker(10, 1, owner: UTF16Range(location: 10, length: 5))]
        let shifted = [marker(11, 1, owner: UTF16Range(location: 11, length: 5))]
        let grown = [marker(11, 1, owner: UTF16Range(location: 11, length: 6))]
        let same = RenderingDiff.changedRange(old: old, new: shifted, oldLength: 20, newLength: 21)
        let changed = RenderingDiff.changedRange(old: old, new: grown, oldLength: 20, newLength: 21)
        #expect(same == nil)
        #expect(changed == UTF16Range(location: 10, length: 2))
    }

    func link(_ location: Int, _ length: Int, broken: Bool) -> LinkState {
        LinkState(textRange: UTF16Range(location: location, length: length), isBroken: broken)
    }

    @Test func linkChecksThatChangedInPlace() {
        let changed = RenderingDiff.changedLinks(
            old: [link(0, 3, broken: false), link(10, 3, broken: false)],
            new: [link(0, 3, broken: false), link(10, 3, broken: true)], edits: nil, delta: 0)
        #expect(changed == [UTF16Range(location: 10, length: 3)])
    }

    @Test func linkChecksMatchByRangeWhenALinkIsAdded() {
        // A link typed at 5..<8 (three characters): the link at 10 moved to 13 and its target now exists.
        let changed = RenderingDiff.changedLinks(
            old: [link(0, 3, broken: false), link(10, 3, broken: true)],
            new: [link(0, 3, broken: false), link(5, 3, broken: false), link(13, 3, broken: false)],
            edits: UTF16Range(location: 5, length: 3), delta: 3)
        #expect(changed == [UTF16Range(location: 13, length: 3)])
    }

    @Test func linkChecksMatchByRangeWhenALinkIsRemoved() {
        // Characters 0..<4 deleted, with the first link: the link at 10 now sits at 6 and broke.
        let changed = RenderingDiff.changedLinks(
            old: [link(0, 3, broken: false), link(10, 3, broken: false)],
            new: [link(6, 3, broken: true)], edits: UTF16Range(location: 0, length: 0), delta: -4)
        #expect(changed == [UTF16Range(location: 6, length: 3)])
    }

    @Test func unchangedLinksAreNotRestyled() {
        let changed = RenderingDiff.changedLinks(
            old: [link(10, 3, broken: true)], new: [link(2, 1, broken: false), link(11, 3, broken: true)],
            edits: UTF16Range(location: 2, length: 1), delta: 1)
        #expect(changed.isEmpty)
    }
}
