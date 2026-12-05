import AnclaGit
import Foundation
import Observation
import os

/// The git side of the open folder: whether it is a repository, its remote and status, saving as commit and push,
/// and bringing in the remote's changes when `pullSchedule` says so. Every library call runs on the folder's own
/// `GitWorker`; one operation runs at a time.
@Observable @MainActor
final class GitController {
    enum SaveReason {
        /// The user asked to save.
        case manual
        /// The app saved on its own.
        case automatic
        /// The user asked to sync without saving: nothing is committed.
        case syncOnly
    }

    private static let log = Logger(subsystem: "com.neverbot.ancla", category: "git")
    /// How long status waits after a change in the folder, so a burst of changes is read once.
    static let statusDelay: Duration = .milliseconds(500)

    let root: URL
    /// False until `open()` finds a repository, and for good when it finds none.
    private(set) var isRepository = false
    /// The remote the branch syncs with; nil without one.
    private(set) var remote: RemoteInfo?
    /// Read after every operation and every change in the folder; nil for a folder that is not a repository.
    private(set) var status: GitStatus?
    private(set) var activity: SyncActivity = .idle
    /// Why the last sync did not finish; nil when it did.
    private(set) var problem: SyncProblem?
    /// When a sync last reached the remote.
    private(set) var lastSynced: Date?
    var autoSave = AutoSaveSchedule()
    var pullSchedule = PullSchedule()

    @ObservationIgnored let worker: GitWorker
    @ObservationIgnored private let credentials: AccountCredentials
    @ObservationIgnored private let client: any SmartHTTPClient
    /// Set to stop the operation that runs now.
    @ObservationIgnored private var cancellation = CancellationFlag()
    /// `open()` has not finished.
    @ObservationIgnored private var isOpening = true
    @ObservationIgnored private var isClosed = false
    /// A save asked for while another operation ran; it runs once that one ends.
    @ObservationIgnored private var pendingSave: SaveReason?
    @ObservationIgnored private var statusTask: Task<Void, Never>?
    /// Counts reads of the repository's state, syncs included; a result older than the latest read is dropped.
    @ObservationIgnored private var stateSequence = 0
    /// Told the paths a sync changed in the folder because of the remote, so open notes are compared with them at
    /// once, whenever the folder's own change events arrive.
    @ObservationIgnored var onFilesChanged: (([String]) -> Void)?

    init(root: URL, credentials: AccountCredentials, client: any SmartHTTPClient = URLSessionSmartHTTPClient()) {
        self.root = root
        self.credentials = credentials
        self.client = client
        worker = GitWorker()
    }

    /// Held while a note is written into the folder, so the write never falls inside an update of the folder.
    var folderLock: FolderLock { worker.folderLock }

    /// True until `open()` finds no repository: a save asked for meanwhile waits for it.
    var mayBeRepository: Bool { isRepository || isOpening }

    /// Whether an operation runs or is about to.
    var isBusy: Bool { activity == .syncing || isOpening }

    /// What one operation does.
    private enum Operation: Equatable {
        /// Commit (unless syncing only), bring in the remote's changes and push.
        case save(SaveReason)
        /// Bring in the remote's changes only: nothing is committed or pushed.
        case pull
    }

    // MARK: - Opening and closing

    /// Opens the folder's repository on the worker. A folder that is not a repository, or that belongs to another
    /// user, stays files only and nothing else runs.
    func open() async {
        let root = self.root
        do {
            let opened = try await worker.open(root)
            guard !isClosed else { return }
            if opened {
                isRepository = true
                try await readState()
            }
        } catch {
            Self.log.error("The folder's repository could not be opened: \(Self.describe(error), privacy: .private)")
        }
        isOpening = false
        runPendingSave()
    }

    /// Stops the running operation and releases the repository, returning once the worker has finished every job
    /// it was given. The controller does nothing more afterwards.
    func close() async {
        isClosed = true
        pendingSave = nil
        statusTask?.cancel()
        cancellation.cancel()
        await worker.close()
    }

    // MARK: - Status

    /// Reads status and the remote again, unless an operation runs: it reads them when it ends.
    func refreshStatus() {
        guard isRepository, !isBusy, !isClosed else { return }
        statusTask?.cancel()
        statusTask = Task { [weak self] in
            guard let self else { return }
            do {
                try await self.readState()
            } catch {
                Self.log.error("Status could not be read: \(Self.describe(error), privacy: .private)")
            }
        }
    }

