@testable import AnclaGit
import CLibgit2
import Foundation
import Testing

@Suite struct PushingTests {
    /// A repository with one commit on `main` and an `origin` pointing at an empty bare repository.
    private func newRepositoryWithEmptyRemote() throws -> (scratch: Scratch, local: URL, remote: URL) {
        let scratch = try Scratch()
        let local = scratch.path("local")
        let remote = scratch.path("remote.git")
        try Fixture.initRepository(at: local)
        try Fixture.initRepository(at: remote, bare: true)
        try Fixture.write("Lorem notes.\n", "alpha.md", in: local)
        try Fixture.commitAll(in: local)
        try Fixture.withRepository(local) { repo in
            var handle: OpaquePointer?
            try GitError.call { git_remote_create(&handle, repo, "origin", remote.path) }
            git_remote_free(handle)
        }
        return (scratch, local, remote)
    }

    @Test func firstPushSetsTheUpstream() throws {
        let (scratch, local, remote) = try newRepositoryWithEmptyRemote()
        defer { withExtendedLifetime(scratch) {} }
        let repository = try #require(try GitRepository.open(local))
        let info = try #require(try repository.remoteInfo())
        #expect(!info.hasUpstream)
        let client = RefusingClient()
        try repository.push(info, context: TransportContext(client: client))

        let status = try repository.status()
        #expect(status.upstream == "origin/main")
        #expect(status.ahead == 0)
        #expect(status.behind == 0)
        #expect(client.calls == 0)
        let remoteMain = try Fixture.withRepository(remote) { repo -> String in
            var id = git_oid()
            try GitError.call { git_reference_name_to_id(&id, repo, "refs/heads/main") }
            return Fixture.hex(id)
        }
        #expect(try remoteMain == Fixture.headCommit(in: local))
        let after = try #require(try repository.remoteInfo())
        #expect(after.hasUpstream)
    }

    @Test func pushSendsNewCommits() throws {
        let pair = try Fixture.remotePair()
        try Fixture.write("Lorem notes, second draft.\n", "alpha.md", in: pair.a)
        let commit = try Fixture.commitAll(in: pair.a)
        let repository = try #require(try GitRepository.open(pair.a))
        try repository.push(try #require(try repository.remoteInfo()), context: TransportContext(client: RefusingClient()))
        #expect(try Fixture.headCommit(in: pair.remote) == commit)
        let ahead = try repository.status().ahead
        #expect(ahead == 0)
    }

    @Test func pushRefusesWhenTheRemoteMoved() throws {
        let pair = try Fixture.remotePair()
        try Fixture.write("Ipsum notes, theirs.\n", "beta.md", in: pair.b)
        try Fixture.commitAndPush(in: pair.b)
        let theirs = try Fixture.headCommit(in: pair.b)
        try Fixture.write("Lorem notes, mine.\n", "alpha.md", in: pair.a)
        try Fixture.commitAll(in: pair.a)

        let repository = try #require(try GitRepository.open(pair.a))
        let error = #expect(throws: GitError.self) {
            try repository.push(try #require(try repository.remoteInfo()), context: TransportContext(client: RefusingClient()))
        }
        #expect(error?.kind == .nonFastForward)
        #expect(try Fixture.headCommit(in: pair.remote) == theirs)
    }

    @Test func pushRefusesAnSSHPushAddressBeforeConnecting() throws {
        let pair = try Fixture.remotePair()
        try Fixture.write("Lorem notes, mine.\n", "alpha.md", in: pair.a)
        try Fixture.commitAll(in: pair.a)
        try Fixture.withRepository(pair.a) { repo in
            try GitError.call { git_remote_set_pushurl(repo, "origin", "git@github.com:example/notes.git") }
        }
        let before = try Fixture.headCommit(in: pair.remote)
        let repository = try #require(try GitRepository.open(pair.a))
        let client = RefusingClient()
        let error = #expect(throws: GitError.self) {
            try repository.push(try #require(try repository.remoteInfo()), context: TransportContext(client: client))
        }
        #expect(error?.kind == .unsupportedRemote)
        #expect(client.calls == 0)
        #expect(try Fixture.headCommit(in: pair.remote) == before)
    }

    @Test func pushRefusesWhileAnInterruptedUpdateWaits() throws {
        let pair = try Fixture.remotePair()
        try Fixture.write("Lorem notes, mine.\n", "alpha.md", in: pair.a)
        try Fixture.commitAll(in: pair.a)
        try Fixture.write("unreadable\n", ".git/ancla-integrating", in: pair.a)
        let before = try Fixture.headCommit(in: pair.remote)
        let repository = try #require(try GitRepository.open(pair.a))
        let error = #expect(throws: GitError.self) {
            try repository.push(try #require(try repository.remoteInfo()), context: TransportContext(client: RefusingClient()))
        }
        #expect(error?.kind == .locked)
        #expect(try Fixture.headCommit(in: pair.remote) == before)
    }

    @Test func pushRefusesDuringAMerge() throws {
        let pair = try Fixture.remotePair()
        try Fixture.write("Lorem notes, mine.\n", "alpha.md", in: pair.a)
        try Fixture.commitAll(in: pair.a)
        try Fixture.write("Lorem notes, theirs.\n", "alpha.md", in: pair.b)
        try Fixture.commitAndPush(in: pair.b)
        let result = try Fixture.pull(in: pair.a)
        guard case .conflicts = result else {
            Issue.record("Expected conflicts, got \(result)")
            return
        }
        let before = try Fixture.headCommit(in: pair.remote)
        let repository = try #require(try GitRepository.open(pair.a))
        let error = #expect(throws: GitError.self) {
            try repository.push(try #require(try repository.remoteInfo()), context: TransportContext(client: RefusingClient()))
        }
        #expect(error?.kind == .mergeConflict)
        #expect(try Fixture.headCommit(in: pair.remote) == before)
    }

    @Test func cancelledBeforePushing() throws {
        let pair = try Fixture.remotePair()
        try Fixture.write("Lorem notes, mine.\n", "alpha.md", in: pair.a)
        try Fixture.commitAll(in: pair.a)
        let before = try Fixture.headCommit(in: pair.remote)
        let repository = try #require(try GitRepository.open(pair.a))
        let flag = CancellationFlag()
        flag.cancel()
        let error = #expect(throws: GitError.self) {
            try repository.push(try #require(try repository.remoteInfo()), context: TransportContext(client: RefusingClient(), cancellation: flag))
        }
        #expect(error?.kind == .cancelled)
        #expect(try Fixture.headCommit(in: pair.remote) == before)
    }

    @Test(arguments: ["non-fast-forward", "fetch first", "rejected", "stale info"])
    func remoteRefusalsThatAFetchResolves(reason: String) {
        #expect(GitRepository.pushRejection(reason).kind == .nonFastForward)
    }

    @Test func otherRemoteRefusalsKeepTheirReason() {
        let error = GitRepository.pushRejection("pre-receive hook declined")
        #expect(error.kind == .other(GIT_ERROR.rawValue))
        #expect(error.message == "The remote refused the update: pre-receive hook declined")
    }
}
