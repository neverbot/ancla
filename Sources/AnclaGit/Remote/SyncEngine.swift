import Foundation

/// What one sync is asked to do.
public struct SyncRequest: Sendable {
    /// The message of the commit made first; nil to commit nothing. A merge whose conflicts are all resolved is
    /// concluded with the merge message instead.
    public var commitMessage: String?
    /// Signs the commit and any merge commit the sync makes.
    public var identity: GitIdentity?
    /// Whether commits the remote lacks are pushed once the remote's changes are in.
    public var push: Bool
    /// A commit, in hexadecimal, whose merge the user undid: while the remote still points at it, its changes are
    /// fetched but not brought in.
    public var holdingBack: String?
    /// Commits files that hold the app's own conflict markers: the user asked for it.
    public var allowingConflictMarkers: Bool
    /// Told the changes the commit recorded, as soon as it is made, before the network is used: a sync that stops
    /// later still made it.
    public var onCommit: (@Sendable ([GitChange]) -> Void)?

    public init(
        commitMessage: String?, identity: GitIdentity?, push: Bool, holdingBack: String? = nil,
        allowingConflictMarkers: Bool = false, onCommit: (@Sendable ([GitChange]) -> Void)? = nil
    ) {
        self.commitMessage = commitMessage
        self.identity = identity
        self.push = push
        self.holdingBack = holdingBack
        self.allowingConflictMarkers = allowingConflictMarkers
        self.onCommit = onCommit
    }
}

/// What one sync did.
public struct SyncReport: Equatable, Sendable {
    /// The commit made, if any.
    public var committed: GitCommitID?
    /// What bringing in the remote's changes did the last time it ran; nil when it did not run. Any case other than
    /// `.upToDate`, `.fastForwarded`, `.merged` and `.nothingOnRemote` stopped the sync before pushing.
    public var integrate: IntegrateResult?
    /// Every path whose content changed in the folder because of the remote, over the whole sync (a push retried
    /// after the remote moved integrates twice), sorted.
    public var changed: [String]
    public var pushed: Bool
    /// Read at the end, always.
    public var status: GitStatus

    public init(committed: GitCommitID?, integrate: IntegrateResult?, changed: [String], pushed: Bool, status: GitStatus) {
        self.committed = committed
        self.integrate = integrate
        self.changed = changed
        self.pushed = pushed
        self.status = status
    }
}

/// Saving and pulling as one sequence: commit, fetch, integrate, push.
public enum SyncEngine {
    /// Commits (when asked and there is something to commit) → fetches → integrates → pushes (when asked and HEAD
    /// has commits the remote lacks). A push the remote refuses because it moved meanwhile is retried once after
    /// another fetch and integrate; a second refusal is thrown.
    ///
    /// The sync stops, returning a report, without pushing:
    /// - when an interrupted update is waiting: only that is dealt with (`.recoveredInterruptedUpdate`), nothing is
    ///   committed and the network is not used;
    /// - while a merge has unresolved conflicts: nothing is committed and the network is not used;
    /// - when integrating returns anything but `.upToDate`, `.fastForwarded`, `.merged` or `.nothingOnRemote`;
    /// - when the remote still points at the commit `holdingBack` names: it is fetched, not integrated.
    ///
    /// Without a remote the sync only commits. With a remote the app does not connect to (SSH, plain HTTP…) the
    /// commit is made and `.unsupportedRemote` is thrown. `context` is asked for afresh before each fetch and each
    /// push, so a credential can be renewed in between; an error it throws (such as `.authentication` when no
    /// credential is known) is thrown, after the commit.
    public static func run(
        _ request: SyncRequest, in repository: GitRepository, context: @Sendable () throws -> TransportContext
    ) throws -> SyncReport {
        var committed: GitCommitID?
        var changed: Set<String> = []

        func report(_ integrate: IntegrateResult?, pushed: Bool) throws -> SyncReport {
            SyncReport(
                committed: committed, integrate: integrate,
                changed: changed.sorted { $0.utf8.lexicographicallyPrecedes($1.utf8) },
                pushed: pushed, status: try repository.status()
            )
        }

        if let recovered = try repository.recoverInterruptedUpdate() {
            return try report(.recoveredInterruptedUpdate(recovered), pushed: false)
        }

        let remote = try repository.remoteInfo()
        let start = try repository.status()
        if start.state == .merging, !start.conflicts.isEmpty {
            return try report(nil, pushed: false)
        }

        if let message = request.commitMessage, !start.changes.isEmpty || start.state == .merging {
            guard let identity = request.identity else {
                throw GitError(kind: .identityMissing, message: "A name and an email address are needed to commit.")
            }
            let concluding = start.state == .merging
            let text = concluding ? CommitMessage.merge(remote: remote?.name ?? "origin") : message
            committed = try repository.commitChanges(
                message: text, identity: identity, allowingConflictMarkers: request.allowingConflictMarkers)
            if committed != nil { request.onCommit?(start.changes) }
        }

        guard let remote else { return try report(nil, pushed: false) }
        try remote.url.requireReachable()
        if request.push { try remote.pushURL.requireReachable() }

        /// Fetches and integrates; returns the result when the sync must stop there, nil when it was held back.
        func bringIn() throws -> (IntegrateResult?, stop: Bool) {
            try repository.fetch(remote, context: try context())
            if let held = request.holdingBack, try repository.remoteCommit(remote) == held { return (nil, true) }
            let result = try repository.integrate(remote, identity: request.identity)
            switch result {
            case .upToDate, .nothingOnRemote:
                return (result, false)
            case .fastForwarded(let paths), .merged(let paths):
                changed.formUnion(paths)
                return (result, false)
            case .conflicts, .blockedByLocalChanges, .needsManualUpdate, .incomplete, .recoveredInterruptedUpdate:
                return (result, true)
            }
        }

        var (result, stop) = try bringIn()
        guard !stop, request.push, try repository.hasUnpushedCommits(remote) else {
            return try report(result, pushed: false)
        }
        do {
            try repository.push(remote, context: try context())
        } catch let error as GitError where error.kind == .nonFastForward {
            (result, stop) = try bringIn()
            guard !stop else { return try report(result, pushed: false) }
            try repository.push(remote, context: try context())
        }
        return try report(result, pushed: true)
    }
}
