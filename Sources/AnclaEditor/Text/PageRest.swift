import AnclaCore
import Foundation

/// A note opens at rest: the whole page shows rendered, and the caret waits at the start of the body (after the front
/// matter, if any) without revealing the markup of its line. The rest ends at the first click, key or selection made
/// away from the parked caret; from then on the lines of the selection show their markup.
public struct PageRest: Sendable, Equatable {
    /// True until the rest ends.
    public private(set) var isResting: Bool
    /// The UTF-16 offset where the caret is parked.
    public let caret: Int

    /// A page that is not at rest.
    public static let ended = PageRest(isResting: false, caret: 0)

    private init(isResting: Bool, caret: Int) {
        self.isResting = isResting
        self.caret = caret
    }

    /// The rest of a page that just opened `text`, with the caret at the start of its body.
    public init(opening text: String) {
        self.init(isResting: true, caret: Self.bodyStart(in: text))
    }

    /// Ends the rest: the selection reveals its lines from now on.
    public mutating func end() {
        isResting = false
    }

    /// Ends the rest when the selection is anything but the parked caret.
    public mutating func selectionChanged(to selection: [NSRange]) {
        guard isResting else { return }
        if selection != [NSRange(location: caret, length: 0)] { isResting = false }
    }

    /// The lines whose markup the selection reveals in `text`: none at rest, else every line a selected range
    /// touches, with ranges past the end clamped to it.
    public func revealedLines(selection: [NSRange], in text: NSString) -> [UTF16Range] {
        guard !isResting else { return [] }
        return selection.map { range in
            let location = min(range.location, text.length)
            let clamped = NSRange(location: location, length: min(range.length, text.length - location))
            return UTF16Range(text.lineRange(for: clamped))
        }
    }

    /// The UTF-16 offset of the start of the body of `text`: the start of the line after its front matter, or 0
    /// when it has none. Only a text that starts with a front matter fence is parsed.
    public static func bodyStart(in text: String) -> Int {
        guard text.hasPrefix("---") || text.hasPrefix("+++") else { return 0 }
        let source = SourceText(text)
        guard let frontMatter = MarkdownDocument(text: source, parser: MarkdownParser()).frontMatter else { return 0 }
        let range = source.utf16Range(frontMatter.range)
        let string = text as NSString
        guard range.length > 0 else { return 0 }
        // The front matter may or may not hold the line break after its closing fence.
        let closing = string.lineRange(for: NSRange(location: NSMaxRange(range) - 1, length: 0))
        return min(NSMaxRange(closing), string.length)
    }
}
