import AnclaGit
import Foundation
import Testing

@Suite struct AutoSaveScheduleTests {
    let start = Date(timeIntervalSinceReferenceDate: 1_000_000)

    func at(_ seconds: TimeInterval) -> Date { start.addingTimeInterval(seconds) }

    @Test func defaults() {
        let schedule = AutoSaveSchedule()
        #expect(schedule.isEnabled)
        #expect(schedule.writeDelay == .seconds(2))
        #expect(schedule.idlePeriod == .seconds(600))
        #expect(schedule.ceiling == .seconds(1800))
        #expect(schedule.lastEdit == nil)
        #expect(!schedule.hasUncommittedEdits)
        #expect(schedule.dueDate() == nil)
        #expect(AutoSaveSchedule.idlePeriods == [.seconds(300), .seconds(600), .seconds(1200), .seconds(1800)])
    }

    @Test func offIsNeverDue() {
        var schedule = AutoSaveSchedule(isEnabled: false)
        schedule.edited(at: at(0))
        #expect(schedule.dueDate() == nil)
        #expect(schedule.isWriteDue(now: at(10_000)) == false)
        #expect(schedule.isCommitDue(now: at(10_000)) == false)
        #expect(schedule.savesOnClose == false)
    }

    @Test func writeIsDueTwoSecondsAfterTypingStops() {
        var schedule = AutoSaveSchedule()
        schedule.edited(at: at(0))
        #expect(schedule.writeDueDate() == at(2))
        #expect(schedule.dueDate() == at(2))
        schedule.edited(at: at(1.5))
        #expect(schedule.writeDueDate() == at(3.5))
        #expect(schedule.isWriteDue(now: at(3.4)) == false)
        #expect(schedule.isWriteDue(now: at(3.5)))
        #expect(schedule.isCommitDue(now: at(3.5)) == false)
        #expect(schedule.savesOnClose)
    }

    @Test func writingLeavesTheCommitDue() {
        var schedule = AutoSaveSchedule()
        schedule.edited(at: at(0))
        schedule.written(upTo: schedule.generation)
        #expect(schedule.lastEdit == nil)
        #expect(schedule.writeDueDate() == nil)
        #expect(schedule.hasUncommittedEdits)
        #expect(schedule.dueDate() == at(600))
    }

    @Test func commitIsDueAfterThePauseInTyping() {
        var schedule = AutoSaveSchedule()
        schedule.edited(at: at(0))
        schedule.written(upTo: schedule.generation)
        schedule.edited(at: at(100))
        schedule.written(upTo: schedule.generation)
        #expect(schedule.commitDueDate() == at(700))
        #expect(schedule.isCommitDue(now: at(699)) == false)
        #expect(schedule.isCommitDue(now: at(700)))
    }

    @Test func otherPausesInTyping() {
        var schedule = AutoSaveSchedule(idlePeriod: .seconds(300))
        schedule.edited(at: at(5))
        #expect(schedule.commitDueDate() == at(305))
        schedule.idlePeriod = .seconds(1200)
        #expect(schedule.commitDueDate() == at(1205))
    }

    @Test func typingWithoutPauseCommitsAtTheCeiling() {
        var schedule = AutoSaveSchedule()
        // An edit every minute for an hour, each written as typing stops.
        var committedAt: [TimeInterval] = []
        for minute in 0...60 {
            let now = at(TimeInterval(minute * 60))
            if schedule.isCommitDue(now: now) {
                committedAt.append(TimeInterval(minute * 60))
                schedule.committed(upTo: schedule.generation)
            }
            schedule.edited(at: now)
            schedule.written(upTo: schedule.generation)
        }
        #expect(committedAt == [1800, 3600])
    }

    @Test func ceilingRunsFromTheFirstEditNotCommitted() {
        var schedule = AutoSaveSchedule()
        schedule.edited(at: at(0))
        schedule.edited(at: at(1500))
        #expect(schedule.firstUncommittedEdit == at(0))
        #expect(schedule.commitDueDate() == at(1800))
        schedule.committed(upTo: schedule.generation)
        #expect(schedule.firstUncommittedEdit == nil)
        #expect(schedule.dueDate() == nil)
        schedule.edited(at: at(1900))
        #expect(schedule.commitDueDate() == at(2500))
    }

