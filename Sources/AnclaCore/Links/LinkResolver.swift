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

extension LinkResolution {
    /// For a case mismatch on a folder name, the folder's readme, which the link opens on a case-insensitive disk;
    /// nil otherwise.
    public var caseMismatchedReadme: String? {
        guard case .caseMismatch(let written, let actual) = self else { return nil }
        let writtenParts = RepositoryPath.components(written)
        let actualParts = RepositoryPath.components(actual)
        guard actualParts.count == writtenParts.count + 1, let name = actualParts.last,
              name.lowercased() == "readme.md",
              zip(writtenParts, actualParts).allSatisfy({ RepositoryPath.fold($0) == RepositoryPath.fold($1) })
        else { return nil }
        return actual
    }
}

/// Resolves links of one repository against its snapshot, with no file access. Every path in a resolution is
/// repository-relative, never starts with `/` and has no `.` or `..` component. Paths found in the snapshot are
/// spelled as stored on disk; a path that is not found is the link's path joined onto the note's folder, or, for a
/// wiki link by name, the name as written.
public struct LinkResolver: Sendable {
    public let snapshot: RepositorySnapshot
    /// Case-folded file name without extension → note paths, for wiki links by name.
    private let notesByName: [String: [String]]
    /// Case-folded file name with its extension → paths of files that are not notes, for wiki embeds by name.
    private let filesByName: [String: [String]]

    public init(snapshot: RepositorySnapshot) {
        self.snapshot = snapshot
        var byName: [String: [String]] = [:]
        var filesByName: [String: [String]] = [:]
        for path in snapshot.files {
            if Self.isMarkdown(path) {
                byName[Self.noteName(path), default: []].append(path)
            } else {
                filesByName[Self.noteName(path), default: []].append(path)
            }
        }
        notesByName = byName.mapValues { $0.sorted() }
        self.filesByName = filesByName.mapValues { $0.sorted() }
    }

    public static func isMarkdown(_ path: String) -> Bool {
        let fileExtension = (path as NSString).pathExtension.lowercased()
        return fileExtension == "md" || fileExtension == "markdown"
    }

    /// Resolves a link written in the note at `notePath`, a file path taken from the snapshot.
    public func resolve(_ link: Link, from notePath: String) -> LinkResolution {
        assert(Self.isSnapshotPath(notePath), "the note path must be a normalised repository path")
        switch link.kind {
        case .wiki, .wikiEmbed:
            return resolveWiki(link.destination, from: notePath, isEmbed: link.kind == .wikiEmbed)
        case .inline, .image, .reference, .autolink:
            return resolve(LinkReference(destination: link.destination), from: notePath)
        case .html:
            return resolve(LinkReference(htmlAttribute: link.destination), from: notePath)
        }
    }

    /// Resolves a reference read from the note at `notePath`, a file path taken from the snapshot.
    public func resolve(_ reference: LinkReference, from notePath: String) -> LinkResolution {
        assert(Self.isSnapshotPath(notePath), "the note path must be a normalised repository path")
        switch reference {
        case .external(let url):
            return .external(url)
        case .local(let path, let fragment):
            let fragment = Self.nonEmpty(fragment)
            if path.isEmpty { return .note(path: notePath, fragment: fragment) }
            guard let target = Self.normalize(path, from: Self.folder(of: notePath)) else { return .outsideRepository }
            if RepositoryPath.containsNul(target) { return .missing(path: target) }
            return locate(target, snapshot.lookup(target), fragment: fragment)
        }
    }

    /// Turns the lookup of a normalised path into a resolution. A folder opens its readme when it has one, also when
    /// its name matches only ignoring case.
    private func locate(_ target: String, _ lookup: RepositorySnapshot.Lookup, fragment: String?) -> LinkResolution {
        switch lookup {
        case .missing:
            return .missing(path: target)
        case .caseMismatch(let actual, let entry):
            return .caseMismatch(written: target, actual: entry.isDirectory ? readme(of: actual) ?? actual : actual)
        case .exact(let actual, let entry):
            guard entry.isDirectory else {
                return Self.isMarkdown(actual) ? .note(path: actual, fragment: fragment) : .file(path: actual)
            }
            guard let readme = readme(of: actual) else { return .directory(path: actual) }
            return .note(path: readme, fragment: fragment)
        }
    }

