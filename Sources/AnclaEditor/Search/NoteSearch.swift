import AnclaCore
import Foundation

/// Text searched for in the notes: literal words, matched in order, ignoring case and diacritics, with any run of
/// spaces or tabs between them.
public struct SearchQuery: Equatable, Sendable {
    public let words: [String]

    /// Nil when `text` holds nothing but whitespace.
    public init?(_ text: String) {
        let words = text.components(separatedBy: .whitespacesAndNewlines).filter { !$0.isEmpty }
        guard !words.isEmpty else { return nil }
        self.words = words
    }
}

/// A line of a note around a match, as the search results show it: tabs as spaces, blanks and a byte order mark at
/// the start dropped, cut around the match with "…" where the line goes on.
public struct SearchExcerpt: Equatable, Sendable {
    public let text: String
    /// The matched text, in UTF-16 offsets of `text`.
    public let highlight: Range<Int>

    public init(text: String, highlight: Range<Int>) {
        self.text = text
        self.highlight = highlight
    }
}

/// One place where a note holds the query.
public struct SearchMatch: Equatable, Sendable {
    /// 1-based line; "\n", "\r\n" and a bare "\r" each end a line.
    public let line: Int
    /// The matched text in the note's text, as the editor holds it (a byte order mark counts), in UTF-16 offsets.
    public let range: UTF16Range
    public let excerpt: SearchExcerpt

    public init(line: Int, range: UTF16Range, excerpt: SearchExcerpt) {
        self.line = line
        self.range = range
        self.excerpt = excerpt
    }
}

/// The matches found in one note, in text order.
public struct SearchFileResult: Equatable, Sendable, Identifiable {
    public let path: String
    public let matches: [SearchMatch]

    public var id: String { path }

    public init(path: String, matches: [SearchMatch]) {
        self.path = path
        self.matches = matches
    }
}

/// How a search over many notes runs: how many matches it keeps, and how many notes it reads at once, at what
/// priority, in batches of what size.
public struct SearchOptions: Sendable {
    /// The most matches a search keeps; it stops once it has them.
    public static let defaultMaxMatches = 2_000
    public static let defaultBatchSize = 64

    public var maxMatches: Int
    public var maxFileSize: Int
    /// How many workers the next batch uses, asked before each batch; kept between 1 and
    /// `IndexBuildOptions.maxWorkers`.
    public var workerCount: @Sendable () -> Int
    public var batchSize: Int
    public var qos: DispatchQoS.QoSClass

    public init(
        maxMatches: Int = SearchOptions.defaultMaxMatches, maxFileSize: Int = RepositoryIndex.defaultMaxFileSize,
        workerCount: @escaping @Sendable () -> Int = IndexBuildOptions.currentWorkerLimit,
        batchSize: Int = SearchOptions.defaultBatchSize, qos: DispatchQoS.QoSClass = .utility
    ) {
        self.maxMatches = maxMatches
        self.maxFileSize = maxFileSize
        self.workerCount = workerCount
        self.batchSize = batchSize
        self.qos = qos
    }
}

public enum NoteSearch {
    /// The most UTF-16 code units of a line an excerpt keeps, ellipses aside, unless the match itself is longer.
    public static let excerptWidth = 100
    /// The most of the line an excerpt keeps before the match: a few words, so the match shows even when the row
    /// has room for only part of the excerpt.
    public static let excerptLead = 24
    /// How far a cut moves to land after a space.
    static let excerptSnap = 12
    /// Candidates looked at between checks for cancellation inside one text.
    static let cancellationStride = 64

    private static let options: NSString.CompareOptions = [.caseInsensitive, .diacriticInsensitive]
    private static let utf8ByteOrderMark: [UInt8] = [0xEF, 0xBB, 0xBF]

    /// The matches of `query` in `text`, in text order, at most `limit`. A match never spans lines. Nil once
    /// `isCancelled` says so.
    public static func matches(
        of query: SearchQuery, in text: String, limit: Int = .max, isCancelled: () -> Bool = { false }
    ) -> [SearchMatch]? {
        matches(of: query, in: text as NSString, shift: 0, limit: limit, isCancelled: isCancelled)
    }

    /// The matches of `query` in a note's bytes; empty when they are not UTF-8. Ranges count a byte order mark, as
    /// the editor's text does.
    public static func matches(
        of query: SearchQuery, inFile data: Data, limit: Int = .max, isCancelled: () -> Bool = { false }
    ) -> [SearchMatch]? {
        guard let text = String(data: data, encoding: .utf8) else { return [] }
        // Decoding drops a leading byte order mark, which the editor's text keeps.
        let shift = data.starts(with: utf8ByteOrderMark) ? 1 : 0
        return matches(of: query, in: text as NSString, shift: shift, limit: limit, isCancelled: isCancelled)
    }

