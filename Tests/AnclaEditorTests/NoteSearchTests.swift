import AnclaCore
import AnclaEditor
import Foundation
import Testing

@Suite struct NoteSearchTests {
    private func find(_ query: String, in text: String) -> [SearchMatch] {
        guard let parsed = SearchQuery(query) else { return [] }
        return NoteSearch.matches(of: parsed, in: text) ?? []
    }

    /// The matched text of each match.
    private func texts(_ query: String, in text: String) -> [String] {
        find(query, in: text).map { (text as NSString).substring(with: $0.range.nsRange) }
    }

    @Test func blankQueriesAreNoQuery() {
        let empty = SearchQuery("")
        let blank = SearchQuery(" \t\n ")
        #expect(empty == nil)
        #expect(blank == nil)
    }

    @Test func ignoresCaseAndAccents() {
        let text = "Una canción.\nOTRA CANCIÓN\ncancion sin acento"
        let found = texts("cancion", in: text)
        #expect(found == ["canción", "CANCIÓN", "cancion"])
        let lines = find("CANCIÓN", in: text).map(\.line)
        #expect(lines == [1, 2, 3])
    }

    @Test func combiningMarksStayInTheMatch() {
        let text = "la cancio\u{301}n de siempre"
        let found = texts("cancion", in: text)
        #expect(found == ["cancio\u{301}n"])
    }

    @Test func sharpSAndEnye() {
        let street = texts("strasse", in: "Die Straße ist lang")
        #expect(street == ["Straße"])
        let upper = texts("STRASSE", in: "straße")
        #expect(upper == ["straße"])
        let child = texts("nino", in: "El NIÑO juega")
        #expect(child == ["NIÑO"])
        let enye = texts("año", in: "Feliz AÑO")
        #expect(enye == ["AÑO"])
    }

    @Test func emojiRangesAreUTF16() {
        let text = "😀 hola 😀 mundo"
        let found = find("mundo", in: text)
        let range = found.first?.range
        #expect(range == UTF16Range(location: 11, length: 5))
        let faces = texts("😀", in: text)
        #expect(faces == ["😀", "😀"])
    }

    @Test func crlfLinesAndExcerpts() {
        let text = "first\r\nsecond line\r\rthird word\nlast"
        let found = find("word", in: text)
        let line = found.first?.line
        #expect(line == 4)
        let excerpt = found.first?.excerpt
        #expect(excerpt == SearchExcerpt(text: "third word", highlight: 6..<10))
        let second = find("second", in: text).first?.line
        #expect(second == 2)
    }

    @Test func phraseMatchesAnyRunOfBlanks() {
        let text = "un  gato\tnegro\nun gato\nnegro\nungato negro"
        let found = texts("un gato negro", in: text)
        #expect(found == ["un  gato\tnegro"])
        let lines = find("gato   negro", in: text).map(\.line)
        #expect(lines == [1, 4])
    }

    @Test func literalTextOnly() {
        let found = texts("a.c", in: "abc a.c [a.c]")
        #expect(found == ["a.c", "a.c"])
        let star = texts("*", in: "**bold** *x*")
        #expect(star.count == 6)
    }

    @Test func overlappingCandidatesAreFoundOnce() {
        let found = texts("aa", in: "aaaa")
        #expect(found == ["aa", "aa"])
        let retry = texts("ab ac", in: "ab ab ac")
        #expect(retry == ["ab ac"])
    }

    @Test func excerptOfShortLineIsTheLine() {
        let text = "  \t- item with needle inside"
        let excerpt = find("needle", in: text).first?.excerpt
        #expect(excerpt?.text == "- item with needle inside")
        let highlight = excerpt?.highlight
        #expect(highlight == 12..<18)
    }

