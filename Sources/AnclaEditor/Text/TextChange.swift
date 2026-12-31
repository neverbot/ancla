import Foundation

/// The part of a text that differs from another version of it, found from the characters the two share at the
/// start and at the end, in UTF-16 offsets.
public struct TextChange: Equatable, Sendable {
    /// Where the change starts, in both texts.
    public let location: Int
    /// The length of the changed part in the old text.
    public let oldLength: Int
    /// The length of the changed part in the new text.
    public let newLength: Int

    public init(from old: NSString, to new: NSString) {
        let shorter = min(old.length, new.length)
        var prefix = 0
        while prefix < shorter, old.character(at: prefix) == new.character(at: prefix) { prefix += 1 }
        var suffix = 0
        while suffix < shorter - prefix,
              old.character(at: old.length - 1 - suffix) == new.character(at: new.length - 1 - suffix) {
            suffix += 1
        }
        location = prefix
        oldLength = old.length - prefix - suffix
        newLength = new.length - prefix - suffix
    }

    /// The offset in the new text of the character at `offset` in the old one: unmoved before the change, moved by
    /// the change in length after it, and the start of the change inside it.
    public func map(_ offset: Int) -> Int {
        if offset <= location { return offset }
        if offset >= location + oldLength { return offset + newLength - oldLength }
        return location
    }
}