    private static func matches(
        of query: SearchQuery, in text: NSString, shift: Int, limit: Int, isCancelled: () -> Bool
    ) -> [SearchMatch]? {
        let length = text.length
        var found: [SearchMatch] = []
        var lines = LineCounter(text: text)
        var from = 0
        var looked = 0
        while from < length, found.count < limit {
            looked += 1
            if looked % cancellationStride == 0, isCancelled() { return nil }
            let first = text.range(of: query.words[0], options: options, range: NSRange(location: from, length: length - from))
            guard first.location != NSNotFound else { break }
            guard let end = phraseEnd(query, after: NSMaxRange(first), in: text) else {
                from = first.location + max(1, text.rangeOfComposedCharacterSequence(at: first.location).length)
                continue
            }
            let range = NSRange(location: first.location, length: end - first.location)
            lines.advance(to: range.location)
            let lineEnd = lines.end(from: range.location)
            found.append(SearchMatch(
                line: lines.line,
                range: UTF16Range(location: range.location + shift, length: range.length),
                excerpt: excerpt(text, line: lines.start..<lineEnd, match: range.location..<NSMaxRange(range))))
            from = max(end, range.location + 1)
        }
        return found
    }

    /// Where the phrase whose first word ends at `start` ends: each further word follows a run of spaces or tabs.
    /// Nil when it does not go on there.
    private static func phraseEnd(_ query: SearchQuery, after start: Int, in text: NSString) -> Int? {
        var end = start
        let length = text.length
        for word in query.words.dropFirst() {
            var next = end
            while next < length, isBlank(text.character(at: next)) { next += 1 }
            guard next > end else { return nil }
            let range = text.range(of: word, options: options.union(.anchored), range: NSRange(location: next, length: length - next))
            guard range.location != NSNotFound else { return nil }
            end = NSMaxRange(range)
        }
        return end
    }

    /// Spaces and tabs: whitespace that does not end a line.
    static func isBlank(_ unit: unichar) -> Bool {
        if unit == 0x20 || unit == 0x09 { return true }
        guard unit > 0x7F, let scalar = Unicode.Scalar(unit) else { return false }
        return CharacterSet.whitespaces.contains(scalar)
    }

    /// The excerpt of `line` around `match`, both in UTF-16 offsets of `text`.
    static func excerpt(_ text: NSString, line: Range<Int>, match: Range<Int>, width: Int = excerptWidth) -> SearchExcerpt {
        var start = line.lowerBound
        while start < match.lowerBound, [0xFEFF, 0x20, 0x09].contains(text.character(at: start)) { start += 1 }
        var end = line.upperBound
        let matchEnd = min(match.upperBound, end)
        var cutsStart = false
        var cutsEnd = false
        // The match sits a few words into the excerpt, so a row that shows only the excerpt's first lines shows it.
        let lead = max(0, min(excerptLead, width - (matchEnd - match.lowerBound)))
        let wantedStart = match.lowerBound - lead
        if wantedStart > start {
            var cut = wantedStart
            // Starts after a space when one is near, so the excerpt does not open on half a word.
            if let space = (cut..<min(cut + excerptSnap, match.lowerBound)).first(where: { text.character(at: $0) == 0x20 }) {
                cut = space + 1
            }
            start = text.rangeOfComposedCharacterSequence(at: cut).location
            cutsStart = true
        }
        if end - start > width {
            let wanted = max(start + width, matchEnd)
            if wanted < end {
                var cut = wanted
                if let space = stride(from: cut - 1, through: max(matchEnd, cut - excerptSnap), by: -1)
                    .first(where: { text.character(at: $0) == 0x20 })
                {
                    cut = space
                }
                let sequence = text.rangeOfComposedCharacterSequence(at: cut)
                end = sequence.location < matchEnd ? NSMaxRange(sequence) : sequence.location
                cutsEnd = end < line.upperBound
            }
        }
        let body = text.substring(with: NSRange(location: start, length: end - start)).replacingOccurrences(of: "\t", with: " ")
        let prefix = cutsStart ? "…" : ""
        let shown = prefix + body + (cutsEnd ? "…" : "")
        let offset = (prefix as NSString).length - start
        let lower = max(match.lowerBound + offset, 0)
        let upper = max(lower, min(matchEnd + offset, (shown as NSString).length))
        return SearchExcerpt(text: shown, highlight: lower..<upper)
    }

