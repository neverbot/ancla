import Foundation

public enum LinkProblem: String, Sendable, Codable {
    case missing, caseMismatch, outsideRepository, ambiguous, missingAnchor
    /// Text shaped like a link whose destination holds an unescaped space: markdown reads it as plain text.
    case unescapedSpace
}

/// Every note of a repository, parsed, and every link resolved. Notes keep what their text holds, not the text.
public struct RepositoryIndex: Sendable {
    public struct Note: Sendable {
        public let path: String
        public let summary: DocumentSummary
        public let parseTime: Duration
    }

    public struct ResolvedLink: Sendable, Equatable {
        public let source: String
        public let link: Link
        /// 1-based line where the link starts in its source note.
        public let line: Int
        public let resolution: LinkResolution
        public let problem: LinkProblem?
        /// The source line where the link starts, without its line break, trimmed of surrounding whitespace and cut
        /// to `contextLength` characters plus "…" when longer.
        public let context: String
        /// Where the link starts in its source line, in UTF-16 code units from the line's start.
        public let column: Int
        /// The source line around the link.
        public let excerpt: LinkExcerpt

        /// The same link with another problem.
        func with(problem: LinkProblem?) -> ResolvedLink {
            ResolvedLink(
                source: source, link: link, line: line, resolution: resolution, problem: problem, context: context,
                column: column, excerpt: excerpt)
        }
    }

    /// Part of a source line around a link: the whole line when it is short, else a window of at most
    /// `excerptRadius` UTF-8 bytes on each side of the link.
    public struct LinkExcerpt: Sendable, Equatable {
        /// The line's text in the window, without its line break.
        public let text: String
        /// The link's markup in `text`, in UTF-16 offsets.
        public let link: Range<Int>
        /// The line goes on before `text`.
        public let isCutBefore: Bool
        /// The line goes on after `text`.
        public let isCutAfter: Bool
        /// Every link of the note that lies whole in `text`, `link` among them, in UTF-16 offsets and in order.
        public let links: [Range<Int>]
        /// The line is a row of a pipe table.
        public let isTableRow: Bool

        public init(
            text: String, link: Range<Int>, isCutBefore: Bool, isCutAfter: Bool, links: [Range<Int>] = [],
            isTableRow: Bool = false
        ) {
            self.text = text
            self.link = link
            self.isCutBefore = isCutBefore
            self.isCutAfter = isCutAfter
            self.links = links
            self.isTableRow = isTableRow
        }
    }

    /// What `check(_:from:)` finds for a link.
    public struct LinkCheck: Sendable, Equatable {
        public let resolution: LinkResolution
        public let problem: LinkProblem?

        public init(resolution: LinkResolution, problem: LinkProblem?) {
            self.resolution = resolution
            self.problem = problem
        }
    }

    public enum UnreadableReason: String, Sendable, Codable {
        case readFailed, notUTF8, tooLarge
    }

    /// A markdown file left out of the index.
    public struct UnreadableFile: Sendable, Equatable {
        public let path: String
        public let reason: UnreadableReason

        public init(path: String, reason: UnreadableReason) {
            self.path = path
            self.reason = reason
        }
    }

    /// Thrown by a reader for a file larger than the size cap, before reading it.
    public struct FileTooLarge: Error {
        public init() {}
    }

    /// Markdown files larger than this many bytes are not read: 8 MiB.
    public static let defaultMaxFileSize = 8 << 20

    /// Context lines longer than this many characters are cut.
    public static let contextLength = 160
    /// The most UTF-8 bytes an excerpt keeps on each side of its link, and of a link's own markup.
    public static let excerptRadius = 400

