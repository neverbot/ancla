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

@Suite struct RepositoryIndexCacheTests {
    /// A build of the folder at `root` with stamps, reusing `reusable`, counting its reads in `reads`.
    func build(
        _ root: URL, reusing reusable: [String: RepositoryIndex.Note] = [:], changed: Set<String> = [],
        reads: Counter = Counter()
    ) throws -> RepositoryIndex {
        let snapshot = try RepositorySnapshot.scan(root)
        let built = RepositoryIndex.build(
            snapshot: snapshot, options: IndexBuildOptions(workerCount: { 4 }), reusing: reusable, changed: changed,
            stamp: { NoteStamp.of($0, root: root) }
        ) { path in
            reads.add()
            return try RepositoryIndex.readFile(root.appendingPathComponent(path), maxSize: RepositoryIndex.defaultMaxFileSize)
        }
        return try #require(built)
    }

    func write(_ text: String, _ path: String, in root: URL) throws {
        let url = root.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: url)
    }

    @Test func savedNotesLoadAsTheyWere() throws {
        let folder = try GeneratedNotes.folder(count: 60)
        let caches = try TemporaryFolder(files: [:])
        defer { folder.remove(); caches.remove() }
        let index = try build(folder.url)
        let cache = RepositoryIndexCache(directory: caches.url.appendingPathComponent("index"))
        try cache.save(index, root: folder.url)
        let loaded = cache.load(root: folder.url)
        let paths = Set(loaded.keys)
        let sameSummaries = index.notes.allSatisfy { path, note in loaded[path]?.summary == note.summary }
        let sameStamps = index.notes.allSatisfy { path, note in loaded[path]?.stamp == note.stamp && note.stamp != nil }
        #expect(paths == Set(index.notes.keys))
        #expect(sameSummaries)
        #expect(sameStamps)
        let other = cache.load(root: folder.url.appendingPathComponent("elsewhere"))
        #expect(other.isEmpty)
    }

    @Test func cachedBuildOfThousandsOfNotesEqualsAFreshOne() throws {
        let folder = try GeneratedNotes.folder(count: 2_000)
        let caches = try TemporaryFolder(files: [:])
        defer { folder.remove(); caches.remove() }
        let root = folder.url
        let cache = RepositoryIndexCache(directory: caches.url)
        try cache.save(try build(root), root: root)

        // Changed: two rewritten (one to the same size), one removed, one added, one heading renamed.
        try write("# Rewritten\n\n[n1](../f1/n1.md#nope)\n", "f3/n3.md", in: root)
        let sameSize = try String(contentsOf: root.appendingPathComponent("f4/n4.md"), encoding: .utf8)
        try write(sameSize.replacingOccurrences(of: "# Note 4", with: "# Note X"), "f4/n4.md", in: root)
        try FileManager.default.removeItem(at: root.appendingPathComponent("f5/n5.md"))
        try write("# New\n\n[five](../f5/n5.md) [six](../f6/n6.md)\n", "f9/new.md", in: root)
        let renamed = try String(contentsOf: root.appendingPathComponent("f6/n6.md"), encoding: .utf8)
        try write(renamed.replacingOccurrences(of: "## Part ñ 0", with: "## Moved"), "f6/n6.md", in: root)

        let reads = Counter()
        let cached = try build(root, reusing: cache.load(root: root), reads: reads)
        let fresh = RepositoryIndex.build(snapshot: try RepositorySnapshot.scan(root), root: root)
        let same = sameContent(cached, fresh)
        let count = reads.value
        // The four changed or new notes, and the file that is not UTF-8, which the cache does not keep.
        #expect(same)
        #expect(count == 5)
        #expect(fresh.notes.count == 2_001)
    }

    @Test func changedPathsAreReadAgainWhateverTheirStamps() throws {
        let folder = try TemporaryFolder(files: ["a/one.md": "# One\n", "a/two.md": "# Two\n", "b.md": "# B\n"])
        defer { folder.remove() }
        let first = try build(folder.url)
        let reads = Counter()
        _ = try build(folder.url, reusing: first.notes, changed: ["a"], reads: reads)
        let count = reads.value
        #expect(count == 2)
        let none = Counter()
        _ = try build(folder.url, reusing: first.notes, reads: none)
        let unchanged = none.value
        #expect(unchanged == 0)
    }

    @Test func unusableCacheFilesAreIgnored() throws {
        let folder = try TemporaryFolder(files: ["a.md": "# A\n[b](b.md)\n", "b.md": "# B\n"])
        let caches = try TemporaryFolder(files: [:])
        defer { folder.remove(); caches.remove() }
        let cache = RepositoryIndexCache(directory: caches.url)
        let file = cache.file(for: folder.url)
        let empty = cache.load(root: folder.url)
        #expect(empty.isEmpty)
        for garbage in ["not json", "{\"v\": 999, \"r\": \"x\", \"n\": []}", "{\"v\": 1}", ""] {
            try Data(garbage.utf8).write(to: file)
            let loaded = cache.load(root: folder.url)
            #expect(loaded.isEmpty)
        }
        // Another version, then the right version with one entry that does not hold together.
        try cache.save(try build(folder.url), root: folder.url)
        let saved = try String(contentsOf: file, encoding: .utf8)
        try Data(saved.replacingOccurrences(
            of: "\"v\":\(RepositoryIndexCache.formatVersion)", with: "\"v\":\(RepositoryIndexCache.formatVersion + 1)").utf8).write(to: file)
        let otherVersion = cache.load(root: folder.url)
        #expect(otherVersion.isEmpty)
        let broken = saved.replacingOccurrences(of: "\"p\":\"b.md\"", with: "\"p\":\"b.txt\"")
        try Data(broken.utf8).write(to: file)
        let kept = cache.load(root: folder.url).keys.sorted()
        #expect(kept == ["a.md"])
        // A link past the end of its note.
        let outside = saved.replacingOccurrences(of: "\"r\":[4,13]", with: "\"r\":[4,9999]")
        try Data(outside.utf8).write(to: file)
        let checked = cache.load(root: folder.url).keys.sorted()
        #expect(checked == ["b.md"])
    }

    @Test func oldCacheFilesArePruned() throws {
        let caches = try TemporaryFolder(files: ["old.json": "{}", "new.json": "{}", "other.txt": ""])
        defer { caches.remove() }
        let old = Date().addingTimeInterval(-61 * 24 * 60 * 60)
        for name in ["old.json", "other.txt"] {
            try FileManager.default.setAttributes(
                [.modificationDate: old], ofItemAtPath: caches.url.appendingPathComponent(name).path)
        }
        RepositoryIndexCache(directory: caches.url).prune()
        let left = try FileManager.default.contentsOfDirectory(atPath: caches.url.path).sorted()
        #expect(left == ["new.json", "other.txt"])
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

@Suite struct SnapshotUpdateTests {
    @Test func changedPathsGiveWhatAScanGives() throws {
        let folder = try TemporaryFolder(files: [
            "a.md": "", "Old/one.md": "", "Old/deep/two.md": "", "gone/only.md": "", "Case.md": "", "link.md": "",
            "stays/x.md": "",
        ])
        defer { folder.remove() }
        let root = folder.url
        let before = try RepositorySnapshot.scan(root)
        let manager = FileManager.default
        try manager.createDirectory(at: root.appendingPathComponent("new/inner"), withIntermediateDirectories: true)
        try Data().write(to: root.appendingPathComponent("new/inner/three.md"))
        try manager.removeItem(at: root.appendingPathComponent("gone"))
        try manager.moveItem(at: root.appendingPathComponent("Old"), to: root.appendingPathComponent("Moved"))
        try manager.moveItem(at: root.appendingPathComponent("Case.md"), to: root.appendingPathComponent("case.md"))
        try manager.removeItem(at: root.appendingPathComponent("link.md"))
        try manager.createSymbolicLink(at: root.appendingPathComponent("link.md"), withDestinationURL: root.appendingPathComponent("a.md"))
        try Data().write(to: root.appendingPathComponent(".hidden.md"))
        try Data("x".utf8).write(to: root.appendingPathComponent("a.md"))
        let changed: Set<String> = [
            "new/inner/three.md", "gone/only.md", "Old", "Moved", "Case.md", "case.md", "link.md", ".hidden.md", "a.md",
        ]
        let updated = before.updating(changed: changed, root: root)
        let scanned = try RepositorySnapshot.scan(root)
        let files = updated?.files
        #expect(updated == scanned)
        #expect(files == scanned.files)
    }

    @Test func pathsAScanMustSettleGiveNothing() throws {
        let snapshot = RepositorySnapshot(files: ["a.md"], directories: [])
        let root = URL(fileURLWithPath: "/nonexistent")
        for path in ["", "a//b.md", "./a.md", "a/../b.md", "/a.md"] {
            let updated = snapshot.updating(changed: [path], root: root)
            #expect(updated == nil)
        }
    }
}
