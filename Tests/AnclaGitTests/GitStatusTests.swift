@testable import AnclaGit
import CLibgit2
import Foundation
import Testing

@Suite struct GitStatusTests {
    /// A repository on `main` with `alpha.md` committed.
    private func committed() throws -> Scratch {
        let scratch = try Scratch()
        try Fixture.initRepository(at: scratch.url)
        try Fixture.write("Lorem notes.\n", "alpha.md", in: scratch.url)
        try Fixture.commitAll(in: scratch.url)
        return scratch
    }

    private func status(_ scratch: Scratch) throws -> GitStatus {
        let repository = try #require(try GitRepository.open(scratch.url))
        return try repository.status()
    }

    @Test func cleanAfterACommit() throws {
        let scratch = try committed()
        let status = try status(scratch)
        #expect(status.changes == [])
        #expect(status.conflicts == [])
        #expect(status.hasUncommittedChanges == false)
        #expect(status.branch == "main")
        #expect(status.isUnborn == false)
        #expect(status.state == .clean)
    }

    @Test func newNoteIsAdded() throws {
        let scratch = try committed()
        try Fixture.write("Ipsum notes.\n", "notes/beta.md", in: scratch.url)
        let status = try status(scratch)
        #expect(status.changes == [GitChange(path: "notes/beta.md", kind: .added)])
        #expect(status.hasUncommittedChanges)
    }

    @Test func editedNoteIsModified() throws {
        let scratch = try committed()
        try Fixture.write("Lorem notes, edited.\n", "alpha.md", in: scratch.url)
        let status = try status(scratch)
        #expect(status.changes == [GitChange(path: "alpha.md", kind: .modified)])
    }

    @Test func removedNoteIsDeleted() throws {
        let scratch = try committed()
        try FileManager.default.removeItem(at: scratch.path("alpha.md"))
        let status = try status(scratch)
        #expect(status.changes == [GitChange(path: "alpha.md", kind: .deleted)])
    }

    @Test func movedNoteIsRenamed() throws {
        let scratch = try committed()
        try FileManager.default.createDirectory(at: scratch.path("archive"), withIntermediateDirectories: true)
        try FileManager.default.moveItem(at: scratch.path("alpha.md"), to: scratch.path("archive/alpha.md"))
        let status = try status(scratch)
        #expect(status.changes == [GitChange(path: "archive/alpha.md", kind: .renamed(from: "alpha.md"))])
    }

    @Test func stagedThenEditedNoteIsStillAdded() throws {
        let scratch = try committed()
        try Fixture.write("Ipsum notes.\n", "beta.md", in: scratch.url)
        try stage("beta.md", in: scratch.url)
        try Fixture.write("Ipsum notes, edited.\n", "beta.md", in: scratch.url)
        let status = try status(scratch)
        #expect(status.changes == [GitChange(path: "beta.md", kind: .added)])
    }

    @Test func stagedThenRemovedNoteIsNoChange() throws {
        let scratch = try committed()
        try Fixture.write("Ipsum notes.\n", "beta.md", in: scratch.url)
        try stage("beta.md", in: scratch.url)
        try FileManager.default.removeItem(at: scratch.path("beta.md"))
        let status = try status(scratch)
        #expect(status.changes == [])
    }

    @Test func changesAreSortedByPath() throws {
        let scratch = try committed()
        try Fixture.write("Ipsum.\n", "zeta.md", in: scratch.url)
        try Fixture.write("Ipsum.\n", "Beta.md", in: scratch.url)
        try Fixture.write("Ipsum.\n", "beta/gamma.md", in: scratch.url)
        try Fixture.write("Lorem notes, edited.\n", "alpha.md", in: scratch.url)
        let paths = try status(scratch).changes.map(\.path)
        #expect(paths == ["Beta.md", "alpha.md", "beta/gamma.md", "zeta.md"])
    }

    @Test func editorTemporaryFilesAreLeftOut() throws {
        let scratch = try committed()
        try Fixture.write("Newer lorem.\n", ".alpha.md.77.tmp", in: scratch.url)
        try Fixture.write("Finder.\n", ".DS_Store", in: scratch.url)
        try Fixture.write("Finder.\n", "notes/.DS_Store", in: scratch.url)
        let status = try status(scratch)
        #expect(status.changes == [])
        #expect(status.hasUncommittedChanges == false)
    }

    @Test func ignoredPathsAreLeftOut() throws {
        let scratch = try committed()
        try Fixture.write("private/\n*.log\n", ".gitignore", in: scratch.url)
        try Fixture.commitAll(in: scratch.url)
        try Fixture.write("Lorem.\n", "private/secret.md", in: scratch.url)
        try Fixture.write("Lorem.\n", "build.log", in: scratch.url)
        let status = try status(scratch)
        #expect(status.changes == [])
    }

