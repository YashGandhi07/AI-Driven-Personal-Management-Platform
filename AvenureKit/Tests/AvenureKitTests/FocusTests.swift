import Foundation
import Testing
@testable import AvenureKit

@Suite struct FocusTests {
    let t0 = at("2027-01-05 10:00")
    func after(_ m: Double) -> Date { t0.addingTimeInterval(m * 60) }
    func timer() -> FocusTimer { FocusTimer(title: "Interview prep", roundMinutes: 25, breakMinutes: 5, rounds: 3, now: t0) }

    @Test func countsDown() { #expect(timer().remaining(after(10)) == 900 && timer().progress(after(12.5)) == 0.5) }
    @Test func pausingStopsTheClock() {
        var t = timer(); t.pause(after(10))
        #expect(t.remaining(after(60)) == 900 && t.isPaused && t.phaseEnd(after(60)) == nil)
        t.resume(after(60)); #expect(t.remaining(after(65)) == 600)
    }
    @Test func pausingTwiceChangesNothing() { var t = timer(); t.pause(after(10)); let one = t; t.pause(after(20)); #expect(t == one) }
    @Test func roundsAlternateWithBreaks() {
        var t = timer()
        let first = t.advance(after(26))
        #expect(!first && t.onBreak && t.round == 1)
        let second = t.advance(after(31))
        #expect(!second && !t.onBreak && t.round == 2 && t.remaining(after(31)) == 24 * 60)
    }
    @Test func aWholeSessionFinishesWhileTheAppIsClosed() throws {
        let saved = try JSONEncoder().encode(timer())
        var t = try JSONDecoder().decode(FocusTimer.self, from: saved)
        let over = t.advance(after(600))
        #expect(over)
        let s = t.finished(after(600))
        #expect(s.seconds == 75 * 60 && s.completed && s.segments.count == 3)
    }
    @Test func endingEarlyCountsOnlyTimeSpent() {
        var t = timer(); t.pause(after(10)); t.resume(after(40))
        let s = t.finished(after(45))
        #expect(s.seconds == 15 * 60 && !s.completed)
    }
    @Test func endingInABreakCountsTheRoundOnly() { let s = timer().finished(after(27)); #expect(s.seconds == 25 * 60 && !s.completed) }
    @Test func noBreaksMeansRoundsRunOn() {
        var t = FocusTimer(title: "x", roundMinutes: 10, breakMinutes: 0, rounds: 2, now: t0); t.advance(after(15))
        #expect(t.round == 2 && !t.onBreak && t.remaining(after(15)) == 300)
    }
    @Test func aClockSetBackNeverGoesNegative() { var t = timer(); t.pause(after(-30)); #expect(t.finished(after(-30)).seconds == 0 && t.remaining(after(0)) == 1500) }
    @Test func absurdSettingsAreBounded() { let t = FocusTimer(title: "x", roundMinutes: 0, breakMinutes: -3, rounds: 99); #expect(t.roundMinutes == 1 && t.breakMinutes == 0 && t.rounds == 12) }

    func session(_ start: String, _ minutes: Double) -> FocusSession {
        FocusSession(title: "x", category: .focus, startedAt: at(start), segments: [.init(start: at(start), end: at(start).addingTimeInterval(minutes * 60))], plannedMinutes: 60, completed: true)
    }
    @Test func aSessionAcrossMidnightIsSplit() {
        let s = [session("2027-01-05 23:30", 60)]
        #expect(FocusStats.total(s, period: .today, now: at("2027-01-05 12:00"), calendar: toronto) == 1800)
        #expect(FocusStats.total(s, period: .today, now: at("2027-01-06 12:00"), calendar: toronto) == 1800)
    }
    @Test func barsSplitAtTwoHours() {
        let b = FocusStats.bars([session("2027-01-05 09:30", 60)], period: .today, now: at("2027-01-05 12:00"), calendar: toronto)
        #expect(b.count == 12 && b[4].value == 1800 && b[5].value == 1800)
    }
    @Test func theWeekHasSevenBarsAndTheYearTwelve() {
        #expect(FocusStats.bars([], period: .week, now: t0, calendar: toronto).count == 7 && FocusStats.bars([], period: .year, now: t0, calendar: toronto).count == 12)
    }
    @Test func daylightSavingWeeksStillAddUp() {
        #expect(FocusStats.total([session("2027-03-14 01:30", 60)], period: .week, now: at("2027-03-14 12:00"), calendar: toronto) == 3600)
    }
    @Test(arguments: [(0.0, "0m"), (59, "0m"), (3599, "59m"), (3600, "1h 00m"), (45_900, "12h 45m")]) func durationsRead(s: Double, text: String) { #expect(hoursAndMinutes(s) == text) }
}
