@testable import AnclaGit
import CLibgit2
import Foundation
import Testing

@Suite struct MergeTests {
    private let threeLines = "Line one.\nLine two.\nLine three.\n"
    private let mine = "Line one.\nMine two.\nLine three.\n"
    private let theirs = "Line one.\nTheirs two.\nLine three.\n"
    private let markers = "Line one.\n<<<<<<< mine\nMine two.\n=======\nTheirs two.\n>>>>>>> origin\nLine three.\n"

    private struct Diverged {
        let pair: RemotePair
        let mine: String
        let theirs: String
    }

    /// `alpha.md` holds three lines on both clones; then `a` commits `mine` and `b` pushes `theirs` (both written
    /// to `alpha.md` unless `edit` says otherwise), and `a` fetches.
    private func diverge(
        mine edit: (URL) throws -> Void, theirs other: (URL) throws -> Void
    ) throws -> Diverged {
        let pair = try Fixture.remotePair()
        try Fixture.write(threeLines, "alpha.md", in: pair.b)
        try Fixture.commitAndPush(in: pair.b)
        try Fixture.pull(in: pair.a).expectFastForward()
        try edit(pair.a)
        let mineCommit = try Fixture.commitAll(in: pair.a)
        try other(pair.b)
        try Fixture.commitAndPush(in: pair.b)
        try Fixture.fetch(in: pair.a)
        return Diverged(pair: pair, mine: mineCommit, theirs: try Fixture.headCommit(in: pair.b))
    }

    private func conflictOnLineTwo() throws -> Diverged {
        try diverge(
            mine: { try Fixture.write(mine, "alpha.md", in: $0) },
            theirs: { try Fixture.write(theirs, "alpha.md", in: $0) }
        )
    }

