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
    /// The links of other notes to `target`, grouped by source note in path order. A note's links to itself are
    /// left out; on a line holding several links the first one counts, and lines whose contexts read alike count
    /// once.
    public static func build(_ index: RepositoryIndex, target: String) -> [BacklinkGroup] {
        let parser = MarkdownParser()
        var bySource: [String: [RepositoryIndex.ResolvedLink]] = [:]
        for link in index.backlinks(to: target) where link.source != target {
            bySource[link.source, default: []].append(link)
        }
        return bySource.keys.sorted().map { source in
            var lines: Set<Int> = []
            var texts: Set<String> = []
            var entries: [BacklinkGroup.Entry] = []
            for link in bySource[source]!.sorted(by: { ($0.line, $0.column) < ($1.line, $1.column) })
            where lines.insert(link.line).inserted {
                let context = BacklinkContext.make(link.excerpt, parser: parser)
                guard texts.insert(context.text).inserted else { continue }
                entries.append(BacklinkGroup.Entry(line: link.line, context: context))
            }
            return BacklinkGroup(source: source, entries: entries)
        }
    }
}
