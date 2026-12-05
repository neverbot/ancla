/// Commit messages written from the changes they record.
public enum CommitMessage {
    /// The message of a merge with the default remote.
    public static let merge = "Merge changes from origin"

    /// The message of a merge with `remote`.
    public static func merge(remote: String) -> String {
        "Merge changes from \(remote)"
    }

    /// `Add <path>`, `Update <path>`, `Remove <path>` or `Rename <old> to <new>` for one change; for several, the
    /// number of notes and of other files changed, as in `Update 2 notes and 1 file`.
    public static func describe(_ changes: [GitChange]) -> String {
        if changes.count == 1, let change = changes.first {
            switch change.kind {
            case .added: return "Add \(change.path)"
            case .modified, .typeChanged: return "Update \(change.path)"
            case .deleted: return "Remove \(change.path)"
            case .renamed(let from): return "Rename \(from) to \(change.path)"
            }
        }
        let notes = changes.filter { isNote($0.path) }.count
        let files = changes.count - notes
        let parts = [count(notes, "note", "notes"), count(files, "file", "files")].compactMap { $0 }
        return parts.isEmpty ? "Update notes" : "Update " + parts.joined(separator: " and ")
    }

    private static func count(_ number: Int, _ singular: String, _ plural: String) -> String? {
        switch number {
        case 0: nil
        case 1: "1 \(singular)"
        default: "\(number) \(plural)"
        }
    }

    private static func isNote(_ path: String) -> Bool {
        let lowered = path.lowercased()
        return lowered.hasSuffix(".md") || lowered.hasSuffix(".markdown")
    }
}