    private func integrate(_ root: URL, identity: GitIdentity? = Fixture.author) throws -> (GitRepository, IntegrateResult) {
        let repository = try #require(try GitRepository.open(root))
        let result = try repository.integrate(try #require(try repository.remoteInfo()), identity: identity, date: Fixture.date)
        return (repository, result)
    }

    private func conflicts(
        _ result: IntegrateResult, sourceLocation: SourceLocation = #_sourceLocation
    ) throws -> ([String], MergeSnapshot) {
        guard case .conflicts(let paths, let snapshot) = result else {
            Issue.record("Expected conflicts, got \(result)", sourceLocation: sourceLocation)
            throw GitError(kind: .other(-1), message: "No conflicts.")
        }
        return (paths, snapshot)
    }

    private func exists(_ relative: String, in root: URL) -> Bool {
        FileManager.default.fileExists(atPath: root.appendingPathComponent(relative).path)
    }

    private func bytes(_ relative: String, in root: URL) throws -> Data {
        try Data(contentsOf: root.appendingPathComponent(relative))
    }

    // MARK: Merges without conflicts

    @Test func changesOnBothSidesAreMerged() throws {
        let diverged = try diverge(
            mine: { try Fixture.write("Line one, mine.\nLine two.\nLine three.\n", "alpha.md", in: $0) },
            theirs: { try Fixture.write("Ipsum notes, theirs.\n", "beta.md", in: $0) }
        )
        let a = diverged.pair.a
        let (repository, result) = try integrate(a)
        #expect(result == .merged(changed: ["beta.md"]))
        #expect(try Fixture.read("beta.md", in: a) == "Ipsum notes, theirs.\n")
        #expect(try Fixture.read("alpha.md", in: a) == "Line one, mine.\nLine two.\nLine three.\n")

        let head = try Fixture.headCommit(in: a)
        let info = try Fixture.commitInfo(head, in: a)
        #expect(info.parents == [diverged.mine, diverged.theirs])
        #expect(info.message == "Merge changes from origin")
        #expect(info.author == Fixture.author)
        let status = try repository.status()
        #expect(status.changes == [])
        #expect(status.conflicts == [])
        #expect(status.ahead == 2)
        #expect(status.behind == 0)
        #expect(status.state == .clean)
        #expect(!repository.hasInterruptedUpdate)
    }

    @Test func linesChangedApartAreMergedInOneNote() throws {
        let diverged = try diverge(
            mine: { try Fixture.write("Line one, mine.\nLine two.\nLine three.\n", "alpha.md", in: $0) },
            theirs: { try Fixture.write("Line one.\nLine two.\nLine three, theirs.\n", "alpha.md", in: $0) }
        )
        let (_, result) = try integrate(diverged.pair.a)
        #expect(result == .merged(changed: ["alpha.md"]))
        #expect(try Fixture.read("alpha.md", in: diverged.pair.a) == "Line one, mine.\nLine two.\nLine three, theirs.\n")
    }

    @Test func mergeWithoutAnIdentityWritesNothing() throws {
        let diverged = try diverge(
            mine: { try Fixture.write("Line one, mine.\nLine two.\nLine three.\n", "alpha.md", in: $0) },
            theirs: { try Fixture.write("Ipsum notes, theirs.\n", "beta.md", in: $0) }
        )
        let a = diverged.pair.a
        let repository = try #require(try GitRepository.open(a))
        let remote = try #require(try repository.remoteInfo())
        let error = #expect(throws: GitError.self) { try repository.integrate(remote) }
        #expect(error?.kind == .identityMissing)
        #expect(try Fixture.read("beta.md", in: a) == "Ipsum notes.\n")
        #expect(try Fixture.headCommit(in: a) == diverged.mine)
        #expect(repository.state == .clean)
    }

    @Test func uncommittedChangesBlockTheMerge() throws {
        let diverged = try diverge(
            mine: { try Fixture.write("Line one, mine.\nLine two.\nLine three.\n", "alpha.md", in: $0) },
            theirs: { try Fixture.write("Dolor notes.\n", "gamma.md", in: $0) }
        )
        let a = diverged.pair.a
        let typed = "Ipsum notes, typed here.\n"
        try Fixture.write(typed, "beta.md", in: a)
        try Fixture.write("Sit notes.\n", "delta.md", in: a)

        let (repository, result) = try integrate(a)
        #expect(result == .blockedByLocalChanges(["beta.md", "delta.md"]))
        #expect(try Fixture.read("beta.md", in: a) == typed)
        #expect(!exists("gamma.md", in: a))
        #expect(try Fixture.headCommit(in: a) == diverged.mine)
        #expect(repository.state == .clean)
    }

    @Test func ignoredFileInTheWayOfAMergedFileBlocks() throws {
        let diverged = try diverge(
            mine: { try Fixture.write("Line one, mine.\nLine two.\nLine three.\n", "alpha.md", in: $0) },
            theirs: { try Fixture.write("Dolor notes, theirs.\n", "gamma.md", in: $0) }
        )
        let a = diverged.pair.a
        try Fixture.write("gamma.md\n", ".git/info/exclude", in: a)
        let held = "Dolor notes, kept here and ignored.\n"
        try Fixture.write(held, "gamma.md", in: a)

        let (_, result) = try integrate(a)
        #expect(result == .blockedByLocalChanges(["gamma.md"]))
        #expect(try Fixture.read("gamma.md", in: a) == held)
        #expect(try Fixture.headCommit(in: a) == diverged.mine)
    }

    @Test func linkInTheMergeNeedsAManualUpdate() throws {
        let diverged = try diverge(
            mine: { try Fixture.write("Line one, mine.\nLine two.\nLine three.\n", "alpha.md", in: $0) },
            theirs: { root in
                try FileManager.default.createSymbolicLink(
                    at: root.appendingPathComponent("link"), withDestinationURL: URL(fileURLWithPath: "/etc/hosts"))
            }
        )
        let a = diverged.pair.a
        let (repository, result) = try integrate(a)
        #expect(result == .needsManualUpdate(["link"], .symbolicLink))
        #expect(!exists("link", in: a))
        #expect(try Fixture.headCommit(in: a) == diverged.mine)
        #expect(repository.state == .clean)
    }

    @Test func folderChangedBehindTheMergeIsUndone() throws {
        let diverged = try diverge(
            mine: { try Fixture.write("Line one, mine.\nLine two.\nLine three.\n", "alpha.md", in: $0) },
            theirs: { root in
                try Fixture.write("Ipsum notes, theirs.\n", "beta.md", in: root)
                try Fixture.write("Dolor notes.\n", "gamma.md", in: root)
            }
        )
        let a = diverged.pair.a
        let repository = try #require(try GitRepository.open(a))
        let gamma = a.appendingPathComponent("gamma.md")
        repository.afterCheckoutForTesting = { try? FileManager.default.removeItem(at: gamma) }
        let result = try repository.integrate(try #require(try repository.remoteInfo()), identity: Fixture.author)
        #expect(result == .incomplete(["gamma.md"]))
        #expect(try Fixture.headCommit(in: a) == diverged.mine)
        #expect(try Fixture.read("beta.md", in: a) == "Ipsum notes.\n")
        #expect(!repository.hasInterruptedUpdate)
        let status = try repository.status()
        #expect(status.changes == [])
        #expect(status.behind == 1)
    }

    // MARK: Conflicts

    @Test func sameLineChangedOnBothSidesIsAConflict() throws {
        let diverged = try conflictOnLineTwo()
        let a = diverged.pair.a
        let (repository, result) = try integrate(a)
        let (paths, _) = try conflicts(result)
        #expect(paths == ["alpha.md"])
        #expect(repository.state == .merging)
        #expect(try Fixture.read("alpha.md", in: a) == markers)
        #expect(try Fixture.headCommit(in: a) == diverged.mine)
        let ours = try Fixture.commitInfo(diverged.mine, in: a)
        #expect(ours.contents["alpha.md"] == mine)
        let remote = try Fixture.withRepository(a) { repo in
            var id = git_oid()
            try GitError.call { git_reference_name_to_id(&id, repo, "refs/remotes/origin/main") }
            return Fixture.hex(id)
        }
        let incoming = try Fixture.commitInfo(remote, in: a)
        #expect(incoming.contents["alpha.md"] == theirs)
        let status = try repository.status()
        #expect(status.conflicts == ["alpha.md"])
        #expect(!repository.hasInterruptedUpdate)
        let mergeHead = try Fixture.read(".git/MERGE_HEAD", in: a)
        let expectedMergeHead = diverged.theirs + "\n"
        #expect(mergeHead == expectedMergeHead)
    }

    @Test func conflictKeepsTheRestOfTheMerge() throws {
        let diverged = try diverge(
            mine: { try Fixture.write(mine, "alpha.md", in: $0) },
            theirs: { root in
                try Fixture.write(theirs, "alpha.md", in: root)
                try Fixture.write("Ipsum notes, theirs.\n", "beta.md", in: root)
            }
        )
        let a = diverged.pair.a
        let (repository, result) = try integrate(a)
        let (paths, snapshot) = try conflicts(result)
        #expect(paths == ["alpha.md"])
        #expect(snapshot.paths == ["alpha.md", "beta.md"])
        #expect(try Fixture.read("beta.md", in: a) == "Ipsum notes, theirs.\n")
        let status = try repository.status()
        #expect(status.changes == [GitChange(path: "beta.md", kind: .modified)])
    }

    @Test func markedNoteCannotBeResolvedUntilTheMarkersAreGone() throws {
        let diverged = try conflictOnLineTwo()
        let a = diverged.pair.a
        let (repository, result) = try integrate(a)
        _ = try conflicts(result)

        let early = #expect(throws: GitError.self) {
            try repository.commitChanges(message: CommitMessage.merge, identity: Fixture.author, date: Fixture.date)
        }
        #expect(early?.kind == .mergeConflict)
        let refused = #expect(throws: GitError.self) { try repository.markResolved(path: "alpha.md") }
        #expect(refused?.kind == .mergeConflict)
        #expect(try repository.status().conflicts == ["alpha.md"])

        let settled = "Line one.\nMine and theirs two.\nLine three.\n"
        try Fixture.write(settled, "alpha.md", in: a)
        try repository.markResolved(path: "alpha.md")
        #expect(try repository.status().conflicts == [])
        let commit = try #require(try repository.commitChanges(message: CommitMessage.merge, identity: Fixture.author, date: Fixture.date))
        let info = try Fixture.commitInfo(commit.hex, in: a)
        #expect(info.parents == [diverged.mine, diverged.theirs])
        #expect(info.message == "Merge changes from origin")
        #expect(info.contents["alpha.md"] == settled)
        #expect(repository.state == .clean)
        let status = try repository.status()
        #expect(status.changes == [])
        #expect(status.behind == 0)
    }

    @Test func savedNotesWithoutMarkersAreResolved() throws {
        let diverged = try diverge(
            mine: { root in
                try Fixture.write(mine, "alpha.md", in: root)
                try Fixture.write("Ipsum, mine.\n", "beta.md", in: root)
            },
            theirs: { root in
                try Fixture.write(theirs, "alpha.md", in: root)
                try Fixture.write("Ipsum, theirs.\n", "beta.md", in: root)
            }
        )
        let a = diverged.pair.a
        let (repository, result) = try integrate(a)
        let (paths, _) = try conflicts(result)
        #expect(paths == ["alpha.md", "beta.md"])

        let settled = "Line one.\nBoth two.\nLine three.\n"
        try Fixture.write(settled, "alpha.md", in: a)
        let resolution = try repository.resolve(saved: ["alpha.md", "beta.md", "gamma.md"])
        #expect(resolution.resolved == ["alpha.md"])
        #expect(resolution.marked == ["beta.md"])
        #expect(try repository.status().conflicts == ["beta.md"])
        #expect(repository.state == .merging)
    }

    @Test func resolvingSavedNotesOutsideAMergeDoesNothing() throws {
        let pair = try Fixture.remotePair()
        try Fixture.write(threeLines, "alpha.md", in: pair.a)
        try Fixture.commitAll(in: pair.a)
        let repository = try #require(try GitRepository.open(pair.a))
        let resolution = try repository.resolve(saved: ["alpha.md"])
        #expect(resolution == SavedResolution(resolved: [], marked: []))
    }

    @Test func aNoteSavedBeforeTheMergeCannotResolveItsConflict() throws {
        let diverged = try diverge(
            mine: { try FileManager.default.removeItem(at: $0.appendingPathComponent("alpha.md")) },
            theirs: { try Fixture.write(theirs, "alpha.md", in: $0) }
        )
        let a = diverged.pair.a
        var saved = SavedConflicts()
        // Saved while nothing was in conflict: not remembered.
        saved.saved("alpha.md", conflicts: [])
        let (repository, result) = try integrate(a)
        let (paths, _) = try conflicts(result)
        saved.mergeStarted()
        #expect(paths == ["alpha.md"])
        let resolution = try repository.resolve(saved: saved.take())
        #expect(resolution == SavedResolution(resolved: [], marked: []))
        #expect(try repository.status().conflicts == ["alpha.md"])
    }

    @Test func theAppsConflictMarkersAreNeverCommitted() throws {
        let diverged = try conflictOnLineTwo()
        let a = diverged.pair.a
        let (repository, result) = try integrate(a)
        _ = try conflicts(result)
        try repository.keep(.theirs, path: "alpha.md")
        _ = try repository.commitChanges(message: CommitMessage.merge, identity: Fixture.author, date: Fixture.date)
        let concluded = try Fixture.headCommit(in: a)

        // The marked text comes back after the merge, as Undo would bring it.
        try Fixture.write(markers, "alpha.md", in: a)
        let refused = #expect(throws: GitError.self) {
            try repository.commitChanges(message: "Update alpha.md", identity: Fixture.author, date: Fixture.date)
        }
        #expect(refused?.kind == .conflictMarkers(["alpha.md"]))
        #expect(try Fixture.headCommit(in: a) == concluded)

        let anyway = try repository.commitChanges(
            message: "Update alpha.md", identity: Fixture.author, date: Fixture.date, allowingConflictMarkers: true)
        #expect(anyway != nil)
    }

