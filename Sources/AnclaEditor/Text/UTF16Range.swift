import Foundation

/// A range of UTF-16 offsets, the unit of `NSString` and AppKit text views.
public struct UTF16Range: Hashable, Sendable {
    public var location: Int
    public var length: Int

    public init(location: Int, length: Int) {
        self.location = location
        self.length = length
    }

    public init(_ range: NSRange) {
        self.init(location: range.location, length: range.length)
    }

    public var end: Int { location + length }
    public var nsRange: NSRange { NSRange(location: location, length: length) }

    /// True when the ranges share a character. An empty range (a caret) intersects the other range when it lies
    /// within `location...end` of it, in either direction; two empty ranges intersect when they are at the same place.
    public func intersects(_ other: UTF16Range) -> Bool {
        if length == 0 { return other.location <= location && location <= other.end }
        if other.length == 0 { return location <= other.location && other.location <= end }
        return location < other.end && other.location < end
    }

    /// This range of the text before an edit, in the text after it. `edited` is the edit's range in the new text and
    /// `delta` the change in length. A range after the edit moves, a range before it stays, and a range that
    /// overlaps it stretches over it.
    public func adjusted(forEdit edited: UTF16Range, delta: Int) -> UTF16Range {
        let oldEditEnd = edited.end - delta
        if location >= oldEditEnd {
            return UTF16Range(location: location + delta, length: length)
        }
        if end <= edited.location { return self }
        let start = min(location, edited.location)
        let newEnd = max(end + delta, edited.end)
        return UTF16Range(location: start, length: max(newEnd - start, 0))
    }

    /// The smallest range covering both.
    public func union(_ other: UTF16Range) -> UTF16Range {
        let start = min(location, other.location)
        return UTF16Range(location: start, length: max(end, other.end) - start)
    }
}

public enum ParagraphRanges {
    /// `ranges` expanded to whole paragraphs of `text` (line break included), clamped to the text, sorted and merged.
    public static func covering(_ ranges: [UTF16Range], in text: NSString) -> [NSRange] {
        let length = text.length
        let expanded = ranges.map { range -> NSRange in
            let location = min(max(range.location, 0), length)
            let end = min(max(range.end, location), length)
            return text.paragraphRange(for: NSRange(location: location, length: end - location))
        }
        var merged: [NSRange] = []
        for range in expanded.sorted(by: { $0.location < $1.location }) where range.length > 0 {
            if let last = merged.last, range.location <= NSMaxRange(last) {
                merged[merged.count - 1] = NSUnionRange(last, range)
            } else {
                merged.append(range)
            }
        }
        return merged
    }
}
