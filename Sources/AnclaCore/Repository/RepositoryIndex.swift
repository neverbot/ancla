import Foundation

public enum LinkProblem: String, Sendable, Codable {
    case missing, caseMismatch, outsideRepository, ambiguous, missingAnchor
}

/// Every note of a repository, parsed, and every link resolved. Notes keep what their text holds, not the text.
public struct RepositoryIndex: Sendable {
    public struct Note: Sendable {
        public let path: String
        public let summary: DocumentSummary
        public let parseTime: Duration
    }

    public struct ResolvedLink: Sendable {
        public let source: String
        public let link: Link
        /// 1-based line where the link starts in its source note.
        public let line: Int
        public let resolution: LinkResolution
        public let problem: LinkProblem?
        /// The source line where the link starts, without its line break, trimmed of surrounding whitespace and cut
        /// to `contextLength` characters plus "…" when longer.
        public let context: String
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

    public let snapshot: RepositorySnapshot
    /// Markdown files read and parsed, by path.
    public let notes: [String: Note]
    /// Markdown files that were not indexed, sorted by path.
    public let unreadable: [UnreadableFile]
    /// Every link, by source path, then in document order.
    public let links: [ResolvedLink]
    /// Resolves links against `snapshot`.
    public let resolver: LinkResolver
    /// Note path → positions in `links` of the links that open it.
    private let linksByTarget: [String: [Int]]

    private init(
        snapshot: RepositorySnapshot, notes: [String: Note], unreadable: [UnreadableFile], links: [ResolvedLink],
        resolver: LinkResolver
    ) {
        self.snapshot = snapshot
        self.resolver = resolver
        self.notes = notes
        self.unreadable = unreadable
        self.links = links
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
        let clock = ContinuousClock()
        let resolver = LinkResolver(snapshot: snapshot)
        var notes: [String: Note] = [:]
        var contexts: [String: [String]] = [:]
        var unreadable: [UnreadableFile] = []
        for path in snapshot.files where LinkResolver.isMarkdown(path) {
            let data: Data
            do {
                data = try read(path)
            } catch is FileTooLarge {
                unreadable.append(UnreadableFile(path: path, reason: .tooLarge))
                continue
            } catch {
                unreadable.append(UnreadableFile(path: path, reason: .readFailed))
                continue
            }
            if data.count > maxFileSize {
                unreadable.append(UnreadableFile(path: path, reason: .tooLarge))
                continue
            }
            guard let string = decodeUTF8(data) else {
                unreadable.append(UnreadableFile(path: path, reason: .notUTF8))
                continue
            }
            let start = clock.now
            let document = MarkdownDocument(text: SourceText(string), parser: parser)
            notes[path] = Note(path: path, summary: document.summary, parseTime: clock.now - start)
            contexts[path] = contextLines(of: document)
        }
        var links: [ResolvedLink] = []
        for path in notes.keys.sorted() {
            guard let summary = notes[path]?.summary else { continue }
            let noteContexts = contexts[path] ?? []
            for (position, link) in summary.links.enumerated() {
                let resolution = resolver.resolve(link, from: path)
                links.append(ResolvedLink(
                    source: path, link: link, line: summary.line(ofByte: link.range.start),
                    resolution: resolution, problem: problem(resolution, link: link, notes: notes),
                    context: noteContexts[position]))
            }
        }
        unreadable.sort { $0.path < $1.path }
        return RepositoryIndex(snapshot: snapshot, notes: notes, unreadable: unreadable, links: links, resolver: resolver)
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

    /// The context line of each link of `document`, in the order of its links. Each line is read once, however many
    /// links start on it.
    static func contextLines(of document: MarkdownDocument) -> [String] {
        let bytes = document.text.bytes
        var byLine: [Int: String] = [:]
        return document.links.map { link in
            let line = document.text.line(ofByte: link.range.start)
            if let context = byLine[line] { return context }
            var start = link.range.start
            while start > 0, !isLineBreak(bytes[start - 1]) { start -= 1 }
            var end = link.range.start
            while end < bytes.count, !isLineBreak(bytes[end]) { end += 1 }
            let trimmed = String(decoding: bytes[start..<end], as: UTF8.self).trimmingCharacters(in: .whitespaces)
            let context = trimmed.count > contextLength ? trimmed.prefix(contextLength) + "…" : trimmed
            byLine[line] = context
            return context
        }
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