    @Test func longLinesAreCutAroundTheMatch() throws {
        let before = String(repeating: "lorem ipsum ", count: 20)
        let after = String(repeating: " dolor sit", count: 20)
        let text = before + "NEEDLE" + after
        let excerpt = try #require(find("needle", in: text).first?.excerpt)
        let opens = excerpt.text.hasPrefix("…")
        let closes = excerpt.text.hasSuffix("…")
        #expect(opens)
        #expect(closes)
        let length = (excerpt.text as NSString).length
        #expect(length <= NoteSearch.excerptWidth + 2)
        let shown = (excerpt.text as NSString).substring(with: NSRange(excerpt.highlight))
        #expect(shown == "NEEDLE")
        // The cut lands after a space, not in a word.
        let second = (excerpt.text as NSString).substring(with: NSRange(location: 1, length: 1))
        #expect(second != " ")
    }

    @Test func matchNearTheEndOfALongLineSitsAFewWordsIn() throws {
        let text = "Plant the beans by the fence, away from the path, where the wind is low. Water them twice, "
            + "then cover the beds with straw and needle mulch before the frost."
        let excerpt = try #require(find("needle", in: text).first?.excerpt)
        let opens = excerpt.text.hasPrefix("…")
        #expect(opens)
        let lead = excerpt.highlight.lowerBound
        #expect(lead <= NoteSearch.excerptLead + 1)
        let shown = (excerpt.text as NSString).substring(with: NSRange(excerpt.highlight))
        #expect(shown == "needle")
        let closes = excerpt.text.hasSuffix("…")
        #expect(!closes)
        let second = (excerpt.text as NSString).substring(with: NSRange(location: 1, length: 1))
        #expect(second != " ")
    }

    @Test func matchLateInAShortLineIsCutBefore() throws {
        let text = "Rows of carrots, onions and leeks, then a short needle."
        let excerpt = try #require(find("needle", in: text).first?.excerpt)
        let opens = excerpt.text.hasPrefix("…")
        #expect(opens)
        let lead = excerpt.highlight.lowerBound
        #expect(lead <= NoteSearch.excerptLead + 1)
    }

    @Test func matchAtTheStartOfALongLineIsNotCutBefore() throws {
        let text = "needle" + String(repeating: " word", count: 60)
        let excerpt = try #require(find("needle", in: text).first?.excerpt)
        let opens = excerpt.text.hasPrefix("…")
        #expect(!opens)
        #expect(excerpt.highlight == 0..<6)
    }

    @Test func fileBytesCountTheByteOrderMark() {
        let data = Data([0xEF, 0xBB, 0xBF]) + Data("hola mundo".utf8)
        let query = SearchQuery("mundo")!
        let found = NoteSearch.matches(of: query, inFile: data) ?? []
        let range = found.first?.range
        #expect(range == UTF16Range(location: 6, length: 5))
        let editorText = String(decoding: data, as: UTF8.self)
        let inEditor = NoteSearch.matches(of: query, in: editorText)?.first?.range
        #expect(inEditor == range)
        let excerpt = found.first?.excerpt.text
        #expect(excerpt == "hola mundo")
    }

    @Test func filesThatAreNotUTF8HaveNoMatches() {
        let data = Data([0x63, 0x61, 0x66, 0xE9, 0x20]) + Data("needle".utf8)
        let found = NoteSearch.matches(of: SearchQuery("needle")!, inFile: data)
        #expect(found == [])
    }

    @Test func limitAndCancellation() {
        let text = String(repeating: "x needle\n", count: 500)
        let query = SearchQuery("needle")!
        let limited = NoteSearch.matches(of: query, in: text, limit: 7)?.count
        #expect(limited == 7)
        let cancelled = NoteSearch.matches(of: query, in: text, isCancelled: { true })
        #expect(cancelled == nil)
    }

    // MARK: - Many notes

