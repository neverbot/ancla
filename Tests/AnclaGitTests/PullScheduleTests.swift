import AnclaGit
import Foundation
import Testing

@Suite struct PullScheduleTests {
    let start = Date(timeIntervalSinceReferenceDate: 2_000_000)

    func at(_ seconds: TimeInterval) -> Date { start.addingTimeInterval(seconds) }

    func should(
        _ schedule: inout PullSchedule, _ seconds: TimeInterval, isActive: Bool = true, becameActive: Bool = false,
        edits: Bool = false, busy: Bool = false, merging: Bool = false, repositoryBusy: Bool = false
    ) -> Bool {
        schedule.shouldPull(
            now: at(seconds), isActive: isActive, becameActive: becameActive, hasUnwrittenEdits: edits, isBusy: busy,
            isMerging: merging, isRepositoryBusy: repositoryBusy
        )
    }

    @Test func constants() {
        #expect(PullSchedule.interval == 300)
        #expect(PullSchedule.awayThreshold == 60)
    }

    @Test func pullsWhenTheFolderOpens() {
        var schedule = PullSchedule()
        #expect(should(&schedule, 0))
        #expect(should(&schedule, 0, isActive: false))
        #expect(should(&schedule, 0, edits: true) == false)
        #expect(should(&schedule, 0, busy: true) == false)
        #expect(should(&schedule, 0, merging: true) == false)
        #expect(should(&schedule, 0, repositoryBusy: true) == false)
    }

    @Test func pullsEveryIntervalWhileActive() {
        var schedule = PullSchedule()
        schedule.pulled(at: at(0))
        #expect(schedule.lastPull == at(0))
        #expect(should(&schedule, 1) == false)
        #expect(should(&schedule, 299) == false)
        #expect(should(&schedule, 300))
        #expect(schedule.nextPullDate() == at(300))
    }

    @Test func neverByIntervalWhileInactive() {
        var schedule = PullSchedule()
        schedule.pulled(at: at(0))
        #expect(should(&schedule, 300, isActive: false) == false)
        #expect(should(&schedule, 100_000, isActive: false) == false)
    }

    @Test func pullsWhenComingBackAfterBeingAway() {
        var schedule = PullSchedule()
        schedule.pulled(at: at(0))
        schedule.resignedActive(at: at(10))
        #expect(schedule.resignedActiveAt == at(10))
        #expect(should(&schedule, 71, becameActive: true))
        #expect(should(&schedule, 70, becameActive: true))
        #expect(should(&schedule, 69, becameActive: true) == false)
        // Coming back is a moment: once it has passed, only the interval counts.
        #expect(should(&schedule, 71) == false)
    }

    @Test func aPullForgetsTheAbsence() {
        var schedule = PullSchedule()
        schedule.pulled(at: at(0))
        schedule.resignedActive(at: at(10))
        schedule.pulled(at: at(100))
        #expect(schedule.resignedActiveAt == nil)
        #expect(should(&schedule, 101, becameActive: true) == false)
    }

    @Test func waitsForUnwrittenEditsAndOtherOperations() {
        var schedule = PullSchedule()
        schedule.pulled(at: at(0))
        schedule.resignedActive(at: at(10))
        #expect(should(&schedule, 300, edits: true) == false)
        #expect(should(&schedule, 300, busy: true) == false)
        #expect(should(&schedule, 300, merging: true) == false)
        #expect(should(&schedule, 300, repositoryBusy: true) == false)
        #expect(should(&schedule, 200, becameActive: true, edits: true) == false)
        #expect(should(&schedule, 200, becameActive: true, busy: true) == false)
    }

    @Test func aPullSkippedForEditsRunsOnceTheyAreWritten() {
        var schedule = PullSchedule()
        schedule.pulled(at: at(0))
        schedule.resignedActive(at: at(10))
        #expect(schedule.pullDeferred == false)
        #expect(should(&schedule, 200, becameActive: true, edits: true) == false)
        #expect(schedule.pullDeferred)
        // The activation moment has passed and the interval has not run out, yet the skipped pull is still owed.
        #expect(should(&schedule, 210, busy: true) == false)
        #expect(should(&schedule, 220))
        schedule.pulled(at: at(230))
        #expect(schedule.pullDeferred == false)
        #expect(should(&schedule, 240) == false)
    }

    @Test func aPullThatIsNotDueIsNotDeferred() {
        var schedule = PullSchedule()
        schedule.pulled(at: at(0))
        #expect(should(&schedule, 100, edits: true) == false)
        #expect(schedule.pullDeferred == false)
        #expect(should(&schedule, 110) == false)
    }

    @Test func aSkippedPullWaitsWhileInactive() {
        var schedule = PullSchedule()
        schedule.pulled(at: at(0))
        #expect(should(&schedule, 300, busy: true) == false)
        #expect(should(&schedule, 310, isActive: false) == false)
        #expect(should(&schedule, 320))
    }

    @Test func aClockSetBackStillPulls() {
        var schedule = PullSchedule()
        schedule.pulled(at: at(1000))
        #expect(should(&schedule, 0))
        #expect(should(&schedule, 0, isActive: false) == false)
    }
}
