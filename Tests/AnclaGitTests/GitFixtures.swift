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

extension Fixture {
    /// Stages every change in the working folder (additions, edits, deletions; ignored files left out) and commits
    /// it on HEAD. Returns the commit's hexadecimal id.
    @discardableResult
    static func commitAll(in root: URL, message: String = "Lorem commit") throws -> String {
        try GitRuntime.start()
        var repo: OpaquePointer?
        try GitError.call { git_repository_open(&repo, root.path) }
        defer { git_repository_free(repo) }
        var index: OpaquePointer?
        try GitError.call { git_repository_index(&index, repo) }
        defer { git_index_free(index) }
        try GitError.call { git_index_add_all(index, nil, 0, nil, nil) }
        try GitError.call { git_index_update_all(index, nil, nil, nil) }
        try GitError.call { git_index_write(index) }
        var treeID = git_oid()
        try GitError.call { git_index_write_tree(&treeID, index) }
        var tree: OpaquePointer?
        try GitError.call { git_tree_lookup(&tree, repo, &treeID) }
        defer { git_tree_free(tree) }
        var parent: OpaquePointer?
        if git_repository_head_unborn(repo) == 0 {
            var head = git_oid()
            try GitError.call { git_reference_name_to_id(&head, repo, "HEAD") }
            try GitError.call { git_commit_lookup(&parent, repo, &head) }
        }
        defer { git_commit_free(parent) }
        var signature: UnsafeMutablePointer<git_signature>?
        try GitError.call { git_signature_new(&signature, "Test Writer", "writer@example.invalid", 1_700_000_000, 0) }
        defer { git_signature_free(signature) }
        var commit = git_oid()
        var parents: [OpaquePointer?] = parent.map { [$0] } ?? []
        try GitError.call {
            git_commit_create(&commit, repo, "HEAD", signature, signature, nil, message, tree, parents.count, &parents)
        }
        return hex(commit)
    }

    static func hex(_ id: git_oid) -> String {
        var id = id
        var text = [CChar](repeating: 0, count: Int(GIT_OID_MAX_HEXSIZE) + 1)
        git_oid_tostr(&text, text.count, &id)
        return String(decoding: text.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
    }
}
