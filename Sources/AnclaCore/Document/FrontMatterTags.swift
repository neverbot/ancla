import Foundation

/// The tags a note's front matter gives under its top-level `tags` or `tag` key.
///
/// YAML: a flow list (`tags: [a, b]`, over several lines too), a block list (`tags:` then `- a` lines), a single
/// scalar (`tags: a`) or a comma-separated one (`tags: a, b`), each value plain or quoted. TOML: `tags = ["a", "b"]`
/// or `tags = "a"`, before the first table. Values that are lists or mappings themselves, block scalars, `null` and
/// `~` are skipped; leading `#` signs are dropped; empty values and repeats (letter case aside, the first spelling kept)
/// are left out.
public enum FrontMatterTags {
    /// The most tags read from one note.
    public static let maxCount = 256
    /// Tags longer than this many characters are left out.
    public static let maxLength = 200

    static let keys: Set<String> = ["tags", "tag"]

    /// The tags of the front matter `frontMatter` of `text`, in the order written.
    public static func tags(in text: SourceText, frontMatter: FrontMatter?) -> [String] {
        guard let frontMatter else { return [] }
        let source = text.substring(frontMatter.range)
        switch frontMatter.format {
        case .yaml: return yaml(source)
        case .toml: return toml(source)
        }
    }

    /// The tags of a YAML front matter block, delimiter lines included or not.
    public static func yaml(_ source: String) -> [String] {
        let lines = Self.lines(source, delimiter: "---")
        var found: [String] = []
        var position = 0
        while position < lines.count {
            let line = lines[position]
            position += 1
            guard let value = topLevelValue(line, separator: ":") else { continue }
            if value.isEmpty {
                // A block list: `- item` lines, indented or not, until the next line at the left edge. Items
                // indented unlike the first belong to something nested.
                var itemIndent: Int?
                while position < lines.count {
                    let item = lines[position]
                    let trimmed = item.trimmingCharacters(in: .whitespaces)
                    if trimmed.isEmpty || trimmed.hasPrefix("#") {
                        position += 1
                        continue
                    }
                    let indent = item.prefix { $0 == " " || $0 == "\t" }.count
                    let isItem = trimmed == "-" || trimmed.hasPrefix("- ") || trimmed.hasPrefix("-\t")
                    if isItem, itemIndent == nil { itemIndent = indent }
                    if isItem, indent == itemIndent {
                        position += 1
                        let entry = withoutComment(String(trimmed.dropFirst()).trimmingCharacters(in: .whitespaces))
                        if let scalar = scalar(entry, isListItem: true) { found.append(scalar) }
                    } else if indent > 0 {
                        position += 1
                    } else {
                        break
                    }
                }
            } else if value.hasPrefix("[") {
                var flow = value
                while !closesFlow(flow), position < lines.count {
                    flow += " " + lines[position].trimmingCharacters(in: .whitespaces)
                    position += 1
                }
                found += flowItems(flow)
            } else {
                found += scalars(withoutComment(value))
            }
        }
        return normalized(found)
    }

    /// The tags of a TOML front matter block, delimiter lines included or not.
    public static func toml(_ source: String) -> [String] {
        let lines = Self.lines(source, delimiter: "+++")
        var found: [String] = []
        var position = 0
        while position < lines.count {
            let line = lines[position]
            position += 1
            if line.trimmingCharacters(in: .whitespaces).hasPrefix("[") { break }
            guard let value = topLevelValue(line, separator: "="), !value.isEmpty else { continue }
            if value.hasPrefix("[") {
                var flow = value
                while !closesFlow(flow), position < lines.count {
                    flow += " " + lines[position].trimmingCharacters(in: .whitespaces)
                    position += 1
                }
                found += flowItems(flow)
            } else if value.hasPrefix("\"") || value.hasPrefix("'") {
                found += scalars(withoutComment(value))
            }
        }
        return normalized(found)
    }

    // MARK: - Lines and keys

    /// The lines of `source` without line breaks, the opening and closing delimiter lines left out.
    private static func lines(_ source: String, delimiter: String) -> [String] {
        var lines = source.split(omittingEmptySubsequences: false) { $0 == "\n" || $0 == "\r\n" || $0 == "\r" }
            .map(String.init)
        if let first = lines.first, first.trimmingCharacters(in: .whitespaces) == delimiter { lines.removeFirst() }
        while let last = lines.last, last.trimmingCharacters(in: .whitespaces).isEmpty { lines.removeLast() }
        if let last = lines.last {
            let trimmed = last.trimmingCharacters(in: .whitespaces)
            if trimmed == delimiter || (delimiter == "---" && trimmed == "...") { lines.removeLast() }
        }
        return lines
    }

    /// The text after `separator` when `line` sets one of `keys` at the left edge, trimmed; nil for any other line.
    private static func topLevelValue(_ line: String, separator: Character) -> String? {
        guard let first = line.first, first != " ", first != "\t", first != "#",
              let split = line.firstIndex(of: separator)
        else { return nil }
        var key = line[..<split].trimmingCharacters(in: .whitespaces)
        if key.count >= 2, let quote = key.first, quote == "\"" || quote == "'", key.last == quote {
            key = String(key.dropFirst().dropLast())
        }
        guard keys.contains(key) else { return nil }
        let rest = line[line.index(after: split)...]
        // `tags:value` is a plain scalar in YAML, not a key.
        if separator == ":", let next = rest.first, next != " ", next != "\t" { return nil }
        return rest.trimmingCharacters(in: .whitespaces)
    }

