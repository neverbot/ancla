@testable import AnclaGit
import Foundation
import Testing

private final class Recorder<Value: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: [Value] = []

    func append(_ value: Value) { lock.withLock { stored.append(value) } }
    var values: [Value] { lock.withLock { stored } }
}

private struct Thrown: Error, Equatable {}

@Suite struct GitWorkerTests {
    @Test func aJobAskedForBeforeOpeningOpensTheRepository() async throws {
        let scratch = try Scratch()
        try Fixture.initRepository(at: scratch.url)
        let worker = GitWorker()
        let root = try await worker.withRepository(openingAt: scratch.url) { $0.root.standardizedFileURL.path }
        #expect(root == scratch.url.standardizedFileURL.path)
        // Kept for later jobs, as `open` keeps it.
        let again = try await worker.withRepository { $0.root.standardizedFileURL.path }
        #expect(again == root)
    }

    @Test func aJobAskedForBeforeOpeningAFolderThatIsNotARepositoryRunsNothing() async throws {
        let scratch = try Scratch()
        let worker = GitWorker()
        let ran = Recorder<Bool>()
        let result: Bool? = try await worker.withRepository(openingAt: scratch.url) { _ in
            ran.append(true)
            return true
        }
        #expect(result == nil)
        #expect(ran.values.isEmpty)
    }

    @Test func aJobAfterOpeningUsesTheRepositoryOpened() async throws {
        let first = try Scratch()
        let second = try Scratch()
        try Fixture.initRepository(at: first.url)
        try Fixture.initRepository(at: second.url)
        let worker = GitWorker()
        _ = try await worker.open(first.url)
        let root = try await worker.withRepository(openingAt: second.url) { $0.root.standardizedFileURL.path }
        #expect(root == first.url.standardizedFileURL.path)
    }

    @Test func runsOffTheMainThreadAndAlwaysOnTheSameOne() async throws {
        let worker = GitWorker()
        let first = try await worker.run { (ObjectIdentifier(Thread.current), Thread.isMainThread) }
        let second = try await worker.run { ObjectIdentifier(Thread.current) }
        #expect(first.1 == false)
        #expect(first.0 == second)
    }

    @Test func jobsRunInTheOrderTheyArrive() async throws {
        let worker = GitWorker()
        let order = Recorder<Int>()
        for index in 0..<100 {
            worker.enqueue { order.append(index) }
        }
        try await worker.run {}
        #expect(order.values == Array(0..<100))
    }

    @Test func concurrentCallsAllCompleteOneAtATime() async throws {
        let worker = GitWorker()
        let active = Recorder<Int>()
        let running = Counter()
        let results = try await withThrowingTaskGroup(of: Int.self) { group in
            for index in 0..<100 {
                group.addTask {
                    try await worker.run {
                        active.append(running.enter())
                        running.leave()
                        return index
                    }
                }
            }
            var all: [Int] = []
            for try await value in group { all.append(value) }
            return all
        }
        #expect(results.sorted() == Array(0..<100))
        let mostAtOnce = active.values.max() ?? 0
        #expect(mostAtOnce == 1)
    }

    @Test func errorsReachTheCaller() async {
        let worker = GitWorker()
        await #expect(throws: Thrown.self) {
            try await worker.run { () throws -> Int in throw Thrown() }
        }
    }
}

private final class Counter: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0

    func enter() -> Int { lock.withLock { count += 1; return count } }
    func leave() { lock.withLock { count -= 1 } }
}
