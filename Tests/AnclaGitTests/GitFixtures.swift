import AnclaGit
import CLibgit2
import Foundation
import Testing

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
    static let author = GitIdentity(name: "Test Writer", email: "writer@example.invalid")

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
    /// Commits every eligible change in the working folder on HEAD through `GitRepository.commitChanges`. Returns
    /// the commit's hexadecimal id; fails when there was nothing to commit.
    @discardableResult
    static func commitAll(in root: URL, message: String = "Lorem commit") throws -> String {
        let repository = try #require(try GitRepository.open(root))
        let commit = try #require(try repository.commitChanges(message: message, identity: author, date: date))
        return commit.hex
    }

    /// A fixed commit time, 2023-11-14.
    static let date = Date(timeIntervalSince1970: 1_700_000_000)

    /// Runs `body` with the repository at `root` opened through the C API.
    @discardableResult
    static func withRepository<T>(_ root: URL, _ body: (OpaquePointer?) throws -> T) throws -> T {
        try GitRuntime.start()
        var repo: OpaquePointer?
        try GitError.call { git_repository_open(&repo, root.path) }
        defer { git_repository_free(repo) }
        return try body(repo)
    }

    /// The hexadecimal id HEAD resolves to.
    static func headCommit(in root: URL) throws -> String {
        try withRepository(root) { repo in
            var id = git_oid()
            try GitError.call { git_reference_name_to_id(&id, repo, "HEAD") }
            return hex(id)
        }
    }

    /// Creates or moves the direct reference `name` to the commit `hex`.
    static func setReference(_ name: String, to hex: String, in root: URL) throws {
        try withRepository(root) { repo in
            var id = git_oid()
            try GitError.call { git_oid_fromstr(&id, hex) }
            var reference: OpaquePointer?
            try GitError.call { git_reference_create(&reference, repo, name, &id, 1, nil) }
            git_reference_free(reference)
        }
    }

    /// What one commit holds: its parents, author, committer, message and every file of its tree with its mode.
    struct CommitInfo {
        var parents: [String]
        var author: GitIdentity
        var committer: GitIdentity
        var time: Int64
        var message: String
        var files: [String: UInt32]
        var contents: [String: String]
    }

    static func commitInfo(_ hexID: String, in root: URL) throws -> CommitInfo {
        try withRepository(root) { repo in
            var id = git_oid()
            try GitError.call { git_oid_fromstr(&id, hexID) }
            var commit: OpaquePointer?
            try GitError.call { git_commit_lookup(&commit, repo, &id) }
            defer { git_commit_free(commit) }
            let parents = (0..<git_commit_parentcount(commit)).compactMap { git_commit_parent_id(commit, $0).map { hex($0.pointee) } }
            func identity(_ signature: UnsafePointer<git_signature>?) -> GitIdentity {
                GitIdentity(name: String(cString: signature!.pointee.name), email: String(cString: signature!.pointee.email))
            }
            var tree: OpaquePointer?
            try GitError.call { git_commit_tree(&tree, commit) }
            defer { git_tree_free(tree) }
            var files: [String: UInt32] = [:]
            var contents: [String: String] = [:]
            try walk(tree, prefix: "", repo: repo, files: &files, contents: &contents)
            return CommitInfo(
                parents: parents, author: identity(git_commit_author(commit)), committer: identity(git_commit_committer(commit)),
                time: git_commit_time(commit), message: String(cString: git_commit_message(commit)), files: files, contents: contents
            )
        }
    }

    private static func walk(
        _ tree: OpaquePointer?, prefix: String, repo: OpaquePointer?, files: inout [String: UInt32], contents: inout [String: String]
    ) throws {
        for position in 0..<git_tree_entrycount(tree) {
            let entry = git_tree_entry_byindex(tree, position)
            let path = prefix + String(cString: git_tree_entry_name(entry))
            var object: OpaquePointer?
            try GitError.call { git_tree_entry_to_object(&object, repo, entry) }
            defer { git_object_free(object) }
            if git_tree_entry_type(entry) == GIT_OBJECT_TREE {
                try walk(object, prefix: path + "/", repo: repo, files: &files, contents: &contents)
            } else {
                files[path] = git_tree_entry_filemode(entry).rawValue
                let size = Int(git_blob_rawsize(object))
                let bytes = git_blob_rawcontent(object).map { UnsafeRawBufferPointer(start: $0, count: size) }
                contents[path] = bytes.map { String(decoding: $0, as: UTF8.self) } ?? ""
            }
        }
    }

    static func hex(_ id: git_oid) -> String {
        var id = id
        var text = [CChar](repeating: 0, count: Int(GIT_OID_MAX_HEXSIZE) + 1)
        git_oid_tostr(&text, text.count, &id)
        return String(decoding: text.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
    }
}
