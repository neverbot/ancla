import CryptoKit
import Darwin
import Foundation

/// What a file's metadata says about its contents: a file whose stamp is unchanged is taken to hold the same bytes.
public struct NoteStamp: Sendable, Hashable {
    public let size: Int64
    public let modifiedSeconds: Int64
    public let modifiedNanoseconds: Int64
    public let inode: UInt64

    public init(size: Int64, modifiedSeconds: Int64, modifiedNanoseconds: Int64, inode: UInt64) {
        self.size = size
        self.modifiedSeconds = modifiedSeconds
        self.modifiedNanoseconds = modifiedNanoseconds
        self.inode = inode
    }

    /// The stamp of the regular file at `path` under `root`, a symbolic link in its last component not followed;
    /// nil for anything else or when it cannot be read.
    public static func of(_ path: String, root: URL) -> NoteStamp? {
        var info = stat()
        guard lstat(root.appendingPathComponent(path).path, &info) == 0, info.st_mode & S_IFMT == S_IFREG else {
            return nil
        }
        return NoteStamp(
            size: Int64(info.st_size), modifiedSeconds: Int64(info.st_mtimespec.tv_sec),
            modifiedNanoseconds: Int64(info.st_mtimespec.tv_nsec), inode: UInt64(info.st_ino))
    }
}

/// The index's notes kept on disk between launches, one file per repository, so opening a folder reads only the
/// notes that changed since. The files are disposable: one that cannot be read, is too large, holds another format
/// version or another folder is ignored, and an entry that does not hold together is dropped.
public struct RepositoryIndexCache: Sendable {
    /// Bumped whenever what a cache file holds changes; files of another version are ignored.
    public static let formatVersion = 2
    /// Cache files larger than this many bytes are ignored: 256 MiB.
    public static let maxFileSize = 256 << 20
    /// Cache files not written for this long are deleted by `prune`: 60 days.
    public static let maxAge: TimeInterval = 60 * 24 * 60 * 60

    public let directory: URL

    public init(directory: URL) {
        self.directory = directory
    }

    /// `LinkIndex` in the user's Caches folder (the app's own in the sandbox), under the bundle identifier.
    public static var defaultDirectory: URL? {
        guard let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first else { return nil }
        let folder = Bundle.main.bundleIdentifier ?? "ancla"
        return caches.appendingPathComponent(folder, isDirectory: true)
            .appendingPathComponent("LinkIndex", isDirectory: true)
    }

    /// The cache file of the repository at `root`: named after a hash of its path.
    public func file(for root: URL) -> URL {
        let path = Self.key(root)
        let digest = SHA256.hash(data: Data(path.utf8)).map { String(format: "%02x", $0) }.joined()
        return directory.appendingPathComponent(digest + ".json")
    }

    private static func key(_ root: URL) -> String {
        root.standardizedFileURL.path
    }

    /// The notes kept for the repository at `root`, by path, each with its stamp; empty when there is no usable
    /// cache file.
    public func load(root: URL) -> [String: RepositoryIndex.Note] {
        let url = file(for: root)
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: url.path),
              attributes[.type] as? FileAttributeType == .typeRegular,
              let size = attributes[.size] as? Int, size <= Self.maxFileSize,
              let data = try? Data(contentsOf: url, options: .mappedIfSafe), data.count <= Self.maxFileSize,
              let file = try? JSONDecoder().decode(CacheFile.self, from: data),
              file.version == Self.formatVersion, file.root == Self.key(root)
        else { return [:] }
        var notes: [String: RepositoryIndex.Note] = [:]
        for entry in file.notes {
            if let note = entry.note, notes[note.path] == nil { notes[note.path] = note }
        }
        return notes
    }

    /// Writes the notes of `index` that have a stamp, for the repository at `root`, replacing its cache file at
    /// once (a temporary file renamed over it).
    public func save(_ index: RepositoryIndex, root: URL) throws {
        let entries = index.notes.keys.sorted().compactMap { path in index.notes[path].flatMap(CacheFile.Entry.init) }
        let data = try JSONEncoder().encode(CacheFile(version: Self.formatVersion, root: Self.key(root), notes: entries))
        guard data.count <= Self.maxFileSize else { return }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        var folder = directory
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? folder.setResourceValues(values)
        try data.write(to: file(for: root), options: .atomic)
    }

    /// Deletes the cache files not written for `maxAge` before `now`.
    public func prune(now: Date = Date()) {
        let keys: [URLResourceKey] = [.contentModificationDateKey, .isRegularFileKey]
        guard let files = try? FileManager.default.contentsOfDirectory(
            at: directory, includingPropertiesForKeys: keys, options: [.skipsHiddenFiles])
        else { return }
        for url in files where url.pathExtension == "json" {
            guard let values = try? url.resourceValues(forKeys: Set(keys)), values.isRegularFile == true,
                  let modified = values.contentModificationDate, now.timeIntervalSince(modified) > Self.maxAge
            else { continue }
            try? FileManager.default.removeItem(at: url)
        }
    }
}

/// A cache file, in short keys.
private struct CacheFile: Codable {
    let version: Int
    let root: String
    let notes: [Entry]