    public let snapshot: RepositorySnapshot
    /// Markdown files read and parsed, by path.
    public let notes: [String: Note]
    /// Markdown files that were not indexed, sorted by path.
    public let unreadable: [UnreadableFile]
    /// Every link, by source path, then in document order.
    public let links: [ResolvedLink]
    /// Text shaped like a link whose destination holds an unescaped space, by source path, then in document order.
    /// Each has the problem `unescapedSpace` and the resolution its destination would have as a link. None is in
    /// `links` or in backlinks.
    public let unescapedSpaces: [ResolvedLink]
    /// Resolves links against `snapshot`.
    public let resolver: LinkResolver
    /// Note path → positions in `links` of the links that open it.
    private let linksByTarget: [String: [Int]]

    private init(
        snapshot: RepositorySnapshot, notes: [String: Note], unreadable: [UnreadableFile], links: [ResolvedLink],
        unescapedSpaces: [ResolvedLink], resolver: LinkResolver
    ) {
        self.snapshot = snapshot
        self.resolver = resolver
        self.notes = notes
        self.unreadable = unreadable
        self.links = links
        self.unescapedSpaces = unescapedSpaces
        var byTarget: [String: [Int]] = [:]
        for (position, link) in links.enumerated() {
            if case .note(let target, _) = link.resolution { byTarget[target, default: []].append(position) }
        }
        linksByTarget = byTarget
    }

    /// Scans `root` and reads every markdown file in it. Throws only when the root folder cannot be listed.
    public static func build(root: URL, maxFileSize: Int = defaultMaxFileSize) throws -> RepositoryIndex {
        build(snapshot: try RepositorySnapshot.scan(root), root: root, maxFileSize: maxFileSize)
    }

    /// Reads the markdown files of `snapshot` from `root`, which the snapshot was scanned from.
    public static func build(snapshot: RepositorySnapshot, root: URL, maxFileSize: Int = defaultMaxFileSize) -> RepositoryIndex {
        build(snapshot: snapshot, maxFileSize: maxFileSize) { path in
            try readFile(root.appendingPathComponent(path), maxSize: maxFileSize)
        }
    }

    /// Reads every markdown file of `snapshot` through `read`, which gets a repository-relative path. A file whose
    /// read throws, whose bytes are not UTF-8 or that is larger than `maxFileSize` bytes is recorded in `unreadable`;
    /// the others are indexed. A reader throws `FileTooLarge` to report the size before reading. The bytes are kept
    /// as they are, byte order mark included.
    public static func build(
        snapshot: RepositorySnapshot, maxFileSize: Int = defaultMaxFileSize, read: (String) throws -> Data
    ) -> RepositoryIndex {
        let parser = MarkdownParser()
        let resolver = LinkResolver(snapshot: snapshot)
        var notes: [String: Note] = [:]
        var contexts: [String: NoteContexts] = [:]
        var unreadable: [UnreadableFile] = []
        for path in snapshot.files where LinkResolver.isMarkdown(path) {
            switch readNote(path, maxFileSize: maxFileSize, parser: parser, read: read) {
            case .success(let read):
                notes[path] = read.note
                contexts[path] = read.contexts
            case .failure(let reason):
                unreadable.append(UnreadableFile(path: path, reason: reason.reason))
            }
        }
        var links: [ResolvedLink] = []
        var unescapedSpaces: [ResolvedLink] = []
        for path in notes.keys.sorted() {
            guard let note = notes[path], let noteContexts = contexts[path] else { continue }
            let resolved = resolveLinks(of: note, contexts: noteContexts, resolver: resolver, notes: notes)
            links += resolved.links
            unescapedSpaces += resolved.unescapedSpaces
        }
        unreadable.sort { $0.path < $1.path }
        return RepositoryIndex(
            snapshot: snapshot, notes: notes, unreadable: unreadable, links: links, unescapedSpaces: unescapedSpaces,
            resolver: resolver)
    }

