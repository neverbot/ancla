import Foundation

/// Something the user can do from the indicator's popover.
public enum SyncAction: Equatable, Sendable {
    /// Write the notes and commit and sync the folder.
    case save
    /// Bring in the remote's changes and send the commits it lacks, committing nothing.
    case syncNow
    /// Sign in to the GitHub account that reaches `host`.
    case signIn(host: String)
    /// Paste a personal access token for `host`.
    case useToken(host: String)
    /// Change the remote's address to this HTTPS one, after the user confirms.
    case useHTTPSAddress(URL)
    /// Open the page where the GitHub account lets the app reach the repository.
    case allowAccess(host: String)
    /// Ask for the name and email address commits are signed with.
    case enterIdentity
    /// Go back to the state before the merge that stopped at conflicts.
    case undoMerge
    /// Show the note at this path.
    case openNote(String)
    /// Resolve the conflict on this path with one side's version.
    case keep(ConflictSide, path: String)
    /// Show these paths of the folder in the file browser.
    case showInFinder([String])
    /// Commit the folder although some files hold conflict markers, once.
    case saveAnyway
    /// Accept the folder as an interrupted update left it: its files count as changes, and saving works again.
    case keepFolder
    /// Make the folder a git repository, after the user confirms.
    case startHistory
    /// Add the address of an existing repository as the folder's remote, after the user types it.
    case connectRemote
}

/// What the indicator's popover says: one sentence, the paths it is about, and what can be done.
public struct SyncSummary: Equatable, Sendable {
    public enum Headline: Equatable, Sendable {
        /// The folder is not a repository: notes are saved as files only.
        case notRepository
        case syncing
        /// A merge waits for its conflicts to be resolved.
        case conflict
        /// The last sync did not finish, or an operation started elsewhere holds the repository.
        case problem(SyncProblem)
        /// The note has unwritten edits and nothing else in the folder changed.
        case noteUnsaved
        /// This many changes in the folder are not committed.
        case unsaved(Int)
        /// This many commits have not reached the remote.
        case ahead(Int)
        /// The remote has this many commits the branch does not.
        case behind(Int)
        case saved(hasRemote: Bool)
    }

    public enum Line: Equatable, Sendable {
        /// A change not committed yet.
        case change(GitChange)
        /// A path the headline is about.
        case path(String)
    }

    /// The popover lists at most this many lines; the rest are counted.
    public static let maximumLines = 8

    public var headline: Headline
    public var lines: [Line]
    /// Lines left out after `maximumLines`.
    public var hiddenLines: Int
    public var actions: [SyncAction]

    public init(headline: Headline, lines: [Line] = [], hiddenLines: Int = 0, actions: [SyncAction] = []) {
        self.headline = headline
        self.lines = lines
        self.hiddenLines = hiddenLines
        self.actions = actions
    }

    /// `status` is nil for a folder that is not a repository. `notePath` is the path of the note on the page, whose
    /// unwritten edits count as a change when its file does not differ yet. `gitHubSignIn` says whether the app can sign in to
    /// GitHub; without it a token is the only credential offered and access cannot be granted from the app.
    /// `canUndoMerge` says whether the merge in progress can still be undone (nothing it wrote was changed since).
    /// `canStartHistory` says whether a folder that is not a repository can be made one; `canConnectRemote` whether
    /// a repository without any remote can be given one.
    ///
    /// The headline is the first that applies: not a repository, a conflict, syncing, a problem that needs the
    /// user (an operation started elsewhere counts), the note's or the folder's uncommitted changes, commits to
    /// send, commits to bring in, all saved. Lines are the problem's paths when it has some, the conflicted paths
    /// during a merge, otherwise the uncommitted changes.
    ///
    /// Actions are in the order they show, the main one last. A problem that needs a credential offers only the
    /// ways to give one. Otherwise: Sync Now while there is a remote it can sync with, no merge is in progress
    /// (saving concludes it) and no problem makes syncing again useless until the user acts; Connect a Remote in a
    /// repository without a remote while no problem or merge shows; Undo the Merge while it can be undone; Save
    /// while anything is not committed, unless an interrupted update left files to check; then the problem's own
    /// action. Start a History is offered in a folder that is not a repository.
    public static func make(
        noteEdited: Bool, notePath: String?, status: GitStatus?, remote: RemoteInfo?, activity: SyncActivity,
        problem: SyncProblem?, gitHubSignIn: Bool, canUndoMerge: Bool, canStartHistory: Bool = false,
        canConnectRemote: Bool = false
    ) -> SyncSummary {
        guard let status else {
            var actions: [SyncAction] = canStartHistory ? [.startHistory] : []
            if noteEdited { actions.append(.save) }
            return SyncSummary(headline: .notRepository, actions: actions)
        }
        let shown = SyncProblem(status: status, problem: problem).flatMap { problem in
            problem.marksNotSynced || problem.isBlockedPull ? problem : nil
        }
        let heldElsewhere = if case .repositoryBusy = shown { true } else { false }
        let merging = !heldElsewhere && (!status.conflicts.isEmpty || status.state == .merging)

        let fixes = shown?.fixes(remote: remote, gitHubSignIn: gitHubSignIn) ?? []
        var actions: [SyncAction] = []
        if shown?.needsCredential == true {
            actions = fixes
        } else {
            // A merge is concluded by saving; syncing alone cannot bring in more changes until then.
            if remote?.canSync == true, !merging, shown?.blocksSync != true { actions.append(.syncNow) }
            if canConnectRemote, remote == nil, shown == nil, !merging { actions.append(.connectRemote) }
            if merging, canUndoMerge { actions.append(.undoMerge) }
            // Save Anyway stays beside Save, which remains the main action.
            actions += fixes.filter { $0 == .saveAnyway }
            // After an update left files as they were, the user checks them before saving.
            if noteEdited || status.hasUncommittedChanges, shown?.waitsForCheck != true { actions.append(.save) }
            actions += fixes.filter { $0 != .saveAnyway }
        }

        let headline: Headline
        var lines: [Line]
        if merging {
            headline = .conflict
            lines = status.conflicts.map { .path($0) }
        } else if activity == .syncing {
            headline = .syncing
            lines = status.changes.map { .change($0) }
        } else if let shown {
            headline = .problem(shown)
            lines = shown.paths.map { .path($0) }
            if lines.isEmpty { lines = status.changes.map { .change($0) } }
        } else {
            var changes = status.changes
            if noteEdited, !changes.isEmpty, let notePath, !changes.contains(where: { $0.path == notePath }) {
                changes.append(GitChange(path: notePath, kind: .modified))
                changes.sort { $0.path < $1.path }
            }
            lines = changes.map { .change($0) }
            let hasRemote = remote != nil
            if !changes.isEmpty || !status.conflicts.isEmpty {
                headline = .unsaved(changes.count + status.conflicts.count)
            } else if noteEdited {
                headline = .noteUnsaved
            } else if hasRemote, status.ahead > 0 {
                headline = .ahead(status.ahead)
            } else if hasRemote, status.behind > 0 {
                headline = .behind(status.behind)
            } else {
                headline = .saved(hasRemote: hasRemote)
            }
        }
        let hidden = max(0, lines.count - maximumLines)
        return SyncSummary(headline: headline, lines: Array(lines.prefix(maximumLines)), hiddenLines: hidden, actions: actions)
    }
}