    @Test func committingClearsEverything() {
        var schedule = AutoSaveSchedule()
        schedule.edited(at: at(0))
        schedule.committed(upTo: schedule.generation)
        #expect(schedule.dueDate() == nil)
        #expect(schedule.lastEdit == nil)
        #expect(!schedule.hasUncommittedEdits)
    }

    @Test func anEditDuringAWriteStaysDue() {
        var schedule = AutoSaveSchedule()
        schedule.edited(at: at(0))
        let captured = schedule.generation
        // The user typed again while the write ran.
        schedule.edited(at: at(3))
        schedule.written(upTo: captured)
        #expect(schedule.writeDueDate() == at(5))
        schedule.written(upTo: schedule.generation)
        #expect(schedule.writeDueDate() == nil)
    }

    @Test func anEditDuringACommitStaysDue() {
        var schedule = AutoSaveSchedule()
        schedule.edited(at: at(0))
        let captured = schedule.generation
        schedule.edited(at: at(700))
        schedule.committed(upTo: captured)
        #expect(schedule.hasUncommittedEdits)
        #expect(schedule.writeDueDate() == at(702))
        #expect(schedule.firstUncommittedEdit == at(700))
        #expect(schedule.commitDueDate() == at(1300))
    }

    @Test func aClockSetBackDoesNotLoseAnEdit() {
        var schedule = AutoSaveSchedule()
        schedule.edited(at: at(100))
        let captured = schedule.generation
        schedule.edited(at: at(40))
        #expect(schedule.lastEdit == at(40))
        #expect(schedule.writeDueDate() == at(42))
        schedule.written(upTo: captured)
        #expect(schedule.writeDueDate() == at(42))
    }

    @Test func notDueWhileAnotherOperationHoldsTheRepository() {
        var schedule = AutoSaveSchedule()
        schedule.edited(at: at(0))
        #expect(schedule.isWriteDue(now: at(2), repositoryBusy: true) == false)
        #expect(schedule.isWriteDue(now: at(2), repositoryBusy: false))
        schedule.written(upTo: schedule.generation)
        #expect(schedule.isCommitDue(now: at(600), repositoryBusy: true) == false)
        #expect(schedule.isCommitDue(now: at(600), repositoryBusy: false))
    }

    @Test func aHeldRepositoryPutsEverythingOff() {
        var schedule = AutoSaveSchedule()
        schedule.edited(at: at(0))
        schedule.repositoryHeld(at: at(2))
        #expect(schedule.writeDueDate() == at(32))
        #expect(schedule.isWriteDue(now: at(31)) == false)
        schedule.written(upTo: schedule.generation)
        #expect(schedule.commitDueDate() == at(600))
        schedule.repositoryHeld(at: at(600))
        #expect(schedule.commitDueDate() == at(630))
        schedule.committed(upTo: schedule.generation)
        schedule.edited(at: at(700))
        #expect(schedule.writeDueDate() == at(702))
    }

    @Test func turningOffAndOnKeepsTheEdit() {
        var schedule = AutoSaveSchedule()
        schedule.edited(at: at(0))
        schedule.isEnabled = false
        #expect(schedule.dueDate() == nil)
        schedule.isEnabled = true
        #expect(schedule.dueDate() == at(2))
    }

    @Test func commitsWaitForAnIdentityOnceOneWasMissing() {
        var schedule = AutoSaveSchedule()
        let fresh = schedule.commitsWait(hasIdentity: false)
        #expect(!fresh)
        schedule.identityMissing()
        let waiting = schedule.commitsWait(hasIdentity: false)
        #expect(waiting)
        let known = schedule.commitsWait(hasIdentity: true)
        #expect(!known)
        // Edits still come due: the notes are written even while commits wait.
        schedule.edited(at: at(0))
        #expect(schedule.isWriteDue(now: at(2)))
        #expect(schedule.isCommitDue(now: at(600)))
        schedule.identityFound()
        let resumed = schedule.commitsWait(hasIdentity: false)
        #expect(!resumed)
        #expect(!schedule.waitsForIdentity)
    }
}
