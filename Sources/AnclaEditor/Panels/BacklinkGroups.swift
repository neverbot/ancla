import AnclaCore
import Foundation

/// The notes that link to one note, each with the lines where its links start.
public struct BacklinkGroup: Identifiable, Equatable, Sendable {
    public struct Entry: Equatable, Sendable {
        /// 1-based line of the source note.
        public let line: Int
        public let context: BacklinkContext

        public init(line: Int, context: BacklinkContext) {
            self.line = line
            self.context = context
        }
    }

    /// How many entries the panel shows before a row that counts the rest.
    public static let shownLimit = 3

    /// Repository-relative path of the linking note.
    public let source: String
    /// One per line holding a link, in line order; a line whose context reads like an earlier one is left out.
    public let entries: [Entry]

    public var id: String { source }

    public init(source: String, entries: [Entry]) {
        self.source = source
        self.entries = entries
    }

    /// The entries shown in the panel.
    public var shown: ArraySlice<Entry> { entries.prefix(Self.shownLimit) }
    /// How many entries are left out of `shown`.
    public var hiddenCount: Int { max(0, entries.count - Self.shownLimit) }
    /// The line of the first entry left out of `shown`.
    public var nextHiddenLine: Int? { hiddenCount > 0 ? entries[Self.shownLimit].line : nil }
}

public enum BacklinkGroups {
    /// The links of other notes to `target`, grouped by source note in path order, each with the line around it
    /// read from the source's file through `read`. A note's links to itself are left out; on a line holding several
    /// links the first one counts, and lines whose contexts read alike count once. A link its file no longer holds
    /// is left out, and so is a note left with none; a note whose file cannot be read is listed without lines.
    /// Returns nil once `isCancelled` says so, checked between notes.
    public static func build(
        _ index: RepositoryIndex, target: String, isCancelled: () -> Bool = { false },
        read: (String) throws -> Data
    ) -> [BacklinkGroup]? {
        let parser = MarkdownParser()
        var bySource: [String: [RepositoryIndex.ResolvedLink]] = [:]
        for link in index.backlinks(to: target) where link.source != target {
            bySource[link.source, default: []].append(link)
        }
        var groups: [BacklinkGroup] = []
        for source in bySource.keys.sorted() {
            if isCancelled() { return nil }
            let links = bySource[source]!
            guard let data = try? read(source) else {
                groups.append(BacklinkGroup(source: source, entries: []))
                continue
            }
            let found = RepositoryIndex.contexts(of: links, inFile: data, parser: parser).compactMap { $0 }
            var lines: Set<Int> = []
            var texts: Set<String> = []
            var entries: [BacklinkGroup.Entry] = []
            for context in found.sorted(by: { ($0.line, $0.column) < ($1.line, $1.column) })
            where lines.insert(context.line).inserted {
                let shown = BacklinkContext.make(context.excerpt, parser: parser)
                guard texts.insert(shown.text).inserted else { continue }
                entries.append(BacklinkGroup.Entry(line: context.line, context: shown))
            }
            if !entries.isEmpty { groups.append(BacklinkGroup(source: source, entries: entries)) }
        }
        return groups
    }
}
