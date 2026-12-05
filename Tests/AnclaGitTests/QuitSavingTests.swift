@testable import AnclaGit
import Foundation
import Testing

/// Counts the transport contexts asked for; each carries the gate's cancellation.
private final class CountingContexts: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0
    let gate: QuitCommitGate
    var cancellation: CancellationFlag { gate.cancellation }

    /// Time runs out as the push asks for its connection, after the commit.
    let timesOutOnConnecting: Bool

    init(gate: QuitCommitGate = QuitCommitGate(), timesOutOnConnecting: Bool = false) {
        self.gate = gate
        self.timesOutOnConnecting = timesOutOnConnecting
    }

    var calls: Int { lock.withLock { count } }

    func next() throws -> TransportContext {
        lock.withLock { count += 1 }
        if timesOutOnConnecting { _ = gate.timeOut() }
        return TransportContext(client: RefusingClient(), cancellation: cancellation)
    }
}

@Suite struct QuitSavingTests {
    private func quit(
        _ root: URL, identity: GitIdentity? = Fixture.author, contexts: CountingContexts = CountingContexts()
    ) throws -> QuitSave {
        let repository = try #require(try GitRepository.open(root))
        return try SyncEngine.saveBeforeQuit(
            identity: identity, in: repository, gate: contexts.gate, context: { try contexts.next() })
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
        let result = try quit(pair.a, contexts: CountingContexts(timesOutOnConnecting: true))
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

    @Test func timeRunOutBeforeTheCommitCommitsNothing() throws {
        let pair = try Fixture.remotePair()
        let before = try Fixture.headCommit(in: pair.a)
        try Fixture.write("Lorem notes, mine.\n", "alpha.md", in: pair.a)
        let gate = QuitCommitGate()
        let replyNow = gate.timeOut()
        let contexts = CountingContexts(gate: gate)
        let result = try quit(pair.a, contexts: contexts)
        #expect(replyNow)
        #expect(result == .skipped(.timedOut))
        #expect(contexts.calls == 0)
        #expect(try Fixture.headCommit(in: pair.a) == before)
        let lock = pair.a.appendingPathComponent(".git/index.lock").path
        #expect(!FileManager.default.fileExists(atPath: lock))
        let repository = try #require(try GitRepository.open(pair.a))
        #expect(try repository.status().changes == [GitChange(path: "alpha.md", kind: .modified)])
    }

    @Test func timeRunningOutDuringTheCommitWaitsForIt() {
        let ended = Counter()
        let gate = QuitCommitGate { ended.add() }
        let mayCommit = gate.beginCommit()
        let replyNow = gate.timeOut()
        #expect(mayCommit)
        #expect(!replyNow)
        #expect(gate.cancellation.isCancelled)
        #expect(ended.value == 0)
        gate.endCommit()
        #expect(ended.value == 1)
    }

    @Test func timeRunningOutAfterTheCommitRepliesAtOnce() {
        let ended = Counter()
        let gate = QuitCommitGate { ended.add() }
        let mayCommit = gate.beginCommit()
        gate.endCommit()
        let replyNow = gate.timeOut()
        #expect(mayCommit)
        #expect(replyNow)
        #expect(ended.value == 0)
    }

    @Test func aCommitStartedAfterTimeRanOutIsRefused() {
        let gate = QuitCommitGate()
        _ = gate.timeOut()
        let mayCommit = gate.beginCommit()
        #expect(!mayCommit)
    }

    @Test func theSummaryNamesNoPath() {
        #expect(QuitSave.skipped(.conflictMarkers(["private/alpha.md"])).summary == "skipped: conflict markers in 1 file")
        #expect(QuitSave.saved(committed: GitCommitID(hex: "abc"), pushed: false).summary == "committed, not pushed")
        #expect(QuitSave.saved(committed: nil, pushed: true).summary == "nothing to commit, pushed")
        #expect(QuitSave.skipped(.timedOut).summary == "skipped: timed out")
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

private final class Counter: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0
    var value: Int { lock.withLock { count } }
    func add() { lock.withLock { count += 1 } }
}