    // MARK: - Values

    /// `value` without a ` #` comment outside quotes.
    private static func withoutComment(_ value: String) -> String {
        var quote: Character?
        var previous: Character = " "
        for index in value.indices {
            let character = value[index]
            if let open = quote {
                if character == open { quote = nil }
            } else if character == "\"" || character == "'" {
                quote = character
            } else if character == "#", previous == " " || previous == "\t" {
                return value[..<index].trimmingCharacters(in: .whitespaces)
            }
            previous = character
        }
        return value
    }

    /// Whether the flow list starting `flow` ends in it.
    private static func closesFlow(_ flow: String) -> Bool {
        var depth = 0
        var quote: Character?
        var escaped = false
        for character in flow {
            if let open = quote {
                if escaped {
                    escaped = false
                } else if character == "\\", open == "\"" {
                    escaped = true
                } else if character == open {
                    quote = nil
                }
                continue
            }
            switch character {
            case "\"", "'": quote = character
            case "[", "{": depth += 1
            case "]", "}":
                depth -= 1
                if depth == 0 { return true }
            default: break
            }
        }
        return false
    }

    /// The scalar items of the flow list `flow`; nested lists and mappings are skipped.
    private static func flowItems(_ flow: String) -> [String] {
        var items: [String] = []
        var current = ""
        var depth = 0
        var nested = false
        var quote: Character?
        var escaped = false
        func finish() {
            if !nested, let item = scalar(current.trimmingCharacters(in: .whitespaces), isListItem: true) {
                items.append(item)
            }
            current = ""
            nested = false
        }
        for character in flow {
            if let open = quote {
                current.append(character)
                if escaped {
                    escaped = false
                } else if character == "\\", open == "\"" {
                    escaped = true
                } else if character == open {
                    quote = nil
                }
                continue
            }
            switch character {
            case "\"", "'":
                quote = character
                current.append(character)
            case "[", "{":
                depth += 1
                if depth > 1 { nested = true }
            case "]", "}":
                depth -= 1
                if depth == 0 {
                    finish()
                    return items
                }
            case "," where depth == 1:
                finish()
            default:
                if depth >= 1 { current.append(character) }
            }
        }
        return items
    }

    /// The tags of a scalar value: split on commas outside quotes.
    private static func scalars(_ value: String) -> [String] {
        if value.hasPrefix("{") || value.hasPrefix("|") || value.hasPrefix(">") || value.hasPrefix("&")
            || value.hasPrefix("*") || value.hasPrefix("!") {
            return []
        }
        var parts: [String] = []
        var current = ""
        var quote: Character?
        for character in value {
            if let open = quote {
                if character == open { quote = nil }
                current.append(character)
            } else if character == "\"" || character == "'" {
                quote = character
                current.append(character)
            } else if character == "," {
                parts.append(current)
                current = ""
            } else {
                current.append(character)
            }
        }
        parts.append(current)
        return parts.flatMap { part -> [String] in
            let trimmed = part.trimmingCharacters(in: .whitespaces)
            guard let unquoted = scalar(trimmed, isListItem: false) else { return [] }
            // A quoted value may hold the commas itself: `tags: "a, b"`.
            if trimmed.first == "\"" || trimmed.first == "'" {
                return unquoted.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
            }
            return [unquoted]
        }
    }

    /// The text of one scalar, unquoted; nil for nothing, null, a nested list or mapping, or a YAML key.
    private static func scalar(_ raw: String, isListItem: Bool) -> String? {
        let value = raw.trimmingCharacters(in: .whitespaces)
        guard !value.isEmpty, value != "~", value.lowercased() != "null" else { return nil }
        if let quote = value.first, quote == "\"" || quote == "'" {
            guard value.count >= 2, value.last == quote else { return nil }
            let inner = String(value.dropFirst().dropLast())
            if quote == "'" { return inner.replacingOccurrences(of: "''", with: "'") }
            return inner.replacingOccurrences(of: "\\\"", with: "\"").replacingOccurrences(of: "\\\\", with: "\\")
        }
        if let first = value.first, "[{|>&*!".contains(first) { return nil }
        if isListItem, value.hasPrefix("- ") { return nil }
        // `- name: x` is a mapping, not a tag.
        if value.contains(": ") || value.hasSuffix(":") { return nil }
        return value
    }

    /// `tags` trimmed, without leading `#` signs, empty and overlong values and repeats, capped at `maxCount`.
    static func normalized(_ tags: [String]) -> [String] {
        var seen: Set<String> = []
        var result: [String] = []
        for tag in tags {
            var name = tag.trimmingCharacters(in: .whitespacesAndNewlines)
            while name.hasPrefix("#") { name = String(name.dropFirst()).trimmingCharacters(in: .whitespaces) }
            guard !name.isEmpty, name.count <= maxLength,
                  !name.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) })
            else { continue }
            guard seen.insert(key(name)).inserted else { continue }
            result.append(name)
            if result.count == maxCount { break }
        }
        return result
    }

    /// What two spellings of one tag share: the name with letter case folded.
    public static func key(_ tag: String) -> String {
        tag.folding(options: [.caseInsensitive], locale: nil)
    }
}
