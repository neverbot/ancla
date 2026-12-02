import Foundation

/// A half-open range of UTF-8 byte offsets into a `SourceText`.
public struct ByteRange: Hashable, Sendable, Codable {
    public let start: Int
    public let end: Int

    public init(_ start: Int, _ end: Int) {
        precondition(start <= end, "a range cannot end before it starts")
        self.start = start
        self.end = end
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let start = try container.decode(Int.self, forKey: .start)
        let end = try container.decode(Int.self, forKey: .end)
        guard start <= end else {
            throw DecodingError.dataCorruptedError(
                forKey: .end, in: container, debugDescription: "a range cannot end before it starts")
        }
        self.start = start
        self.end = end
    }

    public var count: Int { end - start }

    public func overlaps(_ other: ByteRange) -> Bool {
        start < other.end && other.start < end
    }
}

/// The text of one note exactly as written, with its UTF-8 bytes and tables mapping byte offsets to UTF-16 offsets
/// (the unit of `NSString` and AppKit text views) and to line numbers.
public struct SourceText: Sendable {
    public let string: String
    public let bytes: [UInt8]
    /// UTF-16 offset of every byte offset, plus one entry for the end. Bytes inside a multi-byte scalar share the
    /// offset of the scalar's start.
    private let utf16Offsets: [Int]
    /// Byte offset where each line starts, after "\n", "\r\n" or a bare "\r".
    private let lineStarts: [Int]

    public init(_ string: String) {
        let bytes = Array(string.utf8)
        var offsets: [Int] = []
        offsets.reserveCapacity(bytes.count + 1)
        var utf16 = 0
        for scalar in string.unicodeScalars {
            for _ in 0..<UTF8.width(scalar) { offsets.append(utf16) }
            utf16 += UTF16.width(scalar)
        }
        offsets.append(utf16)
        var starts = [0]
        for (index, byte) in bytes.enumerated() {
            if byte == UInt8(ascii: "\n") {
                starts.append(index + 1)
            } else if byte == UInt8(ascii: "\r"), index + 1 == bytes.count || bytes[index + 1] != UInt8(ascii: "\n") {
                starts.append(index + 1)
            }
        }
        self.string = string
        self.bytes = bytes
        self.utf16Offsets = offsets
        self.lineStarts = starts
    }

    /// The text of `range`. The range must lie within `bytes` and start and end on scalar boundaries.
    public func substring(_ range: ByteRange) -> String {
        precondition(range.end <= bytes.count, "the range extends past the end of the text")
        return String(decoding: bytes[range.start..<range.end], as: UTF8.self)
    }

    /// The UTF-16 range matching `range`. The range must lie within `bytes` and start and end on scalar boundaries.
    public func utf16Range(_ range: ByteRange) -> NSRange {
        precondition(range.end <= bytes.count, "the range extends past the end of the text")
        let start = utf16Offsets[range.start]
        return NSRange(location: start, length: utf16Offsets[range.end] - start)
    }

    /// The 1-based number of the line containing `offset`. "\n", "\r\n" and a bare "\r" each end a line, and the line
    /// break belongs to the line it ends. For a range that ends right after a line break, pass `end - 1` to get the
    /// last line the range covers.
    public func line(ofByte offset: Int) -> Int {
        var low = 0
        var high = lineStarts.count - 1
        while low < high {
            let middle = (low + high + 1) / 2
            if lineStarts[middle] <= offset { low = middle } else { high = middle - 1 }
        }
        return low + 1
    }
}
