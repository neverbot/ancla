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
}

/// What saving before the app quits did.
public enum QuitSave: Equatable, Sendable {
    /// The changes were committed (nil when there were none) and, when `pushed`, sent to the remote.
    case saved(committed: GitCommitID?, pushed: Bool)
    case skipped(QuitSkip)
}

extension SyncEngine {
    /// Commits the folder's changes and pushes the commits the remote lacks, as the app quits. The remote's changes
    /// are never fetched or merged, so nothing in the folder changes but the commit; a push the remote refuses, or one
    /// `context.cancellation` stops, leaves the commits for the next sync.
    ///
    /// Commits nothing, and uses no connection, while a merge is in progress (even one whose conflicts are all
    /// resolved), while an interrupted update waits or another program's operation is in progress, when there are
    /// changes and no `identity`, and when a file holds the app's own conflict markers.
    public static func saveBeforeQuit(
        identity: GitIdentity?, in repository: GitRepository, context: @Sendable () throws -> TransportContext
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
