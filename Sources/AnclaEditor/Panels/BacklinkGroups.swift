import AnclaCore
import Foundation

/// The notes that link to one note, each with the lines where its links start.
public struct BacklinkGroup: Identifiable, Equatable, Sendable {
    public struct Entry: Equatable, Sendable {
        /// 1-based line of the source note.
        public let line: Int
        /// The text of that line, as the index keeps it, without a byte order mark.
        public let context: String

        public init(line: Int, context: String) {
            self.line = line
            self.context = context
        }
    }

    /// Repository-relative path of the linking note.
    public let source: String
    /// One per line holding a link, in line order.
    public let entries: [Entry]

    public var id: String { source }

    public init(source: String, entries: [Entry]) {
        self.source = source
        self.entries = entries
    }
}

public enum BacklinkGroups {
    /// The links of other notes to `target`, grouped by source note in path order. A note's links to itself are
    /// left out, and several links on one line count once.
    public static func build(_ index: RepositoryIndex, target: String) -> [BacklinkGroup] {
        var bySource: [String: [BacklinkGroup.Entry]] = [:]
        for link in index.backlinks(to: target) where link.source != target {
            bySource[link.source, default: []].append(
                BacklinkGroup.Entry(line: link.line, context: clean(link.context)))
        }
        return bySource.keys.sorted().map { source in
            var lines: Set<Int> = []
            let entries = bySource[source]!.sorted { $0.line < $1.line }.filter { lines.insert($0.line).inserted }
            return BacklinkGroup(source: source, entries: entries)
        }
    }

    private static func clean(_ context: String) -> String {
        var text = Substring(context)
        while text.first == "\u{FEFF}" { text = text.dropFirst() }
        return text.trimmingCharacters(in: .whitespaces)
    }
}
