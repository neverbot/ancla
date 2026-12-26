import Foundation
import Testing
@testable import AnclaCore

/// Generated notes for build tests: folders of small notes linking to each other, to headings, to missing notes,
/// with front matter, tables, non-ASCII text and text shaped like links with spaces, plus a file that is not UTF-8.
enum GeneratedNotes {
    static func files(count: Int) -> [String: String] {
        var files: [String: String] = [:]
        for number in 0..<count {
            let folder = "f\(number % 20)"
            let next = (number + 1) % count
            let far = (number * 7 + 3) % count
            var text = number % 5 == 0 ? "---\ntag: t\(number)\n---\n" : ""
            text += "# Note \(number)\n\n## Part ñ \(number % 3)\n\n"
            text += "Go [next](../f\(next % 20)/n\(next).md) and [far](/f\(far % 20)/n\(far).md#part-ñ-\(far % 3)).\n"
            text += "Then [[n\(far)]] and [gone](missing\(number).md) and [bad](n\(next).md#nope).\n"
            if number % 4 == 0 { text += "\n| a | b |\n|---|---|\n| [x](n\(number).md) | 🌱 |\n" }
            if number % 9 == 0 { text += "\nSee [spaced](./a b.md).\n" }
            files["\(folder)/n\(number).md"] = text
        }
        files["f0/readme.md"] = "# Folder\n\n[up](../f1/)\n"
        files["picture.png"] = ""
        return files
    }

    /// Writes `files` under a new temporary folder, with one file that is not UTF-8.
    static func folder(count: Int) throws -> TemporaryFolder {
        let folder = try TemporaryFolder(files: files(count: count))
        try Data([0x63, 0x61, 0x66, 0xE9]).write(to: folder.url.appendingPathComponent("latin.md"))
        return folder
    }
}

/// Whether two indexes hold the same notes, links and problems; parse times aside.
func sameContent(_ one: RepositoryIndex, _ other: RepositoryIndex) -> Bool {
    guard one.snapshot == other.snapshot, one.unreadable == other.unreadable, one.links == other.links,
          one.unescapedSpaces == other.unescapedSpaces, Set(one.notes.keys) == Set(other.notes.keys)
    else { return false }
    return one.notes.allSatisfy { path, note in other.notes[path]?.summary == note.summary }
}

@Suite struct IndexBuildTests {
    @Test func workerLimits() {
        let ten = IndexBuildOptions.workerLimit(processors: 10, lowPower: false, thermal: .nominal)
        let six = IndexBuildOptions.workerLimit(processors: 6, lowPower: false, thermal: .fair)
        let one = IndexBuildOptions.workerLimit(processors: 1, lowPower: false, thermal: .nominal)
        let lowPower = IndexBuildOptions.workerLimit(processors: 10, lowPower: true, thermal: .nominal)
        let hot = IndexBuildOptions.workerLimit(processors: 10, lowPower: false, thermal: .serious)
        let critical = IndexBuildOptions.workerLimit(processors: 10, lowPower: false, thermal: .critical)
        #expect(ten == 4)
        #expect(six == 3)
        #expect(one == 1)
        #expect(lowPower == 1)
        #expect(hot == 1)
        #expect(critical == 1)
    }

    @Test func parallelBuildEqualsTheSequentialOne() throws {
        let folder = try GeneratedNotes.folder(count: 300)
        defer { folder.remove() }
        let snapshot = try RepositorySnapshot.scan(folder.url)
        let sequential = RepositoryIndex.build(snapshot: snapshot, root: folder.url)
        let root = folder.url
        let asked = Counter()
        let options = IndexBuildOptions(
            workerCount: { asked.add(); return 4 }, batchSize: 16, isCancelled: { false })
        let parallel = RepositoryIndex.build(snapshot: snapshot, options: options) { path in
            try RepositoryIndex.readFile(root.appendingPathComponent(path), maxSize: RepositoryIndex.defaultMaxFileSize)
        }
        let built = try #require(parallel)
        let same = sameContent(built, sequential)
        let unreadable = built.unreadable.map(\.path)
        let batches = asked.value
        #expect(same)
        #expect(unreadable == ["latin.md"])
        #expect(batches == 19)
        #expect(built.notes.count == 301)
    }

    @Test func noWorkerCountGoesPastTheLimits() {
        let snapshot = RepositorySnapshot(files: (0..<40).map { "n\($0).md" }, directories: [])
        let busy = Counter()
        let options = IndexBuildOptions(workerCount: { 50 }, batchSize: 40)
        let built = RepositoryIndex.build(snapshot: snapshot, options: options) { path in
            busy.enter()
            defer { busy.leave() }
            Thread.sleep(forTimeInterval: 0.002)
            return Data("# \(path)\n".utf8)
        }
        let notes = built?.notes.count
        let most = busy.most
        #expect(notes == 40)
        #expect(most <= IndexBuildOptions.maxWorkers)
    }

    @Test func cancelledBuildGivesNothingAndStopsReading() {
        let snapshot = RepositorySnapshot(files: (0..<200).map { "n\($0).md" }, directories: [])
        let flag = IndexCancellation()
        let reads = Counter()
        let options = IndexBuildOptions(workerCount: { 2 }, batchSize: 10, isCancelled: { flag.isCancelled })
        let built = RepositoryIndex.build(snapshot: snapshot, options: options) { _ in
            reads.add()
            if reads.value == 15 { flag.cancel() }
            return Data("# N\n".utf8)
        }
        let count = reads.value
        #expect(built == nil)
        #expect(count < 30)
    }
}

/// Counts from any thread.
final class Counter: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0
    private var current = 0
    private var highest = 0

    var value: Int { lock.withLock { count } }
    /// The most `enter` calls without their `leave` at once.
    var most: Int { lock.withLock { highest } }

    func add() { lock.withLock { count += 1 } }

    func enter() {
        lock.withLock {
            current += 1
            highest = max(highest, current)
        }
    }

    func leave() { lock.withLock { current -= 1 } }
}
