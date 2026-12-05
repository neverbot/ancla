import Foundation

/// The conflicted notes the user wrote during a merge, which the next save tries to record as resolved. A note
/// written while it was not in conflict is not remembered, and a new merge forgets every earlier one, so a save
/// never resolves a conflict on a note the user did not write after the conflict appeared.
public struct SavedConflicts: Equatable, Sendable {
    private var paths: Set<String> = []

    public init() {}

    /// The note at `path` was written while `conflicts` were the paths in conflict.
    public mutating func saved(_ path: String, conflicts: [String]) {
        if conflicts.contains(path) { paths.insert(path) }
    }

    /// A merge stopped at conflicts: notes written before it do not count.
    public mutating func mergeStarted() {
        paths = []
    }

    /// The notes remembered, sorted, forgotten from here on.
    public mutating func take() -> [String] {
        defer { paths = [] }
        return paths.sorted { $0.utf8.lexicographicallyPrecedes($1.utf8) }
    }

    /// Remembers `taken` again, after the save that took them did not run.
    public mutating func restore(_ taken: [String]) {
        paths.formUnion(taken)
    }
}
