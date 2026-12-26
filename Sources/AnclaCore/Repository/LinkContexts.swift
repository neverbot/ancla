import Foundation

extension RepositoryIndex {
    /// What a note's text holds around one of its links.
    public struct LinkContext: Sendable, Equatable {
        /// 1-based line where the link starts.
        public let line: Int
        /// Where the link starts in its line, in UTF-16 code units from the line's start.
        public let column: Int
        /// The line where the link starts, without its line break, trimmed of surrounding whitespace and cut to
        /// `contextLength` characters plus "…" when longer.
        public let text: String
        /// The line around the link.
        public let excerpt: LinkExcerpt
    }

    /// The context of each of `links`, all of the same source note, read from `text`, the note's text now, in their
    /// order. A link is looked for where the index found it; when the text changed since, among the links of the
    /// same kind and destination, as `match(_:in:lines:)` pairs them. Nil for a link the text no longer holds.
    public static func contexts(
        of links: [ResolvedLink], in text: SourceText, parser: MarkdownParser = MarkdownParser()
    ) -> [LinkContext?] {
        guard !links.isEmpty else { return [] }
        let document = MarkdownDocument(text: text, parser: parser)
        let summary = document.summary
        let isSpace = links.map { $0.problem == .unescapedSpace }
        let linkMatches = match(
            links.indices.filter { !isSpace[$0] }.map { links[$0] }, in: document.links, lines: summary.lines)
        let spaceMatches = match(
            links.indices.filter { isSpace[$0] }.map { links[$0] }, in: summary.unescapedSpaces, lines: summary.lines)
        var nextLink = linkMatches.makeIterator()
        var nextSpace = spaceMatches.makeIterator()
        let found: [Link?] = isSpace.map { ($0 ? nextSpace.next() : nextLink.next()) ?? nil }
        let present = found.compactMap { $0 }
        var computed = contextLines(of: present, in: text, among: document.links, tables: summary.tables)
            .makeIterator()
        return found.map { link in link == nil ? nil : computed.next() }
    }

    /// The contexts of `links`, all of the same source note, read from `data`, the note's bytes now, as
    /// `contexts(of:in:parser:)` finds them; all nil when the bytes are not UTF-8.
    public static func contexts(
        of links: [ResolvedLink], inFile data: Data, parser: MarkdownParser = MarkdownParser()
    ) -> [LinkContext?] {
        guard let string = decodeUTF8(data) else { return links.map { _ in nil } }
        return contexts(of: links, in: SourceText(string), parser: parser)
    }

    /// The contexts of `links`, all of the same source note, read from that note's file under `root`, as
    /// `contexts(of:in:parser:)` finds them; all nil when the file cannot be read, is larger than `maxFileSize`
    /// bytes or is not UTF-8.
    public static func contexts(
        of links: [ResolvedLink], root: URL, maxFileSize: Int = defaultMaxFileSize,
        parser: MarkdownParser = MarkdownParser()
    ) -> [LinkContext?] {
        guard let source = links.first?.source,
              let data = try? readFile(root.appendingPathComponent(source), maxSize: maxFileSize)
        else { return links.map { _ in nil } }
        return contexts(of: links, inFile: data, parser: parser)
    }

    /// The links of `fresh`, a text's links in document order, that stand for `wanted`, indexed links of the same
    /// note, in the order of `wanted`; each link of `fresh` stands for one at most. A link equal to an indexed one
    /// (same kind, destination and place) stands for it. The others go by kind and destination: in order when
    /// the text has as many of them as are left to find, else each to the nearest line, the closest pairs first.
    static func match(_ wanted: [ResolvedLink], in fresh: [Link], lines: LineTable) -> [Link?] {
        var result = [Link?](repeating: nil, count: wanted.count)
        var exact: [Link: Int] = [:]
        for (position, link) in fresh.enumerated() where exact[link] == nil { exact[link] = position }
        var used = Set<Int>()
        var left: [String: [Int]] = [:]
        for (position, resolved) in wanted.enumerated() {
            if let found = exact[resolved.link], !used.contains(found) {
                used.insert(found)
                result[position] = fresh[found]
            } else {
                left[key(resolved.link), default: []].append(position)
            }
        }
        guard !left.isEmpty else { return result }
        var unused: [String: [Int]] = [:]
        for (position, link) in fresh.enumerated() where !used.contains(position) {
            unused[key(link), default: []].append(position)
        }
        for (key, positions) in left {
            let candidates = unused[key] ?? []
            if candidates.count == positions.count {
                for (position, candidate) in zip(positions, candidates) { result[position] = fresh[candidate] }
                continue
            }
            var pairs: [(distance: Int, wanted: Int, fresh: Int)] = []
            for position in positions {
                for candidate in candidates {
                    let line = lines.line(ofByte: fresh[candidate].range.start)
                    pairs.append((abs(line - wanted[position].line), position, candidate))
                }
            }
            pairs.sort { ($0.distance, $0.wanted, $0.fresh) < ($1.distance, $1.wanted, $1.fresh) }
            var taken = Set<Int>()
            var given = Set<Int>()
            for pair in pairs where !taken.contains(pair.fresh) && !given.contains(pair.wanted) {
                taken.insert(pair.fresh)
                given.insert(pair.wanted)
                result[pair.wanted] = fresh[pair.fresh]
            }
        }
        return result
    }

