import AnclaGit
import CLibgit2
import Foundation
import Testing

/// A client for tests whose remotes never need the network: it counts calls and fails each one.
final class RefusingClient: SmartHTTPClient, @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0

    var calls: Int { lock.withLock { count } }

    func send(_ request: SmartHTTPRequest, credential: HTTPCredential?, cancellation: CancellationFlag) throws -> any SmartHTTPResponse {
        lock.withLock { count += 1 }
        throw GitError(kind: .network, message: "No network in tests.")
    }
}

/// A bare remote and two clones of it, standing for two devices.
struct RemotePair {
    let scratch: Scratch
    var remote: URL { scratch.path("remote.git") }
    var a: URL { scratch.path("a") }
    var b: URL { scratch.path("b") }
}

extension Fixture {
    /// One entry of a tree written object by object, with no check on its name.
    enum Entry {
        case file(String)
        case link(String)
        /// A submodule entry pointing at the commit with this hexadecimal id.
        case gitlink(String)

        var mode: String {
            switch self {
            case .file: "100644"
            case .link: "120000"
            case .gitlink: "160000"
            }
        }

        var data: Data {
            switch self {
            case .file(let text), .link(let text), .gitlink(let text): Data(text.utf8)
            }
        }
    }

    static let initialFiles: [String: Entry] = ["alpha.md": .file("Lorem notes.\n"), "beta.md": .file("Ipsum notes.\n")]

    /// A bare remote whose `main` holds `initialFiles`, and two clones of it.
    static func remotePair() throws -> RemotePair {
        let pair = RemotePair(scratch: try Scratch())
        try initRepository(at: pair.remote, bare: true)
        try commitTree(initialFiles, in: pair.remote)
        try clone(pair.remote, to: pair.a)
        try clone(pair.remote, to: pair.b)
        return pair
    }

    static func clone(_ remote: URL, to destination: URL) throws {
        try GitRuntime.start()
        var options = git_clone_options()
        try GitError.call { git_clone_options_init(&options, UInt32(GIT_CLONE_OPTIONS_VERSION)) }
        options.checkout_opts.checkout_strategy = GIT_CHECKOUT_SAFE.rawValue
        var repo: OpaquePointer?
        try GitError.call { git_clone(&repo, remote.path, destination.path, &options) }
        git_repository_free(repo)
    }

    /// Commits every change in `root` and pushes `main` to its `origin`.
    static func commitAndPush(in root: URL, message: String = "Lorem commit") throws {
        try commitAll(in: root, message: message)
        try push(in: root)
    }

    static func push(in root: URL) throws {
        try withRepository(root) { repo in
            var remote: OpaquePointer?
            try GitError.call { git_remote_lookup(&remote, repo, "origin") }
            defer { git_remote_free(remote) }
            var options = git_push_options()
            try GitError.call { git_push_options_init(&options, UInt32(GIT_PUSH_OPTIONS_VERSION)) }
            try "refs/heads/main:refs/heads/main".withCString { refspec in
                var strings: [UnsafeMutablePointer<CChar>?] = [UnsafeMutablePointer(mutating: refspec)]
                try strings.withUnsafeMutableBufferPointer { buffer in
                    var array = git_strarray(strings: buffer.baseAddress, count: 1)
                    try GitError.call { git_remote_push(remote, &array, &options) }
                }
            }
        }
    }

    /// Writes a commit whose tree is exactly `files` (paths with `/` make folders) on top of `main` in the
    /// repository at `root`, bare or not, and moves `main` to it. Trees are written as raw objects, so names the
    /// library would refuse to create (such as `.GIT`) can be committed. Returns the commit's id.
    @discardableResult
    static func commitTree(_ files: [String: Entry], in root: URL) throws -> String {
        try commitTree(files.map { ($0.key, $0.value) }, in: root)
    }