    /// The index with the notes at `paths` read again through `read`, equal to what `build` gives once their files
    /// hold the new bytes and nothing else in the folder changed. Their links, headings and the problems of the links
    /// that open them are found again; the snapshot is kept. Returns nil when a path is not an indexed note, or when
    /// its file cannot be read, is too large or is not UTF-8: only a full build records that.
    public func updating(
        notes paths: some Collection<String>, maxFileSize: Int = defaultMaxFileSize, read: (String) throws -> Data
    ) -> RepositoryIndex? {
        let changed = Set(paths)
        guard !changed.isEmpty else { return self }
        let parser = MarkdownParser()
        var notes = self.notes
        var contexts: [String: NoteContexts] = [:]
        for path in changed {
            guard notes[path] != nil,
                  case .success(let read) = Self.readNote(path, maxFileSize: maxFileSize, parser: parser, read: read)
            else { return nil }
            notes[path] = read.note
            contexts[path] = read.contexts
        }
        // Links of unchanged notes keep their resolution, which depends only on the snapshot; those that open a
        // changed note are checked again against its new headings.
        var linksBySource: [String: [ResolvedLink]] = [:]
        for link in links where !changed.contains(link.source) {
            var link = link
            if case .note(let target, _) = link.resolution, changed.contains(target) {
                link = link.with(problem: Self.problem(link.resolution, link: link.link, notes: notes))
            }
            linksBySource[link.source, default: []].append(link)
        }
        var spacesBySource: [String: [ResolvedLink]] = [:]
        for link in unescapedSpaces where !changed.contains(link.source) {
            spacesBySource[link.source, default: []].append(link)
        }
        var links: [ResolvedLink] = []
        var unescapedSpaces: [ResolvedLink] = []
        links.reserveCapacity(self.links.count)
        for path in notes.keys.sorted() {
            if let noteContexts = contexts[path], let note = notes[path] {
                let resolved = Self.resolveLinks(of: note, contexts: noteContexts, resolver: resolver, notes: notes)
                links += resolved.links
                unescapedSpaces += resolved.unescapedSpaces
            } else {
                links += linksBySource[path] ?? []
                unescapedSpaces += spacesBySource[path] ?? []
            }
        }
        return RepositoryIndex(
            snapshot: snapshot, notes: notes, unreadable: unreadable, links: links, unescapedSpaces: unescapedSpaces,
            resolver: resolver)
    }

    /// The contexts of a note's links and of its text shaped like links with unescaped spaces, in their order.
    struct NoteContexts {
        let links: [LinkContext]
        let unescapedSpaces: [LinkContext]
    }

    /// Reads and parses the note at `path`, or says why it cannot be indexed.
    private static func readNote(
        _ path: String, maxFileSize: Int, parser: MarkdownParser, read: (String) throws -> Data
    ) -> Result<(note: Note, contexts: NoteContexts), UnreadableReasonError> {
        let data: Data
        do {
            data = try read(path)
        } catch is FileTooLarge {
            return .failure(UnreadableReasonError(reason: .tooLarge))
        } catch {
            return .failure(UnreadableReasonError(reason: .readFailed))
        }
        if data.count > maxFileSize { return .failure(UnreadableReasonError(reason: .tooLarge)) }
        guard let string = decodeUTF8(data) else { return .failure(UnreadableReasonError(reason: .notUTF8)) }
        let clock = ContinuousClock()
        let start = clock.now
        let document = MarkdownDocument(text: SourceText(string), parser: parser)
        let note = Note(path: path, summary: document.summary, parseTime: clock.now - start)
        let contexts = NoteContexts(
            links: contextLines(
                of: document.links, in: document.text, among: document.links, tables: document.summary.tables),
            unescapedSpaces: contextLines(
                of: document.summary.unescapedSpaces, in: document.text, among: document.links,
                tables: document.summary.tables))
        return .success((note, contexts))
    }

    /// Why a note was left out, as a `Result` failure.
    struct UnreadableReasonError: Error {
        let reason: UnreadableReason
    }