    private static func key(_ link: Link) -> String {
        link.kind.rawValue + "\u{0}" + link.destination
    }

    /// The context of each of `links`, found in `text`, in their order: its line, its column and an excerpt
    /// around it. Each line is read once, however many links start on it, and columns are counted forward from the
    /// previous link of the same line when it starts earlier. Each excerpt carries the links of `among` (sorted by
    /// start) that lie in it, and says whether its line is a row of one of `tables` (sorted, apart).
    static func contextLines(
        of links: [Link], in text: SourceText, among: [Link] = [], tables: [ByteRange] = []
    ) -> [LinkContext] {
        let bytes = text.bytes
        let starts = among.map(\.range.start)
        let tableStarts = tables.map(\.start)
        var byLine: [Int: (start: Int, end: Int, context: String)] = [:]
        var lastColumn: [Int: (byte: Int, column: Int)] = [:]
        return links.map { link in
            let lineNumber = text.line(ofByte: link.range.start)
            let line: (start: Int, end: Int, context: String)
            if let known = byLine[lineNumber] {
                line = known
            } else {
                var start = link.range.start
                while start > 0, !TextBytes.isLineBreak(bytes[start - 1]) { start -= 1 }
                var end = link.range.start
                while end < bytes.count, !TextBytes.isLineBreak(bytes[end]) { end += 1 }
                let trimmed = String(decoding: bytes[start..<end], as: UTF8.self).trimmingCharacters(in: .whitespaces)
                let context = trimmed.count > contextLength ? trimmed.prefix(contextLength) + "…" : trimmed
                line = (start, end, context)
                byLine[lineNumber] = line
            }
            var from = (byte: line.start, column: 0)
            if let last = lastColumn[lineNumber], last.byte <= link.range.start { from = last }
            let column = from.column + TextBytes.utf16Count(bytes[from.byte..<link.range.start])
            lastColumn[lineNumber] = (link.range.start, column)
            let first = lowerBound(of: line.start, in: starts)
            var onLine: [ByteRange] = []
            for index in first..<starts.count {
                guard starts[index] < line.end else { break }
                onLine.append(among[index].range)
            }
            let table = lowerBound(of: link.range.start + 1, in: tableStarts) - 1
            let isTableRow = table >= 0 && link.range.start < tables[table].end
            return LinkContext(
                line: lineNumber, column: column, text: line.context,
                excerpt: excerpt(
                    of: link.range, in: bytes, lineStart: line.start, lineEnd: line.end, others: onLine,
                    isTableRow: isTableRow))
        }
    }

    /// The first index of sorted `values` holding a value of at least `value`.
    private static func lowerBound(of value: Int, in values: [Int]) -> Int {
        var low = 0, high = values.count
        while low < high {
            let middle = (low + high) / 2
            if values[middle] < value { low = middle + 1 } else { high = middle }
        }
        return low
    }

    /// The window of the line `lineStart..<lineEnd` around `link`, cut on character boundaries, with those of
    /// `others` that lie whole in it.
    static func excerpt(
        of link: ByteRange, in bytes: [UInt8], lineStart: Int, lineEnd: Int, others: [ByteRange] = [],
        isTableRow: Bool = false
    ) -> LinkExcerpt {
        let linkEnd = min(link.end, lineEnd, link.start + excerptRadius)
        var start = max(lineStart, link.start - excerptRadius)
        while start < link.start, TextBytes.isContinuation(bytes[start]) { start += 1 }
        var end = min(lineEnd, linkEnd + excerptRadius)
        while end > linkEnd, end < lineEnd, TextBytes.isContinuation(bytes[end]) { end -= 1 }
        var cutLinkEnd = linkEnd
        while cutLinkEnd > link.start, cutLinkEnd < lineEnd, TextBytes.isContinuation(bytes[cutLinkEnd]) {
            cutLinkEnd -= 1
        }
        let lower = TextBytes.utf16Count(bytes[start..<link.start])
        let upper = lower + TextBytes.utf16Count(bytes[link.start..<cutLinkEnd])
        let links = others.filter { start <= $0.start && $0.end <= end }.map { other in
            let otherLower = TextBytes.utf16Count(bytes[start..<other.start])
            return otherLower..<otherLower + TextBytes.utf16Count(bytes[other.start..<other.end])
        }
        return LinkExcerpt(
            text: String(decoding: bytes[start..<end], as: UTF8.self), link: lower..<upper,
            isCutBefore: start > lineStart, isCutAfter: end < lineEnd, links: links, isTableRow: isTableRow)
    }
}
