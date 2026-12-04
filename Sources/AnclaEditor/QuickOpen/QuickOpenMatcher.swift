import Foundation

/// Ranks note paths against what was typed in quick open. The typed characters must appear in the path in order,
/// not necessarily together; case and accents are ignored. Matches at the start of words, runs of adjacent
/// matches, matches wholly in the file name and short paths rank higher.
public enum QuickOpenMatcher {
    public struct Match: Equatable, Sendable {
        public let path: String
        public let score: Int

        public init(path: String, score: Int) {
            self.path = path
            self.score = score
        }
    }

    /// The best `limit` matches for `query` among `paths`, best first. A query with nothing but whitespace returns
    /// the first `limit` paths in the order given.
    public static func rank(_ query: String, paths: [String], limit: Int = 50) -> [Match] {
        let needle = Array(fold(query).filter { !$0.isWhitespace })
        guard limit > 0 else { return [] }
        guard !needle.isEmpty else { return paths.prefix(limit).map { Match(path: $0, score: 0) } }
        var matches: [Match] = []
        for path in paths {
            if let score = score(needle, in: Array(fold(path))) { matches.append(Match(path: path, score: score)) }
        }
        matches.sort { a, b in
            if a.score != b.score { return a.score > b.score }
            if a.path.count != b.path.count { return a.path.count < b.path.count }
            return a.path < b.path
        }
        return Array(matches.prefix(limit))
    }

    private static func fold(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
    }

    /// The better of two readings: left to right from the start of the path, and from the start of the file name.
    /// Nil when the query is not a subsequence of the path.
    static func score(_ needle: [Character], in haystack: [Character]) -> Int? {
        let nameStart = (haystack.lastIndex(of: "/") ?? -1) + 1
        guard let greedy = positions(of: needle, in: haystack, from: 0) else { return nil }
        var best = score(greedy, in: haystack, nameStart: nameStart)
        if nameStart > 0, let anchored = positions(of: needle, in: haystack, from: nameStart) {
            best = max(best, score(anchored, in: haystack, nameStart: nameStart))
        }
        return best
    }

    /// Where each character of `needle` is found, each the first after the one before, starting at `start`.
    private static func positions(of needle: [Character], in haystack: [Character], from start: Int) -> [Int]? {
        var result: [Int] = []
        result.reserveCapacity(needle.count)
        var index = start
        for character in needle {
            while index < haystack.count, haystack[index] != character { index += 1 }
            guard index < haystack.count else { return nil }
            result.append(index)
            index += 1
        }
        return result
    }

    private static let wordSeparators: Set<Character> = ["/", " ", "-", "_", "."]

    private static func score(_ positions: [Int], in haystack: [Character], nameStart: Int) -> Int {
        var total = 0
        var previous: Int?
        for position in positions {
            total += 1
            if position == 0 || wordSeparators.contains(haystack[position - 1]) { total += 6 }
            if let previous, position == previous + 1 { total += 4 }
            previous = position
        }
        if let first = positions.first, first >= nameStart { total += 12 }
        return total - haystack.count / 8
    }
}
