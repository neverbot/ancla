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
        /// The repository the worker serves. Read and written only on the worker thread.
        var repository: GitRepository?

        func drain() {
            while true {
                condition.lock()
                while head == jobs.count && !stopped { condition.wait() }
                if head == jobs.count {
                    condition.unlock()
                    // Freed here so the library object never outlives its thread.
                    repository = nil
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
    /// Given to every repository `open` opens; see `FolderLock`.
    public let folderLock: FolderLock

    public init(name: String = "ancla.git", folderLock: FolderLock = FolderLock()) {
        self.folderLock = folderLock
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

    /// Opens the repository at `root` on the worker thread and keeps it there for `withRepository`, replacing any
    /// repository opened before. Returns false, keeping none, when `root` is not a repository `GitRepository.open`
    /// accepts. The repository holds `folderLock` while it updates the folder.
    public func open(_ root: URL) async throws -> Bool {
        let queue = self.queue
        let lock = folderLock
        return try await run {
            queue.repository = nil
            queue.repository = try GitRepository.open(root, folderLock: lock)
            return queue.repository != nil
        }
    }

    /// Makes `root` a repository starting on `initialBranch` with `GitRepository.create` on the worker thread and keeps it for
    /// `withRepository`. Throws, keeping whatever was kept before, when `root` holds a `.git` entry already or the
    /// library refuses.
    public func create(_ root: URL, initialBranch: String = GitRepository.defaultInitialBranch) async throws {
        let queue = self.queue
        let lock = folderLock
        try await run {
            queue.repository = try GitRepository.create(at: root, initialBranch: initialBranch, folderLock: lock)
        }
    }

    /// Runs `body` on the worker thread with the repository `open` kept. Throws `GitError` with `.notFound` when
    /// none is open. The repository must not escape `body`.
    public func withRepository<T: Sendable>(_ body: @escaping @Sendable (GitRepository) throws -> T) async throws -> T {
        let queue = self.queue
        return try await run {
            guard let repository = queue.repository else {
                throw GitError(kind: .notFound, message: "No git repository is open.")
            }
            return try body(repository)
        }
    }

    /// Runs `body` like `withRepository`, for work that may be asked for before `open` ran: when no repository is
    /// kept yet, the one at `root` is opened first and kept, as `open` would. Returns nil, running nothing, when
    /// none is kept and `root` is not a repository `GitRepository.open` accepts.
    public func withRepository<T: Sendable>(
        openingAt root: URL, _ body: @escaping @Sendable (GitRepository) throws -> T
    ) async throws -> T? {
        let queue = self.queue
        let lock = folderLock
        return try await run {
            if queue.repository == nil { queue.repository = try GitRepository.open(root, folderLock: lock) }
            guard let repository = queue.repository else { return nil }
            return try body(repository)
        }
    }

    /// Releases the repository `open` kept, after every job enqueued before.
    public func close() async {
        let queue = self.queue
        _ = try? await run { queue.repository = nil }
    }

    /// Adds a job to the end of the queue.
    func enqueue(_ job: @escaping @Sendable () -> Void) {
        queue.condition.lock()
        queue.jobs.append(job)
        queue.condition.signal()
        queue.condition.unlock()
    }
}
