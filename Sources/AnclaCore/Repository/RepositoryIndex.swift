import Foundation

public enum LinkProblem: String, Sendable, Codable {
    case missing, caseMismatch, outsideRepository, ambiguous, missingAnchor
    /// Text shaped like a link whose destination holds an unescaped space: markdown reads it as plain text.
    case unescapedSpace
}

/// Every note of a repository, parsed, and every link resolved. Notes keep what resolving and checking links needs
/// and where each link starts, not the text: `contexts(of:in:)` reads the lines around links from the text again.
public struct RepositoryIndex: Sendable {
    public struct Note: Sendable {
        public let path: String
        public let summary: NoteSummary
        public let parseTime: Duration
        /// The file as it was just before it was read, when known.
        public let stamp: NoteStamp?

        public init(path: String, summary: NoteSummary, parseTime: Duration, stamp: NoteStamp? = nil) {
            self.path = path
            self.summary = summary
            self.parseTime = parseTime
            self.stamp = stamp
        }

        /// The same note with another stamp.
        func with(stamp: NoteStamp?) -> Note {
            Note(path: path, summary: summary, parseTime: parseTime, stamp: stamp)
        }
    }

    public struct ResolvedLink: Sendable, Equatable {
        public let source: String
        public let link: Link
        /// 1-based line where the link starts in its source note.
        public let line: Int
        /// Where the link starts in its source line, in UTF-16 code units from the line's start.
        public let column: Int
        public let resolution: LinkResolution
        public let problem: LinkProblem?

        /// The same link with another problem.
        func with(problem: LinkProblem?) -> ResolvedLink {
            ResolvedLink(
                source: source, link: link, line: line, column: column, resolution: resolution, problem: problem)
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
    /// The notes' tags.
    public let tags: TagIndex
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
        tags = TagIndex(notes)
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
        var notes: [String: Note] = [:]
        var unreadable: [UnreadableFile] = []
        for path in snapshot.files where LinkResolver.isMarkdown(path) {
            switch readNote(path, maxFileSize: maxFileSize, parser: parser, read: read) {
            case .success(let note): notes[path] = note
            case .failure(let reason): unreadable.append(UnreadableFile(path: path, reason: reason.reason))
            }
        }
        return assemble(snapshot: snapshot, notes: notes, unreadable: unreadable)
    }

    /// The index of `notes`, read from the markdown files of `snapshot`, with every link resolved against it.
    static func assemble(
        snapshot: RepositorySnapshot, notes: [String: Note], unreadable: [UnreadableFile]
    ) -> RepositoryIndex {
        let resolver = LinkResolver(snapshot: snapshot)
        var links: [ResolvedLink] = []
        var unescapedSpaces: [ResolvedLink] = []
        for path in notes.keys.sorted() {
            guard let note = notes[path] else { continue }
            let resolved = resolveLinks(of: note, resolver: resolver, notes: notes)
            links += resolved.links
            unescapedSpaces += resolved.unescapedSpaces
        }
        return RepositoryIndex(
            snapshot: snapshot, notes: notes, unreadable: unreadable.sorted { $0.path < $1.path }, links: links,
            unescapedSpaces: unescapedSpaces, resolver: resolver)
    }

    /// The index with the notes at `paths` read again through `read`, equal to what `build` gives once their files
    /// hold the new bytes and nothing else in the folder changed. Their links, headings and the problems of the links
    /// that open them are found again; the snapshot is kept. Returns nil when a path is not an indexed note, or when
    /// its file cannot be read, is too large or is not UTF-8: only a full build records that.
    /// Each note read keeps the stamp `stamp` gives for its path just before the read.
    public func updating(
        notes paths: some Collection<String>, maxFileSize: Int = defaultMaxFileSize,
        stamp: (String) -> NoteStamp? = { _ in nil }, read: (String) throws -> Data
    ) -> RepositoryIndex? {
        let changed = Set(paths)
        guard !changed.isEmpty else { return self }
        let parser = MarkdownParser()
        var notes = self.notes
        for path in changed {
            let found = stamp(path)
            guard notes[path] != nil,
                  case .success(let note) = Self.readNote(path, maxFileSize: maxFileSize, parser: parser, read: read)
            else { return nil }
            notes[path] = note.with(stamp: found)
        }
        return updating(changed: changed, notes: notes)
    }

