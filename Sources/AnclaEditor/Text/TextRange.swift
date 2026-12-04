import Foundation

/// A range of UTF-16 offsets, the unit of `NSString` and AppKit text views.
public struct TextRange: Hashable, Sendable {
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

    /// True when the ranges share a character. An empty `other` (a caret on an empty last line) intersects when it
    /// lies within `location...end`.
    public func intersects(_ other: TextRange) -> Bool {
        if other.length == 0 { return location <= other.location && other.location <= end }
        return location < other.end && other.location < end
    }
}
