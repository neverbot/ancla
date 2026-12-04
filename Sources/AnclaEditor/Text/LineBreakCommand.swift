/// The text-view commands that break a line, by selector name. Each of them inserts the note's line ending, so typing
/// never mixes endings into a note: Return, Option-Return, the paragraph separator and the line break (U+2028 by
/// default) all give the same break.
public enum LineBreakCommand {
    public static let selectors: Set<String> = [
        "insertNewline:", "insertNewlineIgnoringFieldEditor:", "insertParagraphSeparator:", "insertLineBreak:",
    ]

    /// The text a command inserts in a note with `ending`; nil for a command that does not break a line.
    public static func text(for selector: String, in ending: LineEnding) -> String? {
        selectors.contains(selector) ? ending.rawValue : nil
    }
}
