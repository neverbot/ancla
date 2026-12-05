@testable import AnclaGit
import CLibgit2
import Foundation
import Testing

@Suite struct GitRepositoryTests {
    @Test func plainFolderIsNotARepository() throws {
        let scratch = try Scratch()
        let repository = try GitRepository.open(scratch.url)
        #expect(repository == nil)
    }

    @Test func folderInsideARepositoryIsNotThatRepository() throws {
        let scratch = try Scratch()
        try Fixture.initRepository(at: scratch.url)
        let inner = scratch.path("inner")
        try FileManager.default.createDirectory(at: inner, withIntermediateDirectories: true)
        let repository = try GitRepository.open(inner)
        #expect(repository == nil)
    }

    @Test func newRepositoryIsUnbornOnMain() throws {
        let scratch = try Scratch()
        try Fixture.initRepository(at: scratch.url)
        let repository = try #require(try GitRepository.open(scratch.url))
        #expect(repository.isUnborn)
        #expect(repository.headBranch == "main")
        #expect(repository.state == .clean)
    }

    @Test func bareRepositoryIsRefused() throws {
        let scratch = try Scratch()
        try Fixture.initRepository(at: scratch.url, bare: true)
        let repository = try GitRepository.open(scratch.url)
        #expect(repository == nil)
    }

    @Test func symbolicLinksAreOffWhateverTheRepositorySays() throws {
        let scratch = try Scratch()
        try Fixture.initRepository(at: scratch.url)
        try Fixture.write("[core]\n\tsymlinks = true\n\thooksPath = hooks\n", ".git/config", in: scratch.url)
        let repository = try #require(try GitRepository.open(scratch.url))
        let symlinks = try repository.configBool("core.symlinks")
        let hooks = try repository.configString("core.hooksPath")
        let fsmonitor = try repository.configBool("core.fsmonitor")
        let protectHFS = try repository.configBool("core.protectHFS")
        let conflictStyle = try repository.configString("merge.conflictStyle")
        #expect(symlinks == false)
        #expect(hooks == "/dev/null")
        #expect(fsmonitor == false)
        #expect(protectHFS == true)
        #expect(conflictStyle == "merge")
    }

    @Test func overridesNeverReachTheRepositoryConfigFile() throws {
        let scratch = try Scratch()
        try Fixture.initRepository(at: scratch.url)
        let file = scratch.path(".git/config")
        let before = try Data(contentsOf: file)
        let repository = try GitRepository.open(scratch.url)
        #expect(repository != nil)
        let after = try Data(contentsOf: file)
        #expect(before == after)
    }

    @Test func configWritesStillReachTheRepositoryFile() throws {
        let scratch = try Scratch()
        try Fixture.initRepository(at: scratch.url)
        let repository = try #require(try GitRepository.open(scratch.url))
        var config: OpaquePointer?
        try GitError.check(git_repository_config(&config, repository.pointer))
        defer { git_config_free(config) }
        try GitError.check(git_config_set_string(config, "remote.origin.url", "https://example.invalid/notes.git"))
        let file = try String(contentsOf: scratch.path(".git/config"), encoding: .utf8)
        let written = file.contains("https://example.invalid/notes.git")
        let overrideLeaked = file.contains("hooksPath")
        #expect(written)
        #expect(overrideLeaked == false)
    }

    @Test func workTreeElsewhereIsRefused() throws {
        let scratch = try Scratch()
        let elsewhere = scratch.path("elsewhere")
        try FileManager.default.createDirectory(at: elsewhere, withIntermediateDirectories: true)
        let folder = scratch.path("folder")
        try Fixture.initRepository(at: folder)
        try Fixture.write("[core]\n\tworktree = \(elsewhere.path)\n", ".git/config", in: folder)
        let repository = try GitRepository.open(folder)
        #expect(repository == nil)
    }

    @Test func sharedGitFolderIsRefused() throws {
        let scratch = try Scratch()
        let other = scratch.path("other")
        try Fixture.initRepository(at: other)
        let folder = scratch.path("folder")
        try Fixture.initRepository(at: folder)
        try Fixture.write(other.appendingPathComponent(".git").path + "\n", ".git/commondir", in: folder)
        let repository = try GitRepository.open(folder)
        #expect(repository == nil)
    }