    /// Searches the notes at `paths` for `query`, several at once as `options` allows, in batches; each batch's
    /// results go to `onBatch` in the order of `paths`, notes without matches left out. A note's text is `texts[path]`
    /// when given (a note with unsaved edits), else its file's bytes through `read`; a file that cannot be read, is
    /// too large or is not UTF-8 has no matches. Stops once `options.maxMatches` matches are kept, cutting the last
    /// note's to fit. Returns false when `isCancelled` said so, checked between notes and inside long texts; no
    /// batch is given after that.
    @discardableResult
    public static func search(
        _ query: SearchQuery, paths: [String], texts: [String: String] = [:], options: SearchOptions = SearchOptions(),
        isCancelled: @escaping @Sendable () -> Bool, read: @escaping @Sendable (String) throws -> Data,
        onBatch: ([SearchFileResult]) -> Void
    ) -> Bool {
        let queue = DispatchQueue.global(qos: options.qos)
        var kept = 0
        var start = 0
        while start < paths.count, kept < options.maxMatches {
            if isCancelled() { return false }
            let end = min(start + max(1, options.batchSize), paths.count)
            let workers = min(max(1, options.workerCount()), IndexBuildOptions.maxWorkers, end - start)
            let first = start
            let slots = SearchSlots(count: end - start)
            let next = SearchNextIndex(start: start, end: end)
            let limit = options.maxMatches - kept
            let group = DispatchGroup()
            for _ in 0..<workers {
                queue.async(group: group) {
                    while !isCancelled(), let index = next.take() {
                        let path = paths[index]
                        let found: [SearchMatch]?
                        if let text = texts[path] {
                            found = matches(of: query, in: text, limit: limit, isCancelled: isCancelled)
                        } else if let data = try? read(path), data.count <= options.maxFileSize {
                            found = matches(of: query, inFile: data, limit: limit, isCancelled: isCancelled)
                        } else {
                            found = []
                        }
                        slots[index - first] = found
                    }
                }
            }
            group.wait()
            if isCancelled() { return false }
            var batch: [SearchFileResult] = []
            for (offset, found) in slots.all.enumerated() where !found.isEmpty && kept < options.maxMatches {
                let shown = Array(found.prefix(options.maxMatches - kept))
                kept += shown.count
                batch.append(SearchFileResult(path: paths[start + offset], matches: shown))
            }
            if !batch.isEmpty { onBatch(batch) }
            start = end
        }
        return !isCancelled()
    }
}

/// Counts lines as a text is read forward.
private struct LineCounter {
    let text: NSString
    private(set) var line = 1
    /// Where the current line starts.
    private(set) var start = 0
    private var cursor = 0
    private static let breaks = CharacterSet(charactersIn: "\r\n")

    init(text: NSString) {
        self.text = text
    }

    /// Moves to the line holding `location`, which is at or after the last one.
    mutating func advance(to location: Int) {
        while cursor < location {
            let found = text.rangeOfCharacter(
                from: Self.breaks, options: .literal, range: NSRange(location: cursor, length: location - cursor))
            guard found.location != NSNotFound else {
                cursor = location
                return
            }
            var next = found.location + 1
            if text.character(at: found.location) == 0x0D, next < text.length, text.character(at: next) == 0x0A {
                next += 1
            }
            line += 1
            start = next
            cursor = next
        }
    }

    /// The end of the line holding `location`, before its line break.
    func end(from location: Int) -> Int {
        let found = text.rangeOfCharacter(
            from: Self.breaks, options: .literal, range: NSRange(location: location, length: text.length - location))
        return found.location == NSNotFound ? text.length : found.location
    }
}

/// Hands out the indices of a batch, each once, to any thread.
private final class SearchNextIndex: @unchecked Sendable {
    private let lock = NSLock()
    private var next: Int
    private let end: Int

    init(start: Int, end: Int) {
        next = start
        self.end = end
    }

    func take() -> Int? {
        lock.withLock {
            guard next < end else { return nil }
            defer { next += 1 }
            return next
        }
    }
}

/// The matches of each note of a batch, each written by one worker.
private final class SearchSlots: @unchecked Sendable {
    private let lock = NSLock()
    private var slots: [[SearchMatch]?]

    init(count: Int) {
        slots = Array(repeating: nil, count: count)
    }

    subscript(index: Int) -> [SearchMatch]? {
        get { lock.withLock { slots[index] } }
        set { lock.withLock { slots[index] = newValue } }
    }

    /// Every note's matches; a note left unread has none.
    var all: [[SearchMatch]] {
        lock.withLock { slots.map { $0 ?? [] } }
    }
}
