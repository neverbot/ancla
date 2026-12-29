@testable import AnclaGit
import Foundation
import Testing

@Suite struct SyncSummaryTests {
    func status(
        changes: [GitChange] = [], conflicts: [String] = [], ahead: Int = 0, behind: Int = 0,
        state: RepositoryState = .clean
    ) -> GitStatus {
        GitStatus(
            branch: "main", isUnborn: false, upstream: "origin/main", changes: changes, conflicts: conflicts,
            ahead: ahead, behind: behind, state: state
        )
    }

    func remote(_ url: String = "https://example.invalid/lorem/notes.git", push: String? = nil) -> RemoteInfo {
        RemoteInfo(
            name: "origin", url: RemoteURL(url), pushURL: RemoteURL(push ?? url), remoteBranch: "main",
            hasUpstream: true, hasSeparatePushURL: push != nil)
    }

    func make(
        noteEdited: Bool = false, notePath: String? = "alpha.md", status: GitStatus?, remote: RemoteInfo? = nil,
        activity: SyncActivity = .idle, problem: SyncProblem? = nil, gitHubSignIn: Bool = true,
        canUndoMerge: Bool = false
    ) -> SyncSummary {
        SyncSummary.make(
            noteEdited: noteEdited, notePath: notePath, status: status, remote: remote, activity: activity,
            problem: problem, gitHubSignIn: gitHubSignIn, canUndoMerge: canUndoMerge)
    }

    let alpha = GitChange(path: "alpha.md", kind: .modified)

    @Test func folderThatIsNotARepository() {
        let plain = make(status: nil)
        #expect(plain.headline == .notRepository)
        #expect(plain.actions == [])
        let edited = make(noteEdited: true, status: nil)
        #expect(edited.headline == .notRepository)
        #expect(edited.actions == [.save])
    }

    @Test func savedAndSynced() {
        let synced = make(status: status(), remote: remote())
        #expect(synced.headline == .saved(hasRemote: true))
        #expect(synced.actions == [.syncNow])
        let local = make(status: status())
        #expect(local.headline == .saved(hasRemote: false))
        #expect(local.actions == [])
    }

    @Test func unsavedChangesComeFirst() {
        let changes = [alpha, GitChange(path: "beta.md", kind: .added)]
        let summary = make(status: status(changes: changes, ahead: 1, behind: 1), remote: remote())
        #expect(summary.headline == .unsaved(2))
        #expect(summary.lines == changes.map { .change($0) })
        #expect(summary.actions == [.syncNow, .save])
    }

    @Test func noteEditedWithNothingElseChanged() {
        let summary = make(noteEdited: true, status: status(), remote: remote())
        #expect(summary.headline == .noteUnsaved)
        #expect(summary.actions == [.syncNow, .save])
    }

    @Test func aheadThenBehind() {
        #expect(make(status: status(ahead: 2, behind: 1), remote: remote()).headline == .ahead(2))
        #expect(make(status: status(behind: 1), remote: remote()).headline == .behind(1))
        // Without a remote the counts mean nothing.
        #expect(make(status: status(ahead: 2)).headline == .saved(hasRemote: false))
    }

    @Test func syncingShowsOverEverythingButConflicts() {
        let summary = make(status: status(changes: [alpha]), remote: remote(), activity: .syncing, problem: .offline)
        #expect(summary.headline == .syncing)
        #expect(summary.lines == [.change(alpha)])
    }

    @Test func linesStopAtEightAndCountTheRest() {
        let changes = (1...12).map { GitChange(path: "note-\($0).md", kind: .added) }
        let summary = make(status: status(changes: changes))
        #expect(summary.lines.count == SyncSummary.maximumLines)
        #expect(summary.hiddenLines == 4)
        let few = make(status: status(changes: Array(changes.prefix(8))))
        #expect(few.hiddenLines == 0)
    }

    @Test func conflictsListTheirPathsAndOfferUndo() {
        let merging = status(changes: [alpha], conflicts: ["beta.md", "gamma.md"], state: .merging)
        let summary = make(status: merging, remote: remote(), problem: .offline, canUndoMerge: true)
        #expect(summary.headline == .conflict)
        #expect(summary.lines == [.path("beta.md"), .path("gamma.md")])
        // Syncing does nothing until the merge is concluded.
        #expect(summary.actions == [.undoMerge, .save])
    }

