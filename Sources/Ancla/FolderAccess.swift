import Foundation

/// Security-scoped bookmarks for the notes folder, so the sandboxed app can open it again at the next launch.
enum FolderAccess {
    /// A read-write bookmark of `url`, a folder the user picked.
    static func bookmark(for url: URL) throws -> Data {
        try url.bookmarkData(options: [.withSecurityScope], includingResourceValuesForKeys: nil, relativeTo: nil)
    }

    /// The folder a bookmark points to, and whether the bookmark is stale. Nil when the folder is gone or the
    /// bookmark is no longer accepted (the app's signature changed, for one). A stale bookmark is renewed with
    /// `bookmark(for:)` once access to the folder has started: the sandbox refuses it before.
    static func resolve(_ data: Data) -> (url: URL, isStale: Bool)? {
        var isStale = false
        guard
            let url = try? URL(
                resolvingBookmarkData: data, options: [.withSecurityScope], relativeTo: nil,
                bookmarkDataIsStale: &isStale)
        else { return nil }
        return (url, isStale)
    }
}
