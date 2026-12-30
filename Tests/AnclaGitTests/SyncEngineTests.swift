@testable import AnclaGit
import CLibgit2
import Foundation
import Testing

/// Counts the transport contexts the engine asks for and runs a step before handing out a given one.
private final class ContextSource: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0
    private let before: [Int: () throws -> Void]

    init(before: [Int: () throws -> Void] = [:]) {
        self.before = before
    }

    var calls: Int { lock.withLock { count } }

    func next() throws -> TransportContext {
        let call = lock.withLock {
            count += 1
            return count
        }
        try before[call]?()
        return TransportContext(client: RefusingClient())
    }
}

/// The changes the engine reported as committed.
private final class CommitRecord: @unchecked Sendable {
    private let lock = NSLock()
    private var recorded: [GitChange] = []

    func add(_ changes: [GitChange]) { lock.withLock { recorded += changes } }
    var changes: [GitChange] { lock.withLock { recorded } }
}

@Suite struct SyncEngineTests {
    private func save(_ message: String? = "Update alpha.md", identity: GitIdentity? = Fixture.author, push: Bool = true) -> SyncRequest {
        SyncRequest(commitMessage: message, identity: identity, push: push)
    }

    private func run(
        _ request: SyncRequest, in root: URL, source: ContextSource = ContextSource(), prepare: (GitRepository) -> Void = { _ in }
    ) throws -> SyncReport {
        let repository = try #require(try GitRepository.open(root))
        prepare(repository)
        return try SyncEngine.run(request, in: repository, context: { try source.next() })
    }

    @Test func saveCommitsFetchesAndPushes() throws {
        let pair = try Fixture.remotePair()
        try Fixture.write("Lorem notes, mine.\n", "alpha.md", in: pair.a)
        let report = try run(save(), in: pair.a)

        let committed = try #require(report.committed)
        #expect(report.integrate == .upToDate)
        #expect(report.pushed)
        #expect(report.changed.isEmpty)
        #expect(try Fixture.headCommit(in: pair.a) == committed.hex)
        #expect(try Fixture.headCommit(in: pair.remote) == committed.hex)
        #expect(report.status.changes.isEmpty)
        #expect(report.status.ahead == 0)
        #expect(report.status.upstream == "origin/main")
        let info = try Fixture.commitInfo(committed.hex, in: pair.a)
        #expect(info.message == "Update alpha.md")
    }

    @Test func theCommitIsReportedEvenWhenTheFetchFails() throws {
        let pair = try Fixture.remotePair()
        try Fixture.write("Lorem notes, mine.\n", "alpha.md", in: pair.a)
        let recorded = CommitRecord()
        var request = save()
        request.onCommit = { recorded.add($0) }
        struct Unreachable: Error {}
        let source = ContextSource(before: [1: { throw Unreachable() }])
        #expect(throws: Unreachable.self) { try run(request, in: pair.a, source: source) }
        let paths = recorded.changes.map(\.path)
        #expect(paths == ["alpha.md"])
    }

    @Test func nothingIsReportedWithoutACommit() throws {
        let pair = try Fixture.remotePair()
        let recorded = CommitRecord()
        var request = save()
        request.onCommit = { recorded.add($0) }
        _ = try run(request, in: pair.a)
        #expect(recorded.changes.isEmpty)
    }

    @Test func remoteChangesAreBroughtInBeforePushing() throws {
        let pair = try Fixture.remotePair()
        try Fixture.write("Ipsum notes, theirs.\n", "beta.md", in: pair.b)
        try Fixture.commitAndPush(in: pair.b)
        try Fixture.write("Lorem notes, mine.\n", "alpha.md", in: pair.a)
        let report = try run(save(), in: pair.a)

        #expect(report.integrate == .merged(changed: ["beta.md"]))
        #expect(report.changed == ["beta.md"])
        #expect(report.pushed)
        let head = try Fixture.headCommit(in: pair.a)
        #expect(try Fixture.headCommit(in: pair.remote) == head)
        let parents = try Fixture.commitInfo(head, in: pair.a).parents.count
        #expect(parents == 2)
    }

