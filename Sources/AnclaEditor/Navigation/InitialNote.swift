import AnclaCore

/// The note shown when a folder opens.
public enum InitialNote {
    /// `last` when it is still a note of `snapshot`, spelled exactly; else the root `readme.md` (any case, the
    /// lowercase spelling first); else the first note in path order; nil for a folder with no notes.
    public static func choose(in snapshot: RepositorySnapshot, last: String?) -> String? {
        if let last, case .exact(let path, let entry) = snapshot.lookup(last), !entry.isDirectory,
            LinkResolver.isMarkdown(path)
        {
            return path
        }
        let rootFiles = (snapshot.entries[""] ?? []).filter { !$0.isDirectory }.map(\.name)
        if rootFiles.contains("readme.md") { return "readme.md" }
        if let readme = rootFiles.sorted().first(where: { $0.lowercased() == "readme.md" }) { return readme }
        return snapshot.files.first(where: LinkResolver.isMarkdown)
    }
}
