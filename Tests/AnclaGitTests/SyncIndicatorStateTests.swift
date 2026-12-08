@testable import AnclaGit
import Foundation
import Testing

@Suite struct SyncIndicatorStateTests {
    func status(
        changes: [GitChange] = [], conflicts: [String] = [], ahead: Int = 0, behind: Int = 0,
        state: RepositoryState = .clean
    ) -> GitStatus {
        GitStatus(
            branch: "main", isUnborn: false, upstream: "origin/main", changes: changes, conflicts: conflicts,
            ahead: ahead, behind: behind, state: state
        )
    }

    let edit = GitChange(path: "alpha.md", kind: .modified)

    func make(
        noteEdited: Bool = false, status: GitStatus?, hasRemote: Bool = true, activity: SyncActivity = .idle,
        problem: SyncProblem? = nil
    ) -> SyncIndicatorState {
        SyncIndicatorState.make(noteEdited: noteEdited, status: status, hasRemote: hasRemote, activity: activity, problem: problem)
    }

    func state(_ dot: SyncIndicatorState.Dot, ahead: Int = 0, behind: Int = 0, syncing: Bool = false, notSynced: Bool = false)
        -> SyncIndicatorState
    {
        SyncIndicatorState(dot: dot, ahead: ahead, behind: behind, isSyncing: syncing, notSynced: notSynced)
    }

    @Test func folderThatIsNotARepository() {
        #expect(make(status: nil) == state(.hollow))
        #expect(make(noteEdited: true, status: nil) == state(.filled))
        #expect(make(status: nil, problem: .offline) == state(.hollow))
        #expect(make(status: nil, activity: .syncing) == state(.hollow))
    }

    @Test func committedAndInSync() {
        #expect(make(status: status()) == state(.hollow))
        #expect(make(status: status(), hasRemote: false) == state(.hollow))
    }

    @Test func uncommittedWork() {
        #expect(make(noteEdited: true, status: status()) == state(.filled))
        #expect(make(status: status(changes: [edit])) == state(.filled))
        #expect(make(noteEdited: true, status: status(changes: [edit])) == state(.filled))
    }

    @Test func arrowsOnlyWithARemote() {
        let distance = status(ahead: 2, behind: 1)
        #expect(make(status: distance) == state(.hollow, ahead: 2, behind: 1))
        #expect(make(status: distance, hasRemote: false) == state(.hollow))
        #expect(make(status: status(changes: [edit], ahead: 3)) == state(.filled, ahead: 3))
    }

    @Test func conflicts() {
        let conflicted = status(changes: [edit], conflicts: ["alpha.md"], ahead: 1, behind: 1, state: .merging)
        #expect(make(status: conflicted) == state(.conflict))
        #expect(make(noteEdited: true, status: conflicted, problem: .offline) == state(.conflict))
        // A merge whose conflicts are all resolved still waits for its commit.
        #expect(make(status: status(ahead: 1, state: .merging)) == state(.conflict))
        // Conflict entries left in the index outside a merge.
        #expect(make(status: status(conflicts: ["beta.md"])) == state(.conflict))
        #expect(make(status: conflicted, activity: .syncing) == state(.conflict, syncing: true))
    }

    @Test func syncing() {
        #expect(make(status: status(), activity: .syncing) == state(.hollow, syncing: true))
        #expect(make(noteEdited: true, status: status(ahead: 1), activity: .syncing) == state(.filled, ahead: 1, syncing: true))
    }