    /// Files in the folder changed: status is read again once changes stop for `statusDelay`.
    func folderChanged() {
        guard isRepository, !isClosed else { return }
        statusTask?.cancel()
        statusTask = Task { [weak self] in
            try? await Task.sleep(for: Self.statusDelay)
            guard !Task.isCancelled, let self, !self.isBusy else { return }
            do {
                try await self.readState()
            } catch {
                Self.log.error("Status could not be read: \(Self.describe(error), privacy: .private)")
            }
        }
    }

    private func readState() async throws {
        stateSequence += 1
        let sequence = stateSequence
        let (status, remote) = try await worker.withRepository { repository in
            (try repository.status(), try repository.remoteInfo())
        }
        guard !isClosed, sequence == stateSequence else { return }
        apply(status: status, remote: remote)
    }

    private func apply(status: GitStatus, remote: RemoteInfo?) {
        if self.status != status { self.status = status }
        if self.remote != remote { self.remote = remote }
    }

    // MARK: - Saving

    /// Commits every change in the folder, brings in the remote's changes and pushes. The notes must be written to
    /// the folder first. A request while another operation runs is remembered and runs after it, once however many
    /// arrive. Does nothing for a folder that is not a repository.
    func save(reason: SaveReason) {
        guard !isClosed else { return }
        guard !isBusy else {
            pendingSave = Self.stronger(pendingSave, reason)
            return
        }
        guard isRepository else { return }
        start(.save(reason))
    }

    /// Marks the operation as running at once, so nothing else starts before it does, and runs it.
    private func start(_ operation: Operation) {
        activity = .syncing
        Task { await self.run(operation) }
    }

    /// Brings in the remote's changes and sends the commits it lacks, committing nothing; waits like `save` while
    /// another operation runs. Does nothing without a remote.
    func syncNow() {
        guard isOpening || remote != nil else { return }
        save(reason: .syncOnly)
    }

    /// The pending request that covers both: any save commits, and a manual one wins over an automatic one.
    private static func stronger(_ pending: SaveReason?, _ asked: SaveReason) -> SaveReason {
        switch (pending, asked) {
        case (.manual?, _), (_, .manual): .manual
        case (.automatic?, _), (_, .automatic): .automatic
        default: .syncOnly
        }
    }

    private func runPendingSave() {
        guard let reason = pendingSave, !isBusy else { return }
        pendingSave = nil
        save(reason: reason)
    }

    private func run(_ operation: Operation) async {
        let flag = CancellationFlag()
        cancellation = flag
        let hosts = HostRecorder()
        let lookup = credentials.blockingLookup()
        let client = self.client
        // Asked afresh before each fetch and push, on the worker's thread, so a token renewed in between is used.
        let context: @Sendable () throws -> TransportContext = {
            TransportContext(
                client: client,
                credentials: { host in
                    hosts.record(host)
                    return try lookup(host)
                },
                cancellation: flag)
        }
        var remote = self.remote
        stateSequence += 1
        let sequence = stateSequence
        do {
            let (report, used) = try await worker.withRepository { repository in
                let used = try repository.remoteInfo()
                let request: SyncRequest
                switch operation {
                case .save(let reason):
                    let status = try repository.status()
                    request = SyncRequest(
                        commitMessage: reason == .syncOnly ? nil : CommitMessage.describe(status.changes),
                        identity: repository.configuredIdentity(), push: true)
                case .pull:
                    // The identity signs a merge commit; a folder with uncommitted changes is never merged into.
                    request = SyncRequest(commitMessage: nil, identity: repository.configuredIdentity(), push: false)
                }
                return (try SyncEngine.run(request, in: repository, context: context), used)
            }
            remote = used
            guard !isClosed else { return }
            if sequence == stateSequence { apply(status: report.status, remote: used) }
            problem = report.integrate.flatMap { SyncProblem(integrate: $0) }
            if used != nil, report.integrate != nil || operation == .pull {
                pullSchedule.pulled(at: Date())
                if problem == nil, report.integrate != nil { lastSynced = Date() }
            }
            if let committed = report.committed {
                Self.log.info("Saved as commit \(committed.hex, privacy: .public)")
            }
            if !report.changed.isEmpty { onFilesChanged?(report.changed) }
        } catch {
            guard !isClosed else { return }
            var found = SyncProblem(error: error, host: hosts.last, remote: remote)
            // An update that could not be undone keeps refusing commits until the user keeps the folder as it is.
            if case .other = found, (try? await worker.withRepository { $0.hasInterruptedUpdate }) == true {
                found = .unfinishedUpdate
            }
            guard !isClosed else { return }
            problem = found
            Self.log.error("Syncing stopped: \(Self.describe(error), privacy: .private)")
            // A pull counts even when it failed, so a remote that fails is tried again only after a full interval.
            if remote != nil, found != .identityMissing || operation == .pull { pullSchedule.pulled(at: Date()) }
            try? await readState()
        }
        guard !isClosed else { return }
        activity = .idle
        runPendingSave()
    }

