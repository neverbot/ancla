import AnclaEditor
import Foundation
import Testing

@Suite struct ExternalChangeTests {
    let known = Data("a".utf8)

    @Test func ownWritesAreIgnored() {
        #expect(ExternalChange.classify(disk: known, known: known, hasUnsavedEdits: false) == ExternalChange.none)
        #expect(ExternalChange.classify(disk: known, known: known, hasUnsavedEdits: true) == ExternalChange.none)
    }

    @Test func reloadOnlyWithoutEdits() {
        let disk = Data("b".utf8)
        #expect(ExternalChange.classify(disk: disk, known: known, hasUnsavedEdits: false) == .reload(disk))
        #expect(ExternalChange.classify(disk: disk, known: known, hasUnsavedEdits: true) == .changedWhileEditing(disk))
    }

    @Test func removed() {
        #expect(ExternalChange.classify(disk: nil, known: known, hasUnsavedEdits: false) == .removed)
        #expect(ExternalChange.classify(disk: nil, known: known, hasUnsavedEdits: true) == .removed)
    }

    @Test func emptyFileIsNotRemoved() {
        let empty = Data()
        #expect(ExternalChange.classify(disk: empty, known: known, hasUnsavedEdits: false) == .reload(empty))
    }
}
