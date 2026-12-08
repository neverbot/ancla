import Foundation

public enum SyncActivity: Equatable, Sendable { case idle, syncing }

/// Why the last sync did not finish, as the indicator and its popover need to know it.
public enum SyncProblem: Equatable, Sendable {
    /// The remote's address is not HTTPS: SSH, plain HTTP, the git protocol or one that cannot be read.
    case unsupportedRemote(RemoteURL)
    /// The remote's address is usable but its separate push address is not.
    case unsupportedPushURL(RemoteURL)
    /// The remote asked for a credential and none is known, or the one sent was refused.
    case needsCredential(host: String)
    /// The stored GitHub account can no longer be renewed or was refused.
    case signInAgain(host: String)
    /// The GitHub account signs in but the app cannot reach this repository.
    case notInstalled(host: String)
    /// The keychain is locked; the stored credential is still there.
    case keychainLocked
    /// The user refused the system's request to use the stored credential.
    case keychainDenied
    /// A commit needs a name and an email address.
    case identityMissing
    /// The remote could not be reached.
    case offline
    /// The sync was stopped before it finished.
    case cancelled
    /// The remote moved again while the sync was bringing in its changes; trying again usually works.
    case remoteMovedAgain
    /// The remote's server has no repository at the address, or does not show it to this account. On github.com it
    /// can also mean the app is not installed on the repository.
    case repositoryNotFound(host: String)
    /// An operation started outside the app (a rebase, a cherry-pick…) holds the repository until it is finished
    /// there.
    case repositoryBusy(operation: String)
    /// Bringing in the remote's changes would overwrite unsaved work in these paths; it waits for the next save.
    case blockedByLocalChanges([String])
    /// The remote's changes touch these paths in a way the user applies.
    case needsManualUpdate([String], IntegrateResult.ManualReason)
    /// These files hold conflict markers, so the save committed nothing.
    case conflictMarkers([String])
    /// The folder did not end up as the remote's commit for these paths.
    case incomplete([String])
    /// An update interrupted earlier was dealt with.
    case interruptedUpdate(InterruptedUpdate)
    /// An update interrupted earlier could not be dealt with; commits are refused until the user keeps the folder
    /// as it is.
    case unfinishedUpdate
    /// Any other failure, its message redacted.
    case other(String)

    /// The problem the indicator shows: an operation started outside the app while it holds the repository,
    /// otherwise `problem`.
    public init?(status: GitStatus?, problem: SyncProblem? = nil) {
        if let status, case .other(let operation) = status.state {
            self = .repositoryBusy(operation: operation)
        } else if let problem {
            self = problem
        } else {
            return nil
        }
    }

    /// The problem a result of bringing in the remote's changes leaves; nil when there is none. Conflicts are not a
    /// problem here: the repository's status shows them.
    public init?(integrate result: IntegrateResult) {
        switch result {
        case .upToDate, .fastForwarded, .merged, .nothingOnRemote, .conflicts: return nil
        case .blockedByLocalChanges(let paths): self = .blockedByLocalChanges(paths)
        case .needsManualUpdate(let paths, let reason): self = .needsManualUpdate(paths, reason)
        case .incomplete(let paths): self = .incomplete(paths)
        case .recoveredInterruptedUpdate(let update): self = .interruptedUpdate(update)
        }
    }

    /// The problem an error thrown while syncing stands for. `host` is the host the credential was asked for;
    /// `remote` is the remote the sync used, to tell which of its addresses cannot be used.
    public init(error: any Error, host: String?, remote: RemoteInfo?) {
        switch error {
        case let error as CredentialError:
            switch error {
            case .keychainLocked: self = .keychainLocked
            case .keychainDenied: self = .keychainDenied
            case .signInAgain: self = Self.signIn(host, otherwise: "The account needs to sign in again.")
            case .keychain(let status): self = .other("The keychain failed with status \(status).")
            case .unreadableAccount: self = .other("The stored account could not be read.")
            }
        case let error as DeviceFlowError:
            switch error {
            case .tokenRefused, .expired, .denied: self = Self.signIn(host, otherwise: "GitHub refused the account.")
            case .network: self = .offline
            case .disabled, .badClientID: self = .other("GitHub does not accept signing in to this app.")
            case .unexpected(let message): self = .other(Redactor.redact(message))
            }
        case let error as GitError:
            switch error.kind {
            case .authentication:
                self = host.map { .needsCredential(host: $0) } ?? .other(error.message)
            case .notInstalled:
                self = host.map { .notInstalled(host: $0) } ?? .other(error.message)
            case .remoteNotFound:
                self = host.map { .repositoryNotFound(host: $0) } ?? .other(error.message)
            case .network, .timeout: self = .offline
            case .cancelled: self = .cancelled
            // The sync engine retries a refused push once; a second refusal ends here.
            case .nonFastForward: self = .remoteMovedAgain
            case .identityMissing: self = .identityMissing
            case .conflictMarkers(let paths): self = .conflictMarkers(paths)
            case .unsupportedRemote:
                if let remote, !remote.url.isReachable {
                    self = .unsupportedRemote(remote.url)
                } else if let remote, !remote.pushURL.isReachable {
                    self = .unsupportedPushURL(remote.pushURL)
                } else {
                    self = .other(error.message)
                }
            default: self = .other(error.message)
            }
        default:
            self = .other(Redactor.redact(String(describing: error)))
        }
    }