    /// `commitTree` with the files as a list, for names a dictionary would merge (Swift strings that differ only in
    /// Unicode composition are equal keys).
    @discardableResult
    static func commitTree(_ files: [(String, Entry)], in root: URL) throws -> String {
        try withRepository(root) { repo in
            var odb: OpaquePointer?
            try GitError.call { git_repository_odb(&odb, repo) }
            defer { git_odb_free(odb) }
            var treeID = try writeTree(files.map { (Array($0.0.utf8), $0.1) }, repo: repo, odb: odb)
            var tree: OpaquePointer?
            try GitError.call { git_tree_lookup(&tree, repo, &treeID) }
            defer { git_tree_free(tree) }
            var parentID = git_oid()
            var parents: [OpaquePointer?] = []
            if git_reference_name_to_id(&parentID, repo, "refs/heads/main") == 0 {
                var parent: OpaquePointer?
                try GitError.call { git_commit_lookup(&parent, repo, &parentID) }
                parents.append(parent)
            }
            git_error_clear()
            defer { parents.forEach { git_commit_free($0) } }
            var signature: UnsafeMutablePointer<git_signature>?
            try GitError.call { git_signature_new(&signature, author.name, author.email, 1_700_000_000, 0) }
            defer { git_signature_free(signature) }
            var id = git_oid()
            try GitError.call {
                git_commit_create(&id, repo, "refs/heads/main", signature, signature, nil, "Lorem remote commit", tree, parents.count, &parents)
            }
            return hex(id)
        }
    }

    /// Paths and names are bytes throughout, so names differing only in composition stay apart.
    private static func writeTree(_ files: [([UInt8], Entry)], repo: OpaquePointer?, odb: OpaquePointer?) throws -> git_oid {
        var rows: [(key: [UInt8], mode: String, name: [UInt8], id: git_oid)] = []
        var folders: [[UInt8]: [([UInt8], Entry)]] = [:]
        for (path, entry) in files {
            if let slash = path.firstIndex(of: UInt8(ascii: "/")) {
                folders[Array(path[..<slash]), default: []].append((Array(path[(slash + 1)...]), entry))
            } else {
                var id = git_oid()
                if case .gitlink(let hex) = entry {
                    try GitError.call { git_oid_fromstr(&id, hex) }
                } else {
                    let data = entry.data
                    _ = try data.withUnsafeBytes { bytes in
                        try GitError.call { git_blob_create_from_buffer(&id, repo, bytes.baseAddress, data.count) }
                    }
                }
                rows.append((path, entry.mode, path, id))
            }
        }
        for (name, contents) in folders {
            rows.append((name + [UInt8(ascii: "/")], "40000", name, try writeTree(contents, repo: repo, odb: odb)))
        }
        rows.sort { $0.key.lexicographicallyPrecedes($1.key) }
        var raw = Data()
        for var row in rows {
            raw.append(contentsOf: Array("\(row.mode) ".utf8) + row.name + [0])
            withUnsafeBytes(of: &row.id.id) { raw.append(contentsOf: $0.prefix(20)) }
        }
        var id = git_oid()
        _ = try raw.withUnsafeBytes { bytes in
            try GitError.call { git_odb_write(&id, odb, bytes.baseAddress, raw.count, GIT_OBJECT_TREE) }
        }
        return id
    }

    /// The remote this clone syncs with, as the app picks it.
    static func remoteInfo(of root: URL) throws -> RemoteInfo {
        let repository = try #require(try GitRepository.open(root))
        return try #require(try repository.remoteInfo())
    }

    /// Fetches `root`'s remote with a context that refuses network use.
    static func fetch(in root: URL) throws {
        let repository = try #require(try GitRepository.open(root))
        let remote = try #require(try repository.remoteInfo())
        try repository.fetch(remote, context: TransportContext(client: RefusingClient()))
    }

    /// Fetches and integrates `root`'s remote.
    static func pull(in root: URL) throws -> IntegrateResult {
        try fetch(in: root)
        let repository = try #require(try GitRepository.open(root))
        return try repository.integrate(try #require(try repository.remoteInfo()), identity: author, date: date)
    }

    static func read(_ relative: String, in root: URL) throws -> String {
        String(decoding: try Data(contentsOf: root.appendingPathComponent(relative)), as: UTF8.self)
    }
}