    enum CodingKeys: String, CodingKey {
        case version = "v", root = "r", notes = "n"
    }

    struct Entry: Codable {
        /// Path.
        let p: String
        /// Stamp: size, modification seconds and nanoseconds, inode.
        let s: [Int64]
        /// Byte count, task count, code block count, math count.
        let c: [Int]
        /// Has syntax errors, is truncated.
        let e: [Bool]
        /// Front matter: format, start, end.
        let f: FrontMatterEntry?
        let h: [HeadingEntry]
        let l: [LinkEntry]
        /// Text shaped like links with unescaped spaces.
        let u: [LinkEntry]
        /// Tags.
        let t: [String]

        init?(_ note: RepositoryIndex.Note) {
            guard let stamp = note.stamp else { return nil }
            let summary = note.summary
            p = note.path
            s = [stamp.size, stamp.modifiedSeconds, stamp.modifiedNanoseconds, Int64(bitPattern: stamp.inode)]
            c = [summary.byteCount, summary.taskCount, summary.codeBlockCount, summary.mathCount]
            e = [summary.hasSyntaxErrors, summary.isTruncated]
            f = summary.frontMatter.map {
                FrontMatterEntry(f: $0.format.rawValue, r: [$0.range.start, $0.range.end])
            }
            h = summary.headings.map {
                HeadingEntry(v: $0.level, t: $0.title, s: $0.slug, r: [$0.range.start, $0.range.end])
            }
            l = zip(summary.links, summary.linkPlaces).map(LinkEntry.init)
            u = zip(summary.unescapedSpaces, summary.unescapedSpacePlaces).map(LinkEntry.init)
            t = summary.tags
        }

        /// The note this entry holds; nil when it does not hold together.
        var note: RepositoryIndex.Note? {
            guard !p.isEmpty, LinkResolver.isMarkdown(p), s.count == 4, c.count == 4, e.count == 2,
                  c.allSatisfy({ $0 >= 0 }), s[0] >= 0
            else { return nil }
            let byteCount = c[0]
            func range(_ values: [Int]) -> ByteRange? {
                guard values.count == 2, values[0] >= 0, values[0] <= values[1], values[1] <= byteCount else {
                    return nil
                }
                return ByteRange(values[0], values[1])
            }
            var frontMatter: FrontMatter?
            if let f {
                guard let format = FrontMatter.Format(rawValue: f.f), let found = range(f.r) else { return nil }
                frontMatter = FrontMatter(format: format, range: found)
            }
            var headings: [Heading] = []
            headings.reserveCapacity(h.count)
            for entry in h {
                guard (1...6).contains(entry.v), let found = range(entry.r) else { return nil }
                headings.append(Heading(level: entry.v, title: entry.t, slug: entry.s, range: found))
            }
            func links(_ entries: [LinkEntry]) -> (links: [Link], places: [NoteSummary.Place])? {
                var links: [Link] = []
                var places: [NoteSummary.Place] = []
                links.reserveCapacity(entries.count)
                places.reserveCapacity(entries.count)
                for entry in entries {
                    guard let kind = Link.Kind(rawValue: entry.k), let found = range(entry.r), entry.p.count == 2,
                          entry.p[0] >= 1, entry.p[1] >= 0
                    else { return nil }
                    links.append(Link(kind: kind, destination: entry.d, range: found))
                    places.append(NoteSummary.Place(line: entry.p[0], column: entry.p[1]))
                }
                return (links, places)
            }
            guard let found = links(l), let spaces = links(u), FrontMatterTags.normalized(t) == t,
                  t.isEmpty || frontMatter != nil
            else { return nil }
            let summary = NoteSummary(
                byteCount: byteCount, hasSyntaxErrors: e[0], isTruncated: e[1], frontMatter: frontMatter,
                headings: headings, links: found.links, linkPlaces: found.places, unescapedSpaces: spaces.links,
                unescapedSpacePlaces: spaces.places, taskCount: c[1], codeBlockCount: c[2], mathCount: c[3], tags: t)
            let stamp = NoteStamp(
                size: s[0], modifiedSeconds: s[1], modifiedNanoseconds: s[2], inode: UInt64(bitPattern: s[3]))
            return RepositoryIndex.Note(path: p, summary: summary, parseTime: .zero, stamp: stamp)
        }
    }

    struct FrontMatterEntry: Codable {
        let f: String
        let r: [Int]
    }

    struct HeadingEntry: Codable {
        let v: Int
        let t: String
        let s: String
        let r: [Int]
    }

    struct LinkEntry: Codable {
        /// Kind.
        let k: String
        /// Destination.
        let d: String
        /// Start and end.
        let r: [Int]
        /// Line and column.
        let p: [Int]

        init(k: String, d: String, r: [Int], p: [Int]) {
            self.k = k
            self.d = d
            self.r = r
            self.p = p
        }

        init(_ pair: (Link, NoteSummary.Place)) {
            self.init(
                k: pair.0.kind.rawValue, d: pair.0.destination, r: [pair.0.range.start, pair.0.range.end],
                p: [pair.1.line, pair.1.column])
        }
    }
}