    private static func signIn(_ host: String?, otherwise message: String) -> SyncProblem {
        host.map { .signInAgain(host: $0) } ?? .other(message)
    }

    /// Whether the indicator says "Not synced". A pull blocked by unsaved work waits for the save, a cancelled sync
    /// was stopped on purpose, and an interrupted update that finished or put every path back leaves nothing to do.
    public var marksNotSynced: Bool {
        switch self {
        case .blockedByLocalChanges, .cancelled: false
        case .interruptedUpdate(.completed): false
        case .interruptedUpdate(.rolledBack(let unrestored)): !unrestored.isEmpty
        default: true
        }
    }
}

/// What the indicator in the window's corner shows.
public struct SyncIndicatorState: Equatable, Sendable {
    public enum Dot: Equatable, Sendable {
        /// Everything is committed.
        case hollow
        /// Something is not committed: the note's unwritten edits or any change in the folder.
        case filled
        /// A merge waits for its conflicts to be resolved.
        case conflict
    }

    public var dot: Dot
    /// Shown as ↑n when above zero.
    public var ahead: Int
    /// Shown as ↓n when above zero.
    public var behind: Int
    /// The dot breathes.
    public var isSyncing: Bool
    /// The words "Not synced" beside the dot.
    public var notSynced: Bool

    public init(dot: Dot, ahead: Int = 0, behind: Int = 0, isSyncing: Bool = false, notSynced: Bool = false) {
        self.dot = dot
        self.ahead = ahead
        self.behind = behind
        self.isSyncing = isSyncing
        self.notSynced = notSynced
    }

    /// `status` is nil for a folder that is not a repository: only the dot shows, filled while the note has unwritten
    /// edits. An operation started outside the app shows "Not synced" whatever the sync reported, and its conflicts
    /// do not show as the app's own. Otherwise a conflict hides the arrows and the "Not synced" words, since
    /// resolving it comes first. Arrows and the "Not synced" words show only when the repository has a remote.
    public static func make(
        noteEdited: Bool, status: GitStatus?, hasRemote: Bool, activity: SyncActivity, problem: SyncProblem?
    ) -> SyncIndicatorState {
        guard let status else { return SyncIndicatorState(dot: noteEdited ? .filled : .hollow) }
        let syncing = activity == .syncing
        let problem = SyncProblem(status: status, problem: problem)
        let heldElsewhere = if case .other = status.state { true } else { false }
        if !heldElsewhere, !status.conflicts.isEmpty || status.state == .merging {
            return SyncIndicatorState(dot: .conflict, isSyncing: syncing)
        }
        return SyncIndicatorState(
            dot: noteEdited || status.hasUncommittedChanges ? .filled : .hollow,
            ahead: hasRemote ? status.ahead : 0,
            behind: hasRemote ? status.behind : 0,
            isSyncing: syncing,
            // Without a remote nothing is synced, so nothing is "not synced" either.
            notSynced: hasRemote && problem?.marksNotSynced == true
        )
    }
}

extension RemoteURL {
    /// Whether syncing can connect to this address.
    public var isReachable: Bool { (try? requireReachable()) != nil }
}

extension RemoteInfo {
    /// Whether syncing can both fetch from and push to this remote: its address and, when one is set, its separate
    /// push address are reachable.
    public var canSync: Bool {
        url.isReachable && (!hasSeparatePushURL || pushURL.isReachable)
    }
}
