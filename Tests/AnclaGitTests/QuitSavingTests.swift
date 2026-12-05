@testable import AnclaGit
import Foundation
import Testing

/// Counts the transport contexts asked for; each carries `cancellation`.
private final class CountingContexts: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0
    let cancellation: CancellationFlag

    init(cancellation: CancellationFlag = CancellationFlag()) {
        self.cancellation = cancellation
    }

    var calls: Int { lock.withLock { count } }

    func next() throws -> TransportContext {
        lock.withLock { count += 1 }
        return TransportContext(client: RefusingClient(), cancellation: cancellation)
    }
}

@Suite struct QuitSavingTests {
    private func quit(
        _ root: URL, identity: GitIdentity? = Fixture.author, contexts: CountingContexts = CountingContexts()
    ) throws -> QuitSave {
        let repository = try #require(try GitRepository.open(root))
        return try SyncEngine.saveBeforeQuit(identity: identity, in: repository, context: { try contexts.next() })
    }

    @Test func commitsAndPushes() throws {
        let pair = try Fixture.remotePair()
        try Fixture.write("Lorem notes, mine.\n", "alpha.md", in: pair.a)
        let contexts = CountingContexts()
        let result = try quit(pair.a, contexts: contexts)

        guard case .saved(let committed?, let pushed) = result else {
            Issue.record("Expected a commit, got \(result)")
            return
        }
        #expect(pushed)
        #expect(contexts.calls == 1)
        #expect(try Fixture.headCommit(in: pair.remote) == committed.hex)
        let info = try Fixture.commitInfo(committed.hex, in: pair.a)
        #expect(info.message == "Update alpha.md")
    }

    @Test func neverFetchesOrMerges() throws {
        let pair = try Fixture.remotePair()
        try Fixture.write("Ipsum notes, theirs.\n", "beta.md", in: pair.b)
        try Fixture.commitAndPush(in: pair.b)
        let theirs = try Fixture.headCommit(in: pair.b)
        try Fixture.write("Lorem notes, mine.\n", "alpha.md", in: pair.a)
        let contexts = CountingContexts()
        let result = try quit(pair.a, contexts: contexts)

        guard case .saved(let committed?, let pushed) = result else {
            Issue.record("Expected a commit, got \(result)")
            return
        }
        #expect(!pushed)
        #expect(contexts.calls == 1)
        #expect(try Fixture.headCommit(in: pair.remote) == theirs)
        let info = try Fixture.commitInfo(committed.hex, in: pair.a)
        #expect(info.parents.count == 1)
        #expect(try Fixture.read("beta.md", in: pair.a) == "Ipsum notes.\n")
        let repository = try #require(try GitRepository.open(pair.a))
        let status = try repository.status()
        #expect(status.state == .clean)
        #expect(status.behind == 0)
        #expect(status.ahead == 1)
    }

    @Test func pushesEarlierCommitsWithNothingToCommit() throws {
        let pair = try Fixture.remotePair()
        try Fixture.write("Lorem notes, mine.\n", "alpha.md", in: pair.a)
        let commit = try Fixture.commitAll(in: pair.a)
        let result = try quit(pair.a)
        #expect(result == .saved(committed: nil, pushed: true))
        #expect(try Fixture.headCommit(in: pair.remote) == commit)
    }

    @Test func nothingToDoAsksForNoConnection() throws {
        let pair = try Fixture.remotePair()
        let contexts = CountingContexts()
        let result = try quit(pair.a, contexts: contexts)
        #expect(result == .saved(committed: nil, pushed: false))
        #expect(contexts.calls == 0)
    }

