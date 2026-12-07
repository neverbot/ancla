/// A local path in raw HTML: the `src` of an `<img>` or the `href` of an `<a>`.
struct HTMLLink: Sendable, Equatable {
    /// The attribute's value as written, character references included.
    let value: String
    /// Byte range of the whole tag.
    let range: ByteRange
}

/// Finds `<img src>` and `<a href>` attributes in raw HTML, reading tags only: comments and the contents of
/// `script`, `style` and `textarea` elements are skipped. Nothing is loaded.
enum HTMLLinkScanner {
    /// Elements whose contents are text, not markup.
    private static let rawText: Set<String> = ["script", "style", "textarea"]

    /// Scans the half-open `range` of `bytes`, which is never read outside it.
    static func scan(_ bytes: [UInt8], in range: ByteRange) -> [HTMLLink] {
        precondition(range.start >= 0 && range.end <= bytes.count)
        var links: [HTMLLink] = []
        var index = range.start
        while index < range.end {
            guard bytes[index] == UInt8(ascii: "<") else {
                index += 1
                continue
            }
            if starts(bytes, at: index, range: range, with: "<!--") {
                index = find(bytes, "-->", from: index + 4, range: range).map { $0 + 3 } ?? range.end
                continue
            }
            guard let tag = readTag(bytes, at: index, range: range) else {
                index += 1
                continue
            }
            let wanted = tag.name == "img" ? "src" : tag.name == "a" ? "href" : nil
            if let wanted, let value = tag.attributes.first(where: { $0.name == wanted })?.value {
                links.append(HTMLLink(value: value, range: ByteRange(index, tag.end)))
            }
            index = tag.end
            if rawText.contains(tag.name) {
                index = find(bytes, "</" + tag.name, from: index, range: range, ignoringCase: true) ?? range.end
            }
        }
        return links
    }

    private struct Tag {
        /// Lowercased.
        let name: String
        /// Lowercased names with their values; nil for an attribute without a value.
        let attributes: [(name: String, value: String?)]
        /// The offset after the closing `>`.
        let end: Int
    }

    /// The opening tag starting at the `<` at `start`, or nil when no complete tag starts there.
    private static func readTag(_ bytes: [UInt8], at start: Int, range: ByteRange) -> Tag? {
        var index = start + 1
        guard index < range.end, isLetter(bytes[index]) else { return nil }
        let nameStart = index
        while index < range.end, isLetter(bytes[index]) || isDigit(bytes[index]) || bytes[index] == UInt8(ascii: "-") {
            index += 1
        }
        let name = lowercased(bytes[nameStart..<index])
        var attributes: [(name: String, value: String?)] = []
        while index < range.end {
            let byte = bytes[index]
            if isSpace(byte) || byte == UInt8(ascii: "/") {
                index += 1
                continue
            }
            if byte == UInt8(ascii: ">") {
                return Tag(name: name, attributes: attributes, end: index + 1)
            }
            let attributeStart = index
            while index < range.end, !isSpace(bytes[index]),
                  bytes[index] != UInt8(ascii: "="), bytes[index] != UInt8(ascii: ">"), bytes[index] != UInt8(ascii: "/") {
                index += 1
            }
            let attribute = lowercased(bytes[attributeStart..<index])
            var lookahead = index
            while lookahead < range.end, isSpace(bytes[lookahead]) { lookahead += 1 }
            guard lookahead < range.end, bytes[lookahead] == UInt8(ascii: "=") else {
                attributes.append((attribute, nil))
                continue
            }
            index = lookahead + 1
            while index < range.end, isSpace(bytes[index]) { index += 1 }
            guard index < range.end else { return nil }
            let quote = bytes[index]
            if quote == UInt8(ascii: "\"") || quote == UInt8(ascii: "'") {
                guard let close = bytes[(index + 1)..<range.end].firstIndex(of: quote) else { return nil }
                attributes.append((attribute, String(decoding: bytes[(index + 1)..<close], as: UTF8.self)))
                index = close + 1
            } else {
                let valueStart = index
                while index < range.end, !isSpace(bytes[index]), bytes[index] != UInt8(ascii: ">") { index += 1 }
                attributes.append((attribute, String(decoding: bytes[valueStart..<index], as: UTF8.self)))
            }
        }
        return nil
    }

    private static func starts(_ bytes: [UInt8], at index: Int, range: ByteRange, with prefix: String) -> Bool {
        let prefix = Array(prefix.utf8)
        return index + prefix.count <= range.end && bytes[index..<(index + prefix.count)].elementsEqual(prefix)
    }

    /// The offset of the first `needle` at or after `from`, comparing ASCII letters ignoring case when asked.
    private static func find(
        _ bytes: [UInt8], _ needle: String, from: Int, range: ByteRange, ignoringCase: Bool = false
    ) -> Int? {
        let needle = Array(needle.utf8)
        var index = from
        let wanted = ignoringCase ? needle.map(lower) : needle
        while index + wanted.count <= range.end {
            var offset = 0
            while offset < wanted.count {
                let byte = bytes[index + offset]
                guard (ignoringCase ? lower(byte) : byte) == wanted[offset] else { break }
                offset += 1
            }
            if offset == wanted.count { return index }
            index += 1
        }
        return nil
    }

    private static func lowercased(_ bytes: ArraySlice<UInt8>) -> String {
        String(decoding: bytes.map(lower), as: UTF8.self)
    }

    private static func lower(_ byte: UInt8) -> UInt8 {
        byte >= UInt8(ascii: "A") && byte <= UInt8(ascii: "Z") ? byte + 32 : byte
    }

    private static func isLetter(_ byte: UInt8) -> Bool {
        (byte | 0x20) >= UInt8(ascii: "a") && (byte | 0x20) <= UInt8(ascii: "z")
    }

    private static func isDigit(_ byte: UInt8) -> Bool {
        byte >= UInt8(ascii: "0") && byte <= UInt8(ascii: "9")
    }

    private static func isSpace(_ byte: UInt8) -> Bool {
        byte == 0x20 || byte == 0x09 || byte == 0x0A || byte == 0x0C || byte == 0x0D
    }
}
