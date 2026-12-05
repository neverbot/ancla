import AnclaGit
import CLibgit2
import Foundation

/// A temporary folder removed when the value is dropped.
final class Scratch {
    let url: URL

    init() throws {
        url = FileManager.default.temporaryDirectory.appendingPathComponent("anclagit-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    }

    deinit { try? FileManager.default.removeItem(at: url) }

    func path(_ relative: String) -> URL { url.appendingPathComponent(relative) }
}

/// Repositories built with the bundled library itself.
enum Fixture {
    /// `git init` with branch `main`, optionally bare.
    static func initRepository(at url: URL, bare: Bool = false) throws {
        try GitRuntime.start()
        var options = git_repository_init_options()
        try GitError.check(git_repository_init_options_init(&options, UInt32(GIT_REPOSITORY_INIT_OPTIONS_VERSION)))
        options.flags = UInt32(GIT_REPOSITORY_INIT_MKPATH.rawValue) | (bare ? UInt32(GIT_REPOSITORY_INIT_BARE.rawValue) : 0)
        var repo: OpaquePointer?
        try "main".withCString { head in
            options.initial_head = head
            try GitError.check(git_repository_init_ext(&repo, url.path, &options))
        }
        git_repository_free(repo)
    }

    static func write(_ text: String, _ relative: String, in root: URL) throws {
        let file = root.appendingPathComponent(relative)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: file)
    }
}
