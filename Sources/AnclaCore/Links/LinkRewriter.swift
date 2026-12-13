import Foundation

/// Rewrites the destinations of the links that point at a file or folder being renamed, and nothing else.
///
/// Only markdown link destinations change: inline links, images and link reference definitions. Within a destination
/// only the path component that names the renamed item is replaced, so `./`, `../`, a leading `/`, a trailing `/`,
/// `<…>` brackets, the `?query` and `#anchor`, and the percent-encoding of every other component stay as written.
/// Wiki links and raw HTML are left as written. Links inside code spans and code blocks are not links and never
/// change.
public enum LinkRewriter {
    /// A file or folder of the repository that gets a new name in the same folder.
    public struct Rename: Sendable, Equatable {
        /// The item's repository-relative path before the rename.
        public let path: String
        /// The item's new name, a single path component.
        public let newName: String
        /// The folder whose readme the item is, when links to that folder open it: such links get the new file
        /// name appended, so they keep opening the same note. `""` is the repository root.
        public let readmeOf: String?

        public init(path: String, newName: String, readmeOf: String? = nil) {
            self.path = path
            self.newName = newName
            self.readmeOf = readmeOf
        }

        /// The item's path after the rename.
        public var newPath: String {
            let parent = LinkResolver.folder(of: path)
            return parent.isEmpty ? newName : parent + "/" + newName
        }

        /// Where `path`, a path of the repository before the rename, is after it.
        public func moved(_ other: String) -> String {
            if other == path { return newPath }
            guard other.hasPrefix(path + "/") else { return other }
            return newPath + other.dropFirst(path.count)
        }
    }

    /// The text of the note at `notePath` with the links to the renamed item rewritten, and how many destinations
    /// changed. `notePath` is the note's path before the rename. Nil when `bytes` are not UTF-8 text.
    public static func rewrite(
        _ bytes: Data, notePath: String, rename: Rename, parser: MarkdownParser = MarkdownParser()
    ) -> (bytes: Data, changes: Int)? {
        // Decoding replaces invalid bytes, so a text that does not come back byte for byte is not UTF-8. A byte order
        // mark stays in the string.
        let text = SourceText(String(decoding: bytes, as: UTF8.self))
        guard text.bytes.elementsEqual(bytes) else { return nil }
        var edits: [(range: ByteRange, replacement: String)] = []
        for range in destinations(in: parser.parse(text).root, text: text) {
            let raw = text.substring(range)
            if let replacement = rewritten(raw, from: notePath, rename: rename), replacement != raw {
                edits.append((range, replacement))
            }
        }
        guard !edits.isEmpty else { return (bytes, 0) }
        var result = text.bytes
        for edit in edits.sorted(by: { $0.range.start > $1.range.start }) {
            result.replaceSubrange(edit.range.start..<edit.range.end, with: Array(edit.replacement.utf8))
        }
        return (Data(result), edits.count)
    }

    /// The notes whose links may point at `path` or into it: the sources of the index's inline, image and reference
    /// links that resolve there, sorted.
    public static func sources(in index: RepositoryIndex, linkingTo path: String) -> [String] {
        var found: Set<String> = []
        for link in index.links where rewritable(link.link.kind) {
            if let target = link.resolution.targetPath, target == path || target.hasPrefix(path + "/") {
                found.insert(link.source)
            }
        }
        return found.sorted()
    }

    /// The ranges of the link destinations of a parsed note: those of inline links, images and link reference
    /// definitions, footnote definitions left out.
    static func destinations(in root: SyntaxNode, text: SourceText) -> [ByteRange] {
        var found: [ByteRange] = []
        var stack = [root]
        while let node = stack.popLast() {
            switch node.kind {
            case "inline_link", "image":
                if let destination = node.first("link_destination") { found.append(destination.range) }
            case "link_reference_definition":
                let isFootnote = node.first("link_label").map { DocumentBuilder.isFootnote(text.substring($0.range)) }
                if isFootnote != true, let destination = node.first("link_destination") {
                    found.append(destination.range)
                }
                continue
            case "fenced_code_block", "indented_code_block", "code_span":
                continue
            default:
                break
            }
            stack.append(contentsOf: node.children.reversed())
        }
        return found
    }

