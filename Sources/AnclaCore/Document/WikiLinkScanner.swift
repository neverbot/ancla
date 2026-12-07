import Foundation

public struct WikiLink: Sendable, Equatable {
    /// What is between the brackets up to the first `|`, trimmed: a note name or path,
    /// optionally with `#heading`. A backslash right before the `|` is dropped.
    public let target: String
    /// Everything after the first `|`, trimmed; `nil` when absent or blank. Later `|` stay in the alias.
    public let alias: String?
    /// `![[…]]`
    public let isEmbed: Bool
    /// Byte range of the whole link, including the leading `!` of an embed.
    public let range: ByteRange
}

/// Finds `[[target]]`, `[[target|alias]]` and `![[target]]` on a single line.
enum WikiLinkScanner {
    /// Scans the half-open `range` of `bytes`. Callers pass `excluded` ranges for code, math
    /// and real links; any link overlapping one of them is skipped. Backslash-escaped
    /// openings are not links. Nothing before `range.start` is read.
    static func scan<Bytes: RandomAccessCollection>(
        _ bytes: Bytes, in range: ByteRange, excluding excluded: [ByteRange]
    ) -> [WikiLink] where Bytes.Element == UInt8, Bytes.Index == Int {
        precondition(range.start >= 0 && range.end <= bytes.count)
        let excluded = ByteRangeSet(excluded)
        let open = UInt8(ascii: "["), close = UInt8(ascii: "]")
        let newline = UInt8(ascii: "\n"), carriageReturn = UInt8(ascii: "\r")
        let backslash = UInt8(ascii: "\\"), bang = UInt8(ascii: "!"), pipe = UInt8(ascii: "|")
        var links: [WikiLink] = []
        var index = range.start
        while index + 1 < range.end {
            guard bytes[index] == open, bytes[index + 1] == open else {
                index += 1
                continue
            }
            let isEmbed = index > range.start && bytes[index - 1] == bang
            let linkStart = isEmbed ? index - 1 : index
            var backslashes = 0
            while linkStart - backslashes > range.start, bytes[linkStart - backslashes - 1] == backslash {
                backslashes += 1
            }
            if backslashes % 2 == 1 {
                index += 1
                continue
            }
            var cursor = index + 2
            var closing: Int?
            while cursor + 1 < range.end {
                let byte = bytes[cursor]
                if byte == newline || byte == carriageReturn || byte == open { break }
                if byte == close {
                    if bytes[cursor + 1] == close { closing = cursor }
                    break
                }
                cursor += 1
            }
            guard let closing, closing > index + 2 else {
                index += 1
                continue
            }
            let linkRange = ByteRange(linkStart, closing + 2)
            if !excluded.overlaps(linkRange) {
                let inner = bytes[(index + 2)..<closing]
                var targetBytes = inner
                var alias: String?
                if let split = inner.firstIndex(of: pipe) {
                    targetBytes = inner[inner.startIndex..<split]
                    if targetBytes.last == backslash { targetBytes = targetBytes.dropLast() }
                    let trimmed = String(decoding: inner[(split + 1)...], as: UTF8.self)
                        .trimmingCharacters(in: .whitespaces)
                    alias = trimmed.isEmpty ? nil : trimmed
                }
                let target = String(decoding: targetBytes, as: UTF8.self).trimmingCharacters(in: .whitespaces)
                if !target.isEmpty {
                    links.append(WikiLink(target: target, alias: alias, isEmbed: isEmbed, range: linkRange))
                }
            }
            index = closing + 2
        }
        return links
    }
}