    @Test func unbornRepositoryWithOneFile() throws {
        let scratch = try Scratch()
        try Fixture.initRepository(at: scratch.url)
        try Fixture.write("Lorem notes.\n", "alpha.md", in: scratch.url)
        let status = try status(scratch)
        #expect(status.isUnborn)
        #expect(status.branch == "main")
        #expect(status.changes == [GitChange(path: "alpha.md", kind: .added)])
        #expect(status.ahead == 0)
        #expect(status.behind == 0)
        #expect(status.upstream == nil)
    }

    @Test func detachedHeadHasNoBranch() throws {
        let scratch = try committed()
        try Fixture.write("Ipsum.\n", "beta.md", in: scratch.url)
        let commit = try Fixture.commitAll(in: scratch.url, message: "Ipsum lorem")
        try Fixture.write(commit + "\n", ".git/HEAD", in: scratch.url)
        let status = try status(scratch)
        #expect(status.branch == nil)
        #expect(status.isUnborn == false)
        #expect(status.ahead == 0)
    }

    @Test func conflictsAreListedApartFromChanges() throws {
        let scratch = try committed()
        try Fixture.write("<<<<<<< ours\nA\n=======\nB\n>>>>>>> theirs\n", "alpha.md", in: scratch.url)
        try Fixture.write("Ipsum.\n", "beta.md", in: scratch.url)
        try addConflict("alpha.md", in: scratch.url)
        try Fixture.write(try lastCommit(in: scratch.url) + "\n", ".git/MERGE_HEAD", in: scratch.url)
        let status = try status(scratch)
        #expect(status.conflicts == ["alpha.md"])
        #expect(status.changes == [GitChange(path: "beta.md", kind: .added)])
        #expect(status.state == .merging)
        #expect(status.hasUncommittedChanges)
    }

    @Test func noRemoteMeansNothingAhead() throws {
        let scratch = try committed()
        try Fixture.write("Ipsum.\n", "beta.md", in: scratch.url)
        try Fixture.commitAll(in: scratch.url)
        let status = try status(scratch)
        #expect(status.upstream == nil)
        #expect(status.ahead == 0)
        #expect(status.behind == 0)
    }

    @Test func branchNeverPushedCountsItsCommits() throws {
        let scratch = try committed()
        try Fixture.write("Ipsum.\n", "beta.md", in: scratch.url)
        try Fixture.commitAll(in: scratch.url)
        try addRemote(in: scratch.url)
        let status = try status(scratch)
        #expect(status.upstream == nil)
        #expect(status.ahead == 2)
        #expect(status.behind == 0)
    }

    @Test func branchNeverPushedCountsOnlyCommitsTheRemoteLacks() throws {
        let scratch = try committed()
        let first = try lastCommit(in: scratch.url)
        try Fixture.write("Ipsum.\n", "beta.md", in: scratch.url)
        try Fixture.commitAll(in: scratch.url)
        try addRemote(in: scratch.url)
        try setReference("refs/remotes/origin/other", to: first, in: scratch.url)
        let status = try status(scratch)
        #expect(status.upstream == nil)
        #expect(status.ahead == 1)
    }

    @Test func aheadOfUpstream() throws {
        let scratch = try committed()
        let first = try lastCommit(in: scratch.url)
        try addRemote(in: scratch.url)
        try setReference("refs/remotes/origin/main", to: first, in: scratch.url)
        try setUpstream(in: scratch.url)
        try Fixture.write("Ipsum.\n", "beta.md", in: scratch.url)
        try Fixture.commitAll(in: scratch.url)
        let status = try status(scratch)
        #expect(status.upstream == "origin/main")
        #expect(status.ahead == 1)
        #expect(status.behind == 0)
    }

    @Test func behindUpstream() throws {
        let scratch = try committed()
        let first = try lastCommit(in: scratch.url)
        try Fixture.write("Ipsum.\n", "beta.md", in: scratch.url)
        try Fixture.commitAll(in: scratch.url)
        try Fixture.write("Dolor.\n", "gamma.md", in: scratch.url)
        let third = try Fixture.commitAll(in: scratch.url)
        try addRemote(in: scratch.url)
        try setReference("refs/remotes/origin/main", to: third, in: scratch.url)
        try setUpstream(in: scratch.url)
        try setReference("refs/heads/main", to: first, in: scratch.url)
        let status = try status(scratch)
        #expect(status.upstream == "origin/main")
        #expect(status.ahead == 0)
        #expect(status.behind == 2)
    }

    @Test func nestedRepositoryIsLeftOut() throws {
        let scratch = try committed()
        try Fixture.initRepository(at: scratch.path("ext"))
        try Fixture.write("Ipsum.\n", "ext/beta.md", in: scratch.url)
        try Fixture.write("Dolor.\n", "gamma.md", in: scratch.url)
        let status = try status(scratch)
        #expect(status.changes == [GitChange(path: "gamma.md", kind: .added)])
    }