    // MARK: - Pulling

    /// Brings in the remote's changes when `pullSchedule` says one is due: on the first call after the folder opens,
    /// every `PullSchedule.interval` while the app is active, when it comes back after a while away, and as soon as
    /// nothing holds back a pull that came due earlier. Never while a note has unwritten edits (`hasUnwrittenEdits`),
    /// while another operation runs or waits, during a merge or while an operation started outside the app holds the
    /// repository. Does nothing without a remote.
    func pullIfDue(isActive: Bool, becameActive: Bool = false, hasUnwrittenEdits: Bool) {
        guard isRepository, !isClosed, !isOpening, remote != nil else { return }
        let state = status?.state
        let isMerging = state == .merging || status?.conflicts.isEmpty == false
        let heldElsewhere = if case .other = state { true } else { false }
        guard pullSchedule.shouldPull(
            now: Date(), isActive: isActive, becameActive: becameActive, hasUnwrittenEdits: hasUnwrittenEdits,
            isBusy: isBusy || pendingSave != nil, isMerging: isMerging, isRepositoryBusy: heldElsewhere)
        else { return }
        start(.pull)
    }

    /// The app stopped being active: coming back after `PullSchedule.awayThreshold` pulls.
    func appResignedActive() {
        pullSchedule.resignedActive(at: Date())
    }

    /// Accepts the folder as an interrupted update left it: the record of the update is dropped, commits are
    /// accepted again, and whatever the update left shows as changes.
    func keepFolder() async {
        guard isRepository, !isBusy, !isClosed else { return }
        do {
            try await worker.withRepository { repository in try repository.abandonInterruptedUpdate() }
        } catch {
            Self.log.error("The interrupted update was not dropped: \(Self.describe(error), privacy: .private)")
            return
        }
        guard !isClosed else { return }
        problem = nil
        try? await readState()
    }

    // MARK: - Remote address

    /// Changes the remote's fetch address to `url`, an HTTPS address the user confirmed, then syncs. Returns false
    /// when the repository refuses it; the address is left as it was.
    func useHTTPSAddress(_ url: URL) async -> Bool {
        guard isRepository, !isBusy, !isClosed, let name = remote?.name else { return false }
        do {
            try await worker.withRepository { repository in try repository.setRemoteURL(name, to: url) }
        } catch {
            Self.log.error("The remote's address was not changed: \(Self.describe(error), privacy: .private)")
            return false
        }
        guard !isClosed else { return true }
        problem = nil
        try? await readState()
        syncNow()
        return true
    }

    // MARK: - Snapshots

    /// What the controller shows in a snapshot run.
    struct SnapshotState {
        var status: GitStatus?
        var remote: RemoteInfo?
        var activity: SyncActivity = .idle
        var problem: SyncProblem?
        var lastSynced: Date?
    }

    /// Shows `state` and stops reading the folder, so the snapshot keeps it. Only in snapshot runs.
    func snapshotState(_ state: SnapshotState) {
        guard SnapshotMode.isActive else { return }
        // Nothing reads the repository or syncs from here on, as after `close()`.
        isClosed = true
        isOpening = false
        pendingSave = nil
        statusTask?.cancel()
        isRepository = state.status != nil
        status = state.status
        remote = state.remote
        activity = state.activity
        problem = state.problem
        lastSynced = state.lastSynced
    }

    /// An error's message for the log. Library errors are redacted already.
    private static func describe(_ error: any Error) -> String {
        if let error = error as? GitError { return error.message }
        return Redactor.redact(String(describing: error))
    }
}

/// The last host the transport asked a credential for: the host it connects to.
private final class HostRecorder: @unchecked Sendable {
    private let lock = NSLock()
    private var host: String?

    func record(_ host: String) { lock.withLock { self.host = host } }
    var last: String? { lock.withLock { host } }
}