    @Test func undoIsOfferedOnlyWhileTheMergeCanBeUndone() {
        let merging = status(conflicts: ["beta.md"], state: .merging)
        let edited = make(status: merging, remote: remote(), canUndoMerge: false)
        #expect(edited.headline == .conflict)
        #expect(edited.actions == [.save])
    }

    @Test func resolvedMergeIsConcludedBySaving() {
        let resolved = make(status: status(changes: [alpha], state: .merging), remote: remote(), canUndoMerge: true)
        #expect(resolved.headline == .conflict)
        #expect(resolved.actions == [.undoMerge, .save])
    }

    @Test func unwrittenEditsCountWithTheFolder() {
        let beta = GitChange(path: "beta.md", kind: .added)
        let summary = make(noteEdited: true, status: status(changes: [beta]), remote: remote())
        #expect(summary.headline == .unsaved(2))
        #expect(summary.lines == [.change(alpha), .change(beta)])
        // The note's file already differs: its edits are the same change.
        let same = make(noteEdited: true, status: status(changes: [alpha, beta]), remote: remote())
        #expect(same.headline == .unsaved(2))
        #expect(same.lines == [.change(alpha), .change(beta)])
    }

    @Test func conflictMarkersOfferSavingAnyway() {
        let summary = make(status: status(changes: [alpha]), remote: remote(), problem: .conflictMarkers(["alpha.md"]))
        #expect(summary.headline == .problem(.conflictMarkers(["alpha.md"])))
        #expect(summary.lines == [.path("alpha.md")])
        #expect(summary.actions == [.saveAnyway, .save])
    }

    @Test func aNoteSavedOutsideAMergeIsNotRemembered() {
        var saved = SavedConflicts()
        saved.saved("alpha.md", conflicts: ["beta.md"])
        saved.saved("beta.md", conflicts: ["beta.md"])
        #expect(saved.take() == ["beta.md"])
        #expect(saved.take() == [])
        saved.saved("beta.md", conflicts: ["beta.md"])
        saved.mergeStarted()
        #expect(saved.take() == [])
    }

    @Test func operationStartedElsewhereIsAProblem() {
        let summary = make(status: status(conflicts: ["beta.md"], state: .other("rebase")), remote: remote())
        #expect(summary.headline == .problem(.repositoryBusy(operation: "rebase")))
    }

    @Test func problemsThatNeedNothingAreNotShown() {
        #expect(make(status: status(), remote: remote(), problem: .cancelled).headline == .saved(hasRemote: true))
        let completed = SyncProblem.interruptedUpdate(.completed)
        #expect(make(status: status(), remote: remote(), problem: completed).headline == .saved(hasRemote: true))
    }

    @Test func blockedPullIsExplainedWithItsPaths() {
        let summary = make(status: status(changes: [alpha]), remote: remote(), problem: .blockedByLocalChanges(["alpha.md"]))
        #expect(summary.headline == .problem(.blockedByLocalChanges(["alpha.md"])))
        #expect(summary.lines == [.path("alpha.md")])
        #expect(summary.actions == [.syncNow, .save])
    }

    @Test func problemPathsReplaceTheChanges() {
        let manual = SyncProblem.needsManualUpdate(["link.md"], .symbolicLink)
        #expect(make(status: status(changes: [alpha]), remote: remote(), problem: manual).lines == [.path("link.md")])
        let rolledBack = SyncProblem.interruptedUpdate(.rolledBack(unrestored: ["beta.md"]))
        #expect(make(status: status(), remote: remote(), problem: rolledBack).lines == [.path("beta.md")])
        let incomplete = SyncProblem.incomplete(["gamma.md"])
        #expect(make(status: status(), remote: remote(), problem: incomplete).lines == [.path("gamma.md")])
    }

    @Test func filesLeftToTheUserCanBeShown() {
        let manual = SyncProblem.needsManualUpdate(["link.md"], .symbolicLink)
        #expect(make(status: status(), remote: remote(), problem: manual).actions == [.syncNow, .showInFinder(["link.md"])])
        let collision = SyncProblem.needsManualUpdate(["Alpha.md", "alpha.md"], .caseCollision)
        let shown = make(status: status(), remote: remote(), problem: collision)
        #expect(shown.actions == [.syncNow, .showInFinder(["Alpha.md", "alpha.md"])])
        let incomplete = SyncProblem.incomplete(["gamma.md"])
        #expect(make(status: status(), remote: remote(), problem: incomplete).actions == [.syncNow, .showInFinder(["gamma.md"])])
    }

