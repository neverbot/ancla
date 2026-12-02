import Foundation

public struct WikiLink: Sendable, Equatable {
    /// What is between the brackets up to `|`, trimmed: a note name or path, optionally with `#heading`.
    public let target: String
    public let alias: String?
    /// `![[…]]`
    public let isEmbed: Bool
    public let range: ByteRange
}

/// Finds `[[target]]`, `[[target|alias]]` and `![[target]]` on a single line.
enum WikiLinkScanner {
    static func scan(_ bytes: [UInt8], in range: ByteRange, excluding excluded: [ByteRange]) -> [WikiLink] {
        let open = UInt8(ascii: "["), close = UInt8(ascii: "]"), newline = UInt8(ascii: "\n")
        var links: [WikiLink] = []
        var index = range.start
        while index + 1 < range.end {
            guard bytes[index] == open, bytes[index + 1] == open else {
                index += 1
                continue
            }
            var cursor = index + 2
            var closing: Int?
            while cursor + 1 < range.end {
                let byte = bytes[cursor]
                if byte == newline || byte == open { break }
                if byte == close {
                    if bytes[cursor + 1] == close { closing = cursor }
                    break
                }
                cursor += 1
            }
            guard let closing, closing > index + 2 else {
                index += 2
                continue
            }
            let isEmbed = index > range.start && bytes[index - 1] == UInt8(ascii: "!")
            let linkRange = ByteRange(isEmbed ? index - 1 : index, closing + 2)
            if !excluded.contains(where: { $0.overlaps(linkRange) }) {
                let inner = String(decoding: bytes[(index + 2)..<closing], as: UTF8.self)
                let parts = inner.split(separator: "|", maxSplits: 1, omittingEmptySubsequences: false)
                let target = parts[0].trimmingCharacters(in: .whitespaces)
                let alias = parts.count > 1 ? parts[1].trimmingCharacters(in: .whitespaces) : nil
                if !target.isEmpty {
                    links.append(WikiLink(target: target, alias: alias, isEmbed: isEmbed, range: linkRange))
                }
            }
            index = closing + 2
        }
        return links
    }
}
