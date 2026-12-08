import Foundation
import Testing
@testable import AnclaCore

@Suite struct RepositoryIndexUpdateTests {
    struct ReadFailure: Error {}

    static func build(_ files: [String: String], directories: [String] = []) -> RepositoryIndex {
        let snapshot = RepositorySnapshot(files: Array(files.keys), directories: directories)
        return RepositoryIndex.build(snapshot: snapshot) { path in
            guard let text = files[path] else { throw ReadFailure() }
            return Data(text.utf8)
        }
    }

    /// Updates the index of `before` with the notes `edits` changes, and builds the index of the edited files.
    static func both(
        _ before: [String: String], edits: [String: String]
    ) -> (updated: RepositoryIndex?, built: RepositoryIndex) {
        let after = before.merging(edits) { _, new in new }
        let updated = build(before).updating(notes: edits.keys) { path in
            guard let text = after[path] else { throw ReadFailure() }
            return Data(text.utf8)
        }
        return (updated, build(after))
    }

    /// Checks that `updated` holds what `built` holds, apart from parse times.
    static func expectEqual(_ updated: RepositoryIndex?, _ built: RepositoryIndex) {
        guard let updated else {
            Issue.record("The update was refused")
            return
        }
        let updatedNotes = updated.notes.keys.sorted()
        let builtNotes = built.notes.keys.sorted()
        #expect(updatedNotes == builtNotes)
        for path in builtNotes {
            let updatedHeadings = updated.notes[path]?.summary.headings
            let builtHeadings = built.notes[path]?.summary.headings
            #expect(updatedHeadings == builtHeadings)
            let updatedLinks = updated.notes[path]?.summary.links
            let builtLinks = built.notes[path]?.summary.links
            #expect(updatedLinks == builtLinks)
            let updatedBytes = updated.notes[path]?.summary.byteCount
            let builtBytes = built.notes[path]?.summary.byteCount
            #expect(updatedBytes == builtBytes)
            let updatedBacklinks = updated.backlinks(to: path)
            let builtBacklinks = built.backlinks(to: path)
            #expect(updatedBacklinks == builtBacklinks)
        }
        let links = updated.links
        let builtLinks = built.links
        #expect(links == builtLinks)
        let spaces = updated.unescapedSpaces
        let builtSpaces = built.unescapedSpaces
        #expect(spaces == builtSpaces)
        let unreadable = updated.unreadable
        let builtUnreadable = built.unreadable
        #expect(unreadable == builtUnreadable)
        let snapshot = updated.snapshot
        let builtSnapshot = built.snapshot
        #expect(snapshot == builtSnapshot)
    }

    static let folder = [
        "alpha.md": "# Alpha\n\n## Intro\n\nSee [beta](beta.md) and [gamma](sub/gamma.md#first).\n",
        "beta.md": "# Beta\n\nBack to [alpha](alpha.md#intro).\n",
        "empty.md": "Nothing links here.\n",
        "sub/gamma.md": "# Gamma\n\n## First\n\nUp [alpha](../alpha.md) and [[beta]].\n",
        "sub/My Note.md": "# My Note\n\n## Part Two\n",
        "zeta.md": "# Zeta\n\n[beta](beta.md#beta) [empty](empty.md)\n",
        "picture.png": "",
    ]

    @Test func addedAndRemovedLinks() {
        let edits = ["alpha.md": "# Alpha\n\n## Intro\n\nSee [zeta](zeta.md), [gone](gone.md) and [empty](./empty.md).\n"]
        let (updated, built) = Self.both(Self.folder, edits: edits)
        Self.expectEqual(updated, built)
        let toBeta = updated?.backlinks(to: "beta.md").map(\.source)
        #expect(toBeta == ["sub/gamma.md", "zeta.md"])
    }

    @Test func noteWithoutLinksGainsLinks() {
        let edits = ["empty.md": "# Empty\n\n[a](alpha.md) [b](beta.md) [z](zeta.md#zeta)\n"]
        let (updated, built) = Self.both(Self.folder, edits: edits)
        Self.expectEqual(updated, built)
    }

    @Test func noteLosesEveryLink() {
        let edits = ["alpha.md": "# Alpha\n", "sub/gamma.md": ""]
        let (updated, built) = Self.both(Self.folder, edits: edits)
        Self.expectEqual(updated, built)
    }

    @Test func changedHeadingsRecheckLinksToTheNote() {
        // `beta.md#beta` and `alpha.md#intro` start failing; `sub/gamma.md#first` keeps working after a rename back.
        let edits = [
            "beta.md": "# Second\n\nBack to [alpha](alpha.md#intro).\n",
            "alpha.md": "# Alpha\n\n## Start\n\nSee [beta](beta.md#second) and [gamma](sub/gamma.md#first).\n",
        ]
        let (updated, built) = Self.both(Self.folder, edits: edits)
        Self.expectEqual(updated, built)
        let problems = updated?.links.filter { $0.problem != nil }.map(\.link.destination)
        #expect(problems == ["alpha.md#intro", "beta.md#beta"])
    }