    @Test func folderThatLooksLikeAGitFolderIsNotOpenedAsOne() throws {
        let scratch = try Scratch()
        try Fixture.initRepository(at: scratch.url, bare: true)
        try Fixture.write("[core]\n\tbare = false\n", "config", in: scratch.url)
        try FileManager.default.createDirectory(at: scratch.path(".git"), withIntermediateDirectories: true)
        let repository = try GitRepository.open(scratch.url)
        #expect(repository == nil)
    }

    @Test func openingAFolderInsideALinkedPathStillWorks() throws {
        let scratch = try Scratch()
        let real = scratch.path("real")
        try Fixture.initRepository(at: real)
        let link = scratch.path("link")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: real)
        let repository = try GitRepository.open(link)
        #expect(repository != nil)
    }

    @Test func gitLinkIsRefused() throws {
        let scratch = try Scratch()
        let real = scratch.path("real")
        try Fixture.initRepository(at: real)
        let folder = scratch.path("folder")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: folder.appendingPathComponent(".git"), withDestinationURL: real.appendingPathComponent(".git"))
        let repository = try GitRepository.open(folder)
        #expect(repository == nil)
    }

    @Test func gitFilePointingElsewhereIsRefused() throws {
        let scratch = try Scratch()
        let real = scratch.path("real")
        try Fixture.initRepository(at: real)
        let folder = scratch.path("folder")
        try Fixture.write("gitdir: \(real.appendingPathComponent(".git").path)\n", ".git", in: folder)
        let repository = try GitRepository.open(folder)
        #expect(repository == nil)
    }

    @Test func detachedHeadHasNoBranch() throws {
        let scratch = try Scratch()
        try Fixture.initRepository(at: scratch.url)
        try Fixture.write("Lorem notes.\n", "alpha.md", in: scratch.url)
        let commit = try Self.commitAlpha(in: scratch.url)
        try Fixture.write(commit + "\n", ".git/HEAD", in: scratch.url)
        let repository = try #require(try GitRepository.open(scratch.url))
        #expect(repository.headBranch == nil)
        #expect(repository.isUnborn == false)
    }

    @Test func mergeInProgressIsReported() throws {
        let scratch = try Scratch()
        try Fixture.initRepository(at: scratch.url)
        let commit = try Self.commitAlpha(in: scratch.url)
        try Fixture.write(commit + "\n", ".git/MERGE_HEAD", in: scratch.url)
        let merging = try #require(try GitRepository.open(scratch.url))
        #expect(merging.state == .merging)
        try FileManager.default.removeItem(at: scratch.path(".git/MERGE_HEAD"))
        try FileManager.default.createDirectory(at: scratch.path(".git/rebase-merge"), withIntermediateDirectories: true)
        let rebasing = try #require(try GitRepository.open(scratch.url))
        #expect(rebasing.state == .other("rebase"))
    }

    /// Commits one file on `main` through the C API and returns the commit's hexadecimal id.
    static func commitAlpha(in root: URL) throws -> String {
        var repo: OpaquePointer?
        try GitError.check(git_repository_open(&repo, root.path))
        defer { git_repository_free(repo) }
        let text = Array("Lorem notes.\n".utf8)
        var blob = git_oid()
        try GitError.check(git_blob_create_from_buffer(&blob, repo, text, text.count))
        var builder: OpaquePointer?
        try GitError.check(git_treebuilder_new(&builder, repo, nil))
        defer { git_treebuilder_free(builder) }
        try GitError.check(git_treebuilder_insert(nil, builder, "alpha.md", &blob, GIT_FILEMODE_BLOB))
        var treeID = git_oid()
        try GitError.check(git_treebuilder_write(&treeID, builder))
        var tree: OpaquePointer?
        try GitError.check(git_tree_lookup(&tree, repo, &treeID))
        defer { git_tree_free(tree) }
        var signature: UnsafeMutablePointer<git_signature>?
        try GitError.check(git_signature_new(&signature, "Test Writer", "writer@example.invalid", 1_700_000_000, 0))
        defer { git_signature_free(signature) }
        var commit = git_oid()
        try GitError.check(git_commit_create(&commit, repo, "HEAD", signature, signature, nil, "Add alpha.md", tree, 0, nil))
        var hex = [CChar](repeating: 0, count: Int(GIT_OID_MAX_HEXSIZE) + 1)
        git_oid_tostr(&hex, hex.count, &commit)
        return String(decoding: hex.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
    }
}
