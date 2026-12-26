import Foundation

/// A tag of the folder's notes and how many notes carry it.
public struct TagCount: Sendable, Equatable, Hashable {
    /// The spelling of the first note, in path order, that carries the tag.
    public let name: String
    public let count: Int

    public init(name: String, count: Int) {
        self.name = name
        self.count = count
    }
}

/// The tags of a set of notes: every tag with its notes. Spellings that differ only in letter case are one tag.
public struct TagIndex: Sendable, Equatable {
    /// Every tag, sorted by name as Finder sorts names (letter case aside, numbers by value).
    public let tags: [TagCount]
    /// Tag key (`FrontMatterTags.key`) → paths of the notes that carry it, sorted as `tags`.
    private let notesByKey: [String: [String]]

    public static let empty = TagIndex(notes: [:])

    /// The tags of `notes`, given as path → tags.
    public init(notes: [String: [String]]) {
        var names: [String: String] = [:]
        var paths: [String: [String]] = [:]
        for path in notes.keys.sorted(by: Self.precedes) {
            for tag in notes[path] ?? [] {
                let key = FrontMatterTags.key(tag)
                if names[key] == nil { names[key] = tag }
                if paths[key]?.last != path { paths[key, default: []].append(path) }
            }
        }
        tags = names.map { key, name in TagCount(name: name, count: paths[key]?.count ?? 0) }
            .sorted { one, other in
                let order = one.name.localizedStandardCompare(other.name)
                return order == .orderedSame ? one.name < other.name : order == .orderedAscending
            }
        notesByKey = paths
    }

    /// The tags of the notes of `index`.
    public init(_ notes: [String: RepositoryIndex.Note]) {
        var tagged: [String: [String]] = [:]
        for (path, note) in notes where !note.summary.tags.isEmpty { tagged[path] = note.summary.tags }
        self.init(notes: tagged)
    }

    public var isEmpty: Bool { tags.isEmpty }

    /// The paths of the notes that carry `tag`, letter case aside, in path order as Finder sorts names.
    public func notes(tagged tag: String) -> [String] {
        notesByKey[FrontMatterTags.key(tag)] ?? []
    }

    /// The tag `tag` names, letter case aside; nil when no note carries it.
    public func tag(named tag: String) -> TagCount? {
        let key = FrontMatterTags.key(tag)
        return tags.first { FrontMatterTags.key($0.name) == key }
    }

    static func precedes(_ one: String, _ other: String) -> Bool {
        let order = one.localizedStandardCompare(other)
        return order == .orderedSame ? one < other : order == .orderedAscending
    }
}
