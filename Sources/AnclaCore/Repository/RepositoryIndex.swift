import Foundation

public enum LinkProblem: String, Sendable, Codable {
    case missing, caseMismatch, outsideRepository, ambiguous, missingAnchor
}

/// Every note of a repository, parsed, and every link resolved.
public struct RepositoryIndex: Sendable {
    public struct Note: Sendable {
        public let path: String
        public let document: MarkdownDocument
        public let parseTime: Duration
    }

    public struct ResolvedLink: Sendable {
        public let source: String
        public let link: Link
        /// 1-based line where the link starts in its source note.
        public let line: Int
        public let resolution: LinkResolution
        public let problem: LinkProblem?
    }

    public let snapshot: RepositorySnapshot
    /// Markdown files read and parsed, by path.
    public let notes: [String: Note]
    /// Markdown files that could not be read or are not valid UTF-8, sorted. They are left out of `notes`.
    public let unreadable: [String]
    /// Every link, by source path, then in document order.
    public let links: [ResolvedLink]

    /// Scans `root` and reads every markdown file in it. Throws only when the root folder cannot be listed.
    public static func build(root: URL) throws -> RepositoryIndex {
        let snapshot = try RepositorySnapshot.scan(root)
        return build(snapshot: snapshot) { path in
            try Data(contentsOf: root.appendingPathComponent(path), options: .mappedIfSafe)
        }
    }

    /// Reads every markdown file of `snapshot` through `read`, which gets a repository-relative path. A file whose
    /// read throws or whose bytes are not UTF-8 is recorded in `unreadable`; the others are indexed. The bytes are
    /// kept as they are, byte order mark included.
    public static func build(snapshot: RepositorySnapshot, read: (String) throws -> Data) -> RepositoryIndex {
        let parser = MarkdownParser()
        let clock = ContinuousClock()
        var notes: [String: Note] = [:]
        var unreadable: [String] = []
        for path in snapshot.files where LinkResolver.isMarkdown(path) {
            guard let data = try? read(path), let string = decodeUTF8(data) else {
                unreadable.append(path)
                continue
            }
            let start = clock.now
            let document = MarkdownDocument(text: SourceText(string), parser: parser)
            notes[path] = Note(path: path, document: document, parseTime: clock.now - start)
        }
        let resolver = LinkResolver(snapshot: snapshot)
        var links: [ResolvedLink] = []
        for path in notes.keys.sorted() {
            guard let document = notes[path]?.document else { continue }
            for link in document.links {
                let resolution = resolver.resolve(link, from: path)
                links.append(ResolvedLink(
                    source: path, link: link, line: document.text.line(ofByte: link.range.start),
                    resolution: resolution, problem: problem(resolution, link: link, notes: notes)))
            }
        }
        return RepositoryIndex(snapshot: snapshot, notes: notes, unreadable: unreadable.sorted(), links: links)
    }

    /// The text of `data`, or nil when it is not valid UTF-8. Decoding repairs invalid sequences, so the bytes of
    /// the result differ from the input exactly when the input is invalid.
    static func decodeUTF8(_ data: Data) -> String? {
        let string = String(decoding: data, as: UTF8.self)
        return string.utf8.elementsEqual(data) ? string : nil
    }

    /// The links that open the note at `path`, a path as the snapshot spells it, in the order of `links`.
    public func backlinks(to path: String) -> [ResolvedLink] {
        links.filter {
            if case .note(let target, _) = $0.resolution { return target == path }
            return false
        }
    }

    /// What is wrong with a link, if anything. A fragment of a markdown link is compared, lowercased, with the
    /// target's heading anchors; a wiki fragment is a heading title and is turned into its anchor first. Block
    /// references (`#^id`) and fragments of notes that could not be read are not checked.
    static func problem(_ resolution: LinkResolution, link: Link, notes: [String: Note]) -> LinkProblem? {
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
            guard let note = notes[path], let fragment, !fragment.isEmpty, !fragment.hasPrefix("^") else { return nil }
            let isWiki = link.kind == .wiki || link.kind == .wikiEmbed
            let anchor = isWiki ? HeadingSlugger.baseSlug(fragment) : fragment.lowercased()
            return note.document.headings.contains { $0.slug == anchor } ? nil : .missingAnchor
        }
    }
}