    @Test func headingFixesAnAnchorFromAnotherNote() {
        let before = Self.folder.merging(["beta.md": "# Other\n"]) { _, new in new }
        let (updated, built) = Self.both(before, edits: ["beta.md": "# Beta\n"])
        Self.expectEqual(updated, built)
        let problems = updated?.links.filter { $0.problem != nil }.map(\.link.destination)
        let none: [String] = []
        #expect(problems == none)
    }

    @Test func noteLinkingToItself() {
        let before = Self.folder.merging(["beta.md": "# Beta\n\n[top](#beta) [self](beta.md#beta) [[beta#Beta]]\n"]) {
            _, new in new
        }
        let edits = ["beta.md": "# Renamed\n\n## Beta Two\n\n[top](#beta) [self](beta.md#renamed) [[beta#Beta Two]]\n"]
        let (updated, built) = Self.both(before, edits: edits)
        Self.expectEqual(updated, built)
        let selfLinks = updated?.backlinks(to: "beta.md").filter { $0.source == "beta.md" }.map(\.problem)
        #expect(selfLinks == [.missingAnchor, nil, nil])
    }

    @Test func caseAndPercentEncodedLinks() {
        let edits = [
            "zeta.md": "# Zeta\n\n[n](sub/My%20Note.md#part-two) [c](Beta.md) [g](SUB/gamma.md) [m](sub/my%20note.md)\n" +
                "[s](sub/My Note.md) [[My Note#Part Two]] [[alpha]]\n",
        ]
        let (updated, built) = Self.both(Self.folder, edits: edits)
        Self.expectEqual(updated, built)
        let problems = updated?.links.filter { $0.source == "zeta.md" }.map(\.problem)
        #expect(problems == [nil, .caseMismatch, .caseMismatch, .caseMismatch, nil, nil])
        let spaces = updated?.unescapedSpaces.map(\.link.destination)
        #expect(spaces == ["sub/My Note.md"])
    }

    @Test func linksInTheChangedLineKeepTheirContext() {
        let edits = ["beta.md": "Intro line\n\nA – [alpha](alpha.md) then 😀 [zeta](zeta.md) end\r\nlast\n"]
        let (updated, built) = Self.both(Self.folder, edits: edits)
        Self.expectEqual(updated, built)
    }

    @Test func unchangedTextGivesTheSameIndex() {
        let (updated, built) = Self.both(Self.folder, edits: ["alpha.md": Self.folder["alpha.md"]!])
        Self.expectEqual(updated, built)
    }

    @Test func refusesWhatOnlyAFullBuildRecords() {
        let index = Self.build(Self.folder)
        let missing = index.updating(notes: ["new.md"]) { _ in Data("# New\n".utf8) }
        #expect(missing == nil)
        let notMarkdown = index.updating(notes: ["picture.png"]) { _ in Data() }
        #expect(notMarkdown == nil)
        let notUTF8 = index.updating(notes: ["alpha.md"]) { _ in Data([0x63, 0x61, 0x66, 0xE9]) }
        #expect(notUTF8 == nil)
        let failed = index.updating(notes: ["alpha.md"]) { _ in throw ReadFailure() }
        #expect(failed == nil)
        let tooLarge = index.updating(notes: ["alpha.md"], maxFileSize: 4) { _ in Data("# Alpha\n".utf8) }
        #expect(tooLarge == nil)
    }

    /// A folder of `count` notes in ten subfolders, each linking to its neighbours and to headings of other notes.
    static func generatedFolder(count: Int) -> [String: String] {
        var files: [String: String] = [:]
        func path(_ number: Int) -> String { "group\(number % 10)/note-\(number).md" }
        for number in 0..<count {
            let next = (number + 1) % count
            let other = (number * 7 + 3) % count
            var text = "# Note \(number)\n\n## Details\n\n"
            for paragraph in 0..<6 {
                text += "Paragraph \(paragraph) of note \(number) with *emphasis*, `code` and a list:\n\n"
                text += "- see [next](../\(path(next))) and [other](../\(path(other))#details)\n"
                text += "- [[Note \(other)]] and [missing](../gone-\(paragraph).md)\n\n"
            }
            files[path(number)] = text
        }
        return files
    }

    @Test func updateOfOneNoteInALargeFolder() {
        let before = Self.generatedFolder(count: 500)
        let edited = "group3/note-123.md"
        let edits = [edited: before[edited]! + "\n## Added\n\nNow [first](../group0/note-0.md#added) too.\n"]
        let after = before.merging(edits) { _, new in new }
        let base = Self.build(before)
        let clock = ContinuousClock()
        let buildStart = clock.now
        let built = Self.build(after)
        let buildTime = clock.now - buildStart
        let updateStart = clock.now
        let updated = base.updating(notes: edits.keys) { path in Data(after[path]!.utf8) }
        let updateTime = clock.now - updateStart
        print("Index of 500 notes: full build \(buildTime), update of one note \(updateTime)")
        Self.expectEqual(updated, built)
        let faster = updateTime < buildTime
        #expect(faster)
    }
}
