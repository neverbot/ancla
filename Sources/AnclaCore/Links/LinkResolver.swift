import Foundation

public enum LinkResolution: Equatable, Sendable {
    case external(String)
    /// A markdown file, with the heading anchor the link points at.
    case note(path: String, fragment: String?)
    case file(path: String)
    /// A folder without a readme.
    case directory(path: String)
    case caseMismatch(written: String, actual: String)
    case missing(path: String)
    /// A wiki link whose name matches several notes.
    case ambiguous([String])
    /// The path climbs above the repository root.
    case outsideRepository
}

/// Resolves links of one repository against its snapshot, with no file access. Every path it returns is
/// repository-relative and spelled as stored on disk; no path ever leaves the repository root.
public struct LinkResolver: Sendable {
    public let snapshot: RepositorySnapshot
    /// Lowercased file name without extension → note paths, for wiki links by name.
    private let notesByName: [String: [String]]

    public init(snapshot: RepositorySnapshot) {
        self.snapshot = snapshot
        var byName: [String: [String]] = [:]
        for path in snapshot.files where Self.isMarkdown(path) {
            byName[Self.noteName(path), default: []].append(path)
        }
        notesByName = byName.mapValues { $0.sorted() }
    }

    public static func isMarkdown(_ path: String) -> Bool {
        let fileExtension = (path as NSString).pathExtension.lowercased()
        return fileExtension == "md" || fileExtension == "markdown"
    }

    public func resolve(_ link: Link, from notePath: String) -> LinkResolution {
        switch link.kind {
        case .wiki, .wikiEmbed:
            return resolveWiki(link.destination, from: notePath)
        case .inline, .image, .reference, .autolink:
            return resolve(LinkReference(destination: link.destination), from: notePath)
        }
    }

    public func resolve(_ reference: LinkReference, from notePath: String) -> LinkResolution {
        switch reference {
        case .external(let url):
            return .external(url)
        case .local(let path, let fragment):
            let fragment = Self.nonEmpty(fragment)
            if path.isEmpty { return .note(path: notePath, fragment: fragment) }
            guard let target = Self.normalize(path, from: Self.folder(of: notePath)) else { return .outsideRepository }
            return locate(target, fragment: fragment)
        }
    }

    /// Looks a normalised path up in the snapshot. A folder opens its readme when it has one.
    private func locate(_ target: String, fragment: String?) -> LinkResolution {
        if target.contains("\u{0}") { return .missing(path: target) }
        switch snapshot.lookup(target) {
        case .missing:
            return .missing(path: target)
        case .caseMismatch(let actual, _):
            return .caseMismatch(written: target, actual: actual)
        case .exact(let actual, let entry):
            guard entry.isDirectory else {
                return Self.isMarkdown(actual) ? .note(path: actual, fragment: fragment) : .file(path: actual)
            }
            let files = (snapshot.entries[actual] ?? []).filter { !$0.isDirectory }
            let readme = files.first { $0.name == "readme.md" } ?? files.first { $0.name.lowercased() == "readme.md" }
            guard let readme else { return .directory(path: actual) }
            return .note(path: actual.isEmpty ? readme.name : actual + "/" + readme.name, fragment: fragment)
        }
    }

    /// `[[target]]`: a path relative to the note, then to the root, with or without `.md`; else a unique note name
    /// anywhere in the repository, ignoring case.
    private func resolveWiki(_ destination: String, from notePath: String) -> LinkResolution {
        var target = destination
        var fragment: String?
        if let hash = target.firstIndex(of: "#") {
            fragment = Self.nonEmpty(String(target[target.index(after: hash)...]))
            target = String(target[..<hash])
        }
        if target.isEmpty { return .note(path: notePath, fragment: fragment) }
        if target.contains("\u{0}") { return .missing(path: target) }
        for candidate in [target + ".md", target] {
            for base in [Self.folder(of: notePath), ""] {
                if let path = Self.normalize(candidate, from: base), case .exact = snapshot.lookup(path) {
                    return locate(path, fragment: fragment)
                }
            }
        }
        let matches = notesByName[Self.noteName(target)] ?? []
        switch matches.count {
        case 0: return .missing(path: target)
        case 1: return .note(path: matches[0], fragment: fragment)
        default: return .ambiguous(matches)
        }
    }

    /// The last path component, lowercased, without a markdown extension.
    private static func noteName(_ path: String) -> String {
        let name = (path.split(separator: "/").last.map(String.init) ?? "").lowercased()
        return isMarkdown(name) ? (name as NSString).deletingPathExtension : name
    }

    private static func nonEmpty(_ fragment: String?) -> String? {
        guard let fragment, !fragment.isEmpty else { return nil }
        return fragment
    }

    static func folder(of path: String) -> String {
        path.split(separator: "/").dropLast().joined(separator: "/")
    }

    /// Joins `relative` onto `folder` (or onto the repository root when it starts with `/`), folding `.` and `..`
    /// and empty components. Only `/` separates components. A trailing `/` is kept, so a file followed by `/` is
    /// not found. Nil when the path climbs above the root.
    static func normalize(_ relative: String, from folder: String) -> String? {
        var parts: [Substring] = relative.hasPrefix("/") ? [] : folder.split(separator: "/")
        for component in relative.split(separator: "/") {
            switch component {
            case ".":
                continue
            case "..":
                guard !parts.isEmpty else { return nil }
                parts.removeLast()
            default:
                parts.append(component)
            }
        }
        let joined = parts.joined(separator: "/")
        return relative.hasSuffix("/") && !joined.isEmpty ? joined + "/" : joined
    }
}
