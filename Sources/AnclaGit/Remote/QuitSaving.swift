import Foundation

/// Why saving before the app quits committed nothing.
public enum QuitSkip: Equatable, Sendable {
    /// A merge waits to be concluded by a save the user makes.
    case merging
    /// An update from the remote did not finish, or another program's operation holds the repository.
    case repositoryBusy
    /// Nothing gives a name and an email address to sign with.
    case identityMissing
    /// These files hold the app's own conflict markers.
    case conflictMarkers([String])
    /// The time allowed ran out before the commit could start.
    case timedOut
}

/// Lets a save made as the app quits run out of time without ever stopping a commit halfway: once time runs out a
/// commit that has not started never starts and the push stops, while a commit already running ends first and
/// `commitEnded` then says so.
public final class QuitCommitGate: @unchecked Sendable {
    private enum State { case waiting, committing, committed }

    private let lock = NSLock()
    private var state = State.waiting
    private let commitEnded: @Sendable () -> Void
    /// Set once time runs out; stops the push.
    public let cancellation = CancellationFlag()

    /// `commitEnded` is called, on the thread that committed, when a commit that was running as time ran out ends.
    public init(commitEnded: @escaping @Sendable () -> Void = {}) {
        self.commitEnded = commitEnded
    }

    /// The time allowed ran out: the push stops. Returns true when the caller may go on at once, false while a commit
    /// runs: `commitEnded` follows when it ends.
    public func timeOut() -> Bool {
        lock.withLock {
            cancellation.cancel()
            return state != .committing
        }
    }

    /// Whether a commit may start now; false once time ran out.
    func beginCommit() -> Bool {
        lock.withLock {
            guard !cancellation.isCancelled else { return false }
            state = .committing
            return true
        }
    }

    /// The commit `beginCommit` allowed ended, made or not.
    func endCommit() {
        let late = lock.withLock {
            state = .committed
            return cancellation.isCancelled
        }
        if late { commitEnded() }
    }
}

/// What saving before the app quits did.
public enum QuitSave: Equatable, Sendable {
    /// The changes were committed (nil when there were none) and, when `pushed`, sent to the remote.
    case saved(committed: GitCommitID?, pushed: Bool)
    case skipped(QuitSkip)

    /// What happened, without any path, for the log.
    public var summary: String {
        switch self {
        case .saved(let committed, let pushed):
            "\(committed == nil ? "nothing to commit" : "committed"), \(pushed ? "pushed" : "not pushed")"
        case .skipped(.merging): "skipped: merging"
        case .skipped(.repositoryBusy): "skipped: repository busy"
        case .skipped(.identityMissing): "skipped: no identity"
        case .skipped(.conflictMarkers(let paths)):
            "skipped: conflict markers in \(paths.count) \(paths.count == 1 ? "file" : "files")"
        case .skipped(.timedOut): "skipped: timed out"
        }
    }
}

extension SyncEngine {
    /// Commits the folder's changes and pushes the commits the remote lacks, as the app quits. The remote's changes
    /// are never fetched or merged, so nothing in the folder changes but the commit; a push the remote refuses, or one
    /// `context.cancellation` stops, leaves the commits for the next sync.
    ///
    /// Commits nothing, and uses no connection, while a merge is in progress (even one whose conflicts are all
    /// resolved), while an interrupted update waits or another program's operation is in progress, when there are
    /// changes and no `identity`, and when a file holds the app's own conflict markers. Commits nothing either once
    /// `gate` ran out of time; a commit it let start is never stopped. The push uses `gate.cancellation` through
    /// `context`.
    public static func saveBeforeQuit(
        identity: GitIdentity?, in repository: GitRepository, gate: QuitCommitGate,
        context: @Sendable () throws -> TransportContext
    ) throws -> QuitSave {
        if repository.hasInterruptedUpdate { return .skipped(.repositoryBusy) }
        let status = try repository.status()
        switch status.state {
        case .clean: break
        case .merging: return .skipped(.merging)
        case .other: return .skipped(.repositoryBusy)
        }
        if !status.conflicts.isEmpty { return .skipped(.merging) }

        var committed: GitCommitID?
        if !status.changes.isEmpty {
            guard let identity else { return .skipped(.identityMissing) }
            guard gate.beginCommit() else { return .skipped(.timedOut) }
            defer { gate.endCommit() }
            do {
                committed = try repository.commitChanges(
                    message: CommitMessage.describe(status.changes), identity: identity)
            } catch let error as GitError {
                if case .conflictMarkers(let paths) = error.kind { return .skipped(.conflictMarkers(paths)) }
                throw error
            }
        }

        guard let remote = try repository.remoteInfo(),
              (try? remote.pushURL.requireReachable()) != nil,
              try repository.hasUnpushedCommits(remote)
        else { return .saved(committed: committed, pushed: false) }
        do {
            try repository.push(remote, context: try context())
        } catch {
            // Refused, cancelled, unreachable or without a credential: the commits wait for the next sync.
            return .saved(committed: committed, pushed: false)
        }
        return .saved(committed: committed, pushed: true)
    }
}