    private static func rewritable(_ kind: Link.Kind) -> Bool {
        kind == .inline || kind == .image || kind == .reference
    }

    /// `raw`, a destination as written in the note at `notePath`, pointing at the item's new place; nil when it does
    /// not point at the item, or cannot be rewritten without changing more than one component.
    static func rewritten(_ raw: String, from notePath: String, rename: Rename) -> String? {
        guard case .local(let decoded, _) = LinkReference(destination: raw), !decoded.isEmpty else { return nil }
        var inner = Substring(raw)
        let bracketed = raw.count >= 2 && raw.hasPrefix("<") && raw.hasSuffix(">")
        if bracketed { inner = inner.dropFirst().dropLast() }
        let scalars = inner.unicodeScalars
        let cut = scalars.firstIndex { $0 == "#" || $0 == "?" } ?? scalars.endIndex
        let rawPath = String(String.UnicodeScalarView(scalars[..<cut]))
        let suffix = String(String.UnicodeScalarView(scalars[cut...]))
        // A backslash right before `#` or `?` escapes it; such paths are left as written.
        guard !rawPath.unicodeScalars.isEmpty, rawPath.unicodeScalars.last != "\\" else { return nil }

        var parts = rawPath.unicodeScalars.split(separator: "/", omittingEmptySubsequences: false)
            .map { String(String.UnicodeScalarView($0)) }
        let target = RepositoryPath.components(rename.path).map(RepositoryPath.fold)
        var stack = RepositoryPath.isRooted(rawPath) ? [] : RepositoryPath.components(LinkResolver.folder(of: notePath))
        var hit: Int?
        for (position, part) in parts.enumerated() where !part.isEmpty {
            let name = decode(part)
            guard !RepositoryPath.containsSeparator(name) else { return nil }
            if RepositoryPath.isCurrent(name) { continue }
            if RepositoryPath.isParent(name) {
                guard !stack.isEmpty else { return nil }
                stack.removeLast()
                continue
            }
            stack.append(name)
            if stack.count == target.count, stack.map(RepositoryPath.fold) == target { hit = position }
        }
        let folded = stack.map(RepositoryPath.fold)
        let encodesNonASCII = hasEncodedNonASCII(rawPath)
        let newName = encode(rename.newName, bracketed: bracketed, nonASCII: encodesNonASCII)
        var newPath: String
        if folded.count >= target.count, Array(folded.prefix(target.count)) == target {
            // A link from inside the renamed folder that never names it needs no change.
            guard let hit else { return nil }
            parts[hit] = newName
            newPath = parts.joined(separator: "/")
        } else if let folder = rename.readmeOf,
                  folded == RepositoryPath.components(folder).map(RepositoryPath.fold)
        {
            newPath = rawPath.unicodeScalars.last == "/" ? rawPath + newName : rawPath + "/" + newName
        } else {
            return nil
        }
        let rewritten = newPath + suffix
        return bracketed ? "<" + rewritten + ">" : rewritten
    }

    /// A path component as the app reads it: backslash escapes removed, then percent-decoded.
    private static func decode(_ part: String) -> String {
        let unescaped = LinkReference.unescaped(part)
        return unescaped.removingPercentEncoding ?? unescaped
    }

    /// True when `path` percent-encodes a byte outside ASCII, so a new name encodes its non-ASCII letters too.
    private static func hasEncodedNonASCII(_ path: String) -> Bool {
        let bytes = Array(path.utf8)
        var index = 0
        while index + 2 < bytes.count {
            if bytes[index] == UInt8(ascii: "%"), let high = hexValue(bytes[index + 1]), let low = hexValue(bytes[index + 2]),
               high * 16 + low >= 0x80
            {
                return true
            }
            index += 1
        }
        return false
    }