    @Test func interruptedUpdateOffersToKeepTheFolder() {
        let rolledBack = SyncProblem.interruptedUpdate(.rolledBack(unrestored: ["beta.md"]))
        let summary = make(status: status(changes: [alpha]), remote: remote(), problem: rolledBack)
        // Syncing and saving wait until the user has checked the files left as they were.
        #expect(summary.actions == [.keepFolder, .showInFinder(["beta.md"])])
        let unfinished = make(status: status(), remote: remote(), problem: .unfinishedUpdate)
        #expect(unfinished.headline == .problem(.unfinishedUpdate))
        #expect(unfinished.actions == [.keepFolder])
    }

    @Test func credentialsOnGitHub() {
        let problem = SyncProblem.needsCredential(host: "github.com")
        let summary = make(status: status(), remote: remote(), problem: problem)
        #expect(summary.headline == .problem(problem))
        #expect(summary.actions == [.signIn(host: "github.com"), .useToken(host: "github.com")])
        let noApp = make(status: status(), remote: remote(), problem: problem, gitHubSignIn: false)
        #expect(noApp.actions == [.useToken(host: "github.com")])
    }

    @Test func credentialsComeBeforeSaving() {
        // Saving would stop at the same missing credential: only the ways to give one are offered.
        let problem = SyncProblem.needsCredential(host: "github.com")
        let summary = make(noteEdited: true, status: status(changes: [alpha]), remote: remote(), problem: problem)
        #expect(summary.actions == [.signIn(host: "github.com"), .useToken(host: "github.com")])
        #expect(summary.lines == [.change(alpha)])
    }

    @Test func credentialsElsewhere() {
        let problem = SyncProblem.needsCredential(host: "git.example.invalid")
        let summary = make(status: status(), remote: remote(), problem: problem)
        #expect(summary.actions == [.useToken(host: "git.example.invalid")])
        let again = make(status: status(), remote: remote(), problem: .signInAgain(host: "github.com"))
        #expect(again.actions == [.signIn(host: "github.com"), .useToken(host: "github.com")])
    }

    @Test func accessOnGitHub() {
        let installed = make(status: status(), remote: remote(), problem: .notInstalled(host: "github.com"))
        #expect(installed.actions == [.allowAccess(host: "github.com")])
        let missing = make(status: status(), remote: remote(), problem: .repositoryNotFound(host: "github.com"))
        #expect(missing.actions == [.allowAccess(host: "github.com")])
        let elsewhere = make(status: status(), remote: remote(), problem: .repositoryNotFound(host: "git.example.invalid"))
        #expect(elsewhere.actions == [])
        let noApp = make(status: status(), remote: remote(), problem: .notInstalled(host: "github.com"), gitHubSignIn: false)
        #expect(noApp.actions == [])
    }

    @Test func identityIsAsked() {
        let summary = make(status: status(changes: [alpha]), remote: remote(), problem: .identityMissing)
        #expect(summary.actions == [.save, .enterIdentity])
    }

    @Test(arguments: [SyncProblem.keychainLocked, .unfinishedUpdate, .identityMissing])
    func syncNowWaitsForTheUser(problem: SyncProblem) {
        let summary = make(status: status(ahead: 1), remote: remote(), problem: problem)
        let offersSync = summary.actions.contains(.syncNow)
        #expect(!offersSync)
    }

    @Test(arguments: [SyncProblem.offline, .keychainDenied, .remoteMovedAgain, .repositoryBusy(operation: "rebase")])
    func syncNowIsTheWayToTryAgain(problem: SyncProblem) {
        let summary = make(status: status(ahead: 1), remote: remote(), problem: problem)
        #expect(summary.actions == [.syncNow])
    }

    @Test func sshOnGitHubOffersTheHTTPSAddress() throws {
        let ssh = remote("git@github.com:lorem/notes.git")
        let summary = make(status: status(), remote: ssh, problem: .unsupportedRemote(ssh.url))
        let https = try #require(URL(string: "https://github.com/lorem/notes.git"))
        #expect(summary.actions == [.useHTTPSAddress(https)])
    }