    @Test func problemsShowNotSynced() {
        let problems: [SyncProblem] = [
            .unsupportedRemote(.ssh(host: "git.example.org", path: "lorem/notes.git")),
            .unsupportedPushURL(.insecureHTTP(URL(string: "http://git.example.org/lorem.git")!)),
            .needsCredential(host: "git.example.org"), .signInAgain(host: "github.com"), .notInstalled(host: "github.com"),
            .keychainLocked, .keychainDenied, .identityMissing, .offline,
            .needsManualUpdate(["link.md"], .symbolicLink), .needsManualUpdate(["Alpha.md"], .caseCollision),
            .needsManualUpdate(["dolor"], .fileFolder), .needsManualUpdate(["vendor"], .submodule),
            .incomplete(["alpha.md"]), .interruptedUpdate(.rolledBack(unrestored: ["alpha.md"])),
            .interruptedUpdate(.abandoned(.headMovedElsewhere)), .interruptedUpdate(.abandoned(.unreadable)),
            .unfinishedUpdate, .remoteMovedAgain, .repositoryNotFound(host: "github.com"), .repositoryBusy(operation: "rebase"),
            .other("The remote hung up."),
        ]
        for problem in problems {
            let shown = make(status: status(ahead: 1), problem: problem)
            #expect(shown == state(.hollow, ahead: 1, notSynced: true), "\(problem)")
        }
    }

    @Test func problemsThatOnlyWait() {
        let waiting: [SyncProblem] = [
            .blockedByLocalChanges(["alpha.md"]), .interruptedUpdate(.completed), .interruptedUpdate(.rolledBack(unrestored: [])),
            .cancelled,
        ]
        for problem in waiting {
            let shown = make(noteEdited: true, status: status(behind: 2), problem: problem)
            #expect(shown == state(.filled, behind: 2), "\(problem)")
        }
    }

    @Test func anOperationStartedElsewhere() {
        let rebasing = status(changes: [edit], conflicts: ["beta.md"], ahead: 1, state: .other("rebase"))
        #expect(make(status: rebasing) == state(.filled, ahead: 1, notSynced: true))
        #expect(make(status: rebasing, problem: .blockedByLocalChanges(["alpha.md"])) == state(.filled, ahead: 1, notSynced: true))
        #expect(SyncProblem(status: rebasing) == .repositoryBusy(operation: "rebase"))
        #expect(SyncProblem(status: rebasing, problem: .offline) == .repositoryBusy(operation: "rebase"))
        // Once the operation is over, the sync's own problem is back.
        #expect(SyncProblem(status: status(), problem: .offline) == .offline)
        #expect(SyncProblem(status: status(), problem: nil) == nil)
        #expect(SyncProblem(status: status(state: .merging), problem: nil) == nil)
        #expect(SyncProblem(status: nil, problem: .offline) == .offline)
    }

    // MARK: Problems from integrate results

    @Test func integrateResults() {
        let snapshot = MergeSnapshot(files: ["alpha.md": "0"], head: "a", incoming: "b", tree: "c")
        let none: [IntegrateResult] = [
            .upToDate, .fastForwarded(changed: ["alpha.md"]), .merged(changed: []), .nothingOnRemote,
            .conflicts(["alpha.md"], snapshot),
        ]
        for result in none {
            #expect(SyncProblem(integrate: result) == nil, "\(result)")
        }
        #expect(SyncProblem(integrate: .blockedByLocalChanges(["a.md"])) == .blockedByLocalChanges(["a.md"]))
        #expect(SyncProblem(integrate: .needsManualUpdate(["l"], .symbolicLink)) == .needsManualUpdate(["l"], .symbolicLink))
        #expect(SyncProblem(integrate: .incomplete(["b.md"])) == .incomplete(["b.md"]))
        let recovered = InterruptedUpdate.rolledBack(unrestored: ["c.md"])
        #expect(SyncProblem(integrate: .recoveredInterruptedUpdate(recovered)) == .interruptedUpdate(recovered))
    }

    // MARK: Problems from errors

    let https = RemoteInfo(
        name: "origin", url: .https(URL(string: "https://git.example.org/lorem.git")!),
        pushURL: .https(URL(string: "https://git.example.org/lorem.git")!), remoteBranch: "main", hasUpstream: true
    )