    @Test(arguments: ["refs/heads/a..b", "bogus", "refs/heads/"])
    func malformedUpstreamCountsAsNone(merge: String) throws {
        let scratch = try committed()
        try addRemote(in: scratch.url)
        try withRepository(scratch.url) { repo in
            var config: OpaquePointer?
            try GitError.call { git_repository_config(&config, repo) }
            defer { git_config_free(config) }
            try GitError.call { git_config_set_string(config, "branch.main.remote", "origin") }
            try GitError.call { git_config_set_string(config, "branch.main.merge", merge) }
        }
        let status = try status(scratch)
        #expect(status.upstream == nil)
        #expect(status.ahead == 1)
        #expect(status.behind == 0)
    }

    @Test func statusThroughTheWorkerKeepsTheRepositoryOpen() async throws {
        let scratch = try committed()
        let worker = GitWorker()
        let root = scratch.url
        let opened = try await worker.open(root)
        #expect(opened)
        let first = try await worker.withRepository { ObjectIdentifier($0) }
        try Fixture.write("Ipsum.\n", "beta.md", in: root)
        let status = try await worker.withRepository { try $0.status() }
        let second = try await worker.withRepository { ObjectIdentifier($0) }
        #expect(first == second)
        #expect(status.changes == [GitChange(path: "beta.md", kind: .added)])
        await worker.close()
        await #expect(throws: GitError.self) {
            try await worker.withRepository { try $0.status() }
        }
    }

    @Test func workerWithoutARepository() async throws {
        let scratch = try Scratch()
        let worker = GitWorker()
        let opened = try await worker.open(scratch.url)
        #expect(opened == false)
        let error = await #expect(throws: GitError.self) {
            try await worker.withRepository { try $0.status() }
        }
        #expect(error?.kind == .notFound)
    }

    // MARK: Helpers built on the C API

    private func withRepository<T>(_ root: URL, _ body: (OpaquePointer?) throws -> T) throws -> T {
        var repo: OpaquePointer?
        try GitError.call { git_repository_open(&repo, root.path) }
        defer { git_repository_free(repo) }
        return try body(repo)
    }

    private func stage(_ path: String, in root: URL) throws {
        try withRepository(root) { repo in
            var index: OpaquePointer?
            try GitError.call { git_repository_index(&index, repo) }
            defer { git_index_free(index) }
            try GitError.call { git_index_add_bypath(index, path) }
            try GitError.call { git_index_write(index) }
        }
    }

    private func lastCommit(in root: URL) throws -> String {
        try withRepository(root) { repo in
            var id = git_oid()
            try GitError.call { git_reference_name_to_id(&id, repo, "HEAD") }
            return Fixture.hex(id)
        }
    }

    private func addRemote(in root: URL) throws {
        try withRepository(root) { repo in
            var remote: OpaquePointer?
            try GitError.call { git_remote_create(&remote, repo, "origin", "https://example.invalid/lorem.git") }
            git_remote_free(remote)
        }
    }

    private func setReference(_ name: String, to hex: String, in root: URL) throws {
        try withRepository(root) { repo in
            var id = git_oid()
            try GitError.call { git_oid_fromstr(&id, hex) }
            var reference: OpaquePointer?
            try GitError.call { git_reference_create(&reference, repo, name, &id, 1, nil) }
            git_reference_free(reference)
        }
    }

    private func setUpstream(in root: URL) throws {
        try withRepository(root) { repo in
            var branch: OpaquePointer?
            try GitError.call { git_branch_lookup(&branch, repo, "main", GIT_BRANCH_LOCAL) }
            defer { git_reference_free(branch) }
            try GitError.call { git_branch_set_upstream(branch, "origin/main") }
        }
    }

    /// Replaces `path` in the index with three conflicting stages.
    private func addConflict(_ path: String, in root: URL) throws {
        try withRepository(root) { repo in
            func blob(_ text: String) throws -> git_oid {
                let bytes = Array(text.utf8)
                var id = git_oid()
                try GitError.call { git_blob_create_from_buffer(&id, repo, bytes, bytes.count) }
                return id
            }
            let base = try blob("Base.\n"), ours = try blob("A\n"), theirs = try blob("B\n")
            var index: OpaquePointer?
            try GitError.call { git_repository_index(&index, repo) }
            defer { git_index_free(index) }
            try path.withCString { name in
                func entry(_ id: git_oid) -> git_index_entry {
                    var entry = git_index_entry()
                    entry.mode = UInt32(GIT_FILEMODE_BLOB.rawValue)
                    entry.id = id
                    entry.path = name
                    return entry
                }
                var ancestorEntry = entry(base), ourEntry = entry(ours), theirEntry = entry(theirs)
                try GitError.call { git_index_conflict_add(index, &ancestorEntry, &ourEntry, &theirEntry) }
            }
            try GitError.call { git_index_write(index) }
        }
    }
}