    @Test func markersOfOtherToolsAreCommitted() throws {
        let pair = try Fixture.remotePair()
        try Fixture.write("<<<<<<< HEAD\nA\n=======\nB\n>>>>>>> topic\n", "alpha.md", in: pair.a)
        let repository = try #require(try GitRepository.open(pair.a))
        let commit = try repository.commitChanges(message: "Update alpha.md", identity: Fixture.author, date: Fixture.date)
        #expect(commit != nil)
    }

    @Test func theMergeInProgressIsFoundAgainAfterReopening() throws {
        let diverged = try diverge(
            mine: { try Fixture.write(mine, "alpha.md", in: $0) },
            theirs: { root in
                try Fixture.write(theirs, "alpha.md", in: root)
                try Fixture.write("Ipsum notes, theirs.\n", "beta.md", in: root)
            }
        )
        let a = diverged.pair.a
        let (_, result) = try integrate(a)
        let (_, snapshot) = try conflicts(result)

        let reopened = try #require(try GitRepository.open(a))
        let found = try #require(reopened.currentMergeSnapshot())
        #expect(found == snapshot)
        #expect(reopened.canUndoMerge(found))
        try reopened.undoMerge(found)
        #expect(try Fixture.read("alpha.md", in: a) == mine)
        #expect(!exists(".git/ancla-merge", in: a))
        #expect(reopened.currentMergeSnapshot() == nil)
    }

    @Test func theMergeRecordIsDroppedWhenTheMergeIsConcluded() throws {
        let diverged = try conflictOnLineTwo()
        let a = diverged.pair.a
        let (repository, result) = try integrate(a)
        _ = try conflicts(result)
        #expect(exists(".git/ancla-merge", in: a))
        try repository.keep(.mine, path: "alpha.md")
        _ = try repository.commitChanges(message: CommitMessage.merge, identity: Fixture.author, date: Fixture.date)
        #expect(!exists(".git/ancla-merge", in: a))
        #expect(repository.currentMergeSnapshot() == nil)
    }