    @Test func credentialErrors() {
        let host = "git.example.org"
        #expect(SyncProblem(error: CredentialError.keychainLocked, host: host, remote: https) == .keychainLocked)
        #expect(SyncProblem(error: CredentialError.keychainDenied, host: host, remote: https) == .keychainDenied)
        #expect(SyncProblem(error: CredentialError.signInAgain, host: host, remote: https) == .signInAgain(host: host))
        #expect(SyncProblem(error: DeviceFlowError.tokenRefused, host: host, remote: https) == .signInAgain(host: host))
        #expect(SyncProblem(error: DeviceFlowError.network, host: host, remote: https) == .offline)
        let status = SyncProblem(error: CredentialError.keychain(-25_300), host: host, remote: https)
        #expect(status == .other("The keychain failed with status -25300."))
        let unreadable = SyncProblem(error: CredentialError.unreadableAccount, host: host, remote: https)
        #expect(unreadable == .other("The stored account could not be read."))
    }

    @Test func gitErrors() {
        let host = "git.example.org"
        func problem(_ kind: GitError.Kind, host: String? = "git.example.org", remote: RemoteInfo? = nil) -> SyncProblem {
            SyncProblem(error: GitError(kind: kind, message: "Lorem failed."), host: host, remote: remote ?? https)
        }
        #expect(problem(.authentication) == .needsCredential(host: host))
        #expect(problem(.notInstalled) == .notInstalled(host: host))
        #expect(problem(.network) == .offline)
        #expect(problem(.timeout) == .offline)
        #expect(problem(.identityMissing) == .identityMissing)
        #expect(problem(.notFound) == .other("Lorem failed."))
        #expect(problem(.cancelled) == .cancelled)
        #expect(problem(.nonFastForward) == .remoteMovedAgain)
        #expect(problem(.remoteNotFound, host: "github.com") == .repositoryNotFound(host: "github.com"))
        #expect(problem(.remoteNotFound, host: nil) == .other("Lorem failed."))
        #expect(problem(.authentication, host: nil) == .other("Lorem failed."))
    }

    @Test func unsupportedRemotes() {
        let ssh = RemoteURL.ssh(host: "github.com", path: "lorem/notes.git")
        let plain = RemoteURL.insecureHTTP(URL(string: "http://git.example.org/lorem.git")!)
        let error = GitError(kind: .unsupportedRemote, message: "Only HTTPS addresses can be synced.")
        let fetch = RemoteInfo(name: "origin", url: ssh, pushURL: ssh, remoteBranch: "main", hasUpstream: true)
        #expect(SyncProblem(error: error, host: nil, remote: fetch) == .unsupportedRemote(ssh))
        let push = RemoteInfo(name: "origin", url: https.url, pushURL: plain, remoteBranch: "main", hasUpstream: true)
        #expect(SyncProblem(error: error, host: nil, remote: push) == .unsupportedPushURL(plain))
        #expect(SyncProblem(error: error, host: nil, remote: nil) == .other("Only HTTPS addresses can be synced."))
        #expect(SyncProblem(error: error, host: nil, remote: https) == .other("Only HTTPS addresses can be synced."))
    }

    @Test func otherErrorsAreRedacted() {
        struct Leaky: Error, CustomStringConvertible {
            var description: String { "failed for https://lorem:test-token-1@git.example.org/x.git" }
        }
        guard case .other(let message) = SyncProblem(error: Leaky(), host: nil, remote: nil) else {
            Issue.record("expected .other")
            return
        }
        let leaks = message.contains("test-token-1")
        #expect(leaks == false)
        let unexpected = SyncProblem(error: DeviceFlowError.unexpected("lorem"), host: "github.com", remote: https)
        #expect(unexpected == .other("lorem"))
        let refused = SyncProblem(error: DeviceFlowError.denied, host: "github.com", remote: https)
        #expect(refused == .signInAgain(host: "github.com"))
        let disabled = SyncProblem(error: DeviceFlowError.disabled, host: "github.com", remote: https)
        #expect(disabled == .other("GitHub does not accept signing in to this app."))
    }

    @Test func neverNotSyncedWithoutARemote() {
        let changed = status(changes: [edit])
        #expect(make(status: changed, hasRemote: false, problem: .identityMissing) == state(.filled))
        #expect(make(status: changed, problem: .identityMissing) == state(.filled, notSynced: true))
        #expect(make(status: status(), hasRemote: false, problem: .other("Lorem.")) == state(.hollow))
    }
}
