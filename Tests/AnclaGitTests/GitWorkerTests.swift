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
