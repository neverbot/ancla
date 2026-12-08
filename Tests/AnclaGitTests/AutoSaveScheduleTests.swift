import AnclaGit
import Foundation
import Testing

@Suite struct AutoSaveScheduleTests {
    let start = Date(timeIntervalSinceReferenceDate: 1_000_000)

    func at(_ seconds: TimeInterval) -> Date { start.addingTimeInterval(seconds) }

    @Test func defaults() {
        let schedule = AutoSaveSchedule()
        #expect(schedule.isEnabled)
        #expect(schedule.quietPeriod == .seconds(60))
        #expect(schedule.lastEdit == nil)
        #expect(schedule.dueDate() == nil)
        #expect(AutoSaveSchedule.quietPeriods == [.seconds(30), .seconds(60), .seconds(120), .seconds(300)])
    }

    @Test func offIsNeverDue() {
        var schedule = AutoSaveSchedule(isEnabled: false)
        schedule.edited(at: at(0))
        #expect(schedule.dueDate() == nil)
        #expect(schedule.isDue(now: at(10_000)) == false)
        #expect(schedule.savesOnClose == false)
    }

    @Test func quietPeriodRestartsWithEachEdit() {
        var schedule = AutoSaveSchedule()
        schedule.edited(at: at(0))
        #expect(schedule.dueDate() == at(60))
        schedule.edited(at: at(30))
        #expect(schedule.dueDate() == at(90))
        #expect(schedule.isDue(now: at(89)) == false)
        #expect(schedule.isDue(now: at(90)))
        #expect(schedule.savesOnClose)
    }

    @Test func savingClearsTheWait() {
        var schedule = AutoSaveSchedule()
        schedule.edited(at: at(0))
        schedule.saved()
        #expect(schedule.dueDate() == nil)
        #expect(schedule.lastEdit == nil)
    }

    @Test func anEditDuringASaveStaysDue() {
        var schedule = AutoSaveSchedule()
        schedule.edited(at: at(0))
        let captured = schedule.generation
        // The user typed again while the save ran.
        schedule.edited(at: at(61))
        schedule.saved(upTo: captured)
        #expect(schedule.dueDate() == at(121))
        schedule.saved(upTo: schedule.generation)
        #expect(schedule.dueDate() == nil)
    }

    @Test func aClockSetBackDoesNotLoseAnEdit() {
        var schedule = AutoSaveSchedule()
        schedule.edited(at: at(100))
        let captured = schedule.generation
        schedule.edited(at: at(40))
        #expect(schedule.lastEdit == at(40))
        #expect(schedule.dueDate() == at(100))
        schedule.saved(upTo: captured)
        #expect(schedule.dueDate() == at(100))
    }

    @Test func notDueWhileAnotherOperationHoldsTheRepository() {
        var schedule = AutoSaveSchedule()
        schedule.edited(at: at(0))
        #expect(schedule.isDue(now: at(60), repositoryBusy: true) == false)
        #expect(schedule.isDue(now: at(60), repositoryBusy: false))
    }

    @Test func otherQuietPeriods() {
        var schedule = AutoSaveSchedule(quietPeriod: .seconds(300))
        schedule.edited(at: at(5))
        #expect(schedule.dueDate() == at(305))
        schedule.quietPeriod = .milliseconds(30_500)
        #expect(schedule.dueDate() == at(35.5))
    }

    @Test func turningOffAndOnKeepsTheEdit() {
        var schedule = AutoSaveSchedule()
        schedule.edited(at: at(0))
        schedule.isEnabled = false
        #expect(schedule.dueDate() == nil)
        schedule.isEnabled = true
        #expect(schedule.dueDate() == at(60))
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
        #expect(schedule.isDue(now: at(60)))
        schedule.identityFound()
        let resumed = schedule.commitsWait(hasIdentity: false)
        #expect(!resumed)
        #expect(!schedule.waitsForIdentity)
    }
}
