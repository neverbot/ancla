@testable import AnclaGit
import CLibgit2
import Foundation
import Testing

/// A working repository whose `origin` is an empty bare repository, in a folder removed with the value.
struct EmptyRemote {
    let scratch: Scratch
    var local: URL { scratch.path("local") }
    var remote: URL { scratch.path("remote.git") }
}

extension Fixture {
    /// A repository on `main`, with one commit unless `committed` is false, and an `origin` pointing at an empty
    /// bare repository, fetched with `fetchspec` when given.
    static func emptyRemote(committed: Bool = true, fetchspec: String? = nil) throws -> EmptyRemote {
        let made = EmptyRemote(scratch: try Scratch())
        try initRepository(at: made.local)
        try initRepository(at: made.remote, bare: true)
        if committed {
            try write("Lorem notes.\n", "alpha.md", in: made.local)
            try commitAll(in: made.local)
        }
        try withRepository(made.local) { repo in
            var handle: OpaquePointer?
            if let fetchspec {
                try GitError.call { git_remote_create_with_fetchspec(&handle, repo, "origin", made.remote.path, fetchspec) }
            } else {
                try GitError.call { git_remote_create(&handle, repo, "origin", made.remote.path) }
            }
            git_remote_free(handle)
        }
        return made
    }

    /// The hexadecimal id `name` points at in the repository at `root`, or nil when it does not exist.
    static func reference(_ name: String, in root: URL) throws -> String? {
        try withRepository(root) { repo in
            var id = git_oid()
            guard git_reference_name_to_id(&id, repo, name) == 0 else {
                git_error_clear()
                return nil
            }
            return hex(id)
        }
    }
}

@Suite struct PushingTests {
    @Test func firstPushSetsTheUpstream() throws {
        let made = try Fixture.emptyRemote()
        let (local, remote) = (made.local, made.remote)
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

    @Test(arguments: ["non-fast-forward", "fetch first", "stale info", " fetch first\n"])
    func remoteRefusalsThatAFetchResolves(reason: String) {
        #expect(GitRepository.pushRejection(reason).kind == .nonFastForward)
    }

    @Test(arguments: ["rejected", "rejected: file too large", "pre-receive hook declined", "non-fast-forward, and declined by hook"])
    func otherRemoteRefusalsAreNotRetried(reason: String) {
        #expect(GitRepository.pushRejection(reason).kind == .other(GIT_ERROR.rawValue))
    }

    @Test func otherRemoteRefusalsKeepTheirReasonRedacted() {
        let error = GitRepository.pushRejection("rejected: see https://writer:test-token-1@example.invalid/notes")
        #expect(error.kind == .other(GIT_ERROR.rawValue))
        let leaked = error.message.contains("test-token-1")
        #expect(!leaked)
        #expect(error.message.hasPrefix("The remote refused the update: rejected: see https://"))
    }

    @Test func aRefusalReportedByTheRemoteIsThrown() throws {
        let pair = try Fixture.remotePair()
        try Fixture.write("Lorem notes, mine.\n", "alpha.md", in: pair.a)
        try Fixture.commitAll(in: pair.a)
        let repository = try #require(try GitRepository.open(pair.a))
        repository.pushStatusForTesting = { _, _ in "fetch first" }
        let error = #expect(throws: GitError.self) {
            try repository.push(try #require(try repository.remoteInfo()), context: TransportContext(client: RefusingClient()))
        }
        #expect(error?.kind == .nonFastForward)
    }

    @Test func aDetachedHeadIsNotPushed() throws {
        let pair = try Fixture.remotePair()
        try Fixture.write("Lorem notes, mine.\n", "alpha.md", in: pair.a)
        try Fixture.commitAll(in: pair.a)
        try Fixture.withRepository(pair.a) { repo in
            try GitError.call { git_repository_detach_head(repo) }
        }
        let before = try Fixture.headCommit(in: pair.remote)
        let repository = try #require(try GitRepository.open(pair.a))
        let remote = RemoteInfo(name: "origin", url: .local(pair.remote.path), pushURL: .local(pair.remote.path), remoteBranch: "main", hasUpstream: true)
        let error = #expect(throws: GitError.self) {
            try repository.push(remote, context: TransportContext(client: RefusingClient()))
        }
        #expect(error?.kind == .other(GIT_EINVALID.rawValue))
        #expect(try Fixture.headCommit(in: pair.remote) == before)
    }

    @Test func anUnbornBranchIsNotPushed() throws {
        let made = try Fixture.emptyRemote(committed: false)
        let repository = try #require(try GitRepository.open(made.local))
        let error = #expect(throws: GitError.self) {
            try repository.push(try #require(try repository.remoteInfo()), context: TransportContext(client: RefusingClient()))
        }
        #expect(error?.kind == .unbornBranch)
        #expect(try Fixture.reference("refs/heads/main", in: made.remote) == nil)
    }

    @Test func anUpstreamTheSettingsCannotNameStillCountsAsPushed() throws {
        let made = try Fixture.emptyRemote(fetchspec: "+refs/heads/*:refs/mirror/*")
        let repository = try #require(try GitRepository.open(made.local))
        try repository.push(try #require(try repository.remoteInfo()), context: TransportContext(client: RefusingClient()))
        let head = try Fixture.headCommit(in: made.local)
        #expect(try Fixture.reference("refs/heads/main", in: made.remote) == head)
        #expect(try Fixture.reference("refs/remotes/origin/main", in: made.local) == head)
        let info = try #require(try repository.remoteInfo())
        let unpushed = try repository.hasUnpushedCommits(info)
        #expect(!unpushed)
    }
}
