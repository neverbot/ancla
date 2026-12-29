import AppKit

extension NSAttributedString.Key {
    /// Marks characters hidden in the styled view: markup that takes no room, or text drawn as something else.
    public static let anclaHidden = NSAttributedString.Key("anclaHidden")
}

/// Line breaking around hidden characters. The line breaker still sees them, and finds break opportunities inside
/// them (after the `/` of a link's destination, between `]` and `(`) and right after them (between a link's `)` and
/// the comma that follows), where the visible text has none. A line wraps as if the hidden characters were not there:
/// never inside them and never right after them, only before them where the text before allows it.
public enum HiddenMarkup {
    /// Whether a line may break before the character at `index` of `text`.
    public static func allowsLineBreak(before index: Int, in text: NSAttributedString) -> Bool {
        guard index > 0, index <= text.length else { return true }
        return text.attribute(.anclaHidden, at: index - 1, effectiveRange: nil) == nil
    }

    /// Whether a line laid out by `layoutManager` may break before `location`, for
    /// `NSTextLayoutManagerDelegate.textLayoutManager(_:shouldBreakLineBefore:hyphenating:)`.
    public static func allowsLineBreak(before location: any NSTextLocation, in layoutManager: NSTextLayoutManager) -> Bool {
        guard let text = (layoutManager.textContentManager as? NSTextContentStorage)?.textStorage else { return true }
        let index = layoutManager.offset(from: layoutManager.documentRange.location, to: location)
        return allowsLineBreak(before: index, in: text)
    }
}
