import AnclaCore
import Foundation

/// Ranks note paths against what was typed in quick open. The typed characters must appear in the path in order,
/// not necessarily together; case and accents are ignored. Matches at the start of words, runs of adjacent
/// matches, matches wholly in the file name, a query equal to the whole file name and short paths rank higher.
public enum QuickOpenMatcher {
    public struct Match: Equatable, Sendable {
        public let path: String
        public let score: Int

        public init(path: String, score: Int) {
            self.path = path
            self.score = score
        }
    }

    /// A path folded once for matching, so typing does not fold every path again on each key.
    public struct Candidate: Sendable {
        public let path: String
        /// The path without case or accents, one entry per character.
        let folded: [Character]
        /// For each folded character, whether it starts a word: the path's start, after `/`, space, `-`, `_` or
        /// `.`, or an upper-case letter after a lower-case one.
        let wordStarts: [Bool]
        /// Index in `folded` where the file name starts.
        let nameStart: Int
        /// The folded file name, with and without its extension, whitespace removed.
        let name: [Character]
        let stem: [Character]

        public init(path: String) {
            self.path = path
            var folded: [Character] = []
            var wordStarts: [Bool] = []
            var previous: Character?
            for character in path {
                let starts: Bool
                if let previous {
                    starts = QuickOpenMatcher.wordSeparators.contains(previous)
                        || (character.isUppercase && previous.isLowercase)
                } else {
                    starts = true
                }
                for (offset, piece) in QuickOpenMatcher.fold(String(character)).enumerated() {
                    folded.append(piece)
                    wordStarts.append(starts && offset == 0)
                }
                previous = character
            }
            self.folded = folded
            self.wordStarts = wordStarts
            let nameStart = (folded.lastIndex(of: "/") ?? -1) + 1
            self.nameStart = nameStart
            let name = Array(folded[nameStart...]).filter { !$0.isWhitespace }
            self.name = name
            if let dot = name.lastIndex(of: "."), dot > 0 {
                stem = Array(name[..<dot])
            } else {
                stem = name
            }
        }
    }

    /// Folds `paths` for `rank(_:candidates:limit:)`.
    public static func prepare(_ paths: [String]) -> [Candidate] {
        paths.map(Candidate.init(path:))
    }

    /// The best `limit` matches for `query` among `paths`, best first. A query with nothing but whitespace returns
    /// the first `limit` paths in the order given.
    public static func rank(_ query: String, paths: [String], limit: Int = 50) -> [Match] {
        rank(query, candidates: prepare(paths), limit: limit)
    }

    /// As `rank(_:paths:limit:)`, over paths folded beforehand.
    public static func rank(_ query: String, candidates: [Candidate], limit: Int = 50) -> [Match] {
        let needle = Array(fold(query).filter { !$0.isWhitespace })
        guard limit > 0 else { return [] }
        guard !needle.isEmpty else { return candidates.prefix(limit).map { Match(path: $0.path, score: 0) } }
        var matches: [Match] = []
        for candidate in candidates {
            if let score = score(needle, in: candidate) { matches.append(Match(path: candidate.path, score: score)) }
        }
        matches.sort { a, b in
            if a.score != b.score { return a.score > b.score }
            if a.path.count != b.path.count { return a.path.count < b.path.count }
            return a.path < b.path
        }
        return Array(matches.prefix(limit))
    }

    static func fold(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
    }

    static let wordSeparators: Set<Character> = ["/", " ", "-", "_", "."]

    /// Points for a query equal to the whole file name, with or without its extension.
    static let wholeNameBonus = 20

    /// The best of four readings: left to right taking the first match of each character, and taking word starts
    /// where the rest of the query still fits, each from the start of the path and from the start of the file name.
    /// Nil when the query is not a subsequence of the path.
    static func score(_ needle: [Character], in candidate: Candidate) -> Int? {
        guard let greedy = firstPositions(of: needle, in: candidate.folded, from: 0) else { return nil }
        var best = score(greedy, in: candidate)
        let starts = candidate.nameStart > 0 ? [0, candidate.nameStart] : [0]
        for start in starts {
            if start > 0, let anchored = firstPositions(of: needle, in: candidate.folded, from: start) {
                best = max(best, score(anchored, in: candidate))
            }
            if let words = wordPositions(of: needle, in: candidate, from: start) {
                best = max(best, score(words, in: candidate))
            }
        }
        if needle == candidate.name || needle == candidate.stem { best += wholeNameBonus }
        return best
    }

    /// Where each character of `needle` is found, each the first after the one before, starting at `start`.
    private static func firstPositions(of needle: [Character], in haystack: [Character], from start: Int) -> [Int]? {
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

    /// Where each character of `needle` is found, preferring to continue a run, then a word start, then the first
    /// occurrence, among the places that still leave room for the rest of the query.
    private static func wordPositions(of needle: [Character], in candidate: Candidate, from start: Int) -> [Int]? {
        let haystack = candidate.folded
        // The latest place each character can take with the rest of the query still matching after it.
        var latest = [Int](repeating: 0, count: needle.count)
        var index = haystack.count - 1
        for i in stride(from: needle.count - 1, through: 0, by: -1) {
            while index >= start, haystack[index] != needle[i] { index -= 1 }
            guard index >= start else { return nil }
            latest[i] = index
            index -= 1
        }
        var result: [Int] = []
        result.reserveCapacity(needle.count)
        var from = start
        for (i, character) in needle.enumerated() {
            var chosen: Int?
            if let previous = result.last, previous + 1 <= latest[i], haystack[previous + 1] == character {
                chosen = previous + 1
            } else {
                var first: Int?
                for position in from...latest[i] where haystack[position] == character {
                    if first == nil { first = position }
                    if candidate.wordStarts[position] {
                        chosen = position
                        break
                    }
                }
                if chosen == nil { chosen = first }
            }
            guard let chosen else { return nil }
            result.append(chosen)
            from = chosen + 1
        }
        return result
    }

    private static func score(_ positions: [Int], in candidate: Candidate) -> Int {
        var total = 0
        var previous: Int?
        for position in positions {
            total += 1
            if candidate.wordStarts[position] { total += 6 }
            if let previous, position == previous + 1 { total += 4 }
            previous = position
        }
        if let first = positions.first, first >= candidate.nameStart { total += 12 }
        return total - candidate.folded.count / 8
    }
}

/// The notes quick open searches, in the order shown before anything is typed.
public enum QuickOpenList {
    /// Every markdown file of the folder, notes left out of the index (another encoding, too large) included.
    public static func notes(in snapshot: RepositorySnapshot) -> [String] {
        snapshot.files.filter(LinkResolver.isMarkdown)
    }

    /// The recently opened notes still in `notes`, in the order given, then every other note by path in natural
    /// order; the note the window shows, `current`, is never listed.
    public static func paths(notes: some Collection<String>, recent: [String], current: String) -> [String] {
        let available = Set(notes)
        var seen: Set<String> = [current]
        var result: [String] = []
        for path in recent where available.contains(path) && !seen.contains(path) {
            seen.insert(path)
            result.append(path)
        }
        let rest = available.subtracting(seen).sorted { $0.localizedStandardCompare($1) == .orderedAscending }
        return result + rest
    }
}
