import AnclaGit
import CLibgit2
import Foundation
import Testing

@Suite struct GitLibraryTests {
    @Test func versionIsTheVendoredOne() {
        #expect(GitLibrary.version == "1.9.7")
    }

    @Test func featuresAreThreadsOnlyWithoutHTTPSOrSSH() {
        let features = GitLibrary.features
        #expect(features.contains(.threads))
        #expect(!features.contains(.https))
        #expect(!features.contains(.ssh))
    }

    /// Initialises a repository, writes a blob, a tree and a commit through the C API, and reads the commit back.
    @Test func commitsThroughTheCAPI() throws {
        try GitRuntime.start()
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("anclagit-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        var repo: OpaquePointer?
        try #require(git_repository_init(&repo, folder.path, 0) == 0)
        defer { git_repository_free(repo) }

        let text = Array("Lorem notes.\n".utf8)
        var blob = git_oid()
        #expect(git_blob_create_from_buffer(&blob, repo, text, text.count) == 0)
        var builder: OpaquePointer?
        try #require(git_treebuilder_new(&builder, repo, nil) == 0)
        #expect(git_treebuilder_insert(nil, builder, "alpha.md", &blob, GIT_FILEMODE_BLOB) == 0)
        var tree = git_oid()
        #expect(git_treebuilder_write(&tree, builder) == 0)
        git_treebuilder_free(builder)
        var treeObject: OpaquePointer?
        #expect(git_tree_lookup(&treeObject, repo, &tree) == 0)
        defer { git_tree_free(treeObject) }

        var signature: UnsafeMutablePointer<git_signature>?
        #expect(git_signature_new(&signature, "Test Writer", "writer@example.invalid", 1_700_000_000, 0) == 0)
        defer { git_signature_free(signature) }
        var commit = git_oid()
        let status = git_commit_create(&commit, repo, "HEAD", signature, signature, nil, "Add alpha.md", treeObject, 0, nil)
        #expect(status == 0)

        var head: OpaquePointer?
        #expect(git_repository_head(&head, repo) == 0)
        defer { git_reference_free(head) }
        let target = git_reference_target(head).pointee
        let same = git_oid_equal([target], [commit]) == 1
        #expect(same)
    }
}
