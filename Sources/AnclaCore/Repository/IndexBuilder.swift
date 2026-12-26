import Foundation

/// A flag set once, from any thread, to stop work that checks it.
public final class IndexCancellation: @unchecked Sendable {
    private let lock = NSLock()
    private var cancelled = false

    public init() {}

    public var isCancelled: Bool {
        lock.withLock { cancelled }
    }

    public func cancel() {
        lock.withLock { cancelled = true }
    }
}

/// How a build reads and parses notes: how many at once, at what priority, in batches of what size, and when it
/// stops.
public struct IndexBuildOptions: Sendable {
    /// The most workers a build uses, whatever the machine.
    public static let maxWorkers = 4
    /// Notes read per batch; the number of workers is decided again before each batch.
    public static let defaultBatchSize = 64

    public var maxFileSize: Int
    /// How many workers the next batch uses, asked before each batch; kept between 1 and `maxWorkers`.
    public var workerCount: @Sendable () -> Int
    public var batchSize: Int
    /// The priority of the workers.
    public var qos: DispatchQoS.QoSClass
    /// Checked before each note; once true, no further note is read and the build gives nothing.
    public var isCancelled: @Sendable () -> Bool

    public init(
        maxFileSize: Int = RepositoryIndex.defaultMaxFileSize,
        workerCount: @escaping @Sendable () -> Int = IndexBuildOptions.currentWorkerLimit,
        batchSize: Int = IndexBuildOptions.defaultBatchSize, qos: DispatchQoS.QoSClass = .utility,
        isCancelled: @escaping @Sendable () -> Bool = { false }
    ) {
        self.maxFileSize = maxFileSize
        self.workerCount = workerCount
        self.batchSize = batchSize
        self.qos = qos
        self.isCancelled = isCancelled
    }

    /// The workers a build may use on this Mac now: see `workerLimit(processors:lowPower:thermal:)`.
    @Sendable public static func currentWorkerLimit() -> Int {
        let info = ProcessInfo.processInfo
        return workerLimit(
            processors: info.activeProcessorCount, lowPower: info.isLowPowerModeEnabled, thermal: info.thermalState)
    }

    /// Half the active processors, at least 1 and at most `maxWorkers`; exactly 1 in Low Power Mode or while the
    /// Mac is under serious or critical thermal pressure.
    public static func workerLimit(processors: Int, lowPower: Bool, thermal: ProcessInfo.ThermalState) -> Int {
        if lowPower || thermal == .serious || thermal == .critical { return 1 }
        return max(1, min(maxWorkers, processors / 2))
    }
}

extension RepositoryIndex {
    /// Reads every markdown file of `snapshot` through `read`, as `build(snapshot:maxFileSize:read:)` does and with
    /// the same result, several notes at once as `options` allows. Nil when the build was cancelled.
    public static func build(
        snapshot: RepositorySnapshot, options: IndexBuildOptions, read: @escaping @Sendable (String) throws -> Data
    ) -> RepositoryIndex? {
        let paths = snapshot.files.filter(LinkResolver.isMarkdown)
        guard let results = readNotes(paths, options: options, read: read) else { return nil }
        var notes: [String: Note] = [:]
        var unreadable: [UnreadableFile] = []
        for (path, result) in zip(paths, results) {
            switch result {
            case .success(let note): notes[path] = note
            case .failure(let reason): unreadable.append(UnreadableFile(path: path, reason: reason.reason))
            }
        }
        return assemble(snapshot: snapshot, notes: notes, unreadable: unreadable)
    }

    /// Reads and parses the notes at `paths`, in batches, each batch by as many workers as `options` gives then,
    /// each worker with its own parser. The results are in the order of `paths`. Nil when cancelled.
    static func readNotes(
        _ paths: [String], options: IndexBuildOptions, read: @escaping @Sendable (String) throws -> Data
    ) -> [Result<Note, UnreadableReasonError>]? {
        let results = ResultSlots(count: paths.count)
        let queue = DispatchQueue.global(qos: options.qos)
        let maxFileSize = options.maxFileSize
        var start = 0
        while start < paths.count {
            if options.isCancelled() { return nil }
            let end = min(start + max(1, options.batchSize), paths.count)
            let workers = min(max(1, options.workerCount()), IndexBuildOptions.maxWorkers, end - start)
            let next = NextIndex(start: start, end: end)
            let group = DispatchGroup()
            for _ in 0..<workers {
                queue.async(group: group) {
                    let parser = MarkdownParser()
                    while !options.isCancelled(), let index = next.take() {
                        results[index] = RepositoryIndex.readNote(paths[index], maxFileSize: maxFileSize, parser: parser, read: read)
                    }
                }
            }
            group.wait()
            start = end
        }
        if options.isCancelled() { return nil }
        return results.all
    }
}

/// Hands out the indices of a batch, each once, to any thread.
private final class NextIndex: @unchecked Sendable {
    private let lock = NSLock()
    private var next: Int
    private let end: Int

    init(start: Int, end: Int) {
        next = start
        self.end = end
    }

    func take() -> Int? {
        lock.withLock {
            guard next < end else { return nil }
            defer { next += 1 }
            return next
        }
    }
}

/// One result per note, each written by one worker.
private final class ResultSlots: @unchecked Sendable {
    private let lock = NSLock()
    private var slots: [Result<RepositoryIndex.Note, RepositoryIndex.UnreadableReasonError>?]

    init(count: Int) {
        slots = Array(repeating: nil, count: count)
    }

    subscript(index: Int) -> Result<RepositoryIndex.Note, RepositoryIndex.UnreadableReasonError>? {
        get { lock.withLock { slots[index] } }
        set { lock.withLock { slots[index] = newValue } }
    }

    /// Every result; a slot left empty reads as a failed read.
    var all: [Result<RepositoryIndex.Note, RepositoryIndex.UnreadableReasonError>] {
        lock.withLock {
            slots.map { $0 ?? .failure(RepositoryIndex.UnreadableReasonError(reason: .readFailed)) }
        }
    }
}