    /// The path of the readme of the folder at `folder`, preferring `readme.md` to other spellings of the name.
    private func readme(of folder: String) -> String? {
        let files = (snapshot.entries[folder] ?? []).filter { !$0.isDirectory }
        let readme = files.first { $0.name == "readme.md" } ?? files.first { $0.name.lowercased() == "readme.md" }
        guard let readme else { return nil }
        return folder.isEmpty ? readme.name : folder + "/" + readme.name
    }

    /// `[[target]]`: a path relative to the note, then to the root, with or without `.md`. A target without `/`
    /// that matches no path is a note name looked up anywhere in the repository, ignoring case; for an embed, a name
    /// that matches no note is then looked up among the other files, extension included. A target that climbs above
    /// the root from the note's folder is outside the repository.
    private func resolveWiki(_ destination: String, from notePath: String, isEmbed: Bool) -> LinkResolution {
        var target = destination
        var fragment: String?
        if let hash = destination.unicodeScalars.firstIndex(of: "#") {
            let scalars = destination.unicodeScalars
            fragment = Self.nonEmpty(String(scalars[scalars.index(after: hash)...]))
            target = String(scalars[..<hash])
        }
        if target.isEmpty { return .note(path: notePath, fragment: fragment) }
        let folder = Self.folder(of: notePath)
        guard let written = Self.normalize(target, from: folder) else { return .outsideRepository }
        let isPath = RepositoryPath.containsSeparator(target)
        if RepositoryPath.containsNul(target) { return .missing(path: isPath ? written : target) }

        var candidates: [String] = []
        for candidate in [target + ".md", target] {
            for base in [folder, ""] {
                if let path = Self.normalize(candidate, from: base), !candidates.contains(path) {
                    candidates.append(path)
                }
            }
        }
        var mismatch: LinkResolution?
        for path in candidates {
            let lookup = snapshot.lookup(path)
            switch lookup {
            case .exact:
                return locate(path, lookup, fragment: fragment)
            case .caseMismatch:
                if mismatch == nil { mismatch = locate(path, lookup, fragment: fragment) }
            case .missing:
                continue
            }
        }
        if let mismatch { return mismatch }
        if isPath { return .missing(path: written) }

        let name = Self.noteName(target)
        var matches = notesByName[name] ?? []
        if matches.isEmpty, isEmbed { matches = filesByName[name] ?? [] }
        switch matches.count {
        case 0: return .missing(path: target)
        case 1: return Self.isMarkdown(matches[0]) ? .note(path: matches[0], fragment: fragment) : .file(path: matches[0])
        default: return .ambiguous(matches)
        }
    }

    /// The last path component, case-folded, without a markdown extension.
    private static func noteName(_ path: String) -> String {
        let name = RepositoryPath.components(path).last ?? ""
        let stem = isMarkdown(name) ? (name as NSString).deletingPathExtension : name
        return RepositoryPath.fold(stem)
    }

    private static func nonEmpty(_ fragment: String?) -> String? {
        guard let fragment, !fragment.isEmpty else { return nil }
        return fragment
    }

    /// True for a path as the snapshot spells it: not rooted, with no `.` or `..` component.
    static func isSnapshotPath(_ path: String) -> Bool {
        let components = RepositoryPath.components(path)
        let hasDots = components.contains { RepositoryPath.isCurrent($0) || RepositoryPath.isParent($0) }
        return !RepositoryPath.isRooted(path) && !hasDots
    }

    static func folder(of path: String) -> String {
        RepositoryPath.components(path).dropLast().joined(separator: "/")
    }

    /// Joins `relative` onto `folder` (or onto the repository root when it starts with `/`), folding `.`, `..` and
    /// empty components. Components are separated by the `/` scalar only. A trailing `/` is kept, so a file
    /// followed by `/` is not found. Nil when the path climbs above the root.
    static func normalize(_ relative: String, from folder: String) -> String? {
        var parts = RepositoryPath.isRooted(relative) ? [] : RepositoryPath.components(folder)
        for component in RepositoryPath.components(relative) {
            if RepositoryPath.isCurrent(component) { continue }
            if RepositoryPath.isParent(component) {
                guard !parts.isEmpty else { return nil }
                parts.removeLast()
            } else {
                parts.append(component)
            }
        }
        let joined = parts.joined(separator: "/")
        return RepositoryPath.hasTrailingSeparator(relative) && !joined.isEmpty ? joined + "/" : joined
    }
}