    @Test func aMergeRecordThatDoesNotMatchIsIgnored() throws {
        let diverged = try conflictOnLineTwo()
        let a = diverged.pair.a
        let (repository, result) = try integrate(a)
        _ = try conflicts(result)
        let record = try Fixture.read(".git/ancla-merge", in: a)
        let lines = record.split(separator: "\n").map(String.init)
        // Recorded for another HEAD.
        try Fixture.write("\(diverged.theirs)\n\(lines[1])\n\(lines[2])\n", ".git/ancla-merge", in: a)
        #expect(repository.currentMergeSnapshot() == nil)
        try Fixture.write("unreadable\n", ".git/ancla-merge", in: a)
        #expect(repository.currentMergeSnapshot() == nil)
    }

    @Test func keepTheirsWritesTheirVersionExactly() throws {
        let diverged = try conflictOnLineTwo()
        let a = diverged.pair.a
        let (repository, result) = try integrate(a)
        _ = try conflicts(result)

        try repository.keep(.theirs, path: "alpha.md")
        #expect(try Fixture.read("alpha.md", in: a) == theirs)
        let status = try repository.status()
        #expect(status.conflicts == [])
        #expect(status.changes == [GitChange(path: "alpha.md", kind: .modified)])
        let resolvedAgain = #expect(throws: GitError.self) { try repository.keep(.mine, path: "alpha.md") }
        #expect(resolvedAgain?.kind == .notFound)
        #expect(try Fixture.read("alpha.md", in: a) == theirs)
        let commit = try #require(try repository.commitChanges(message: CommitMessage.merge, identity: Fixture.author, date: Fixture.date))
        let info = try Fixture.commitInfo(commit.hex, in: a)
        #expect(info.contents["alpha.md"] == theirs)
        #expect(info.parents == [diverged.mine, diverged.theirs])
    }

    @Test func keepMineWritesMyVersionExactly() throws {
        let diverged = try conflictOnLineTwo()
        let a = diverged.pair.a
        let (repository, result) = try integrate(a)
        _ = try conflicts(result)

        try repository.keep(.mine, path: "alpha.md")
        #expect(try Fixture.read("alpha.md", in: a) == mine)
        let status = try repository.status()
        #expect(status.conflicts == [])
        #expect(status.changes == [])
        let commit = try #require(try repository.commitChanges(message: CommitMessage.merge, identity: Fixture.author, date: Fixture.date))
        let info = try Fixture.commitInfo(commit.hex, in: a)
        #expect(info.contents["alpha.md"] == mine)
        #expect(info.parents == [diverged.mine, diverged.theirs])
    }

    @Test func keepRefusesAPathWithoutAConflict() throws {
        let diverged = try conflictOnLineTwo()
        let (repository, result) = try integrate(diverged.pair.a)
        _ = try conflicts(result)
        let error = #expect(throws: GitError.self) { try repository.keep(.theirs, path: "beta.md") }
        #expect(error?.kind == .notFound)
        #expect(try Fixture.read("beta.md", in: diverged.pair.a) == "Ipsum notes.\n")
    }