    @Test func sshElsewhereOffersNothing() {
        let ssh = remote("git@git.example.invalid:lorem/notes.git")
        let summary = make(status: status(), remote: ssh, problem: .unsupportedRemote(ssh.url))
        #expect(summary.actions == [])
    }

    @Test func explicitPushAddressEqualToTheFetchAddressIsNotFixed() {
        let same = remote("git@github.com:lorem/notes.git", push: "git@github.com:lorem/notes.git")
        let summary = make(status: status(), remote: same, problem: .unsupportedRemote(same.url))
        #expect(summary.actions == [])
    }

    @Test func separateSSHPushAddressIsNotFixedByTheFetchAddress() {
        // Rewriting the fetch address leaves a separate push address as it is, so the offer would come back.
        let mixed = remote("git@github.com:lorem/notes.git", push: "git@github.com:lorem/other.git")
        let summary = make(status: status(), remote: mixed, problem: .unsupportedRemote(mixed.url))
        #expect(summary.actions == [])
        let push = remote("https://github.com/lorem/notes.git", push: "git@github.com:lorem/notes.git")
        let pushSummary = make(status: status(), remote: push, problem: .unsupportedPushURL(push.pushURL))
        #expect(pushSummary.headline == .problem(.unsupportedPushURL(push.pushURL)))
        #expect(pushSummary.actions == [])
    }

    @Test(arguments: [
        ("https://git.example.invalid/notes.git", nil, true),
        ("https://git.example.invalid/notes.git", "https://git.example.invalid/notes.git", true),
        ("https://git.example.invalid/notes.git", "git@git.example.invalid:notes.git", false),
        ("git@git.example.invalid:notes.git", nil, false),
        ("git@git.example.invalid:notes.git", "https://git.example.invalid/notes.git", false),
    ] as [(String, String?, Bool)])
    func syncsOnlyWhenBothAddressesAreReachable(url: String, push: String?, expected: Bool) {
        let canSync = remote(url, push: push).canSync
        #expect(canSync == expected)
    }

    // MARK: Starting a history and connecting a remote

    @Test func startingAHistoryInAFolderThatIsNotARepository() {
        let plain = SyncSummary.make(
            noteEdited: false, notePath: "alpha.md", status: nil, remote: nil, activity: .idle, problem: nil,
            gitHubSignIn: true, canUndoMerge: false, canStartHistory: true)
        #expect(plain.headline == .notRepository)
        #expect(plain.actions == [.startHistory])
        let edited = SyncSummary.make(
            noteEdited: true, notePath: "alpha.md", status: nil, remote: nil, activity: .idle, problem: nil,
            gitHubSignIn: true, canUndoMerge: false, canStartHistory: true)
        #expect(edited.actions == [.startHistory, .save])
    }

    private func connectable(
        _ status: GitStatus, remote: RemoteInfo? = nil, problem: SyncProblem? = nil, canConnect: Bool = true
    ) -> SyncSummary {
        SyncSummary.make(
            noteEdited: false, notePath: "alpha.md", status: status, remote: remote, activity: .idle, problem: problem,
            gitHubSignIn: true, canUndoMerge: false, canConnectRemote: canConnect)
    }

    @Test func connectingARemoteToARepositoryWithoutOne() {
        let saved = connectable(status())
        #expect(saved.headline == .saved(hasRemote: false))
        #expect(saved.actions == [.connectRemote])
        let changed = connectable(status(changes: [alpha]))
        #expect(changed.actions == [.connectRemote, .save])
        let refused = connectable(status(), canConnect: false)
        #expect(refused.actions == [])
        let withRemote = connectable(status(), remote: remote())
        #expect(withRemote.actions == [.syncNow])
        let merging = connectable(status(conflicts: ["alpha.md"], state: .merging))
        #expect(merging.actions == [.save])
    }

    @Test func aMissingIdentityWithoutARemoteAsksOnlyForTheName() {
        let summary = connectable(status(changes: [alpha]), problem: .identityMissing)
        #expect(summary.headline == .problem(.identityMissing))
        #expect(summary.actions == [.save, .enterIdentity])
    }
}