    private static func hexValue(_ byte: UInt8) -> UInt8? {
        switch byte {
        case UInt8(ascii: "0")...UInt8(ascii: "9"): byte - UInt8(ascii: "0")
        case UInt8(ascii: "a")...UInt8(ascii: "f"): byte - UInt8(ascii: "a") + 10
        case UInt8(ascii: "A")...UInt8(ascii: "F"): byte - UInt8(ascii: "A") + 10
        default: nil
        }
    }

    /// `name` as one component of a link destination. Outside `<…>`: space, `%`, `#`, `?`, `\`, brackets,
    /// parentheses and controls are percent-encoded. Inside `<…>`: only `%`, `#`, `?`, `\`, `<`, `>` and controls.
    /// Letters outside ASCII are percent-encoded when `nonASCII`, and kept as they are otherwise.
    static func encode(_ name: String, bracketed: Bool, nonASCII: Bool) -> String {
        let alwaysEncoded: Set<Unicode.Scalar> = ["%", "#", "?", "\\", "<", ">"]
        let bareEncoded: Set<Unicode.Scalar> = [" ", "(", ")", "[", "]", "\"", "`", "{", "}", "|", "^"]
        var result = ""
        for scalar in name.unicodeScalars {
            let encoded = scalar.value < 0x20 || scalar.value == 0x7F || alwaysEncoded.contains(scalar)
                || (!bracketed && bareEncoded.contains(scalar)) || (nonASCII && !scalar.isASCII)
            if encoded {
                for byte in String(scalar).utf8 { result += String(format: "%%%02X", byte) }
            } else {
                result.unicodeScalars.append(scalar)
            }
        }
        return result
    }
}

/// Links as the app writes them: a relative path from the note that holds the link, with no `./` prefix, each
/// component encoded as `LinkRewriter.encode` does outside `<…>`, letters outside ASCII kept.
public enum LinkFormat {
    /// The destination of a link to `target` written in the note at `notePath`; relative to the repository root
    /// when `notePath` is nil. Both are repository-relative paths.
    public static func destination(from notePath: String?, to target: String) -> String {
        let from = notePath.map { RepositoryPath.components(LinkResolver.folder(of: $0)) } ?? []
        let to = RepositoryPath.components(target)
        var common = 0
        while common < from.count, common < to.count - 1, from[common] == to[common] { common += 1 }
        let up = Array(repeating: "..", count: from.count - common)
        let down = to[common...].map { LinkRewriter.encode($0, bracketed: false, nonASCII: false) }
        return (up + down).joined(separator: "/")
    }

    /// A markdown link to `target` from the note at `notePath`, its text `title` with `\`, `[` and `]` escaped.
    public static func link(title: String, from notePath: String?, to target: String) -> String {
        var text = ""
        for character in title {
            if character == "\\" || character == "[" || character == "]" { text.append("\\") }
            text.append(character)
        }
        return "[\(text)](\(destination(from: notePath, to: target)))"
    }
}

extension LinkResolution {
    /// The repository path the link reaches: the note, file or folder, or for a case mismatch the path on disk.
    /// Nil for external links and links that reach nothing.
    public var targetPath: String? {
        switch self {
        case .note(let path, _), .file(let path), .directory(let path): path
        case .caseMismatch(_, let actual): actual
        case .external, .missing, .ambiguous, .outsideRepository: nil
        }
    }
}

extension RepositoryIndex {
    /// The notes outside `path` with a link of any kind that reaches `path` or something inside it, sorted.
    public func notesLinking(into path: String) -> [String] {
        var found: Set<String> = []
        for link in links where link.source != path && !link.source.hasPrefix(path + "/") {
            if let target = link.resolution.targetPath, target == path || target.hasPrefix(path + "/") {
                found.insert(link.source)
            }
        }
        return found.sorted()
    }
}