    @Test func binaryConflictKeepsMineWithoutMarkers() throws {
        let original = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0x00, 0x01, 0x02])
        let minePicture = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0x00, 0x0A, 0x0B])
        let theirPicture = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0x00, 0x1A, 0x1B])
        let pair = try Fixture.remotePair()
        try original.write(to: pair.b.appendingPathComponent("x.png"))
        try Fixture.commitAndPush(in: pair.b)
        try Fixture.pull(in: pair.a).expectFastForward()
        try minePicture.write(to: pair.a.appendingPathComponent("x.png"))
        try Fixture.commitAll(in: pair.a)
        try theirPicture.write(to: pair.b.appendingPathComponent("x.png"))
        try Fixture.commitAndPush(in: pair.b)
        try Fixture.fetch(in: pair.a)

        let (repository, result) = try integrate(pair.a)
        let (paths, _) = try conflicts(result)
        #expect(paths == ["x.png"])
        #expect(try bytes("x.png", in: pair.a) == minePicture)
        #expect(repository.state == .merging)
        try repository.keep(.theirs, path: "x.png")
        #expect(try bytes("x.png", in: pair.a) == theirPicture)
        #expect(try repository.status().conflicts == [])
    }

    @Test(arguments: [ConflictSide.mine, .theirs])
    func keepingASideKeepsItsExecutableBit(side: ConflictSide) throws {
        let pair = try Fixture.remotePair()
        let script = pair.b.appendingPathComponent("tool.sh")
        try Fixture.write("echo lorem\n", "tool.sh", in: pair.b)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: script.path)
        try Fixture.commitAndPush(in: pair.b)
        try Fixture.pull(in: pair.a).expectFastForward()
        try Fixture.write("echo mine\n", "tool.sh", in: pair.a)
        try Fixture.commitAll(in: pair.a)
        try Fixture.write("echo theirs\n", "tool.sh", in: pair.b)
        try Fixture.commitAndPush(in: pair.b)
        try Fixture.fetch(in: pair.a)

        let (repository, result) = try integrate(pair.a)
        _ = try conflicts(result)
        try repository.keep(side, path: "tool.sh")
        let attributes = try FileManager.default.attributesOfItem(atPath: pair.a.appendingPathComponent("tool.sh").path)
        let permissions = (attributes[.posixPermissions] as? NSNumber)?.intValue ?? 0
        let executable = permissions & 0o111
        #expect(executable == 0o111)
        let status = try repository.status()
        #expect(status.conflicts == [])
        let commit = try #require(try repository.commitChanges(message: CommitMessage.merge, identity: Fixture.author, date: Fixture.date))
        let mode = try Fixture.commitInfo(commit.hex, in: pair.a).files["tool.sh"]
        #expect(mode == 0o100755)
    }

    @Test func noteDeletedHereAndChangedThereIsAConflict() throws {
        let diverged = try diverge(
            mine: { try FileManager.default.removeItem(at: $0.appendingPathComponent("alpha.md")) },
            theirs: { try Fixture.write(theirs, "alpha.md", in: $0) }
        )
        let a = diverged.pair.a
        let (repository, result) = try integrate(a)
        let (paths, _) = try conflicts(result)
        #expect(paths == ["alpha.md"])
        #expect(try Fixture.read("alpha.md", in: a) == theirs)
        #expect(try repository.status().conflicts == ["alpha.md"])

        try repository.keep(.mine, path: "alpha.md")
        #expect(!exists("alpha.md", in: a))
        #expect(try repository.status().conflicts == [])
        let commit = try #require(try repository.commitChanges(message: CommitMessage.merge, identity: Fixture.author, date: Fixture.date))
        let info = try Fixture.commitInfo(commit.hex, in: a)
        #expect(info.contents["alpha.md"] == nil)
        #expect(info.parents.count == 2)
    }

    @Test func noteChangedHereAndDeletedThereIsAConflict() throws {
        let diverged = try diverge(
            mine: { try Fixture.write(mine, "alpha.md", in: $0) },
            theirs: { try FileManager.default.removeItem(at: $0.appendingPathComponent("alpha.md")) }
        )
        let a = diverged.pair.a
        let (repository, result) = try integrate(a)
        let (paths, _) = try conflicts(result)
        #expect(paths == ["alpha.md"])
        #expect(try Fixture.read("alpha.md", in: a) == mine)
        try repository.keep(.theirs, path: "alpha.md")
        #expect(!exists("alpha.md", in: a))
        #expect(try repository.status().conflicts == [])
    }

    @Test func noteAddedOnBothSidesIsAConflict() throws {
        let diverged = try diverge(
            mine: { try Fixture.write("Dolor, mine.\n", "gamma.md", in: $0) },
            theirs: { try Fixture.write("Dolor, theirs.\n", "gamma.md", in: $0) }
        )
        let (_, result) = try integrate(diverged.pair.a)
        let (paths, _) = try conflicts(result)
        #expect(paths == ["gamma.md"])
        let text = try Fixture.read("gamma.md", in: diverged.pair.a)
        #expect(text == "<<<<<<< mine\nDolor, mine.\n=======\nDolor, theirs.\n>>>>>>> origin\n")
    }

    @Test func conflictingMergeBlockedByAnIgnoredFileWritesNothing() throws {
        let diverged = try diverge(
            mine: { try Fixture.write(mine, "alpha.md", in: $0) },
            theirs: { root in
                try Fixture.write(theirs, "alpha.md", in: root)
                try Fixture.write("Dolor notes, theirs.\n", "gamma.md", in: root)
            }
        )
        let a = diverged.pair.a
        try Fixture.write("gamma.md\n", ".git/info/exclude", in: a)
        let held = "Dolor notes, kept here and ignored.\n"
        try Fixture.write(held, "gamma.md", in: a)

        let (repository, result) = try integrate(a)
        #expect(result == .blockedByLocalChanges(["gamma.md"]))
        #expect(try Fixture.read("gamma.md", in: a) == held)
        #expect(try Fixture.read("alpha.md", in: a) == mine)
        #expect(repository.state == .clean)
        #expect(!repository.hasInterruptedUpdate)
        #expect(try repository.status().conflicts == [])
    }

    @Test func folderChangedBehindAConflictingMergeIsUndone() throws {
        let diverged = try diverge(
            mine: { try Fixture.write(mine, "alpha.md", in: $0) },
            theirs: { root in
                try Fixture.write(theirs, "alpha.md", in: root)
                try Fixture.write("Ipsum notes, theirs.\n", "beta.md", in: root)
            }
        )
        let a = diverged.pair.a
        let repository = try #require(try GitRepository.open(a))
        let typed = "Ipsum notes, typed meanwhile.\n"
        repository.afterCheckoutForTesting = { try? Fixture.write(typed, "beta.md", in: a) }
        let result = try repository.integrate(try #require(try repository.remoteInfo()), identity: Fixture.author)
        #expect(result == .incomplete(["beta.md"]))
        #expect(repository.state == .clean)
        #expect(!repository.hasInterruptedUpdate)
        #expect(try Fixture.read("alpha.md", in: a) == mine)
        #expect(try Fixture.read("beta.md", in: a) == typed)
        #expect(try Fixture.headCommit(in: a) == diverged.mine)
        let status = try repository.status()
        #expect(status.conflicts == [])
        #expect(status.changes == [GitChange(path: "beta.md", kind: .modified)])
    }

    private func manual(
        _ result: IntegrateResult, sourceLocation: SourceLocation = #_sourceLocation
    ) throws -> ([String], IntegrateResult.ManualReason) {
        guard case .needsManualUpdate(let paths, let reason) = result else {
            Issue.record("Expected a manual update, got \(result)", sourceLocation: sourceLocation)
            throw GitError(kind: .other(-1), message: "No manual update.")
        }
        return (paths, reason)
    }

    /// Asserts that `a` is as it was before the merge: HEAD on `mine`, no merge in progress, no marker.
    private func expectNothingWritten(_ diverged: Diverged, sourceLocation: SourceLocation = #_sourceLocation) throws {
        let repository = try #require(try GitRepository.open(diverged.pair.a))
        #expect(try Fixture.headCommit(in: diverged.pair.a) == diverged.mine, sourceLocation: sourceLocation)
        #expect(repository.state == .clean, sourceLocation: sourceLocation)
        #expect(!repository.hasInterruptedUpdate, sourceLocation: sourceLocation)
        let status = try repository.status()
        #expect(status.changes == [], sourceLocation: sourceLocation)
        #expect(status.conflicts == [], sourceLocation: sourceLocation)
    }

    @Test func fileHereAndFolderThereNeedsAManualUpdate() throws {
        let diverged = try diverge(
            mine: { try Fixture.write("Lorem x.\n", "x", in: $0) },
            theirs: { try Fixture.write("Lorem y.\n", "x/y.md", in: $0) }
        )
        let a = diverged.pair.a
        let (_, result) = try integrate(a)
        let (paths, reason) = try manual(result)
        #expect(reason == .fileFolder)
        #expect(paths.contains("x"))
        #expect(try Fixture.read("x", in: a) == "Lorem x.\n")
        try expectNothingWritten(diverged)
    }

    @Test func folderHereAndFileThereNeedsAManualUpdate() throws {
        let diverged = try diverge(
            mine: { try Fixture.write("Lorem y.\n", "x/y.md", in: $0) },
            theirs: { try Fixture.write("Lorem x.\n", "x", in: $0) }
        )
        let a = diverged.pair.a
        let (_, result) = try integrate(a)
        let (paths, reason) = try manual(result)
        #expect(reason == .fileFolder)
        #expect(paths.contains("x"))
        #expect(try Fixture.read("x/y.md", in: a) == "Lorem y.\n")
        try expectNothingWritten(diverged)
    }

    @Test func renameByCaseFromTheRemoteNeedsAManualUpdate() throws {
        let pair = try Fixture.remotePair()
        try Fixture.write("Ipsum notes, mine.\n", "beta.md", in: pair.a)
        let mineCommit = try Fixture.commitAll(in: pair.a)
        var files = Fixture.initialFiles
        files["alpha.md"] = nil
        files["Alpha.md"] = .file("Lorem notes.\n")
        try Fixture.commitTree(files, in: pair.remote)
        try Fixture.fetch(in: pair.a)
        let diverged = Diverged(pair: pair, mine: mineCommit, theirs: try Fixture.headCommit(in: pair.remote))

        let (_, result) = try integrate(pair.a)
        #expect(result == .needsManualUpdate(["Alpha.md", "alpha.md"], .caseCollision))
        let entries = try FileManager.default.contentsOfDirectory(atPath: pair.a.path).sorted()
        #expect(entries == [".git", "alpha.md", "beta.md"])
        try expectNothingWritten(diverged)
    }

    /// Commits the initial files on `main` in `root` with `alpha.md` spelled `name`, and makes the folder and the
    /// index match. Returns the commit.
    private func commitSpelling(_ name: String, in root: URL) throws -> String {
        var files = Fixture.initialFiles
        files["alpha.md"] = nil
        files[name] = .file("Lorem notes.\n")
        let commit = try Fixture.commitTree(files, in: root)
        let moved = root.appendingPathComponent("moving.tmp")
        try FileManager.default.moveItem(at: root.appendingPathComponent("alpha.md"), to: moved)
        try FileManager.default.moveItem(at: moved, to: root.appendingPathComponent(name))
        try resetIndexToHead(in: root)
        return commit
    }

    @Test func renameByCaseOnMySideOnlyIsMerged() throws {
        let pair = try Fixture.remotePair()
        let mineCommit = try commitSpelling("Alpha.md", in: pair.a)
        var files = Fixture.initialFiles
        files["beta.md"] = .file("Ipsum notes, theirs.\n")
        try Fixture.commitTree(files, in: pair.remote)
        try Fixture.fetch(in: pair.a)

        let (repository, result) = try integrate(pair.a)
        #expect(result == .merged(changed: ["beta.md"]))
        let entries = try FileManager.default.contentsOfDirectory(atPath: pair.a.path).sorted()
        #expect(entries == [".git", "Alpha.md", "beta.md"])
        let info = try Fixture.commitInfo(try Fixture.headCommit(in: pair.a), in: pair.a)
        #expect(info.parents.first == mineCommit)
        #expect(info.contents["Alpha.md"] == "Lorem notes.\n")
        #expect(info.contents["alpha.md"] == nil)
        #expect(info.contents["beta.md"] == "Ipsum notes, theirs.\n")
        #expect(try repository.status().changes == [])
        let again = try repository.integrate(try #require(try repository.remoteInfo()), identity: Fixture.author)
        #expect(again == .upToDate)
    }

    @Test func renamesByCaseOnBothSidesNeedAManualUpdate() throws {
        let pair = try Fixture.remotePair()
        let mineCommit = try commitSpelling("Alpha.md", in: pair.a)
        var files = Fixture.initialFiles
        files["alpha.md"] = nil
        files["ALPHA.md"] = .file("Lorem notes.\n")
        try Fixture.commitTree(files, in: pair.remote)
        try Fixture.fetch(in: pair.a)
        let diverged = Diverged(pair: pair, mine: mineCommit, theirs: try Fixture.headCommit(in: pair.remote))

        let (_, result) = try integrate(pair.a)
        #expect(result == .needsManualUpdate(["ALPHA.md", "Alpha.md", "alpha.md"], .caseCollision))
        try expectNothingWritten(diverged)
    }

    @Test func submoduleConflictNeedsAManualUpdate() throws {
        let pair = try Fixture.remotePair()
        var mineFiles = Fixture.initialFiles
        mineFiles["sub"] = .gitlink(String(repeating: "1", count: 40))
        let mineCommit = try Fixture.commitTree(mineFiles, in: pair.a)
        try resetIndexToHead(in: pair.a)
        var theirFiles = Fixture.initialFiles
        theirFiles["sub"] = .gitlink(String(repeating: "2", count: 40))
        try Fixture.commitTree(theirFiles, in: pair.remote)
        try Fixture.fetch(in: pair.a)
        let diverged = Diverged(pair: pair, mine: mineCommit, theirs: try Fixture.headCommit(in: pair.remote))

        let (_, result) = try integrate(pair.a)
        #expect(result == .needsManualUpdate(["sub"], .submodule))
        try expectNothingWritten(diverged)
    }

    @Test func textTheMergeCannotReadKeepsMine() throws {
        let diverged = try conflictOnLineTwo()
        let a = diverged.pair.a
        let repository = try #require(try GitRepository.open(a))
        repository.mergedTextForTesting = { result in
            git_merge_file_result_free(&result)
            result = git_merge_file_result()
        }
        let result = try repository.integrate(try #require(try repository.remoteInfo()), identity: Fixture.author)
        let (paths, _) = try conflicts(result)
        #expect(paths == ["alpha.md"])
        #expect(try Fixture.read("alpha.md", in: a) == mine)
        #expect(try repository.status().conflicts == ["alpha.md"])
    }

    @Test func markersLeftWithoutTheSeparatorAreRefused() throws {
        let diverged = try conflictOnLineTwo()
        let a = diverged.pair.a
        let (repository, result) = try integrate(a)
        _ = try conflicts(result)
        try Fixture.write("Line one.\n<<<<<<< mine\nMine two.\nTheirs two.\n>>>>>>> origin\nLine three.\n", "alpha.md", in: a)
        let error = #expect(throws: GitError.self) { try repository.markResolved(path: "alpha.md") }
        #expect(error?.kind == .mergeConflict)
        #expect(try repository.status().conflicts == ["alpha.md"])
    }

    private func resetIndexToHead(in root: URL) throws {
        try Fixture.withRepository(root) { repo in
            var head: OpaquePointer?
            try GitError.call { git_revparse_single(&head, repo, "HEAD^{tree}") }
            defer { git_object_free(head) }
            var index: OpaquePointer?
            try GitError.call { git_repository_index(&index, repo) }
            defer { git_index_free(index) }
            try GitError.call { git_index_read_tree(index, head) }
            try GitError.call { git_index_write(index) }
        }
    }

    @Test func mergeInProgressRefusesAnotherIntegrate() throws {
        let diverged = try conflictOnLineTwo()
        let (repository, result) = try integrate(diverged.pair.a)
        _ = try conflicts(result)
        let error = #expect(throws: GitError.self) {
            try repository.integrate(try #require(try repository.remoteInfo()), identity: Fixture.author)
        }
        #expect(error?.kind == .mergeConflict)
    }

    // MARK: Undo

    @Test func undoRestoresTheStateBeforeTheMerge() throws {
        let diverged = try diverge(
            mine: { try Fixture.write(mine, "alpha.md", in: $0) },
            theirs: { root in
                try Fixture.write(theirs, "alpha.md", in: root)
                try Fixture.write("Ipsum notes, theirs.\n", "beta.md", in: root)
                try Fixture.write("Dolor notes.\n", "folder/gamma.md", in: root)
            }
        )
        let a = diverged.pair.a
        let (repository, result) = try integrate(a)
        let (_, snapshot) = try conflicts(result)
        #expect(repository.canUndoMerge(snapshot))

        let unrestored = try repository.undoMerge(snapshot)
        #expect(unrestored == [])
        #expect(try Fixture.read("alpha.md", in: a) == mine)
        #expect(try Fixture.read("beta.md", in: a) == "Ipsum notes.\n")
        #expect(!exists("folder/gamma.md", in: a))
        #expect(repository.state == .clean)
        #expect(try Fixture.headCommit(in: a) == diverged.mine)
        #expect(!exists(".git/MERGE_HEAD", in: a))
        #expect(!repository.hasInterruptedUpdate)
        let status = try repository.status()
        #expect(status.changes == [])
        #expect(status.conflicts == [])
        #expect(status.ahead == 1)
        #expect(status.behind == 1)
        #expect(!repository.canUndoMerge(snapshot))
    }

    @Test func undoAfterAnEditIsRefusedAndKeepsTheText() throws {
        let diverged = try conflictOnLineTwo()
        let a = diverged.pair.a
        let (repository, result) = try integrate(a)
        let (_, snapshot) = try conflicts(result)
        let typed = "Line one.\nTyped after the merge.\nLine three.\n"
        try Fixture.write(typed, "alpha.md", in: a)
        #expect(!repository.canUndoMerge(snapshot))

        let error = #expect(throws: GitError.self) { try repository.undoMerge(snapshot) }
        #expect(error?.kind == .uncommittedChanges)
        #expect(try Fixture.read("alpha.md", in: a) == typed)
        #expect(repository.state == .merging)
        #expect(try repository.status().conflicts == ["alpha.md"])
    }

    @Test func undoAfterAnEditToAMergedFileIsRefused() throws {
        let diverged = try diverge(
            mine: { try Fixture.write(mine, "alpha.md", in: $0) },
            theirs: { root in
                try Fixture.write(theirs, "alpha.md", in: root)
                try Fixture.write("Ipsum notes, theirs.\n", "beta.md", in: root)
            }
        )
        let a = diverged.pair.a
        let (repository, result) = try integrate(a)
        let (_, snapshot) = try conflicts(result)
        let typed = "Ipsum notes, typed after the merge.\n"
        try Fixture.write(typed, "beta.md", in: a)

        let error = #expect(throws: GitError.self) { try repository.undoMerge(snapshot) }
        #expect(error?.kind == .uncommittedChanges)
        #expect(try Fixture.read("beta.md", in: a) == typed)
        #expect(try Fixture.read("alpha.md", in: a) == markers)
        #expect(repository.state == .merging)
    }

    @Test func undoAfterKeepingASideIsRefused() throws {
        let diverged = try conflictOnLineTwo()
        let (repository, result) = try integrate(diverged.pair.a)
        let (_, snapshot) = try conflicts(result)
        try repository.keep(.theirs, path: "alpha.md")
        let error = #expect(throws: GitError.self) { try repository.undoMerge(snapshot) }
        #expect(error?.kind == .uncommittedChanges)
        #expect(try Fixture.read("alpha.md", in: diverged.pair.a) == theirs)
    }

    @Test func undoOfABinaryConflictEndsTheMerge() throws {
        let pair = try Fixture.remotePair()
        try Data([0x00, 0x01]).write(to: pair.b.appendingPathComponent("x.png"))
        try Fixture.commitAndPush(in: pair.b)
        try Fixture.pull(in: pair.a).expectFastForward()
        try Data([0x00, 0x02]).write(to: pair.a.appendingPathComponent("x.png"))
        let mineCommit = try Fixture.commitAll(in: pair.a)
        try Data([0x00, 0x03]).write(to: pair.b.appendingPathComponent("x.png"))
        try Fixture.commitAndPush(in: pair.b)
        try Fixture.fetch(in: pair.a)

        let (repository, result) = try integrate(pair.a)
        let (_, snapshot) = try conflicts(result)
        #expect(snapshot.paths == [])
        try repository.undoMerge(snapshot)
        #expect(repository.state == .clean)
        #expect(try bytes("x.png", in: pair.a) == Data([0x00, 0x02]))
        #expect(try Fixture.headCommit(in: pair.a) == mineCommit)
        let status = try repository.status()
        #expect(status.conflicts == [])
        #expect(status.changes == [])
    }

    @Test func undoOutsideAMergeIsRefused() throws {
        let diverged = try conflictOnLineTwo()
        let (repository, result) = try integrate(diverged.pair.a)
        let (_, snapshot) = try conflicts(result)
        try repository.keep(.mine, path: "alpha.md")
        _ = try repository.commitChanges(message: CommitMessage.merge, identity: Fixture.author, date: Fixture.date)
        let head = try Fixture.headCommit(in: diverged.pair.a)
        #expect(throws: GitError.self) { try repository.undoMerge(snapshot) }
        #expect(try Fixture.headCommit(in: diverged.pair.a) == head)
    }

    // MARK: Interrupted merges

    @Test func interruptedConflictingMergeIsUndone() throws {
        let diverged = try diverge(
            mine: { try Fixture.write(mine, "alpha.md", in: $0) },
            theirs: { root in
                try Fixture.write(theirs, "alpha.md", in: root)
                try Fixture.write("Ipsum notes, theirs.\n", "beta.md", in: root)
            }
        )
        let a = diverged.pair.a
        let (repository, result) = try integrate(a)
        let (_, snapshot) = try conflicts(result)
        // A crash after the merge state was written and before the record was removed.
        try Fixture.write("\(diverged.mine)\n\(snapshot.tree)\nmerge\n", ".git/ancla-integrating", in: a)
        let blocked = #expect(throws: GitError.self) {
            try repository.commitChanges(message: CommitMessage.merge, identity: Fixture.author, date: Fixture.date)
        }
        #expect(blocked?.kind == .locked)

        let recovered = try repository.integrate(try #require(try repository.remoteInfo()), identity: Fixture.author)
        #expect(recovered == .recoveredInterruptedUpdate(.rolledBack(unrestored: [])))
        #expect(repository.state == .clean)
        #expect(try Fixture.read("alpha.md", in: a) == mine)
        #expect(try Fixture.read("beta.md", in: a) == "Ipsum notes.\n")
        let status = try repository.status()
        #expect(status.conflicts == [])
        #expect(status.changes == [])
        #expect(!repository.hasInterruptedUpdate)
    }

    @Test func interruptedCleanMergeIsCompletedOrUndone() throws {
        let diverged = try diverge(
            mine: { try Fixture.write("Line one, mine.\nLine two.\nLine three.\n", "alpha.md", in: $0) },
            theirs: { try Fixture.write("Ipsum notes, theirs.\n", "beta.md", in: $0) }
        )
        let a = diverged.pair.a
        let (repository, result) = try integrate(a)
        #expect(result == .merged(changed: ["beta.md"]))
        let merge = try Fixture.headCommit(in: a)
        try Fixture.write("\(diverged.mine)\n\(merge)\n", ".git/ancla-integrating", in: a)
        let completed = try repository.integrate(try #require(try repository.remoteInfo()), identity: Fixture.author)
        #expect(completed == .recoveredInterruptedUpdate(.completed))
        #expect(try Fixture.read("beta.md", in: a) == "Ipsum notes, theirs.\n")
    }

    @Test func interruptedCleanMergeBeforeTheBranchMovedIsUndone() throws {
        let diverged = try diverge(
            mine: { try Fixture.write("Line one, mine.\nLine two.\nLine three.\n", "alpha.md", in: $0) },
            theirs: { try Fixture.write("Ipsum notes, theirs.\n", "beta.md", in: $0) }
        )
        let a = diverged.pair.a
        let (_, result) = try integrate(a)
        #expect(result == .merged(changed: ["beta.md"]))
        let merge = try Fixture.headCommit(in: a)
        // A crash after the folder was written and before the branch moved.
        try Fixture.setReference("refs/heads/main", to: diverged.mine, in: a)
        try Fixture.write("\(diverged.mine)\n\(merge)\n", ".git/ancla-integrating", in: a)

        let repository = try #require(try GitRepository.open(a))
        let recovered = try repository.integrate(try #require(try repository.remoteInfo()), identity: Fixture.author)
        #expect(recovered == .recoveredInterruptedUpdate(.rolledBack(unrestored: [])))
        #expect(try Fixture.read("beta.md", in: a) == "Ipsum notes.\n")
        #expect(try Fixture.headCommit(in: a) == diverged.mine)
        let status = try repository.status()
        #expect(status.changes == [])
        #expect(status.behind == 1)
        #expect(!repository.hasInterruptedUpdate)
    }

    @Test func interruptedUndoIsCompletedByTheNextIntegrate() throws {
        let diverged = try diverge(
            mine: { try Fixture.write(mine, "alpha.md", in: $0) },
            theirs: { root in
                try Fixture.write(theirs, "alpha.md", in: root)
                try Fixture.write("Ipsum notes, theirs.\n", "beta.md", in: root)
            }
        )
        let a = diverged.pair.a
        let (_, result) = try integrate(a)
        let (_, snapshot) = try conflicts(result)
        // A crash in the middle of `undoMerge`: its record is written and one file is already back.
        try Fixture.write("\(diverged.mine)\n\(snapshot.tree)\nmerge\n", ".git/ancla-integrating", in: a)
        try Fixture.write("Ipsum notes.\n", "beta.md", in: a)

        let repository = try #require(try GitRepository.open(a))
        #expect(repository.hasInterruptedUpdate)
        let blocked = #expect(throws: GitError.self) {
            try repository.commitChanges(message: CommitMessage.merge, identity: Fixture.author, date: Fixture.date)
        }
        #expect(blocked?.kind == .locked)
        let recovered = try repository.integrate(try #require(try repository.remoteInfo()), identity: Fixture.author)
        #expect(recovered == .recoveredInterruptedUpdate(.rolledBack(unrestored: [])))
        #expect(try Fixture.read("alpha.md", in: a) == mine)
        #expect(try Fixture.read("beta.md", in: a) == "Ipsum notes.\n")
        #expect(repository.state == .clean)
        #expect(!exists(".git/MERGE_HEAD", in: a))
        let status = try repository.status()
        #expect(status.changes == [])
        #expect(status.conflicts == [])
    }
}
