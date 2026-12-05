@testable import AnclaGit
import CLibgit2
import Darwin
import Foundation
import Testing

@Suite struct FastForwardTests {
    private func fileType(_ url: URL) -> mode_t? {
        var info = stat()
        guard lstat(url.path, &info) == 0 else { return nil }
        return info.st_mode & S_IFMT
    }

    private func status(of root: URL) throws -> GitStatus {
        try #require(try GitRepository.open(root)).status()
    }

    @Test func remoteChangeIsFastForwarded() throws {
        let pair = try Fixture.remotePair()
        try Fixture.write("Lorem notes, second draft.\n", "alpha.md", in: pair.b)
        try Fixture.commitAndPush(in: pair.b)
        try Fixture.fetch(in: pair.a)
        let before = try status(of: pair.a)
        #expect(before.behind == 1)

        let repository = try #require(try GitRepository.open(pair.a))
        let result = try repository.integrate(try #require(try repository.remoteInfo()))
        #expect(result == .fastForwarded(changed: ["alpha.md"]))
        #expect(try Fixture.read("alpha.md", in: pair.a) == "Lorem notes, second draft.\n")
        let after = try status(of: pair.a)
        #expect(after.changes == [])
        #expect(after.ahead == 0)
        #expect(after.behind == 0)
        #expect(try Fixture.headCommit(in: pair.a) == Fixture.headCommit(in: pair.b))
    }

    @Test func nothingNewIsUpToDate() throws {
        let pair = try Fixture.remotePair()
        let result = try Fixture.pull(in: pair.a)
        #expect(result == .upToDate)
    }

    @Test func localCommitsAheadAreUpToDate() throws {
        let pair = try Fixture.remotePair()
        try Fixture.write("Lorem notes, local draft.\n", "alpha.md", in: pair.a)
        let local = try Fixture.commitAll(in: pair.a)
        let result = try Fixture.pull(in: pair.a)
        #expect(result == .upToDate)
        #expect(try Fixture.headCommit(in: pair.a) == local)
    }

    @Test func uncommittedEditBlocksTheFastForward() throws {
        let pair = try Fixture.remotePair()
        let head = try Fixture.headCommit(in: pair.a)
        let mine = "Lorem notes, edited here and not saved.\n"
        try Fixture.write(mine, "alpha.md", in: pair.a)
        try Fixture.write("Lorem notes, second draft.\n", "alpha.md", in: pair.b)
        try Fixture.commitAndPush(in: pair.b)

        let result = try Fixture.pull(in: pair.a)
        #expect(result == .blockedByLocalChanges(["alpha.md"]))
        #expect(try Data(contentsOf: pair.a.appendingPathComponent("alpha.md")) == Data(mine.utf8))
        #expect(try Fixture.headCommit(in: pair.a) == head)
        let after = try status(of: pair.a)
        #expect(after.behind == 1)
        #expect(after.changes == [GitChange(path: "alpha.md", kind: .modified)])
    }

    @Test func blockedFastForwardWritesNoOtherFile() throws {
        let pair = try Fixture.remotePair()
        let mine = "Lorem notes, edited here and not saved.\n"
        try Fixture.write(mine, "alpha.md", in: pair.a)
        try Fixture.write("Lorem notes, second draft.\n", "alpha.md", in: pair.b)
        try Fixture.write("Ipsum notes, second draft.\n", "beta.md", in: pair.b)
        try Fixture.write("Dolor notes.\n", "gamma.md", in: pair.b)
        try Fixture.commitAndPush(in: pair.b)

        let result = try Fixture.pull(in: pair.a)
        #expect(result == .blockedByLocalChanges(["alpha.md"]))
        #expect(try Fixture.read("beta.md", in: pair.a) == "Ipsum notes.\n")
        let gamma = FileManager.default.fileExists(atPath: pair.a.appendingPathComponent("gamma.md").path)
        #expect(!gamma)
    }

    @Test func untrackedFileInTheWayBlocks() throws {
        let pair = try Fixture.remotePair()
        let mine = "Dolor notes, written here.\n"
        try Fixture.write(mine, "gamma.md", in: pair.a)
        try Fixture.write("Dolor notes, from elsewhere.\n", "gamma.md", in: pair.b)
        try Fixture.commitAndPush(in: pair.b)

        let result = try Fixture.pull(in: pair.a)
        #expect(result == .blockedByLocalChanges(["gamma.md"]))
        #expect(try Fixture.read("gamma.md", in: pair.a) == mine)
    }

    @Test func ignoredFileInTheWayBlocks() throws {
        let pair = try Fixture.remotePair()
        try Fixture.write("*.log\n", ".gitignore", in: pair.a)
        try Fixture.commitAndPush(in: pair.a)
        try Fixture.pull(in: pair.b).expectFastForward()
        let mine = "Local log text.\n"
        try Fixture.write(mine, "notes.log", in: pair.a)
        try Fixture.withRepository(pair.b) { repo in
            var index: OpaquePointer?
            try GitError.call { git_repository_index(&index, repo) }
            defer { git_index_free(index) }
            try Fixture.write("Remote log text.\n", "notes.log", in: pair.b)
            try GitError.call { git_index_add_bypath(index, "notes.log") }
            try GitError.call { git_index_write(index) }
        }
        try Fixture.commitAndPush(in: pair.b)

        let result = try Fixture.pull(in: pair.a)
        #expect(result == .blockedByLocalChanges(["notes.log"]))
        #expect(try Fixture.read("notes.log", in: pair.a) == mine)
    }

    @Test func uncommittedEditElsewhereSurvives() throws {
        let pair = try Fixture.remotePair()
        let mine = "Ipsum notes, edited here and not saved.\n"
        try Fixture.write(mine, "beta.md", in: pair.a)
        try Fixture.write("Lorem notes, second draft.\n", "alpha.md", in: pair.b)
        try Fixture.commitAndPush(in: pair.b)

        let result = try Fixture.pull(in: pair.a)
        #expect(result == .fastForwarded(changed: ["alpha.md"]))
        #expect(try Fixture.read("alpha.md", in: pair.a) == "Lorem notes, second draft.\n")
        #expect(try Fixture.read("beta.md", in: pair.a) == mine)
        let after = try status(of: pair.a)
        #expect(after.changes == [GitChange(path: "beta.md", kind: .modified)])
        #expect(after.behind == 0)
    }

    @Test func remoteDeletionAndAdditionAreReported() throws {
        let pair = try Fixture.remotePair()
        try FileManager.default.removeItem(at: pair.b.appendingPathComponent("beta.md"))
        try Fixture.write("Dolor notes.\n", "folder/gamma.md", in: pair.b)
        try Fixture.commitAndPush(in: pair.b)

        let result = try Fixture.pull(in: pair.a)
        #expect(result == .fastForwarded(changed: ["beta.md", "folder/gamma.md"]))
        let beta = FileManager.default.fileExists(atPath: pair.a.appendingPathComponent("beta.md").path)
        #expect(!beta)
        #expect(try Fixture.read("folder/gamma.md", in: pair.a) == "Dolor notes.\n")
    }

    @Test func emptyRemoteHasNothing() throws {
        let scratch = try Scratch()
        let remote = scratch.path("remote.git")
        try Fixture.initRepository(at: remote, bare: true)
        try Fixture.initRepository(at: scratch.path("a"))
        try addOrigin(remote, in: scratch.path("a"))
        let result = try Fixture.pull(in: scratch.path("a"))
        #expect(result == .nothingOnRemote)
    }

    @Test func unbornBranchTakesTheRemote() throws {
        let scratch = try Scratch()
        let remote = scratch.path("remote.git")
        let local = scratch.path("a")
        try Fixture.initRepository(at: remote, bare: true)
        try Fixture.commitTree(Fixture.initialFiles, in: remote)
        try Fixture.initRepository(at: local)
        try addOrigin(remote, in: local)
        try Fixture.write("Dolor notes, written here.\n", "gamma.md", in: local)

        let result = try Fixture.pull(in: local)
        #expect(result == .fastForwarded(changed: ["alpha.md", "beta.md"]))
        #expect(try Fixture.headCommit(in: local) == Fixture.headCommit(in: remote))
        #expect(try Fixture.read("alpha.md", in: local) == "Lorem notes.\n")
        let after = try status(of: local)
        #expect(after.changes == [GitChange(path: "gamma.md", kind: .added)])
    }

    @Test func unbornBranchKeepsAnUntrackedNoteOfTheSameName() throws {
        let scratch = try Scratch()
        let remote = scratch.path("remote.git")
        let local = scratch.path("a")
        try Fixture.initRepository(at: remote, bare: true)
        try Fixture.commitTree(Fixture.initialFiles, in: remote)
        try Fixture.initRepository(at: local)
        try addOrigin(remote, in: local)
        let mine = "Lorem notes, written here first.\n"
        try Fixture.write(mine, "alpha.md", in: local)

        let result = try Fixture.pull(in: local)
        #expect(result == .blockedByLocalChanges(["alpha.md"]))
        #expect(try Fixture.read("alpha.md", in: local) == mine)
        let unborn = try #require(try GitRepository.open(local)).isUnborn
        #expect(unborn)
    }

    /// A remote whose `main` holds `files`, and a clone `a` where every link is a plain file holding its target, as
    /// the app writes links.
    private func pairWithLinks(_ files: [String: Fixture.Entry]) throws -> RemotePair {
        let pair = RemotePair(scratch: try Scratch())
        try Fixture.initRepository(at: pair.remote, bare: true)
        try Fixture.commitTree(files, in: pair.remote)
        try Fixture.clone(pair.remote, to: pair.a)
        for (path, entry) in files {
            guard case .link(let target) = entry else { continue }
            let url = pair.a.appendingPathComponent(path)
            try FileManager.default.removeItem(at: url)
            try Data(target.utf8).write(to: url)
        }
        return pair
    }

    /// Asserts that `a` holds the initial notes, HEAD did not move and no update marker is left.
    private func expectUntouched(_ pair: RemotePair, head: String, sourceLocation: SourceLocation = #_sourceLocation) throws {
        #expect(try Fixture.read("alpha.md", in: pair.a) == "Lorem notes.\n", sourceLocation: sourceLocation)
        #expect(try Fixture.headCommit(in: pair.a) == head, sourceLocation: sourceLocation)
        let marker = FileManager.default.fileExists(atPath: pair.a.appendingPathComponent(".git/ancla-integrating").path)
        #expect(!marker, sourceLocation: sourceLocation)
    }

    @Test func addedLinkNeedsAManualUpdate() throws {
        let pair = try Fixture.remotePair()
        let head = try Fixture.headCommit(in: pair.a)
        var files = Fixture.initialFiles
        files["link"] = .link("/etc/hosts")
        files["alpha.md"] = .file("Lorem notes, second draft.\n")
        try Fixture.commitTree(files, in: pair.remote)

        let result = try Fixture.pull(in: pair.a)
        #expect(result == .needsManualUpdate(["link"], .symbolicLink))
        try expectUntouched(pair, head: head)
        #expect(fileType(pair.a.appendingPathComponent("link")) == nil)
    }

    @Test func unchangedLinkStaysAPlainFile() throws {
        var files = Fixture.initialFiles
        files["link"] = .link("alpha.md")
        let pair = try pairWithLinks(files)
        let clean = try status(of: pair.a)
        #expect(clean.changes == [])
        files["alpha.md"] = .file("Lorem notes, second draft.\n")
        try Fixture.commitTree(files, in: pair.remote)

        let result = try Fixture.pull(in: pair.a)
        #expect(result == .fastForwarded(changed: ["alpha.md"]))
        #expect(fileType(pair.a.appendingPathComponent("link")) == S_IFREG)
        #expect(try Fixture.read("link", in: pair.a) == "alpha.md")
        let after = try status(of: pair.a)
        #expect(after.changes == [])
        try Fixture.write("Lorem notes, third draft.\n", "alpha.md", in: pair.a)
        let id = try Fixture.commitAll(in: pair.a)
        let info = try Fixture.commitInfo(id, in: pair.a)
        #expect(info.files["link"] == UInt32(GIT_FILEMODE_LINK.rawValue))
    }

    @Test func changedOrRemovedLinkNeedsAManualUpdate() throws {
        var files = Fixture.initialFiles
        files["link"] = .link("alpha.md")
        let pair = try pairWithLinks(files)
        let head = try Fixture.headCommit(in: pair.a)
        files["link"] = .link("beta.md")
        files["alpha.md"] = .file("Lorem notes, second draft.\n")
        try Fixture.commitTree(files, in: pair.remote)
        #expect(try Fixture.pull(in: pair.a) == .needsManualUpdate(["link"], .symbolicLink))
        try expectUntouched(pair, head: head)
        #expect(try Fixture.read("link", in: pair.a) == "alpha.md")

        files["link"] = nil
        try Fixture.commitTree(files, in: pair.remote)
        #expect(try Fixture.pull(in: pair.a) == .needsManualUpdate(["link"], .symbolicLink))
        try expectUntouched(pair, head: head)
    }

    @Test func linkReplacedByAFolderNeedsAManualUpdate() throws {
        var files = Fixture.initialFiles
        files["Docs"] = .link("alpha.md")
        let pair = try pairWithLinks(files)
        let head = try Fixture.headCommit(in: pair.a)
        files["Docs"] = nil
        files["docs/payload.md"] = .file("Lorem payload.\n")
        files["alpha.md"] = .file("Lorem notes, second draft.\n")
        try Fixture.commitTree(files, in: pair.remote)

        #expect(try Fixture.pull(in: pair.a) == .needsManualUpdate(["Docs"], .symbolicLink))
        try expectUntouched(pair, head: head)
        #expect(fileType(pair.a.appendingPathComponent("Docs")) == S_IFREG)
        #expect(fileType(pair.a.appendingPathComponent("docs/payload.md")) == nil)
    }

    @Test func deletedLinkFileTurnedIntoANoteNeedsAManualUpdate() throws {
        var files = Fixture.initialFiles
        files["link"] = .link("alpha.md")
        let pair = try pairWithLinks(files)
        let head = try Fixture.headCommit(in: pair.a)
        try FileManager.default.removeItem(at: pair.a.appendingPathComponent("link"))
        files["link"] = .file("Now a note.\n")
        files["alpha.md"] = .file("Lorem notes, second draft.\n")
        try Fixture.commitTree(files, in: pair.remote)

        #expect(try Fixture.pull(in: pair.a) == .needsManualUpdate(["link"], .symbolicLink))
        try expectUntouched(pair, head: head)
        #expect(fileType(pair.a.appendingPathComponent("link")) == nil)
    }

    @Test func folderTurnedIntoALinkNeedsAManualUpdate() throws {
        let pair = try Fixture.remotePair()
        let outside = pair.scratch.path("outside")
        try FileManager.default.createDirectory(at: outside, withIntermediateDirectories: true)
        var files = Fixture.initialFiles
        files["docs/gamma.md"] = .file("Dolor notes.\n")
        try Fixture.commitTree(files, in: pair.remote)
        try Fixture.pull(in: pair.a).expectFastForward()
        let head = try Fixture.headCommit(in: pair.a)

        files["docs/gamma.md"] = nil
        files["docs"] = .link(outside.path)
        try Fixture.commitTree(files, in: pair.remote)
        #expect(try Fixture.pull(in: pair.a) == .needsManualUpdate(["docs"], .symbolicLink))
        try expectUntouched(pair, head: head)
        #expect(fileType(pair.a.appendingPathComponent("docs")) == S_IFDIR)
        #expect(try Fixture.read("docs/gamma.md", in: pair.a) == "Dolor notes.\n")
        let written = try FileManager.default.contentsOfDirectory(atPath: outside.path)
        #expect(written == [])
    }

    @Test func linkAndFolderDifferingInCaseWriteNothing() throws {
        let pair = try Fixture.remotePair()
        let head = try Fixture.headCommit(in: pair.a)
        let outside = pair.scratch.path("outside")
        try FileManager.default.createDirectory(at: outside, withIntermediateDirectories: true)
        var files = Fixture.initialFiles
        files["Docs"] = .link(outside.path)
        files["docs/payload.md"] = .file("Lorem payload.\n")
        files["alpha.md"] = .file("Lorem notes, second draft.\n")
        try Fixture.commitTree(files, in: pair.remote)

        #expect(try Fixture.pull(in: pair.a) == .needsManualUpdate(["Docs"], .symbolicLink))
        try expectUntouched(pair, head: head)
        let written = try FileManager.default.contentsOfDirectory(atPath: outside.path)
        #expect(written == [])
        #expect(fileType(pair.a.appendingPathComponent("docs")) == nil)
    }

    @Test(arguments: [
        [("Gamma.md", "Dolor.\n"), ("gamma.md", "Sit.\n")],
        [("Notes", "Dolor.\n"), ("notes/x.md", "Sit.\n")],
        [("Cafe\u{301}.md", "Dolor.\n"), ("Caf\u{E9}.md", "Sit.\n")],
        [("Re\u{301}sume\u{301}/x.md", "Dolor.\n"), ("R\u{E9}sum\u{E9}", "Sit.\n")],
    ])
    func namesEqualOnThisDiskNeedAManualUpdate(added: [(String, String)]) throws {
        let pair = try Fixture.remotePair()
        let head = try Fixture.headCommit(in: pair.a)
        var files: [(String, Fixture.Entry)] = added.map { ($0.0, .file($0.1)) }
        files += Fixture.initialFiles.filter { $0.key != "alpha.md" }.map { ($0.key, $0.value) }
        files.append(("alpha.md", .file("Lorem notes, second draft.\n")))
        try Fixture.commitTree(files, in: pair.remote)

        let result = try Fixture.pull(in: pair.a)
        guard case .needsManualUpdate(let paths, .caseCollision) = result else {
            Issue.record("Expected a name collision, got \(result)")
            return
        }
        // Compared as bytes: the two names of a pair are equal as Swift strings.
        let expected = Set(added.map { Array($0.0.split(separator: "/")[0].utf8) })
        let reported = Set(paths.map { Array($0.utf8) })
        #expect(reported == expected)
        try expectUntouched(pair, head: head)
        let entries = try FileManager.default.contentsOfDirectory(atPath: pair.a.path).sorted()
        #expect(entries == [".git", "alpha.md", "beta.md"])
    }

    @Test func renameByCaseIsFastForwarded() throws {
        let pair = try Fixture.remotePair()
        var files = Fixture.initialFiles
        files["alpha.md"] = nil
        files["Alpha.md"] = .file("Lorem notes.\n")
        try Fixture.commitTree(files, in: pair.remote)

        let result = try Fixture.pull(in: pair.a)
        #expect(result == .fastForwarded(changed: ["Alpha.md", "alpha.md"]))
        let entries = try FileManager.default.contentsOfDirectory(atPath: pair.a.path).sorted()
        #expect(entries == [".git", "Alpha.md", "beta.md"])
        #expect(try Fixture.read("Alpha.md", in: pair.a) == "Lorem notes.\n")
        let after = try status(of: pair.a)
        #expect(after.changes == [])
    }

    @Test func untrackedNameEqualOnThisDiskNeedsAManualUpdate() throws {
        let pair = try Fixture.remotePair()
        let head = try Fixture.headCommit(in: pair.a)
        try Fixture.write("Mine.\n", "Gamma.md", in: pair.a)
        var files = Fixture.initialFiles
        files["gamma.md"] = .file("Theirs.\n")
        try Fixture.commitTree(files, in: pair.remote)

        #expect(try Fixture.pull(in: pair.a) == .needsManualUpdate(["Gamma.md", "gamma.md"], .caseCollision))
        try expectUntouched(pair, head: head)
        #expect(try Fixture.read("Gamma.md", in: pair.a) == "Mine.\n")
    }

    @Test func decomposedLinkNameNeedsAManualUpdate() throws {
        let pair = try Fixture.remotePair()
        let head = try Fixture.headCommit(in: pair.a)
        var files = Fixture.initialFiles
        files["Cafe\u{301}"] = .link("alpha.md")
        try Fixture.commitTree(files, in: pair.remote)
        #expect(try Fixture.pull(in: pair.a) == .needsManualUpdate(["Cafe\u{301}"], .symbolicLink))
        try expectUntouched(pair, head: head)
    }

    @Test func decomposedNamesAreReportedComposed() throws {
        let pair = try Fixture.remotePair()
        let repository = try #require(try GitRepository.open(pair.a))
        let precompose = try repository.configBool("core.precomposeunicode")
        #expect(precompose == true)
        try Fixture.write("Dolor.\n", "Cafe\u{301}.md", in: pair.a)
        let changes = try repository.status().changes
        let paths = changes.map { Array($0.path.unicodeScalars) }
        #expect(paths == [Array("Caf\u{E9}.md".unicodeScalars)])
    }

    @Test func folderChangedBehindTheCheckoutIsUndone() throws {
        let pair = try Fixture.remotePair()
        let head = try Fixture.headCommit(in: pair.a)
        try Fixture.write("Lorem notes, second draft.\n", "alpha.md", in: pair.b)
        try Fixture.write("Dolor notes.\n", "gamma.md", in: pair.b)
        try Fixture.commitAndPush(in: pair.b)
        try Fixture.fetch(in: pair.a)

        let repository = try #require(try GitRepository.open(pair.a))
        let gamma = pair.a.appendingPathComponent("gamma.md")
        repository.afterCheckoutForTesting = { try? FileManager.default.removeItem(at: gamma) }
        let result = try repository.integrate(try #require(try repository.remoteInfo()))
        #expect(result == .incomplete(["gamma.md"]))
        try expectUntouched(pair, head: head)
        let after = try repository.status()
        #expect(after.changes == [])
        #expect(after.behind == 1)
    }

    @Test func textTypedBehindTheCheckoutIsKept() throws {
        let pair = try Fixture.remotePair()
        let head = try Fixture.headCommit(in: pair.a)
        try Fixture.write("Lorem notes, second draft.\n", "alpha.md", in: pair.b)
        try Fixture.write("Ipsum notes, second draft.\n", "beta.md", in: pair.b)
        try Fixture.commitAndPush(in: pair.b)
        try Fixture.fetch(in: pair.a)

        let repository = try #require(try GitRepository.open(pair.a))
        let typed = "Ipsum notes, typed meanwhile.\n"
        repository.afterCheckoutForTesting = { try? Fixture.write(typed, "beta.md", in: pair.a) }
        let result = try repository.integrate(try #require(try repository.remoteInfo()))
        #expect(result == .incomplete(["beta.md"]))
        try expectUntouched(pair, head: head)
        #expect(try Fixture.read("beta.md", in: pair.a) == typed)
        let after = try repository.status()
        #expect(after.changes == [GitChange(path: "beta.md", kind: .modified)])
    }

    private func writeMarker(old: String, new: String, in root: URL) throws {
        try Fixture.write("\(old)\n\(new)\n", ".git/ancla-integrating", in: root)
    }

    private func pull(_ root: URL) throws -> IntegrateResult {
        let repository = try #require(try GitRepository.open(root))
        return try repository.integrate(try #require(try repository.remoteInfo()))
    }

    @Test func interruptedUpdateIsUndoneThenApplied() throws {
        let pair = try Fixture.remotePair()
        let head = try Fixture.headCommit(in: pair.a)
        try Fixture.write("Lorem notes, second draft.\n", "alpha.md", in: pair.b)
        try Fixture.write("Dolor notes.\n", "gamma.md", in: pair.b)
        try FileManager.default.removeItem(at: pair.b.appendingPathComponent("beta.md"))
        try Fixture.commitAndPush(in: pair.b)
        try Fixture.fetch(in: pair.a)
        // A crash after the first file was written.
        let target = try Fixture.headCommit(in: pair.b)
        try writeMarker(old: head, new: target, in: pair.a)
        try Fixture.write("Lorem notes, second draft.\n", "alpha.md", in: pair.a)

        let repository = try #require(try GitRepository.open(pair.a))
        #expect(repository.hasInterruptedUpdate)
        let error = #expect(throws: GitError.self) {
            try repository.commitChanges(message: "Lorem", identity: Fixture.author, date: Fixture.date)
        }
        #expect(error?.kind == .locked)

        #expect(try pull(pair.a) == .recoveredInterruptedUpdate(.rolledBack(unrestored: [])))
        try expectUntouched(pair, head: head)
        let between = try repository.status()
        #expect(between.changes == [])

        #expect(try pull(pair.a) == .fastForwarded(changed: ["alpha.md", "beta.md", "gamma.md"]))
        #expect(try Fixture.read("alpha.md", in: pair.a) == "Lorem notes, second draft.\n")
        #expect(try Fixture.read("gamma.md", in: pair.a) == "Dolor notes.\n")
        let after = try repository.status()
        #expect(after.changes == [])
        #expect(try Fixture.headCommit(in: pair.a) == target)
    }

    @Test func interruptedUpdateReportsWhatItCouldNotRestore() throws {
        let pair = try Fixture.remotePair()
        let head = try Fixture.headCommit(in: pair.a)
        try Fixture.write("Lorem notes, second draft.\n", "alpha.md", in: pair.b)
        try Fixture.commitAndPush(in: pair.b)
        try Fixture.fetch(in: pair.a)
        try writeMarker(old: head, new: try Fixture.headCommit(in: pair.b), in: pair.a)
        let cut = "Lorem notes, sec"
        try Fixture.write(cut, "alpha.md", in: pair.a)

        #expect(try pull(pair.a) == .recoveredInterruptedUpdate(.rolledBack(unrestored: ["alpha.md"])))
        #expect(try Fixture.read("alpha.md", in: pair.a) == cut)
        #expect(try Fixture.headCommit(in: pair.a) == head)
        #expect(try pull(pair.a) == .blockedByLocalChanges(["alpha.md"]))
        #expect(try Fixture.read("alpha.md", in: pair.a) == cut)
    }

    @Test func markerLeftAfterHeadMovedIsRemoved() throws {
        let pair = try Fixture.remotePair()
        let old = try Fixture.headCommit(in: pair.a)
        try Fixture.write("Lorem notes, second draft.\n", "alpha.md", in: pair.b)
        try Fixture.commitAndPush(in: pair.b)
        try Fixture.pull(in: pair.a).expectFastForward()
        try writeMarker(old: old, new: try Fixture.headCommit(in: pair.a), in: pair.a)

        #expect(try pull(pair.a) == .recoveredInterruptedUpdate(.completed))
        #expect(try pull(pair.a) == .upToDate)
        #expect(try Fixture.read("alpha.md", in: pair.a) == "Lorem notes, second draft.\n")
    }

    @Test func markerFromBeforeAnotherCommitTouchesNothing() throws {
        let pair = try Fixture.remotePair()
        let old = try Fixture.headCommit(in: pair.a)
        let incoming = "Lorem notes, second draft.\n"
        try Fixture.write(incoming, "alpha.md", in: pair.b)
        try Fixture.commitAndPush(in: pair.b)
        try Fixture.pull(in: pair.a).expectFastForward()
        let new = try Fixture.headCommit(in: pair.a)
        // Another program commits on top, then the user types the incoming text back.
        try Fixture.write("Lorem notes, third draft.\n", "alpha.md", in: pair.a)
        let other = try Fixture.commitAll(in: pair.a)
        try Fixture.write(incoming, "alpha.md", in: pair.a)
        try writeMarker(old: old, new: new, in: pair.a)

        #expect(try pull(pair.a) == .recoveredInterruptedUpdate(.abandoned(.headMovedElsewhere)))
        #expect(try Fixture.read("alpha.md", in: pair.a) == incoming)
        #expect(try Fixture.headCommit(in: pair.a) == other)
        let marker = try #require(try GitRepository.open(pair.a)).hasInterruptedUpdate
        #expect(!marker)
    }

    @Test(arguments: ["not a commit\n", "-\n0123456789012345678901234567890123456789\n", ""])
    func unreadableMarkerIsDropped(record: String) throws {
        let pair = try Fixture.remotePair()
        try Fixture.write(record, ".git/ancla-integrating", in: pair.a)
        try Fixture.write("Lorem notes, edited.\n", "alpha.md", in: pair.a)

        #expect(try pull(pair.a) == .recoveredInterruptedUpdate(.abandoned(.unreadable)))
        #expect(try Fixture.read("alpha.md", in: pair.a) == "Lorem notes, edited.\n")
        let repository = try #require(try GitRepository.open(pair.a))
        let commit = try repository.commitChanges(message: "Lorem", identity: Fixture.author, date: Fixture.date)
        #expect(commit != nil)
    }

    @Test func abandoningTouchesNothingButTheRecord() throws {
        let pair = try Fixture.remotePair()
        let head = try Fixture.headCommit(in: pair.a)
        try Fixture.write("Lorem notes, second draft.\n", "alpha.md", in: pair.b)
        try Fixture.commitAndPush(in: pair.b)
        try Fixture.fetch(in: pair.a)
        try writeMarker(old: head, new: try Fixture.headCommit(in: pair.b), in: pair.a)
        try Fixture.write("Lorem notes, half", "alpha.md", in: pair.a)

        let repository = try #require(try GitRepository.open(pair.a))
        try repository.abandonInterruptedUpdate()
        #expect(!repository.hasInterruptedUpdate)
        #expect(try Fixture.read("alpha.md", in: pair.a) == "Lorem notes, half")
        let commit = try repository.commitChanges(message: "Lorem", identity: Fixture.author, date: Fixture.date)
        #expect(commit != nil)
    }

    @Test(arguments: ["new.md", ".DS_Store", "deeper/new.md"])
    func folderReplacedByAFileKeepsUntrackedContent(untracked: String) throws {
        let pair = try Fixture.remotePair()
        var files = Fixture.initialFiles
        files["docs/gamma.md"] = .file("Dolor notes.\n")
        try Fixture.commitTree(files, in: pair.remote)
        try Fixture.pull(in: pair.a).expectFastForward()
        let head = try Fixture.headCommit(in: pair.a)
        try Fixture.write("Mine.\n", "docs/\(untracked)", in: pair.a)
        files["docs/gamma.md"] = nil
        files["docs"] = .file("Now a note.\n")
        try Fixture.commitTree(files, in: pair.remote)

        #expect(try Fixture.pull(in: pair.a) == .blockedByLocalChanges(["docs"]))
        #expect(try Fixture.read("docs/\(untracked)", in: pair.a) == "Mine.\n")
        #expect(try Fixture.read("docs/gamma.md", in: pair.a) == "Dolor notes.\n")
        #expect(try Fixture.headCommit(in: pair.a) == head)
    }

    @Test func folderReplacedByAFileIsFastForwarded() throws {
        let pair = try Fixture.remotePair()
        var files = Fixture.initialFiles
        files["docs/gamma.md"] = .file("Dolor notes.\n")
        files["docs/deeper/delta.md"] = .file("Sit notes.\n")
        try Fixture.commitTree(files, in: pair.remote)
        try Fixture.pull(in: pair.a).expectFastForward()
        files["docs/gamma.md"] = nil
        files["docs/deeper/delta.md"] = nil
        files["docs"] = .file("Now a note.\n")
        try Fixture.commitTree(files, in: pair.remote)

        let result = try Fixture.pull(in: pair.a)
        #expect(result == .fastForwarded(changed: ["docs", "docs/deeper/delta.md", "docs/gamma.md"]))
        #expect(try Fixture.read("docs", in: pair.a) == "Now a note.\n")
        let after = try status(of: pair.a)
        #expect(after.changes == [])
    }

    @Test func untrackedFileWhereAFolderArrivesBlocks() throws {
        let pair = try Fixture.remotePair()
        let mine = "Dolor notes, written here.\n"
        try Fixture.write(mine, "docs", in: pair.a)
        try Fixture.write("Sit notes.\n", "docs/delta.md", in: pair.b)
        try Fixture.commitAndPush(in: pair.b)

        #expect(try Fixture.pull(in: pair.a) == .blockedByLocalChanges(["docs"]))
        #expect(try Fixture.read("docs", in: pair.a) == mine)
    }

    @Test func committedFileTurnedIntoAFolderIsFastForwarded() throws {
        let pair = try Fixture.remotePair()
        var files = Fixture.initialFiles
        files["docs"] = .file("Dolor notes.\n")
        try Fixture.commitTree(files, in: pair.remote)
        try Fixture.pull(in: pair.a).expectFastForward()
        files["docs"] = nil
        files["docs/delta.md"] = .file("Sit notes.\n")
        try Fixture.commitTree(files, in: pair.remote)

        let result = try Fixture.pull(in: pair.a)
        #expect(result == .fastForwarded(changed: ["docs", "docs/delta.md"]))
        #expect(try Fixture.read("docs/delta.md", in: pair.a) == "Sit notes.\n")
        let after = try status(of: pair.a)
        #expect(after.changes == [])
    }

    @Test func existingLinkInTheFolderIsNotFollowed() throws {
        let pair = try Fixture.remotePair()
        let outside = pair.scratch.path("outside")
        try FileManager.default.createDirectory(at: outside, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: pair.a.appendingPathComponent("docs"), withDestinationURL: outside)
        try Fixture.write("Dolor notes.\n", "docs/gamma.md", in: pair.b)
        try Fixture.commitAndPush(in: pair.b)

        let result = try Fixture.pull(in: pair.a)
        #expect(result == .blockedByLocalChanges(["docs"]))
        let written = try FileManager.default.contentsOfDirectory(atPath: outside.path)
        #expect(written == [])
        #expect(fileType(pair.a.appendingPathComponent("docs")) == S_IFLNK)
    }

    @Test(arguments: [".GIT/config", ".git/config", ".Git\u{200C}/config"])
    func gitFolderInATreeIsRefused(path: String) throws {
        let pair = try Fixture.remotePair()
        let config = pair.a.appendingPathComponent(".git/config")
        let before = try Data(contentsOf: config)
        let head = try Fixture.headCommit(in: pair.a)
        var files = Fixture.initialFiles
        files[path] = .file("[core]\n\thooksPath = /tmp\n")
        files["alpha.md"] = .file("Lorem notes, second draft.\n")
        try Fixture.commitTree(files, in: pair.remote)

        let error = #expect(throws: GitError.self) { try Fixture.pull(in: pair.a) }
        let message = error?.message ?? ""
        #expect(message.contains("invalid path"))
        let after = try Data(contentsOf: config)
        #expect(after == before)
        #expect(try Fixture.headCommit(in: pair.a) == head)
        #expect(try Fixture.read("alpha.md", in: pair.a) == "Lorem notes.\n")
    }

    private func addOrigin(_ remote: URL, in root: URL) throws {
        try Fixture.withRepository(root) { repo in
            var handle: OpaquePointer?
            try GitError.call { git_remote_create(&handle, repo, "origin", remote.path) }
            git_remote_free(handle)
        }
    }
}

extension IntegrateResult {
    func expectFastForward(sourceLocation: SourceLocation = #_sourceLocation) {
        guard case .fastForwarded = self else {
            Issue.record("Expected a fast-forward, got \(self)", sourceLocation: sourceLocation)
            return
        }
    }
}