    @Test func pushIsRetriedOnceWhenTheRemoteMovedMeanwhile() throws {
        let pair = try Fixture.remotePair()
        try Fixture.write("Lorem notes, mine.\n", "alpha.md", in: pair.a)
        // The second context is the push's: the other device pushes just before it.
        let source = ContextSource(before: [2: {
            try Fixture.write("Ipsum notes, theirs.\n", "beta.md", in: pair.b)
            try Fixture.commitAndPush(in: pair.b)
        }])
        let report = try run(save(), in: pair.a, source: source)

        #expect(source.calls == 4)
        #expect(report.integrate == .merged(changed: ["beta.md"]))
        #expect(report.changed == ["beta.md"])
        #expect(report.pushed)
        let head = try Fixture.headCommit(in: pair.a)
        #expect(try Fixture.headCommit(in: pair.remote) == head)
        let info = try Fixture.commitInfo(head, in: pair.a)
        #expect(info.parents.count == 2)
        #expect(info.message == "Merge changes from origin")
        #expect(try Fixture.read("beta.md", in: pair.a) == "Ipsum notes, theirs.\n")
        #expect(report.status.ahead == 0)
        #expect(report.status.behind == 0)
    }

    @Test func pathsChangedBeforeTheRetryAreKept() throws {
        let pair = try Fixture.remotePair()
        try Fixture.write("Ipsum notes, first.\n", "beta.md", in: pair.b)
        try Fixture.commitAndPush(in: pair.b)
        try Fixture.write("Lorem notes, mine.\n", "alpha.md", in: pair.a)
        let source = ContextSource(before: [2: {
            try Fixture.write("Dolor notes.\n", "gamma.md", in: pair.b)
            try Fixture.commitAndPush(in: pair.b)
        }])
        let report = try run(save(), in: pair.a, source: source)

        #expect(report.integrate == .merged(changed: ["gamma.md"]))
        #expect(report.changed == ["beta.md", "gamma.md"])
        #expect(report.pushed)
    }

