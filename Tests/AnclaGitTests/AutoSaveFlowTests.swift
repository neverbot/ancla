@testable import AnclaGit
import Foundation
import Testing

/// Drives the automatic saving schedule over a local repository and its local remote: writes land in the working
/// tree as uncommitted changes, and the commit and push come only when the schedule says so.
@Suite struct AutoSaveFlowTests {
    let start = Date(timeIntervalSinceReferenceDate: 2_000_000)

    func at(_ seconds: TimeInterval) -> Date { start.addingTimeInterval(seconds) }

    private func status(_ root: URL) throws -> GitStatus {
        let repository = try #require(try GitRepository.open(root))
        return try repository.status()
    }

    private func commitAndPush(_ root: URL) throws -> SyncReport {
        let repository = try #require(try GitRepository.open(root))
        let request = SyncRequest(commitMessage: "Update alpha.md", identity: Fixture.author, push: true)
        return try SyncEngine.run(request, in: repository, context: { TransportContext(client: RefusingClient()) })
    }

    private func write(_ bytes: Data, in root: URL) throws {
        try bytes.write(to: root.appendingPathComponent("alpha.md"))
    }

    @Test func writesStayUncommittedUntilThePauseInTyping() throws {
        let pair = try Fixture.remotePair()
        let remoteBefore = try Fixture.headCommit(in: pair.remote)
        var schedule = AutoSaveSchedule()
        let bytes = Data("Lorem notes.\r\nDolor sit amet.\r\n".utf8)

        schedule.edited(at: at(0))
        let writeDue = schedule.isWriteDue(now: at(2))
        #expect(writeDue)
        try write(bytes, in: pair.a)
        schedule.written(upTo: schedule.generation)

        let written = try status(pair.a)
        let changed = written.changes.map(\.path)
        #expect(changed == ["alpha.md"])
        #expect(written.ahead == 0)
        let remoteAfterWrite = try Fixture.headCommit(in: pair.remote)
        #expect(remoteAfterWrite == remoteBefore)
        let early = schedule.isCommitDue(now: at(599))
        #expect(!early)

        let commitDue = schedule.isCommitDue(now: at(600))
        #expect(commitDue)
        let report = try commitAndPush(pair.a)
        schedule.committed(upTo: schedule.generation)
        let committed = try #require(report.committed)
        #expect(report.pushed)
        let remoteHead = try Fixture.headCommit(in: pair.remote)
        #expect(remoteHead == committed.hex)
        #expect(report.status.changes.isEmpty)
        let onDisk = try Data(contentsOf: pair.a.appendingPathComponent("alpha.md"))
        #expect(onDisk == bytes)
        #expect(schedule.dueDate() == nil)
    }

    @Test func continuousTypingCommitsAtTheCeiling() throws {
        let pair = try Fixture.remotePair()
        var schedule = AutoSaveSchedule()
        var text = "Lorem notes.\n"
        var commits = 0
        // An edit every 90 seconds for 40 minutes, each written once typing stops.
        for step in 0..<27 {
            let now = at(TimeInterval(step * 90))
            if schedule.isCommitDue(now: now) {
                _ = try commitAndPush(pair.a)
                schedule.committed(upTo: schedule.generation)
                commits += 1
            }
            schedule.edited(at: now)
            text += "Line \(step).\n"
            let due = schedule.writeDueDate()
            #expect(due == now.addingTimeInterval(2))
            try write(Data(text.utf8), in: pair.a)
            schedule.written(upTo: schedule.generation)
        }
        #expect(commits == 1)
        let left = try status(pair.a)
        let uncommitted = left.changes.count
        #expect(uncommitted == 1)
        let remoteHead = try Fixture.headCommit(in: pair.remote)
        let localHead = try Fixture.headCommit(in: pair.a)
        #expect(remoteHead == localHead)
    }
}
