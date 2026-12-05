@testable import AnclaGit
import Foundation
import Testing

private final class Outcome: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: Result<IntegrateResult, any Error>?

    func set(_ value: Result<IntegrateResult, any Error>) { lock.withLock { stored = value } }
    var value: Result<IntegrateResult, any Error>? { lock.withLock { stored } }
}

@Suite struct FolderLockTests {
    @Test func integrateWaitsWhileAnotherWriterHoldsTheFolder() throws {
        let pair = try Fixture.remotePair()
        try Fixture.write("Lorem notes, second draft.\n", "alpha.md", in: pair.b)
        try Fixture.commitAndPush(in: pair.b)
        try Fixture.fetch(in: pair.a)

        let lock = FolderLock()
        let outcome = Outcome()
        let done = DispatchSemaphore(value: 0)
        let root = pair.a
        lock.withLock {
            let thread = Thread {
                outcome.set(Result {
                    guard let repository = try GitRepository.open(root, folderLock: lock),
                          let remote = try repository.remoteInfo()
                    else { throw GitError(kind: .notFound, message: "No repository or remote.") }
                    return try repository.integrate(remote)
                })
                done.signal()
            }
            thread.start()
            let finished = done.wait(timeout: .now() + .milliseconds(400)) == .success
            #expect(finished == false)
        }
        let finished = done.wait(timeout: .now() + .seconds(10)) == .success
        #expect(finished)
        let result = try #require(outcome.value).get()
        #expect(result == .fastForwarded(changed: ["alpha.md"]))
    }

    @Test func theWorkerHandsItsLockToTheRepositoryItOpens() async throws {
        let pair = try Fixture.remotePair()
        let lock = FolderLock()
        let worker = GitWorker(folderLock: lock)
        let opened = try await worker.open(pair.a)
        #expect(opened)
        let same = try await worker.withRepository { $0.folderLock === lock }
        #expect(same)
    }

    @Test func theLockCanBeTakenAgainOnTheSameThread() {
        let lock = FolderLock()
        let value = lock.withLock { lock.withLock { 42 } }
        #expect(value == 42)
    }
}
