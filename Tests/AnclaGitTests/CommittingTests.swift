@testable import AnclaGit
import CLibgit2
import Foundation
import Testing

@Suite struct CommittingTests {
    private let blob = UInt32(GIT_FILEMODE_BLOB.rawValue)

    /// A repository on `main` with `alpha.md` committed.
    private func committed() throws -> Scratch {
        let scratch = try Scratch()
        try Fixture.initRepository(at: scratch.url)
        try Fixture.write("Lorem notes.\n", "alpha.md", in: scratch.url)
        try Fixture.commitAll(in: scratch.url)
        return scratch
    }

    private func commit(_ scratch: Scratch, message: String = "Lorem commit") throws -> GitCommitID? {
        let repository = try #require(try GitRepository.open(scratch.url))
        return try repository.commitChanges(message: message, identity: Fixture.author, date: Fixture.date)
    }

    private func changes(_ scratch: Scratch) throws -> [GitChange] {
        let repository = try #require(try GitRepository.open(scratch.url))
        return try repository.status().changes
    }

    @Test func firstCommitCreatesTheBranch() throws {
        let scratch = try Scratch()
        try Fixture.initRepository(at: scratch.url)
        try Fixture.write("Lorem notes.\n", "alpha.md", in: scratch.url)
        let id = try #require(try commit(scratch, message: "Add alpha.md"))
        let head = try Fixture.headCommit(in: scratch.url)
        #expect(head == id.hex)
        let info = try Fixture.commitInfo(id.hex, in: scratch.url)
        #expect(info.parents == [])
        #expect(info.files == ["alpha.md": blob])
        #expect(info.contents["alpha.md"] == "Lorem notes.\n")
        #expect(info.message == "Add alpha.md")
        let repository = try #require(try GitRepository.open(scratch.url))
        #expect(repository.headBranch == "main")
        #expect(repository.isUnborn == false)
    }

    @Test func laterCommitHasThePreviousAsParent() throws {
        let scratch = try committed()
        let first = try Fixture.headCommit(in: scratch.url)
        try Fixture.write("Lorem notes, edited.\n", "alpha.md", in: scratch.url)
        try Fixture.write("Ipsum.\n", "notes/beta.md", in: scratch.url)
        let id = try #require(try commit(scratch))
        let info = try Fixture.commitInfo(id.hex, in: scratch.url)
        #expect(info.parents == [first])
        #expect(info.files == ["alpha.md": blob, "notes/beta.md": blob])
        #expect(info.contents["alpha.md"] == "Lorem notes, edited.\n")
        #expect(try changes(scratch) == [])
    }

    @Test func deletionIsCommitted() throws {
        let scratch = try committed()
        try Fixture.write("Ipsum.\n", "beta.md", in: scratch.url)
        try Fixture.commitAll(in: scratch.url)
        try FileManager.default.removeItem(at: scratch.path("alpha.md"))
        let id = try #require(try commit(scratch))
        let info = try Fixture.commitInfo(id.hex, in: scratch.url)
        #expect(info.files == ["beta.md": blob])
        #expect(try changes(scratch) == [])
    }

    @Test func renameIsCommitted() throws {
        let scratch = try committed()
        try FileManager.default.createDirectory(at: scratch.path("archive"), withIntermediateDirectories: true)
        try FileManager.default.moveItem(at: scratch.path("alpha.md"), to: scratch.path("archive/alpha.md"))
        let id = try #require(try commit(scratch))
        let info = try Fixture.commitInfo(id.hex, in: scratch.url)
        #expect(info.files == ["archive/alpha.md": blob])
        #expect(try changes(scratch) == [])
    }

    @Test func temporaryFilesStayOutOfTheCommit() throws {
        let scratch = try committed()
        try Fixture.write("Newer lorem.\n", ".alpha.md.5.tmp", in: scratch.url)
        try Fixture.write("Finder.\n", ".DS_Store", in: scratch.url)
        try Fixture.write("Ipsum.\n", "beta.md", in: scratch.url)
        let id = try #require(try commit(scratch))
        let info = try Fixture.commitInfo(id.hex, in: scratch.url)
        #expect(info.files == ["alpha.md": blob, "beta.md": blob])
        #expect(try changes(scratch) == [])
        let left = FileManager.default.fileExists(atPath: scratch.path(".alpha.md.5.tmp").path)
        #expect(left)
    }

