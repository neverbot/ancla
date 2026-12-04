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

/// Byte offsets where the lines of a text start, after "\n", "\r\n" or a bare "\r".
public struct LineTable: Sendable {
    private let starts: [UInt32]

    init(_ bytes: [UInt8]) {
        var starts: [UInt32] = [0]
        for (index, byte) in bytes.enumerated() {
            if byte == UInt8(ascii: "\n") {
                starts.append(UInt32(index + 1))
            } else if byte == UInt8(ascii: "\r"), index + 1 == bytes.count || bytes[index + 1] != UInt8(ascii: "\n") {
                starts.append(UInt32(index + 1))
            }
        }
        self.starts = starts
    }

    /// The 1-based number of the line containing `offset`. "\n", "\r\n" and a bare "\r" each end a line, and the line
    /// break belongs to the line it ends. For a range that ends right after a line break, pass `end - 1` to get the
    /// last line the range covers.
    public func line(ofByte offset: Int) -> Int {
        var low = 0
        var high = starts.count - 1
        while low < high {
            let middle = (low + high + 1) / 2
            if Int(starts[middle]) <= offset { low = middle } else { high = middle - 1 }
        }
        return low + 1
    }
}

/// The text of one note exactly as written: its UTF-8 bytes, its lines, and the UTF-16 offsets (the unit of
/// `NSString` and AppKit text views) of byte offsets.
///
/// UTF-16 offsets are kept at checkpoints every `checkpointStride` bytes; an offset between two checkpoints is found
/// by counting the scalars from the one before it, so a lookup reads at most `checkpointStride` + 3 bytes.
public struct SourceText: Sendable {
    public let bytes: [UInt8]
    public let lines: LineTable
    /// UTF-16 offset of the scalar containing byte `k * checkpointStride`, for every `k` up to the end of the text.
    private let checkpoints: [UInt32]

    static let checkpointStride = 64

    public init(_ string: String) {
        let bytes = Array(string.utf8)
        precondition(bytes.count <= Int(UInt32.max), "a text holds at most 4 GiB")
        var checkpoints: [UInt32] = []
        checkpoints.reserveCapacity(bytes.count / Self.checkpointStride + 1)
        var utf16: UInt32 = 0
        var scalarStartUTF16: UInt32 = 0
        for (index, byte) in bytes.enumerated() {
            if !Self.isContinuation(byte) {
                scalarStartUTF16 = utf16
                utf16 += byte >= 0xF0 ? 2 : 1
            }
            if index % Self.checkpointStride == 0 { checkpoints.append(scalarStartUTF16) }
        }
        if bytes.count % Self.checkpointStride == 0 { checkpoints.append(utf16) }
        self.bytes = bytes
        self.lines = LineTable(bytes)
        self.checkpoints = checkpoints
    }

    /// The text as a `String`, decoded from `bytes` on each call.
    public var string: String {
        String(decoding: bytes, as: UTF8.self)
    }

    /// The text of `range`. The range must lie within `bytes` and start and end on scalar boundaries.
    public func substring(_ range: ByteRange) -> String {
        precondition(range.end <= bytes.count, "the range extends past the end of the text")
        return String(decoding: bytes[range.start..<range.end], as: UTF8.self)
    }

    /// The UTF-16 range matching `range`. The range must lie within `bytes` and start and end on scalar boundaries;
    /// an offset inside a multi-byte scalar maps to the scalar's start.
    public func utf16Range(_ range: ByteRange) -> NSRange {
        precondition(range.start >= 0, "the range starts before the text")
        precondition(range.end <= bytes.count, "the range extends past the end of the text")
        let start = utf16Offset(ofByte: range.start)
        return NSRange(location: start, length: utf16Offset(ofByte: range.end) - start)
    }

    /// The 1-based number of the line containing `offset`. "\n", "\r\n" and a bare "\r" each end a line, and the line
    /// break belongs to the line it ends. For a range that ends right after a line break, pass `end - 1` to get the
    /// last line the range covers.
    public func line(ofByte offset: Int) -> Int {
        lines.line(ofByte: offset)
    }

    /// UTF-16 offset of the scalar containing byte `offset`, or of the end for `bytes.count`.
    private func utf16Offset(ofByte offset: Int) -> Int {
        let checkpoint = offset / Self.checkpointStride
        var utf16 = Int(checkpoints[checkpoint])
        // The scalar containing the checkpoint byte, whose UTF-16 offset is the one stored.
        var start = checkpoint * Self.checkpointStride
        while start < bytes.count, Self.isContinuation(bytes[start]) { start -= 1 }
        while start < bytes.count {
            let lead = bytes[start]
            let next = start + Self.scalarLength(lead)
            if next > offset { break }
            utf16 += lead >= 0xF0 ? 2 : 1
            start = next
        }
        return utf16
    }

    /// The UTF-8 length of the scalar that `lead` starts.
    private static func scalarLength(_ lead: UInt8) -> Int {
        lead < 0x80 ? 1 : lead < 0xE0 ? 2 : lead < 0xF0 ? 3 : 4
    }

    private static func isContinuation(_ byte: UInt8) -> Bool {
        byte & 0xC0 == 0x80
    }
}