    /// The links of `note` and its text shaped like links with unescaped spaces, resolved, in document order.
    private static func resolveLinks(
        of note: Note, contexts: NoteContexts, resolver: LinkResolver, notes: [String: Note]
    ) -> (links: [ResolvedLink], unescapedSpaces: [ResolvedLink]) {
        let path = note.path
        let summary = note.summary
        var links: [ResolvedLink] = []
        var unescapedSpaces: [ResolvedLink] = []
        for (position, link) in summary.links.enumerated() {
            let resolution = resolver.resolve(link, from: path)
            let context = contexts.links[position]
            links.append(ResolvedLink(
                source: path, link: link, line: summary.line(ofByte: link.range.start),
                resolution: resolution, problem: problem(resolution, link: link, notes: notes),
                context: context.line, column: context.column, excerpt: context.excerpt))
        }
        for (position, link) in summary.unescapedSpaces.enumerated() {
            let context = contexts.unescapedSpaces[position]
            unescapedSpaces.append(ResolvedLink(
                source: path, link: link, line: summary.line(ofByte: link.range.start),
                resolution: resolver.resolve(link, from: path), problem: .unescapedSpace,
                context: context.line, column: context.column, excerpt: context.excerpt))
        }
        return (links, unescapedSpaces)
    }

    /// Resolves a link of a note's current text, which may differ from the indexed one, against the indexed notes.
    /// With `current`, the summary of that text, a link to a heading of the note itself is checked against the
    /// current headings, so a heading typed since the last save counts.
    public func check(_ link: Link, from notePath: String, current: DocumentSummary? = nil) -> LinkCheck {
        let resolution = resolver.resolve(link, from: notePath)
        if let current, case .note(let path, _) = resolution, path == notePath {
            return LinkCheck(resolution: resolution, problem: Self.problem(resolution, link: link) { _ in current })
        }
        return LinkCheck(resolution: resolution, problem: Self.problem(resolution, link: link, notes: notes))
    }