    @Test func cleanFolderCommitsNothing() throws {
        let scratch = try committed()
        let head = try Fixture.headCommit(in: scratch.url)
        try Fixture.write("Newer lorem.\n", ".alpha.md.5.tmp", in: scratch.url)
        let id = try commit(scratch)
        #expect(id == nil)
        #expect(try Fixture.headCommit(in: scratch.url) == head)
    }

    @Test func unbornBranchWithOnlyTemporaryFilesCommitsNothing() throws {
        let scratch = try Scratch()
        try Fixture.initRepository(at: scratch.url)
        try Fixture.write("Newer lorem.\n", ".alpha.md.5.tmp", in: scratch.url)
        try Fixture.write("Finder.\n", ".DS_Store", in: scratch.url)
        let id = try commit(scratch)
        #expect(id == nil)
        let repository = try #require(try GitRepository.open(scratch.url))
        #expect(repository.isUnborn)
    }

    @Test func executableBitIsCommitted() throws {
        let scratch = try committed()
        try Fixture.write("#!/bin/sh\necho lorem\n", "tools/run.sh", in: scratch.url)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: scratch.path("tools/run.sh").path)
        let id = try #require(try commit(scratch))
        let info = try Fixture.commitInfo(id.hex, in: scratch.url)
        #expect(info.files["tools/run.sh"] == UInt32(GIT_FILEMODE_BLOB_EXECUTABLE.rawValue))
    }

    @Test func fileGoneBeforeStagingIsLeftOut() throws {
        let scratch = try committed()
        try Fixture.write("Ipsum.\n", "beta.md", in: scratch.url)
        try Fixture.write("Dolor.\n", "gamma.md", in: scratch.url)
        try Fixture.write("Lorem notes, edited.\n", "alpha.md", in: scratch.url)
        let repository = try #require(try GitRepository.open(scratch.url))
        let stale = try repository.status().changes
        try FileManager.default.removeItem(at: scratch.path("beta.md"))
        try FileManager.default.moveItem(at: scratch.path("gamma.md"), to: scratch.path("delta.md"))
        let id = try #require(try repository.commit(stale, message: "Lorem", identity: Fixture.author, date: Fixture.date))
        let info = try Fixture.commitInfo(id.hex, in: scratch.url)
        #expect(info.files == ["alpha.md": blob])
        #expect(try changes(scratch) == [GitChange(path: "delta.md", kind: .added)])
    }

    @Test func renamedFileGoneBeforeStagingIsADeletion() throws {
        let scratch = try committed()
        try Fixture.write("Ipsum.\n", "keep.md", in: scratch.url)
        try Fixture.commitAll(in: scratch.url)
        try FileManager.default.moveItem(at: scratch.path("alpha.md"), to: scratch.path("beta.md"))
        let repository = try #require(try GitRepository.open(scratch.url))
        let stale = try repository.status().changes
        try FileManager.default.removeItem(at: scratch.path("beta.md"))
        let id = try #require(try repository.commit(stale, message: "Lorem", identity: Fixture.author, date: Fixture.date))
        let info = try Fixture.commitInfo(id.hex, in: scratch.url)
        #expect(info.files == ["keep.md": blob])
        #expect(try changes(scratch) == [])
    }

    @Test func failedStagingLeavesTheIndexAsOnDisk() throws {
        let scratch = try committed()
        try Fixture.write("Ipsum.\n", "beta.md", in: scratch.url)
        let repository = try #require(try GitRepository.open(scratch.url))
        // `.git` is never a path the index can hold, so staging it fails after the reset.
        let bad = [GitChange(path: "beta.md", kind: .added), GitChange(path: ".git/config", kind: .added)]
        #expect(throws: GitError.self) {
            try repository.commit(bad, message: "Lorem", identity: Fixture.author, date: Fixture.date)
        }
        let entries = try repository.indexPaths()
        #expect(entries == ["alpha.md"])
        let id = try #require(try repository.commitChanges(message: "Lorem", identity: Fixture.author, date: Fixture.date))
        let info = try Fixture.commitInfo(id.hex, in: scratch.url)
        #expect(info.files == ["alpha.md": blob, "beta.md": blob])
    }

    @Test func authorAndCommitterAreTheIdentityGiven() throws {
        let scratch = try committed()
        try Fixture.write("Ipsum.\n", "beta.md", in: scratch.url)
        let repository = try #require(try GitRepository.open(scratch.url))
        let writer = GitIdentity(name: "Dolor Sit", email: "dolor@example.invalid")
        let date = Date(timeIntervalSince1970: 1_750_000_000)
        let id = try #require(try repository.commitChanges(message: "Lorem", identity: writer, date: date))
        let info = try Fixture.commitInfo(id.hex, in: scratch.url)
        #expect(info.author == writer)
        #expect(info.committer == writer)
        #expect(info.time == 1_750_000_000)
    }

    @Test func identityIsTrimmed() throws {
        let scratch = try committed()
        try Fixture.write("Ipsum.\n", "beta.md", in: scratch.url)
        let repository = try #require(try GitRepository.open(scratch.url))
        let writer = GitIdentity(name: " Dolor Sit ", email: " dolor@example.invalid")
        let id = try #require(try repository.commitChanges(message: "Lorem", identity: writer))
        let info = try Fixture.commitInfo(id.hex, in: scratch.url)
        #expect(info.author == GitIdentity(name: "Dolor Sit", email: "dolor@example.invalid"))
    }

    @Test func invalidIdentityIsRefused() throws {
        let scratch = try committed()
        let head = try Fixture.headCommit(in: scratch.url)
        try Fixture.write("Ipsum.\n", "beta.md", in: scratch.url)
        let repository = try #require(try GitRepository.open(scratch.url))
        #expect(throws: GitError.self) {
            try repository.commitChanges(message: "Lorem", identity: GitIdentity(name: "Dolor <x>", email: "dolor@example.invalid"))
        }
        #expect(try Fixture.headCommit(in: scratch.url) == head)
    }

    @Test func symbolicLinkIsCommittedAsALink() throws {
        let scratch = try committed()
        try FileManager.default.createSymbolicLink(atPath: scratch.path("link.md").path, withDestinationPath: "alpha.md")
        let id = try #require(try commit(scratch))
        let info = try Fixture.commitInfo(id.hex, in: scratch.url)
        #expect(info.files["link.md"] == UInt32(GIT_FILEMODE_LINK.rawValue))
        #expect(info.contents["link.md"] == "alpha.md")
    }

    // MARK: Stale index entries

    @Test func stagedRenameMovedAgainCommitsOnlyTheLastPath() throws {
        let scratch = try committed()
        try FileManager.default.moveItem(at: scratch.path("alpha.md"), to: scratch.path("beta.md"))
        try stage(remove: ["alpha.md"], add: ["beta.md"], in: scratch.url)
        try FileManager.default.moveItem(at: scratch.path("beta.md"), to: scratch.path("gamma.md"))
        let id = try #require(try commit(scratch))
        let info = try Fixture.commitInfo(id.hex, in: scratch.url)
        #expect(info.files == ["gamma.md": blob])
        #expect(try changes(scratch) == [])
    }

    @Test func stagedRenameThenDeletedCommitsTheDeletion() throws {
        let scratch = try committed()
        try Fixture.write("Ipsum.\n", "keep.md", in: scratch.url)
        try Fixture.commitAll(in: scratch.url)
        try FileManager.default.moveItem(at: scratch.path("alpha.md"), to: scratch.path("beta.md"))
        try stage(remove: ["alpha.md"], add: ["beta.md"], in: scratch.url)
        try FileManager.default.removeItem(at: scratch.path("beta.md"))
        let id = try #require(try commit(scratch))
        let info = try Fixture.commitInfo(id.hex, in: scratch.url)
        #expect(info.files == ["keep.md": blob])
        #expect(try changes(scratch) == [])
    }

    @Test func stagedThenDeletedFileStaysOut() throws {
        let scratch = try committed()
        try Fixture.write("Ipsum.\n", "beta.md", in: scratch.url)
        try stage(add: ["beta.md"], in: scratch.url)
        try FileManager.default.removeItem(at: scratch.path("beta.md"))
        try Fixture.write("Lorem notes, edited.\n", "alpha.md", in: scratch.url)
        let id = try #require(try commit(scratch))
        let info = try Fixture.commitInfo(id.hex, in: scratch.url)
        #expect(info.files == ["alpha.md": blob])
        #expect(try changes(scratch) == [])
    }

    @Test func stagedRenameToATemporaryFileCommitsTheDeletionOnly() throws {
        let scratch = try committed()
        try Fixture.write("Ipsum.\n", "keep.md", in: scratch.url)
        try Fixture.commitAll(in: scratch.url)
        try FileManager.default.moveItem(at: scratch.path("alpha.md"), to: scratch.path(".x.md.5.tmp"))
        try stage(remove: ["alpha.md"], add: [".x.md.5.tmp"], in: scratch.url)
        let id = try #require(try commit(scratch))
        let info = try Fixture.commitInfo(id.hex, in: scratch.url)
        #expect(info.files == ["keep.md": blob])
        let left = FileManager.default.fileExists(atPath: scratch.path(".x.md.5.tmp").path)
        #expect(left)
    }

    @Test func stagedTemporaryFileStaysOut() throws {
        let scratch = try committed()
        try Fixture.write("Newer lorem.\n", ".alpha.md.5.tmp", in: scratch.url)
        try stage(add: [".alpha.md.5.tmp"], in: scratch.url)
        try Fixture.write("Ipsum.\n", "beta.md", in: scratch.url)
        let id = try #require(try commit(scratch))
        let info = try Fixture.commitInfo(id.hex, in: scratch.url)
        #expect(info.files == ["alpha.md": blob, "beta.md": blob])
    }

    // MARK: Merges

    @Test func mergeCommitHasBothParentsAndEndsTheMerge() throws {
        let scratch = try committed()
        let first = try Fixture.headCommit(in: scratch.url)
        try Fixture.write("Ipsum.\n", "beta.md", in: scratch.url)
        let theirs = try Fixture.commitAll(in: scratch.url)
        try Fixture.setReference("refs/heads/main", to: first, in: scratch.url)
        try Fixture.write(theirs + "\n", ".git/MERGE_HEAD", in: scratch.url)
        try Fixture.write("Merge lorem\n", ".git/MERGE_MSG", in: scratch.url)
        let repository = try #require(try GitRepository.open(scratch.url))
        #expect(repository.state == .merging)
        let id = try #require(try repository.commitChanges(message: CommitMessage.merge, identity: Fixture.author))
        let info = try Fixture.commitInfo(id.hex, in: scratch.url)
        #expect(info.parents == [first, theirs])
        #expect(info.files == ["alpha.md": blob, "beta.md": blob])
        #expect(info.message == "Merge changes from origin")
        #expect(repository.state == .clean)
        let mergeHead = FileManager.default.fileExists(atPath: scratch.path(".git/MERGE_HEAD").path)
        #expect(mergeHead == false)
    }

    @Test func mergeWithConflictsIsRefused() throws {
        let scratch = try committed()
        let head = try Fixture.headCommit(in: scratch.url)
        try Fixture.write("<<<<<<< ours\nA\n=======\nB\n>>>>>>> theirs\n", "alpha.md", in: scratch.url)
        try addConflict("alpha.md", in: scratch.url)
        try Fixture.write(head + "\n", ".git/MERGE_HEAD", in: scratch.url)
        let repository = try #require(try GitRepository.open(scratch.url))
        let error = #expect(throws: GitError.self) {
            try repository.commitChanges(message: CommitMessage.merge, identity: Fixture.author)
        }
        #expect(error?.kind == .mergeConflict)
        #expect(repository.state == .merging)
        #expect(try Fixture.headCommit(in: scratch.url) == head)
    }

    @Test func commitThroughTheWorker() async throws {
        let scratch = try committed()
        try Fixture.write("Ipsum.\n", "beta.md", in: scratch.url)
        let worker = GitWorker()
        let opened = try await worker.open(scratch.url)
        #expect(opened)
        let message = try await worker.withRepository { CommitMessage.describe(try $0.status().changes) }
        let id = try await worker.withRepository { try $0.commitChanges(message: message, identity: Fixture.author) }
        let committedID = try #require(id)
        let info = try Fixture.commitInfo(committedID.hex, in: scratch.url)
        #expect(info.message == "Add beta.md")
        await worker.close()
    }

    // MARK: Helpers built on the C API

    private func stage(remove: [String] = [], add: [String] = [], in root: URL) throws {
        try Fixture.withRepository(root) { repo in
            var index: OpaquePointer?
            try GitError.call { git_repository_index(&index, repo) }
            defer { git_index_free(index) }
            for path in remove { try GitError.call { git_index_remove_bypath(index, path) } }
            for path in add { try GitError.call { git_index_add_bypath(index, path) } }
            try GitError.call { git_index_write(index) }
        }
    }

    /// Replaces `path` in the index with three conflicting stages.
    private func addConflict(_ path: String, in root: URL) throws {
        try Fixture.withRepository(root) { repo in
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

extension GitRepository {
    /// The paths of the repository's cached in-memory index, as the next commit would see them.
    func indexPaths() throws -> [String] {
        var index: OpaquePointer?
        try GitError.call { git_repository_index(&index, pointer) }
        defer { git_index_free(index) }
        return (0..<git_index_entrycount(index)).compactMap { git_index_get_byindex(index, $0).map { String(cString: $0.pointee.path) } }
    }
}