    @Test func aMergeInProgressIsLeftAlone() throws {
        let pair = try Fixture.remotePair()
        try Fixture.write("Lorem notes, theirs.\n", "alpha.md", in: pair.b)
        try Fixture.commitAndPush(in: pair.b)
        try Fixture.write("Lorem notes, mine.\n", "alpha.md", in: pair.a)
        let repository = try #require(try GitRepository.open(pair.a))
        let request = SyncRequest(commitMessage: "Update alpha.md", identity: Fixture.author, push: true)
        _ = try SyncEngine.run(request, in: repository, context: { TransportContext(client: RefusingClient()) })
        let head = try Fixture.headCommit(in: pair.a)

        // Resolved but not concluded: a quit still does not conclude it.
        try Fixture.write("Lorem notes, both.\n", "alpha.md", in: pair.a)
        try repository.markResolved(path: "alpha.md")
        let contexts = CountingContexts()
        let result = try quit(pair.a, contexts: contexts)
        #expect(result == .skipped(.merging))
        #expect(contexts.calls == 0)
        #expect(try Fixture.headCommit(in: pair.a) == head)
    }

    @Test func noIdentityCommitsNothing() throws {
        let pair = try Fixture.remotePair()
        let before = try Fixture.headCommit(in: pair.a)
        try Fixture.write("Lorem notes, mine.\n", "alpha.md", in: pair.a)
        let contexts = CountingContexts()
        let result = try quit(pair.a, identity: nil, contexts: contexts)
        #expect(result == .skipped(.identityMissing))
        #expect(contexts.calls == 0)
        #expect(try Fixture.headCommit(in: pair.a) == before)
    }

    @Test func theAppsConflictMarkersCommitNothing() throws {
        let pair = try Fixture.remotePair()
        let before = try Fixture.headCommit(in: pair.a)
        try Fixture.write("<<<<<<< mine\nA\n=======\nB\n>>>>>>> origin\n", "alpha.md", in: pair.a)
        let contexts = CountingContexts()
        let result = try quit(pair.a, contexts: contexts)
        #expect(result == .skipped(.conflictMarkers(["alpha.md"])))
        #expect(contexts.calls == 0)
        #expect(try Fixture.headCommit(in: pair.a) == before)
    }

    @Test func aCancelledPushKeepsTheCommit() throws {
        let pair = try Fixture.remotePair()
        let before = try Fixture.headCommit(in: pair.remote)
        try Fixture.write("Lorem notes, mine.\n", "alpha.md", in: pair.a)
        let flag = CancellationFlag()
        flag.cancel()
        let result = try quit(pair.a, contexts: CountingContexts(cancellation: flag))
        guard case .saved(let committed?, let pushed) = result else {
            Issue.record("Expected a commit, got \(result)")
            return
        }
        #expect(!pushed)
        #expect(try Fixture.headCommit(in: pair.a) == committed.hex)
        #expect(try Fixture.headCommit(in: pair.remote) == before)
    }

    @Test func anUnreachableRemoteKeepsTheCommit() throws {
        let pair = try Fixture.remotePair()
        try Fixture.write("Lorem notes, mine.\n", "alpha.md", in: pair.a)
        try FileManager.default.moveItem(at: pair.remote, to: pair.scratch.path("moved.git"))
        let result = try quit(pair.a)
        guard case .saved(_?, let pushed) = result else {
            Issue.record("Expected a commit, got \(result)")
            return
        }
        #expect(!pushed)
        let repository = try #require(try GitRepository.open(pair.a))
        let status = try repository.status()
        #expect(status.ahead == 1)
        #expect(status.changes.isEmpty)
    }

    @Test func withoutARemoteOnlyCommits() throws {
        let scratch = try Scratch()
        try Fixture.initRepository(at: scratch.url)
        try Fixture.write("Lorem notes.\n", "alpha.md", in: scratch.url)
        let contexts = CountingContexts()
        let result = try quit(scratch.url, contexts: contexts)
        guard case .saved(_?, let pushed) = result else {
            Issue.record("Expected a commit, got \(result)")
            return
        }
        #expect(!pushed)
        #expect(contexts.calls == 0)
    }
}