    /// A synthetic folder of `count` notes, every seventh holding the word "harbour" on its third line.
    private func notes(_ count: Int) -> [String: Data] {
        var files: [String: Data] = [:]
        for index in 0..<count {
            let path = String(format: "folder-%02ld/note-%04ld.md", index % 40, index)
            var text = "# Note \(index)\n\nSome text about walks and weather.\n"
            if index % 7 == 0 { text = "# Note \(index)\n\nA walk to the HARBOUR at dawn.\nAnd back to the Harbour.\n" }
            files[path] = Data(text.utf8)
        }
        return files
    }

    @Test func searchesManyNotesInPathOrder() {
        let files = notes(2_000)
        let paths = files.keys.sorted()
        let collected = Collected()
        let finished = NoteSearch.search(
            SearchQuery("harbour")!, paths: paths, options: SearchOptions(workerCount: { 4 }),
            isCancelled: { false }, read: { path in
                guard let data = files[path] else { throw CocoaError(.fileNoSuchFile) }
                return data
            }
        ) { batch in collected.results += batch }
        #expect(finished)
        let expected = paths.filter { path in
            let number = Int(path.suffix(7).prefix(4))!
            return number % 7 == 0
        }
        #expect(collected.results.map(\.path) == expected)
        let counts = Set(collected.results.map(\.matches.count))
        #expect(counts == [2])
        let lines = collected.results.first?.matches.map(\.line)
        #expect(lines == [3, 4])
    }

    @Test func unsavedTextsReplaceFiles() {
        let files = ["a.md": Data("needle".utf8), "b.md": Data("nothing".utf8)]
        let collected = Collected()
        NoteSearch.search(
            SearchQuery("needle")!, paths: ["a.md", "b.md"], texts: ["a.md": "gone", "b.md": "a needle now"],
            isCancelled: { false }, read: { files[$0]! }
        ) { batch in collected.results += batch }
        #expect(collected.results.map(\.path) == ["b.md"])
    }

    @Test func stopsAtTheMatchLimit() {
        let files = Dictionary(uniqueKeysWithValues: (0..<10).map { ("n\($0).md", Data(String(repeating: "pin\n", count: 30).utf8)) })
        let collected = Collected()
        NoteSearch.search(
            SearchQuery("pin")!, paths: files.keys.sorted(), options: SearchOptions(maxMatches: 75, batchSize: 4),
            isCancelled: { false }, read: { files[$0]! }
        ) { batch in collected.results += batch }
        let total = collected.results.reduce(0) { $0 + $1.matches.count }
        #expect(total == 75)
        let counts = collected.results.map(\.matches.count)
        #expect(counts == [30, 30, 15])
    }

    @Test func cancelledSearchGivesNothingMore() {
        let files = notes(300)
        let collected = Collected()
        let flag = IndexCancellation()
        let finished = NoteSearch.search(
            SearchQuery("harbour")!, paths: files.keys.sorted(), options: SearchOptions(batchSize: 16),
            isCancelled: { flag.isCancelled }, read: { files[$0]! }
        ) { batch in
            collected.results += batch
            flag.cancel()
        }
        #expect(!finished)
        let batches = collected.results.count
        #expect(batches <= 16)
    }

    @Test func readsThroughTheFolderSafely() throws {
        let folder = try TemporaryFolder(files: ["a.md": "a harbour", "sub/b.md": "no"])
        defer { folder.remove() }
        try FileManager.default.createSymbolicLink(
            at: folder.url.appendingPathComponent("link.md"), withDestinationURL: folder.url.appendingPathComponent("a.md"))
        let files = RepositoryFiles(root: folder.url)
        let collected = Collected()
        NoteSearch.search(
            SearchQuery("harbour")!, paths: ["a.md", "link.md", "sub/b.md"], isCancelled: { false },
            read: { try files.read($0, maxSize: RepositoryIndex.defaultMaxFileSize) }
        ) { batch in collected.results += batch }
        #expect(collected.results.map(\.path) == ["a.md"])
    }
}

/// Results gathered by a test's callback.
private final class Collected: @unchecked Sendable {
    var results: [SearchFileResult] = []
}