    struct LinkContext {
        let line: String
        let column: Int
        let excerpt: LinkExcerpt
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
                while start > 0, !isLineBreak(bytes[start - 1]) { start -= 1 }
                var end = link.range.start
                while end < bytes.count, !isLineBreak(bytes[end]) { end += 1 }
                let trimmed = String(decoding: bytes[start..<end], as: UTF8.self).trimmingCharacters(in: .whitespaces)
                let context = trimmed.count > contextLength ? trimmed.prefix(contextLength) + "…" : trimmed
                line = (start, end, context)
                byLine[lineNumber] = line
            }
            var from = (byte: line.start, column: 0)
            if let last = lastColumn[lineNumber], last.byte <= link.range.start { from = last }
            let column = from.column + utf16Count(bytes[from.byte..<link.range.start])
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
                line: line.context, column: column,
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
        while start < link.start, isContinuation(bytes[start]) { start += 1 }
        var end = min(lineEnd, linkEnd + excerptRadius)
        while end > linkEnd, end < lineEnd, isContinuation(bytes[end]) { end -= 1 }
        var cutLinkEnd = linkEnd
        while cutLinkEnd > link.start, cutLinkEnd < lineEnd, isContinuation(bytes[cutLinkEnd]) { cutLinkEnd -= 1 }
        let lower = utf16Count(bytes[start..<link.start])
        let upper = lower + utf16Count(bytes[link.start..<cutLinkEnd])
        let links = others.filter { start <= $0.start && $0.end <= end }.map { other in
            let otherLower = utf16Count(bytes[start..<other.start])
            return otherLower..<otherLower + utf16Count(bytes[other.start..<other.end])
        }
        return LinkExcerpt(
            text: String(decoding: bytes[start..<end], as: UTF8.self), link: lower..<upper,
            isCutBefore: start > lineStart, isCutAfter: end < lineEnd, links: links, isTableRow: isTableRow)
    }

    private static func isContinuation(_ byte: UInt8) -> Bool {
        byte & 0xC0 == 0x80
    }

    /// UTF-16 code units of valid UTF-8 `bytes`: one per scalar, two for scalars of four bytes.
    private static func utf16Count(_ bytes: ArraySlice<UInt8>) -> Int {
        var count = 0
        for byte in bytes where !isContinuation(byte) {
            count += byte >= 0xF0 ? 2 : 1
        }
        return count
    }

    private static func isLineBreak(_ byte: UInt8) -> Bool {
        byte == UInt8(ascii: "\n") || byte == UInt8(ascii: "\r")
    }

    /// Reads a regular file without following a symbolic link in its last component, so a file replaced by a link
    /// after the scan is refused. Throws `FileTooLarge` when the file holds more than `maxSize` bytes.
    static func readFile(_ url: URL, maxSize: Int) throws -> Data {
        let descriptor = open(url.path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        guard descriptor >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        defer { close(descriptor) }
        var status = stat()
        guard fstat(descriptor, &status) == 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        guard status.st_mode & S_IFMT == S_IFREG else { throw POSIXError(.EFTYPE) }
        guard status.st_size <= maxSize else { throw FileTooLarge() }
        var data = Data(capacity: Int(status.st_size))
        var buffer = [UInt8](repeating: 0, count: 64 * 1024)
        while true {
            let count = buffer.withUnsafeMutableBytes { Darwin.read(descriptor, $0.baseAddress, $0.count) }
            if count < 0 {
                if errno == EINTR { continue }
                throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
            }
            if count == 0 { return data }
            data.append(contentsOf: buffer[..<count])
            if data.count > maxSize { throw FileTooLarge() }
        }
    }

    /// The text of `data`, or nil when it is not valid UTF-8. Decoding repairs invalid sequences, so the bytes of
    /// the result differ from the input exactly when the input is invalid.
    static func decodeUTF8(_ data: Data) -> String? {
        let string = String(decoding: data, as: UTF8.self)
        return string.utf8.elementsEqual(data) ? string : nil
    }

    /// The links that open the note at `path`, a path as the snapshot spells it, in the order of `links`.
    public func backlinks(to path: String) -> [ResolvedLink] {
        (linksByTarget[path] ?? []).map { links[$0] }
    }

    /// What is wrong with a link, if anything. A fragment of a markdown link is compared, lowercased, with the
    /// target's heading anchors. A wiki fragment is a heading title, which may itself contain `#`, or a path of titles
    /// (`Parent#Child`): it matches when the anchor of the whole fragment or of the text after its last `#` is a
    /// heading's; a fragment whose last part is empty or a block reference (`Parent#^id`) is not checked. Block
    /// references (`#^id`) and fragments of notes that could not be read are not checked.
    static func problem(_ resolution: LinkResolution, link: Link, notes: [String: Note]) -> LinkProblem? {
        problem(resolution, link: link) { notes[$0]?.summary }
    }

    /// The problem of `resolution`, reading a note's headings from `summary(path)`.
    static func problem(
        _ resolution: LinkResolution, link: Link, summary: (String) -> DocumentSummary?
    ) -> LinkProblem? {
        switch resolution {
        case .external, .file, .directory:
            return nil
        case .missing:
            return .missing
        case .caseMismatch:
            return .caseMismatch
        case .outsideRepository:
            return .outsideRepository
        case .ambiguous:
            return .ambiguous
        case .note(let path, let fragment):
            guard let note = summary(path), let fragment, !fragment.isEmpty, !fragment.hasPrefix("^") else {
                return nil
            }
            let anchors: [String]
            if link.kind == .wiki || link.kind == .wikiEmbed {
                let last = lastHeading(fragment)
                if last.isEmpty || last.hasPrefix("^") { return nil }
                anchors = [HeadingSlugger.baseSlug(fragment), HeadingSlugger.baseSlug(last)]
            } else {
                anchors = [fragment.lowercased()]
            }
            return note.headings.contains { anchors.contains($0.slug) } ? nil : .missingAnchor
        }
    }

    /// The title after the last `#` of a wiki fragment.
    static func lastHeading(_ fragment: String) -> String {
        let scalars = fragment.unicodeScalars
        guard let hash = scalars.lastIndex(of: "#") else { return fragment }
        return String(scalars[scalars.index(after: hash)...])
    }
}
