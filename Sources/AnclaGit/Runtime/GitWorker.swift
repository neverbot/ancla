import Foundation

/// One thread that runs every library call for a repository, one job at a time, in the order the jobs arrive.
///
/// Library objects are not thread-safe, so they are created and used only inside `run` closures. The network
/// transport blocks its calling thread while data arrives; doing that on this thread keeps Swift's cooperative
/// pool free.
public final class GitWorker: @unchecked Sendable {
    private final class Queue: @unchecked Sendable {
        let condition = NSCondition()
        var jobs: [@Sendable () -> Void] = []
        var head = 0
        var stopped = false

        func drain() {
            while true {
                condition.lock()
                while head == jobs.count && !stopped { condition.wait() }
                if head == jobs.count {
                    condition.unlock()
                    return
                }
                let job = jobs[head]
                head += 1
                if head == jobs.count {
                    jobs.removeAll(keepingCapacity: true)
                    head = 0
                }
                condition.unlock()
                job()
            }
        }
    }

    private let queue = Queue()

    public init(name: String = "ancla.git") {
        let queue = self.queue
        let thread = Thread { queue.drain() }
        thread.name = name
        thread.stackSize = 4 << 20
        thread.qualityOfService = .userInitiated
        thread.start()
    }

    deinit {
        queue.condition.lock()
        queue.stopped = true
        queue.condition.signal()
        queue.condition.unlock()
    }

    /// Runs `body` on the worker thread after every job enqueued before it, and returns its result.
    public func run<T: Sendable>(_ body: @escaping @Sendable () throws -> T) async throws -> T {
        try await withCheckedThrowingContinuation { continuation in
            enqueue {
                continuation.resume(with: Result { try body() })
            }
        }
    }

    /// Adds a job to the end of the queue.
    func enqueue(_ job: @escaping @Sendable () -> Void) {
        queue.condition.lock()
        queue.jobs.append(job)
        queue.condition.signal()
        queue.condition.unlock()
    }
}