extension SyncProblem {
    var isBlockedPull: Bool {
        if case .blockedByLocalChanges = self { true } else { false }
    }

    /// The paths the problem is about.
    var paths: [String] {
        switch self {
        case .blockedByLocalChanges(let paths), .needsManualUpdate(let paths, _), .incomplete(let paths),
             .conflictMarkers(let paths):
            paths
        case .interruptedUpdate(.rolledBack(let unrestored)): unrestored
        default: []
        }
    }

    /// Whether the problem asks for a sign-in or a token before anything can sync.
    var needsCredential: Bool {
        switch self {
        case .needsCredential, .signInAgain: true
        default: false
        }
    }

    /// Whether syncing again is of no use until the user does something first: gives a name, lets
    /// the app reach the repository, unlocks the keychain, removes conflict markers, or checks or keeps what an
    /// interrupted update left.
    var blocksSync: Bool {
        switch self {
        case .needsCredential, .signInAgain, .identityMissing, .notInstalled, .repositoryNotFound, .keychainLocked,
             .unsupportedRemote, .unsupportedPushURL, .unfinishedUpdate, .conflictMarkers:
            true
        default: waitsForCheck
        }
    }

    /// Whether an interrupted update left files the user checks before anything else.
    var waitsForCheck: Bool {
        if case .interruptedUpdate(.rolledBack(let unrestored)) = self { !unrestored.isEmpty } else { false }
    }

    /// What the user can do about the problem beyond syncing again, the main action last.
    func fixes(remote: RemoteInfo?, gitHubSignIn: Bool) -> [SyncAction] {
        switch self {
        case .needsCredential(let host), .signInAgain(let host):
            let signIn: [SyncAction] = gitHubSignIn && host == Self.gitHubHost ? [.signIn(host: host)] : []
            return signIn + [.useToken(host: host)]
        case .notInstalled(let host), .repositoryNotFound(let host):
            return gitHubSignIn && host == Self.gitHubHost ? [.allowAccess(host: host)] : []
        case .identityMissing:
            return [.enterIdentity]
        case .needsManualUpdate(let paths, _), .incomplete(let paths):
            return paths.isEmpty ? [] : [.showInFinder(paths)]
        case .interruptedUpdate(.rolledBack(let unrestored)) where !unrestored.isEmpty:
            return [.keepFolder, .showInFinder(unrestored)]
        case .unfinishedUpdate:
            return [.keepFolder]
        case .conflictMarkers:
            return [.saveAnyway]
        case .unsupportedRemote(let url):
            // Only the fetch address is rewritten: a separate push address that is not HTTPS would stay, and the
            // offer would come back after the next sync.
            guard let https = url.httpsAlternative, let remote,
                  !remote.hasSeparatePushURL || remote.pushURL.isReachable
            else { return [] }
            return [.useHTTPSAddress(https)]
        default:
            return []
        }
    }

    private static let gitHubHost = "github.com"
}
