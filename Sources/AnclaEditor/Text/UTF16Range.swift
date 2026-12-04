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
}
