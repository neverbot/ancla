import Foundation

public enum TaskToggle {
    /// The character that replaces the middle of a task box to flip it: `[ ]` becomes done, `[x]` or `[X]` open.
    /// Nil for anything else.
    public static func toggled(_ box: String) -> String? {
        let characters = Array(box)
        guard characters.count == 3, characters[0] == "[", characters[2] == "]" else { return nil }
        switch characters[1] {
        case " ": return "x"
        case "x", "X": return " "
        default: return nil
        }
    }
}
