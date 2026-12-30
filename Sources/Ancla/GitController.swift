import AnclaGit
import Darwin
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
        /// The user asked to save although some files hold conflict markers: they are committed this once.
        case anyway
    }

    private nonisolated static let log = Logger(subsystem: "com.neverbot.ancla", category: "git")
    /// How long status waits after a change in the folder, so a burst of changes is read once.
    static let statusDelay: Duration = .milliseconds(500)

    let root: URL
    /// False until `open()` finds a repository, and while it found none until `startHistory()` makes one.
    private(set) var isRepository = false
    /// The folder is not a repository and holds nothing named `.git`, so `startHistory()` can make it one.
    private(set) var canStartHistory = false
    /// The repository has no remote at all and HEAD names a branch, so `connectRemote(_:)` can add one.
    private(set) var canConnectRemote = false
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
    /// `user.name` and `user.email` of the repository's own configuration, when both are set.
    private(set) var repositoryIdentity: GitIdentity?
    /// The credential saved for the remote's host, as Settings shows it; `.unknown` until `refreshAccount()` reads
    /// it.
    private(set) var account: AccountState = .unknown
    /// The identity the signed-in GitHub account suggests, once asked. It only prefills the identity sheet; commits
    /// never carry it until the user confirms it there.
    var gitHubIdentity: GitIdentity?
    /// Whether the merge that stopped at conflicts can still be undone: nothing it wrote was changed since. Read
    /// with the repository's state.
    private(set) var canUndoMerge = false
    /// Conflicted notes the user saved with conflict markers still in them.
    private(set) var stillMarked: Set<String> = []
    /// Notes whose conflict markers kept the last save from committing anything.
    private(set) var markedNotes: Set<String> = []
    /// Images in the image folders of saved notes that no note links to, offered for deletion in the popover until
    /// the user deletes or keeps them.
    private(set) var unusedImages: [String] = []
    /// What is being done with the images offered.
    private(set) var imageCheck: ImageCheck = .idle
    /// Images the user chose to keep; never offered again.
    @ObservationIgnored private(set) var keptImages: Set<String> = []

    enum ImageCheck: Equatable {
        case idle
        /// The images offered are being looked at again: the list waits for the result.
        case checking
        /// The images offered are being deleted.
        case deleting
    }

    /// The credential saved for a host, without its secret.
    enum AccountState: Equatable {
        case unknown
        case none
        /// Signed in through the GitHub App, as this login when known.
        case gitHub(login: String?)
        /// A pasted token.
        case token
        /// The keychain did not let the app read it.
        case unreadable(CredentialError)
    }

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
    /// The name and email address saved in the app, used when the repository has none of its own.
    @ObservationIgnored var appIdentity: () -> GitIdentity? = { nil }
    /// Told when a save the user asked for needs a name and an email address that nothing provides.
    @ObservationIgnored var onIdentityNeeded: (() -> Void)?
    /// Told when automatic saves waited for a name and an email address and one is now known.
    @ObservationIgnored var onIdentityFound: (() -> Void)?
    /// Told the paths a save committed, a rename's old path included, once its operation ends.
    @ObservationIgnored var onCommitted: (([String]) -> Void)?
    /// GitHub was asked for its suggested identity since the account last changed.
    @ObservationIgnored private var askedGitHubIdentity = false
    /// What the merge that stopped at conflicts wrote, for undoing it; nil once it ended or when it was started
    /// before the folder opened.
    @ObservationIgnored private var mergeSnapshot: MergeSnapshot?
    /// Notes written since the last save reached the repository; a conflicted one among them without markers is
    /// resolved by the next save.
    @ObservationIgnored private var savedNotes = SavedConflicts()
    /// The incoming commit of the merge the user undid. Pulls fetch it without merging it again while the remote
    /// still points at it; a save or Sync Now merges it.
    @ObservationIgnored private var undoneIncoming: String?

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

    /// Whether a merge waits to be concluded: conflicts are left, or all are resolved and the next save commits it.
    var isMerging: Bool {
        guard let status else { return false }
        if case .other = status.state { return false }
        return status.state == .merging || !status.conflicts.isEmpty
    }

    /// Whether `path` is in conflict in the merge in progress.
    func isConflicted(_ path: String) -> Bool {
        guard isMerging, let status else { return false }
        return status.conflicts.contains(path)
    }

    /// The host of the remote's HTTPS address, the one credentials are saved for; nil for any other address.
    var remoteHost: String? {
        guard case .https(let url, _)? = remote?.url else { return nil }
        return url.host?.lowercased()
    }

    /// The remote's HTTPS address.
    var remoteAddress: URL? {
        guard case .https(let url, _)? = remote?.url else { return nil }
        return url
    }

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
            } else {
                canStartHistory = !Self.hasGitEntry(in: root)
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
        let earlier = mergeSnapshot
        let (status, remote, identity, snapshot, undoable, canAddRemote) = try await worker.withRepository { repository in
            // A merge left by an earlier session is found through its record.
            let snapshot = earlier ?? repository.currentMergeSnapshot()
            return (try repository.status(), try repository.remoteInfo(), repository.configuredIdentity(), snapshot,
                    snapshot.map { repository.canUndoMerge($0) } ?? false, repository.canAddRemote)
        }
        guard !isClosed, sequence == stateSequence else { return }
        mergeSnapshot = snapshot
        apply(status: status, remote: remote)
        applyMerge(undoable: undoable)
        if canConnectRemote != canAddRemote { canConnectRemote = canAddRemote }
        if repositoryIdentity != identity {
            repositoryIdentity = identity
            identityMayHaveChanged()
        }
    }

    /// Whether `root` holds anything named `.git`, a link included.
    private nonisolated static func hasGitEntry(in root: URL) -> Bool {
        var info = stat()
        return lstat(root.appendingPathComponent(".git").path, &info) == 0
    }

    /// Follows the merge in progress: once it ended, its snapshot and the notes saved with markers are dropped.
    private func applyMerge(undoable: Bool) {
        if !isMerging {
            mergeSnapshot = nil
            if !stillMarked.isEmpty { stillMarked = [] }
        } else if let status {
            let marked = stillMarked.intersection(status.conflicts)
            if marked != stillMarked { stillMarked = marked }
        }
        let canUndo = undoable && mergeSnapshot != nil && isMerging
        if canUndoMerge != canUndo { canUndoMerge = canUndo }
    }

    private func apply(status: GitStatus, remote: RemoteInfo?) {
        let hostChanged = remoteHost != Self.host(of: remote)
        if self.status != status { self.status = status }
        if self.remote != remote { self.remote = remote }
        if hostChanged, account != .unknown { account = .unknown }
    }

    private static func host(of remote: RemoteInfo?) -> String? {
        guard case .https(let url, _)? = remote?.url else { return nil }
        return url.host?.lowercased()
    }

    // MARK: - Saving

    /// Commits every change in the folder, brings in the remote's changes and pushes. The notes must be written to
    /// the folder first. A request while another operation runs is remembered and runs after it, once however many
    /// arrive. Does nothing for a folder that is not a repository.
    func save(reason: SaveReason) {
        guard !isClosed else { return }
        if autoSave.waitsForIdentity {
            // An automatic save after one stopped for want of a name commits nothing until one is known; the notes
            // are written already.
            if reason == .automatic, autoSave.commitsWait(hasIdentity: knownIdentity != nil) { return }
            if knownIdentity != nil { autoSave.identityFound() }
        }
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

    /// Whether Sync Now can start: a repository with a remote the app connects to, no merge waiting to be concluded
    /// and no operation running.
    var canSyncNow: Bool {
        guard isRepository, !isBusy, remote?.canSync == true else { return false }
        return !isMerging
    }

    /// Brings in the remote's changes and sends the commits it lacks, committing nothing; waits like `save` while
    /// another operation runs. Does nothing without a remote, or while a merge waits to be concluded by a save.
    func syncNow() {
        guard isOpening || remote != nil, !isMerging else { return }
        save(reason: .syncOnly)
    }

    /// The note at `path` was written to the folder. During a merge, the next save records its conflict as
    /// resolved when the file no longer holds conflict markers.
    func noteSaved(_ path: String) {
        savedNotes.saved(path, conflicts: isMerging ? status?.conflicts ?? [] : [])
    }

    /// The pending request that covers both: any save commits, and a manual one wins over an automatic one.
    private static func stronger(_ pending: SaveReason?, _ asked: SaveReason) -> SaveReason {
        switch (pending, asked) {
        case (.anyway?, _), (_, .anyway): .anyway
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
        TerminationHold.begin()
        defer { TerminationHold.end() }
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
        let appIdentity = self.appIdentity()
        let earlier = problem
        // Only a save resolves the notes saved before it; syncing alone leaves them for the next save.
        let saved: [String] = if case .save(let reason) = operation, reason != .syncOnly { savedNotes.take() } else { [] }
        let earlierSnapshot = mergeSnapshot
        // A save or Sync Now merges what the user undid; a pull only fetches it while the remote stays there.
        if case .save = operation { undoneIncoming = nil }
        // Only this save's own check for conflict markers says which notes still hold them.
        if case .save(let reason) = operation, reason != .syncOnly, !markedNotes.isEmpty { markedNotes = [] }
        let holdingBack = undoneIncoming
        let commit = CommittedPaths()
        do {
            let (report, used, identity, resolution, undoable) = try await worker.withRepository { repository in
                // Conflicted notes saved without markers are resolved first, so the save can conclude the merge.
                let resolution = try repository.resolve(saved: saved)
                let used = try repository.remoteInfo()
                // Read afresh: the repository's own identity may have been set outside the app.
                let identity = IdentityDecision(
                    repository: repository.configuredIdentity(), app: appIdentity, suggestion: nil).identity
                let request: SyncRequest
                switch operation {
                case .save(let reason):
                    let status = try repository.status()
                    request = SyncRequest(
                        commitMessage: reason == .syncOnly ? nil : CommitMessage.describe(status.changes),
                        identity: identity, push: true, allowingConflictMarkers: reason == .anyway,
                        onCommit: { commit.record($0) })
                case .pull:
                    // The identity signs a merge commit; a folder with uncommitted changes is never merged into.
                    request = SyncRequest(commitMessage: nil, identity: identity, push: false, holdingBack: holdingBack)
                }
                let report = try SyncEngine.run(request, in: repository, context: context)
                let snapshot: MergeSnapshot? = if case .conflicts(_, let snapshot)? = report.integrate {
                    snapshot
                } else {
                    earlierSnapshot ?? repository.currentMergeSnapshot()
                }
                let undoable = snapshot.map { repository.canUndoMerge($0) } ?? false
                return (report, used, identity, resolution, undoable)
            }
            remote = used
            guard !isClosed else { return }
            var written = report.changed
            if case .conflicts(_, let snapshot)? = report.integrate {
                // A new merge: what an earlier one left no longer applies.
                mergeSnapshot = snapshot
                stillMarked = []
                savedNotes.mergeStarted()
                written = Array(Set(written).union(snapshot.paths))
            }
            // The remote moved past the undone merge, or the sync merged it again.
            if report.integrate != nil { undoneIncoming = nil }
            stillMarked.subtract(resolution.resolved)
            stillMarked.formUnion(resolution.marked)
            if sequence == stateSequence {
                apply(status: report.status, remote: used)
                applyMerge(undoable: undoable)
            }
            problem = report.integrate.flatMap { SyncProblem(integrate: $0) }
            // A pull commits nothing: changes a save could not commit for want of a name still need one.
            if operation == .pull, problem == nil, earlier == .identityMissing, identity == nil,
               report.status.hasUncommittedChanges
            {
                problem = .identityMissing
            }
            if used != nil, report.integrate != nil || operation == .pull {
                pullSchedule.pulled(at: Date())
                if problem == nil, report.integrate != nil { lastSynced = Date() }
            }
            if let committed = report.committed {
                Self.log.info("Saved as commit \(committed.hex, privacy: .public)")
                autoSave.identityFound()
            }
            if !written.isEmpty { onFilesChanged?(written.sorted()) }
        } catch {
            guard !isClosed else { return }
            var found = SyncProblem(error: error, host: hosts.last, remote: remote)
            // An update that could not be undone keeps refusing commits until the user keeps the folder as it is.
            if case .other = found, (try? await worker.withRepository { $0.hasInterruptedUpdate }) == true {
                found = .unfinishedUpdate
            }
            // A GitHub account that signs in but cannot reach the repository may lack the app's installation.
            found = await credentials.diagnose(found, remote: remoteAddress)
            guard !isClosed else { return }
            if case .conflictMarkers(let paths) = found {
                markedNotes = Set(paths)
                // A save of its own commits nothing and says so only in the notes; the user's save asks.
                if case .save(.automatic) = operation { problem = earlier } else { problem = found }
            } else {
                problem = found
            }
            Self.log.error("Syncing stopped: \(Self.describe(error), privacy: .private)")
            if found == .identityMissing, case .save(let reason) = operation {
                autoSave.identityMissing()
                await identityMissing(after: reason)
            }
            // A pull counts even when it failed, so a remote that fails is tried again only after a full interval.
            if remote != nil, found != .identityMissing || operation == .pull { pullSchedule.pulled(at: Date()) }
            // Notes saved for a save that did not run are resolved by the next one.
            savedNotes.restore(saved)
            try? await readState()
        }
        guard !isClosed else { return }
        activity = .idle
        if let paths = commit.take() { onCommitted?(paths) }
        runPendingSave()
    }

    // MARK: - Images no note links to

    /// Offers `paths` for deletion, in place of what was offered before.
    func offerUnusedImages(_ paths: [String]) {
        let offered = paths.filter { !keptImages.contains($0) }
        if unusedImages != offered { unusedImages = offered }
    }

    /// The user keeps the images offered: they are not offered again.
    func keepUnusedImages() {
        keptImages.formUnion(unusedImages)
        unusedImages = []
    }

    /// The images kept in earlier sessions of the folder.
    func restoreKeptImages(_ paths: Set<String>) {
        keptImages = paths
    }

    func setImageCheck(_ check: ImageCheck) {
        if imageCheck != check { imageCheck = check }
    }

    // MARK: - Identity and account

    /// The name and email address commits are signed with now: the repository's own, else the app's.
    var knownIdentity: GitIdentity? {
        IdentityDecision(repository: repositoryIdentity, app: appIdentity(), suggestion: nil).identity
    }

    /// The app's or the repository's name and email address may have changed. When automatic saves were waiting for
    /// one and it is now known, they commit again: the problem is dropped and `onIdentityFound` is told.
    func identityMayHaveChanged() {
        guard !isClosed, autoSave.waitsForIdentity, knownIdentity != nil else { return }
        autoSave.identityFound()
        if problem == .identityMissing { problem = nil }
        onIdentityFound?()
    }

    /// A save stopped for want of a name and an email address. For a save the user asked for, the user is asked,
    /// with the identity the signed-in GitHub account suggests filled in (GitHub is asked once). Automatic saves
    /// and pulls wait, showing the problem, until the user gives one.
    private func identityMissing(after reason: SaveReason) async {
        guard reason == .manual || reason == .anyway else { return }
        if gitHubIdentity == nil, !askedGitHubIdentity, let host = remoteHost {
            askedGitHubIdentity = true
            let suggested = await credentials.suggestedIdentity(for: host)
            guard !isClosed else { return }
            gitHubIdentity = suggested
        }
        guard !isClosed else { return }
        onIdentityNeeded?()
    }

    /// Reads the credential saved for the remote's host, for Settings. Reading may make the system ask the user.
    func refreshAccount() async {
        guard let host = remoteHost else {
            account = .none
            return
        }
        let found: AccountState
        do {
            if let stored = try await credentials.storedAccount(for: host) {
                found = stored.kind == .gitHubApp ? .gitHub(login: stored.login) : .token
            } else {
                found = .none
            }
        } catch let error as CredentialError {
            found = .unreadable(error)
        } catch {
            found = .unreadable(.unreadableAccount)
        }
        guard !isClosed, remoteHost == host else { return }
        account = found
    }

    /// Tries `credential` against the remote with a fetch, offering it to `host` only. Nothing is saved.
    func check(_ credential: HTTPCredential, host: String) async -> CredentialCheck {
        guard isRepository, !isClosed else { return .unverified }
        TerminationHold.begin()
        defer { TerminationHold.end() }
        let client = self.client
        let context = TransportContext(client: client, credential: credential, for: host)
        do {
            try await worker.withRepository { repository in
                guard let remote = try repository.remoteInfo() else { return }
                try repository.fetch(remote, context: context)
            }
            return .accepted
        } catch {
            Self.log.info("A credential was tried: \(Self.describe(error), privacy: .private)")
            return CredentialCheck(error: error)
        }
    }

    /// Saves `stored` for its host, then syncs with it. `identity` is the one the account suggests for commits,
    /// when known.
    func saveAccount(_ stored: StoredAccount, suggesting identity: GitIdentity? = nil) async throws {
        try await credentials.save(stored)
        guard !isClosed else { return }
        accountChanged()
        gitHubIdentity = identity
        askedGitHubIdentity = identity != nil
        account = stored.kind == .gitHubApp ? .gitHub(login: stored.login) : .token
        syncNow()
    }

    /// Removes the credential saved for the remote's host.
    func removeAccount() async throws {
        guard let host = remoteHost else { return }
        try await credentials.signOut(host: host)
        guard !isClosed else { return }
        accountChanged()
        await refreshAccount()
    }

    /// Another account may suggest another identity, and earlier credential problems may no longer hold.
    private func accountChanged() {
        gitHubIdentity = nil
        askedGitHubIdentity = false
        switch problem {
        case .needsCredential?, .signInAgain?, .notInstalled?, .repositoryNotFound?, .keychainDenied?, .keychainLocked?:
            problem = nil
        default: break
        }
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

    /// The app became active again: a sync that stopped because the account could not reach the repository, or
    /// because the keychain was locked, is tried again, since access may have been granted on GitHub or the
    /// keychain unlocked meanwhile.
    func retryAfterActivation() {
        switch problem {
        case .notInstalled?, .repositoryNotFound?, .keychainLocked?: syncNow()
        default: break
        }
    }

    /// The app stopped being active: coming back after `PullSchedule.awayThreshold` pulls.
    func appResignedActive() {
        pullSchedule.resignedActive(at: Date())
    }

    /// Accepts the folder as an interrupted update left it: the record of the update is dropped, commits are
    /// accepted again, and whatever the update left shows as changes.
    func keepFolder() async {
        guard isRepository, !isBusy, !isClosed else { return }
        TerminationHold.begin()
        defer { TerminationHold.end() }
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

    // MARK: - Conflicts

    /// Resolves the conflict on `path` with `side`'s version, written into the folder (or the file removed when
    /// that side deleted it). Returns false, changing nothing, when the repository refuses. The worker writes the
    /// folder holding `folderLock`; nothing here waits on it from the main actor.
    func keep(_ side: ConflictSide, path: String) async -> Bool {
        guard isRepository, !isClosed else { return false }
        TerminationHold.begin()
        defer { TerminationHold.end() }
        do {
            try await worker.withRepository { repository in try repository.keep(side, path: path) }
        } catch {
            Self.log.error("A side of a conflict was not kept: \(Self.describe(error), privacy: .private)")
            try? await readState()
            return false
        }
        guard !isClosed else { return true }
        stillMarked.remove(path)
        try? await readState()
        return true
    }

    /// Whether the merge in progress has no conflict left, so the next save concludes it.
    var mergeIsResolved: Bool {
        guard isMerging, let status else { return false }
        return status.conflicts.isEmpty
    }

    /// Ends the merge that stopped at conflicts and puts back what the folder held before it; the folder's own
    /// commits stay. Returns false when the repository refuses (a file the merge wrote was changed since).
    func undoMerge() async -> Bool {
        guard isRepository, !isBusy, !isClosed, let snapshot = mergeSnapshot else { return false }
        activity = .syncing
        TerminationHold.begin()
        defer {
            TerminationHold.end()
            if !isClosed {
                activity = .idle
                runPendingSave()
            }
        }
        do {
            let unrestored = try await worker.withRepository { repository in try repository.undoMerge(snapshot) }
            if !unrestored.isEmpty {
                Self.log.info("Undoing the merge left \(unrestored.count, privacy: .public) files as they were")
            }
        } catch {
            Self.log.error("The merge was not undone: \(Self.describe(error), privacy: .private)")
            guard !isClosed else { return false }
            try? await readState()
            return false
        }
        guard !isClosed else { return true }
        mergeSnapshot = nil
        stillMarked = []
        // Pulls leave the undone changes fetched only, until the remote moves or the user saves or syncs.
        undoneIncoming = snapshot.incomingCommit
        try? await readState()
        onFilesChanged?(snapshot.paths)
        return true
    }

    // MARK: - Remote address

    /// Changes the remote's fetch address to `url`, an HTTPS address the user confirmed, then syncs. Returns false
    /// when the repository refuses it; the address is left as it was.
    func useHTTPSAddress(_ url: URL) async -> Bool {
        guard isRepository, !isBusy, !isClosed, let name = remote?.name else { return false }
        TerminationHold.begin()
        defer { TerminationHold.end() }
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

    // MARK: - Starting a history and connecting a remote

    /// Makes the folder a git repository whose history starts on `initialBranch` (the settings' choice), after the
    /// user confirmed it. The folder's files are left as they are and nothing is committed. Returns false, changing
    /// nothing, when the folder cannot be made one.
    func startHistory(initialBranch: String) async -> Bool {
        guard canStartHistory, !isRepository, !isOpening, !isClosed else { return false }
        TerminationHold.begin()
        defer { TerminationHold.end() }
        do {
            try await worker.create(root, initialBranch: initialBranch)
        } catch {
            Self.log.error("The folder's history was not started: \(Self.describe(error), privacy: .private)")
            canStartHistory = !Self.hasGitEntry(in: root)
            return false
        }
        guard !isClosed else { return true }
        canStartHistory = false
        isRepository = true
        try? await readState()
        return true
    }

    /// Adds `url`, an HTTPS address the user typed, as the remote `origin` of a repository that has none. Nothing
    /// syncs yet: the caller asks for a credential or syncs. Returns false when the repository refuses it; nothing
    /// is written then.
    func connectRemote(_ url: URL) async -> Bool {
        guard isRepository, canConnectRemote, !isBusy, !isClosed else { return false }
        TerminationHold.begin()
        defer { TerminationHold.end() }
        do {
            try await worker.withRepository { repository in try repository.addRemote(url: url) }
        } catch {
            Self.log.error("The remote was not added: \(Self.describe(error), privacy: .private)")
            try? await readState()
            return false
        }
        guard !isClosed else { return true }
        try? await readState()
        return remote != nil
    }

    // MARK: - Leaving

    /// Commits the folder's changes and pushes the commits the remote lacks as the app quits or another folder
    /// opens, on the worker, after stopping the operation that runs now; nothing else runs afterwards. The remote's
    /// changes are not brought in. Calls `done` once that ends, or once `limit` passed, whichever comes first; the
    /// push stops then, a commit not yet started never starts, and a commit or an update of the folder already
    /// running is waited for. A folder whose repository is still opening is saved once it is open. Returns
    /// nil, without calling `done`, when nothing is worth waiting for: no repository, a merge in progress, or
    /// changes and no name and email address to sign them with; otherwise the task that runs the save, which must be
    /// awaited before `close()` so the save reaches the worker before the repository is released. The notes must be
    /// written to the folder first.
    func saveBeforeLeaving(limit: Duration, done: @escaping @MainActor () -> Void) -> Task<Void, Never>? {
        // A folder still opening is saved too: the save opens its repository on the worker if it is one.
        guard isRepository || isOpening, !isClosed, !isMerging else { return nil }
        let appIdentity = self.appIdentity()
        let known = IdentityDecision(repository: repositoryIdentity, app: appIdentity, suggestion: nil).identity
        if !isOpening, known == nil, status?.hasUncommittedChanges != false { return nil }
        isClosed = true
        pendingSave = nil
        statusTask?.cancel()
        // A pull or a save running now gives way; this commit runs after it on the worker.
        cancellation.cancel()

        TerminationHold.begin()
        let ending = QuitEnding(done)
        // A commit still running when time runs out is waited for: it is local and short, and stopping it would
        // leave the repository locked.
        let gate = QuitCommitGate { QuitEnding.onMainRunLoop { ending.finish() } }
        let flag = gate.cancellation
        let hosts = HostRecorder()
        let lookup = credentials.blockingLookup()
        let client = self.client
        let context: @Sendable () throws -> TransportContext = {
            TransportContext(
                client: client,
                credentials: { host in
                    hosts.record(host)
                    return try lookup(host)
                },
                cancellation: flag)
        }
        // While the app waits to quit, the main thread runs its run loop in a mode of its own, possibly from inside a
        // job of the main actor, which then runs nothing else: the end is announced through the run loop itself.
        let lock = worker.folderLock
        let root = self.root
        let timer = Timer(timeInterval: Self.seconds(limit), repeats: false) { _ in
            MainActor.assumeIsolated {
                guard !ending.isFinished else { return }
                Self.log.info("Leaving without waiting longer for the remote")
                // The network stops; an update of the folder still being written ends first, so the folder is never
                // left half written.
                if gate.timeOut() { lock.whenFree { QuitEnding.onMainRunLoop { ending.finish() } } }
            }
        }
        for mode in QuitEnding.modes { RunLoop.main.add(timer, forMode: mode) }
        ending.timer = timer
        let worker = self.worker
        let job = Task.detached {
            let started = ContinuousClock.now
            do {
                let result = try await worker.withRepository(openingAt: root) { repository in
                    let identity = IdentityDecision(
                        repository: repository.configuredIdentity(), app: appIdentity, suggestion: nil).identity
                    return try SyncEngine.saveBeforeQuit(
                        identity: identity, in: repository, gate: gate, context: context)
                }
                Self.log.info("Saved before leaving in \(started.duration(to: .now), privacy: .public): \(result?.summary ?? "not a repository", privacy: .public)")
            } catch {
                Self.log.error("Saving before leaving stopped: \(Self.describe(error), privacy: .private)")
            }
            QuitEnding.onMainRunLoop { ending.finish() }
        }
        return job
    }

    private nonisolated static func seconds(_ duration: Duration) -> TimeInterval {
        let parts = duration.components
        return TimeInterval(parts.seconds) + TimeInterval(parts.attoseconds) / 1e18
    }

    #if ANCLA_DEVELOPMENT
    // MARK: - Snapshots

    /// What the controller shows in a snapshot run.
    struct SnapshotState {
        var status: GitStatus?
        var remote: RemoteInfo?
        var activity: SyncActivity = .idle
        var problem: SyncProblem?
        var lastSynced: Date?
        var repositoryIdentity: GitIdentity?
        var account: AccountState = .none
        var canUndoMerge = false
        var stillMarked: Set<String> = []
        var canStartHistory = false
        var canConnectRemote = false
        var unusedImages: [String] = []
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
        repositoryIdentity = state.repositoryIdentity
        account = state.account
        canUndoMerge = state.canUndoMerge
        stillMarked = state.stillMarked
        canStartHistory = state.canStartHistory
        canConnectRemote = state.canConnectRemote
        unusedImages = state.unusedImages
    }
    #endif

    /// An error's message for the log. Library errors are redacted already.
    private nonisolated static func describe(_ error: any Error) -> String {
        if let error = error as? GitError { return error.message }
        return Redactor.redact(String(describing: error))
    }
}

/// Calls its closure once, when the save made on leaving ends or its time runs out, whichever comes first.
@MainActor
private final class QuitEnding {
    private var done: (@MainActor () -> Void)?
    /// Ends the wait once the time allowed runs out.
    var timer: Timer?

    init(_ done: @escaping @MainActor () -> Void) {
        self.done = done
    }

    var isFinished: Bool { done == nil }

    /// The run loop modes the main thread may run while the app waits to quit.
    nonisolated static let modes: [RunLoop.Mode] = [.common, .default, .modalPanel]

    /// Runs `body` on the main thread at the next turn of its run loop, in any of `modes`.
    nonisolated static func onMainRunLoop(_ body: @escaping @MainActor @Sendable () -> Void) {
        let main = CFRunLoopGetMain()
        let modes = Self.modes.map { $0.rawValue as CFString } as CFArray
        CFRunLoopPerformBlock(main, modes) {
            MainActor.assumeIsolated { body() }
        }
        CFRunLoopWakeUp(main)
    }

    func finish() {
        guard let done else { return }
        self.done = nil
        timer?.invalidate()
        timer = nil
        TerminationHold.end()
        done()
    }
}

/// Keeps the system from ending the app without asking (sudden termination) or on its own (automatic
/// termination) while a git operation runs. Every `begin` is matched by one `end`.
@MainActor
enum TerminationHold {
    private(set) static var count = 0

    static func begin() {
        if count == 0 {
            ProcessInfo.processInfo.disableSuddenTermination()
            ProcessInfo.processInfo.disableAutomaticTermination("Saving to git")
        }
        count += 1
    }

    static func end() {
        guard count > 0 else { return }
        count -= 1
        if count == 0 {
            ProcessInfo.processInfo.enableAutomaticTermination("Saving to git")
            ProcessInfo.processInfo.enableSuddenTermination()
        }
    }
}

/// The paths of the commit a save made, told from the worker's thread.
private final class CommittedPaths: @unchecked Sendable {
    private let lock = NSLock()
    private var paths: [String]?

    func record(_ changes: [GitChange]) {
        var found: [String] = []
        for change in changes {
            found.append(change.path)
            if case .renamed(let from) = change.kind { found.append(from) }
        }
        lock.withLock { paths = found }
    }

    /// The paths recorded, once.
    func take() -> [String]? {
        lock.withLock {
            defer { paths = nil }
            return paths
        }
    }
}

/// The last host the transport asked a credential for: the host it connects to.
private final class HostRecorder: @unchecked Sendable {
    private let lock = NSLock()
    private var host: String?

    func record(_ host: String) { lock.withLock { self.host = host } }
    var last: String? { lock.withLock { host } }
}
