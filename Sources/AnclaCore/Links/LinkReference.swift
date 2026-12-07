import Foundation

/// A link destination as markdown means it.
public enum LinkReference: Equatable, Sendable {
    /// Has a URL scheme or starts with `//`.
    case external(String)
    /// A path relative to the note (or to the repository root when it starts with `/`), percent-decoded; an empty
    /// path points at the note itself.
    case local(path: String, fragment: String?)

    /// Reads a destination as written: `<…>` brackets, backslash escapes and percent-encoding removed, `?query`
    /// dropped and `#fragment` split off local paths. HTML entity and numeric character references (`&amp;`,
    /// `&#35;`) stay as written.
    public init(destination raw: String) {
        var value = raw.trimmingCharacters(in: .whitespaces)
        if value.count >= 2, value.hasPrefix("<"), value.hasSuffix(">") {
            value = String(value.dropFirst().dropLast())
        }
        value = Self.unescaped(value)
        if value.hasPrefix("//") || value.range(of: #"^[A-Za-z][A-Za-z0-9+.\-]*:"#, options: .regularExpression) != nil {
            self = .external(value)
            return
        }
        // Split on scalars: a `#` or `?` followed by a combining mark is a single `Character`.
        var path = value.unicodeScalars[...]
        var fragment: String?
        if let hash = path.firstIndex(of: "#") {
            fragment = String(String.UnicodeScalarView(path[path.index(after: hash)...]))
            path = path[..<hash]
        }
        if let question = path.firstIndex(of: "?") {
            path = path[..<question]
        }
        let pathString = String(String.UnicodeScalarView(path))
        self = .local(path: pathString.removingPercentEncoding ?? pathString,
                      fragment: fragment.map { $0.removingPercentEncoding ?? $0 })
    }

    /// Removes the backslash before escaped ASCII punctuation, as CommonMark does.
    static func unescaped(_ value: String) -> String {
        var result = ""
        var escaping = false
        for character in value {
            if escaping {
                let escapable = character.isASCII && (character.isPunctuation || character.isSymbol)
                if !escapable { result.append("\\") }
                result.append(character)
                escaping = false
            } else if character == "\\" {
                escaping = true
            } else {
                result.append(character)
            }
        }
        if escaping { result.append("\\") }
        return result
    }
}