    /// The index with `notes`, which differ from the current ones only at `changed` paths.
    func updating(changed: Set<String>, notes: [String: Note]) -> RepositoryIndex {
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
            if changed.contains(path), let note = notes[path] {
                let resolved = Self.resolveLinks(of: note, resolver: resolver, notes: notes)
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

    /// Reads and parses the note at `path`, or says why it cannot be indexed.
    static func readNote(
        _ path: String, maxFileSize: Int, parser: MarkdownParser, read: (String) throws -> Data
    ) -> Result<Note, UnreadableReasonError> {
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
        let summary = NoteSummary(document)
        return .success(Note(path: path, summary: summary, parseTime: clock.now - start))
    }

    /// Why a note was left out, as a `Result` failure.
    struct UnreadableReasonError: Error {
        let reason: UnreadableReason
    }

    /// The links of `note` and its text shaped like links with unescaped spaces, resolved, in document order.
    private static func resolveLinks(
        of note: Note, resolver: LinkResolver, notes: [String: Note]
    ) -> (links: [ResolvedLink], unescapedSpaces: [ResolvedLink]) {
        let path = note.path
        let summary = note.summary
        var links: [ResolvedLink] = []
        var unescapedSpaces: [ResolvedLink] = []
        links.reserveCapacity(summary.links.count)
        for (link, place) in zip(summary.links, summary.linkPlaces) {
            let resolution = resolver.resolve(link, from: path)
            links.append(ResolvedLink(
                source: path, link: link, line: place.line, column: place.column, resolution: resolution,
                problem: problem(resolution, link: link, notes: notes)))
        }
        for (link, place) in zip(summary.unescapedSpaces, summary.unescapedSpacePlaces) {
            unescapedSpaces.append(ResolvedLink(
                source: path, link: link, line: place.line, column: place.column,
                resolution: resolver.resolve(link, from: path), problem: .unescapedSpace))
        }
        return (links, unescapedSpaces)
    }

    /// Resolves a link of a note's current text, which may differ from the indexed one, against the indexed notes.
    /// With `current`, the summary of that text, a link to a heading of the note itself is checked against the
    /// current headings, so a heading typed since the last save counts.
    public func check(_ link: Link, from notePath: String, current: DocumentSummary? = nil) -> LinkCheck {
        let resolution = resolver.resolve(link, from: notePath)
        if let current, case .note(let path, _) = resolution, path == notePath {
            return LinkCheck(resolution: resolution, problem: Self.problem(resolution, link: link) { _ in current.headings })
        }
        return LinkCheck(resolution: resolution, problem: Self.problem(resolution, link: link, notes: notes))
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
        problem(resolution, link: link) { notes[$0]?.summary.headings }
    }

    /// The problem of `resolution`, reading a note's headings from `headings(path)`.
    static func problem(
        _ resolution: LinkResolution, link: Link, headings: (String) -> [Heading]?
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
            guard let noteHeadings = headings(path), let fragment, !fragment.isEmpty, !fragment.hasPrefix("^") else {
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
            return noteHeadings.contains { anchors.contains($0.slug) } ? nil : .missingAnchor
        }
    }

    /// The title after the last `#` of a wiki fragment.
    static func lastHeading(_ fragment: String) -> String {
        let scalars = fragment.unicodeScalars
        guard let hash = scalars.lastIndex(of: "#") else { return fragment }
        return String(scalars[scalars.index(after: hash)...])
    }
}