    @Test func aSecondRejectionIsThrown() throws {
        let pair = try Fixture.remotePair()
        try Fixture.write("Lorem notes, mine.\n", "alpha.md", in: pair.a)
        let source = ContextSource(before: [
            2: {
                try Fixture.write("Ipsum notes, theirs.\n", "beta.md", in: pair.b)
                try Fixture.commitAndPush(in: pair.b)
            },
            4: {
                try Fixture.write("Dolor notes.\n", "gamma.md", in: pair.b)
                try Fixture.commitAndPush(in: pair.b)
            },
        ])
        let error = #expect(throws: GitError.self) {
            try run(save(), in: pair.a, source: source)
        }
        #expect(error?.kind == .nonFastForward)
        #expect(source.calls == 4)
        #expect(try Fixture.headCommit(in: pair.remote) == Fixture.headCommit(in: pair.b))
    }

    @Test func conflictsStopBeforePushing() throws {
        let pair = try Fixture.remotePair()
        try Fixture.write("Lorem notes, theirs.\n", "alpha.md", in: pair.b)
        try Fixture.commitAndPush(in: pair.b)
        let theirs = try Fixture.headCommit(in: pair.b)
        try Fixture.write("Lorem notes, mine.\n", "alpha.md", in: pair.a)
        let source = ContextSource()
        let report = try run(save(), in: pair.a, source: source)

        let committed = try #require(report.committed)
        guard case .conflicts(let paths, _) = report.integrate else {
            Issue.record("Expected conflicts, got \(String(describing: report.integrate))")
            return
        }
        #expect(paths == ["alpha.md"])
        #expect(!report.pushed)
        #expect(source.calls == 1)
        #expect(try Fixture.headCommit(in: pair.a) == committed.hex)
        #expect(try Fixture.headCommit(in: pair.remote) == theirs)
        #expect(report.status.state == .merging)
        #expect(report.status.conflicts == ["alpha.md"])
    }

    @Test func aMergeInProgressIsConcludedBySavingOnceResolved() throws {
        let pair = try Fixture.remotePair()
        try Fixture.write("Lorem notes, theirs.\n", "alpha.md", in: pair.b)
        try Fixture.commitAndPush(in: pair.b)
        try Fixture.write("Lorem notes, mine.\n", "alpha.md", in: pair.a)
        _ = try run(save(), in: pair.a)
        let mine = try Fixture.headCommit(in: pair.a)

        // Conflicts left: nothing is committed and the network is not used.
        let source = ContextSource()
        let waiting = try run(save(), in: pair.a, source: source)
        #expect(waiting.committed == nil)
        #expect(waiting.integrate == nil)
        #expect(!waiting.pushed)
        #expect(source.calls == 0)
        #expect(waiting.status.conflicts == ["alpha.md"])
        #expect(try Fixture.headCommit(in: pair.a) == mine)

        try Fixture.write("Lorem notes, both.\n", "alpha.md", in: pair.a)
        let repository = try #require(try GitRepository.open(pair.a))
        try repository.markResolved(path: "alpha.md")
        let report = try run(save(), in: pair.a)
        let committed = try #require(report.committed)
        let info = try Fixture.commitInfo(committed.hex, in: pair.a)
        #expect(info.parents.count == 2)
        #expect(info.message == "Merge changes from origin")
        #expect(report.integrate == .upToDate)
        #expect(report.pushed)
        #expect(try Fixture.headCommit(in: pair.remote) == committed.hex)
        #expect(report.status.state == .clean)
    }

    @Test func noRemoteCommitsOnly() throws {
        let scratch = try Scratch()
        try Fixture.initRepository(at: scratch.url)
        try Fixture.write("Lorem notes.\n", "alpha.md", in: scratch.url)
        let source = ContextSource()
        let report = try run(save(), in: scratch.url, source: source)
        let committed = try #require(report.committed)
        #expect(try Fixture.headCommit(in: scratch.url) == committed.hex)
        #expect(report.integrate == nil)
        #expect(!report.pushed)
        #expect(source.calls == 0)
        #expect(report.status.changes.isEmpty)
    }

    @Test func anSSHRemoteKeepsTheCommitAndThrows() throws {
        let scratch = try Scratch()
        try Fixture.initRepository(at: scratch.url)
        try Fixture.write("Lorem notes.\n", "alpha.md", in: scratch.url)
        try Fixture.withRepository(scratch.url) { repo in
            var remote: OpaquePointer?
            try GitError.call { git_remote_create(&remote, repo, "origin", "git@github.com:example/notes.git") }
            git_remote_free(remote)
        }
        let source = ContextSource()
        let error = #expect(throws: GitError.self) {
            try run(save(), in: scratch.url, source: source)
        }
        #expect(error?.kind == .unsupportedRemote)
        #expect(source.calls == 0)
        let repository = try #require(try GitRepository.open(scratch.url))
        let status = try repository.status()
        #expect(status.ahead == 1)
        #expect(status.changes.isEmpty)
    }

    @Test func missingIdentityCommitsNothing() throws {
        let pair = try Fixture.remotePair()
        let before = try Fixture.headCommit(in: pair.a)
        try Fixture.write("Lorem notes, mine.\n", "alpha.md", in: pair.a)
        let source = ContextSource()
        let error = #expect(throws: GitError.self) {
            try run(save(identity: nil), in: pair.a, source: source)
        }
        #expect(error?.kind == .identityMissing)
        #expect(source.calls == 0)
        #expect(try Fixture.headCommit(in: pair.a) == before)
    }

    @Test func nothingToCommitStillSyncs() throws {
        let pair = try Fixture.remotePair()
        try Fixture.write("Lorem notes, mine.\n", "alpha.md", in: pair.a)
        let commit = try Fixture.commitAll(in: pair.a)
        let report = try run(save(), in: pair.a)
        #expect(report.committed == nil)
        #expect(report.pushed)
        #expect(try Fixture.headCommit(in: pair.remote) == commit)
    }

    @Test func anUndoneMergeIsOnlyFetchedUntilASaveOrANewRemoteChange() throws {
        let pair = try Fixture.remotePair()
        try Fixture.write("Lorem notes, theirs.\n", "alpha.md", in: pair.b)
        try Fixture.commitAndPush(in: pair.b)
        try Fixture.write("Lorem notes, mine.\n", "alpha.md", in: pair.a)
        let first = try run(save(), in: pair.a)
        guard case .conflicts(_, let snapshot)? = first.integrate else {
            Issue.record("Expected conflicts, got \(String(describing: first.integrate))")
            return
        }
        let repository = try #require(try GitRepository.open(pair.a))
        try repository.undoMerge(snapshot)

        let held = SyncRequest(commitMessage: nil, identity: Fixture.author, push: false, holdingBack: snapshot.incomingCommit)
        let pulled = try run(held, in: pair.a)
        #expect(pulled.integrate == nil)
        #expect(pulled.status.state == .clean)
        #expect(pulled.status.behind == 1)
        #expect(try Fixture.read("alpha.md", in: pair.a) == "Lorem notes, mine.\n")

        // The remote moved on: the pull merges again.
        try Fixture.write("Dolor notes, theirs.\n", "gamma.md", in: pair.b)
        try Fixture.commitAndPush(in: pair.b)
        let moved = try run(held, in: pair.a)
        guard case .conflicts? = moved.integrate else {
            Issue.record("Expected conflicts, got \(String(describing: moved.integrate))")
            return
        }
    }

    @Test func aSaveMergesWhatAPullHoldsBack() throws {
        let pair = try Fixture.remotePair()
        try Fixture.write("Lorem notes, theirs.\n", "alpha.md", in: pair.b)
        try Fixture.commitAndPush(in: pair.b)
        try Fixture.write("Lorem notes, mine.\n", "alpha.md", in: pair.a)
        let first = try run(save(), in: pair.a)
        guard case .conflicts(_, let snapshot)? = first.integrate else {
            Issue.record("Expected conflicts, got \(String(describing: first.integrate))")
            return
        }
        let repository = try #require(try GitRepository.open(pair.a))
        try repository.undoMerge(snapshot)
        let again = try run(save(), in: pair.a)
        guard case .conflicts? = again.integrate else {
            Issue.record("Expected conflicts, got \(String(describing: again.integrate))")
            return
        }
    }

    @Test func theAppsConflictMarkersStopASaveBeforeTheNetwork() throws {
        let pair = try Fixture.remotePair()
        try Fixture.write("<<<<<<< mine\nA\n=======\nB\n>>>>>>> origin\n", "alpha.md", in: pair.a)
        let source = ContextSource()
        let error = #expect(throws: GitError.self) { try run(save(), in: pair.a, source: source) }
        #expect(error?.kind == .conflictMarkers(["alpha.md"]))
        #expect(source.calls == 0)
        let anyway = SyncRequest(commitMessage: "Update alpha.md", identity: Fixture.author, push: true, allowingConflictMarkers: true)
        let report = try run(anyway, in: pair.a)
        #expect(report.committed != nil)
        #expect(report.pushed)
    }

    @Test func pullBringsChangesWithoutPushing() throws {
        let pair = try Fixture.remotePair()
        try Fixture.write("Lorem notes, theirs.\n", "alpha.md", in: pair.b)
        try Fixture.commitAndPush(in: pair.b)
        try Fixture.write("Ipsum notes, mine.\n", "beta.md", in: pair.a)
        let report = try run(save(nil, push: false), in: pair.a)
        #expect(report.committed == nil)
        #expect(report.integrate == .fastForwarded(changed: ["alpha.md"]))
        #expect(report.changed == ["alpha.md"])
        #expect(!report.pushed)
        #expect(try Fixture.read("beta.md", in: pair.a) == "Ipsum notes, mine.\n")
        #expect(report.status.changes == [GitChange(path: "beta.md", kind: .modified)])
    }

    @Test func unpushedCommitsStayWhenNotPushing() throws {
        let pair = try Fixture.remotePair()
        let before = try Fixture.headCommit(in: pair.remote)
        try Fixture.write("Lorem notes, mine.\n", "alpha.md", in: pair.a)
        let report = try run(save(push: false), in: pair.a)
        #expect(report.committed != nil)
        #expect(!report.pushed)
        #expect(report.status.ahead == 1)
        #expect(try Fixture.headCommit(in: pair.remote) == before)
    }

    @Test func blockedLocalChangesAreReported() throws {
        let pair = try Fixture.remotePair()
        try Fixture.write("Lorem notes, theirs.\n", "alpha.md", in: pair.b)
        try Fixture.commitAndPush(in: pair.b)
        try Fixture.write("Lorem notes, mine.\n", "alpha.md", in: pair.a)
        let report = try run(save(nil), in: pair.a)
        #expect(report.integrate == .blockedByLocalChanges(["alpha.md"]))
        #expect(!report.pushed)
        #expect(try Fixture.read("alpha.md", in: pair.a) == "Lorem notes, mine.\n")
    }

    @Test func updatesLeftToTheUserAreReportedAndNothingIsPushed() throws {
        let pair = try Fixture.remotePair()
        var files = Fixture.initialFiles
        files["link"] = .link("alpha.md")
        try Fixture.commitTree(files, in: pair.remote)
        let theirs = try Fixture.headCommit(in: pair.remote)
        try Fixture.write("Ipsum notes, mine.\n", "beta.md", in: pair.a)
        let report = try run(save(), in: pair.a)
        #expect(report.committed != nil)
        #expect(report.integrate == .needsManualUpdate(["link"], .symbolicLink))
        #expect(!report.pushed)
        #expect(try Fixture.headCommit(in: pair.remote) == theirs)
    }

    @Test func anInterruptedUpdateIsDealtWithFirstAndAlone() throws {
        let pair = try Fixture.remotePair()
        let before = try Fixture.headCommit(in: pair.a)
        try Fixture.write("unreadable\n", ".git/ancla-integrating", in: pair.a)
        try Fixture.write("Lorem notes, mine.\n", "alpha.md", in: pair.a)
        let source = ContextSource()
        let report = try run(save(), in: pair.a, source: source)
        #expect(report.integrate == .recoveredInterruptedUpdate(.abandoned(.unreadable)))
        #expect(report.committed == nil)
        #expect(!report.pushed)
        #expect(source.calls == 0)
        #expect(try Fixture.headCommit(in: pair.a) == before)
        let repository = try #require(try GitRepository.open(pair.a))
        #expect(!repository.hasInterruptedUpdate)
    }

    @Test func nothingOnTheRemoteIsPushedFirstTime() throws {
        let scratch = try Scratch()
        let local = scratch.path("local")
        let remote = scratch.path("remote.git")
        try Fixture.initRepository(at: local)
        try Fixture.initRepository(at: remote, bare: true)
        try Fixture.withRepository(local) { repo in
            var handle: OpaquePointer?
            try GitError.call { git_remote_create(&handle, repo, "origin", remote.path) }
            git_remote_free(handle)
        }
        try Fixture.write("Lorem notes.\n", "alpha.md", in: local)
        let report = try run(save(), in: local)
        let committed = try #require(report.committed)
        #expect(report.integrate == .nothingOnRemote)
        #expect(report.pushed)
        #expect(report.status.upstream == "origin/main")
        #expect(try Fixture.headCommit(in: remote) == committed.hex)
    }

    @Test func aContextFailureIsThrownAfterTheCommit() throws {
        let pair = try Fixture.remotePair()
        try Fixture.write("Lorem notes, mine.\n", "alpha.md", in: pair.a)
        let repository = try #require(try GitRepository.open(pair.a))
        let error = #expect(throws: GitError.self) {
            try SyncEngine.run(save(), in: repository, context: {
                throw GitError(kind: .authentication, message: "No credential for this host.")
            })
        }
        #expect(error?.kind == .authentication)
        let status = try repository.status()
        #expect(status.changes.isEmpty)
        #expect(status.ahead == 1)
    }

    @Test func nothingToPushAsksOnlyForTheFetch() throws {
        let pair = try Fixture.remotePair()
        let source = ContextSource()
        let report = try run(save(nil), in: pair.a, source: source)
        #expect(report.integrate == .upToDate)
        #expect(!report.pushed)
        #expect(source.calls == 1)
    }

    @Test func aRefusalReportedByTheRemoteIsRetried() throws {
        let pair = try Fixture.remotePair()
        try Fixture.write("Lorem notes, mine.\n", "alpha.md", in: pair.a)
        let source = ContextSource()
        final class Count: @unchecked Sendable { var value = 0 }
        let count = Count()
        let report = try run(save(), in: pair.a, source: source) { repository in
            repository.pushStatusForTesting = { _, status in
                count.value += 1
                return count.value == 1 ? "fetch first" : status
            }
        }
        #expect(report.pushed)
        #expect(source.calls == 4)
        #expect(try Fixture.headCommit(in: pair.remote) == Fixture.headCommit(in: pair.a))
    }

    @Test func aHookRefusalIsThrownWithoutRetrying() throws {
        let pair = try Fixture.remotePair()
        try Fixture.write("Lorem notes, mine.\n", "alpha.md", in: pair.a)
        let source = ContextSource()
        let error = #expect(throws: GitError.self) {
            try run(save(), in: pair.a, source: source) { repository in
                repository.pushStatusForTesting = { _, _ in "rejected: file too large" }
            }
        }
        #expect(error?.kind == .other(GIT_ERROR.rawValue))
        #expect(source.calls == 2)
    }

    @Test func aFetchRefspecOutsideTheRemotesFolderDoesNotRepeatPushes() throws {
        let made = try Fixture.emptyRemote(committed: false, fetchspec: "+refs/heads/*:refs/mirror/*")
        try Fixture.write("Lorem notes.\n", "alpha.md", in: made.local)
        let first = try run(save(), in: made.local)
        let committed = try #require(first.committed)
        #expect(first.pushed)
        #expect(try Fixture.reference("refs/heads/main", in: made.remote) == committed.hex)

        let source = ContextSource()
        let second = try run(save(nil), in: made.local, source: source)
        #expect(!second.pushed)
        #expect(source.calls == 1)
        #expect(second.integrate == .upToDate)
    }
}
