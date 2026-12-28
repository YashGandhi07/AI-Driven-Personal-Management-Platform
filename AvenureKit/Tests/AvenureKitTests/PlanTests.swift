import Foundation
import Testing
@testable import AvenureKit

@Suite struct RecurrenceTests {
    func starts(_ i: PlanItem, _ from: String, _ to: String, zone: String = "America/Toronto") -> [String] {
        i.occurrences(in: DateInterval(start: at(from + " 00:00", zone), end: at(to + " 00:00", zone))).map { clock($0.start, zone) }
    }
    @Test func onceHappensOnce() { #expect(starts(item("A", "2027-01-05 10:00"), "2027-01-01", "2027-02-01") == ["2027-01-05 10:00"]) }
    @Test func dailyKeepsWallClockAcrossSpringForward() {
        #expect(starts(item("A", "2027-03-12 09:00", repeats: .init(.daily)), "2027-03-13", "2027-03-16") == ["2027-03-13 09:00", "2027-03-14 09:00", "2027-03-15 09:00"])
    }
    @Test func dailyKeepsWallClockAcrossFallBack() {
        #expect(starts(item("A", "2027-11-05 09:00", repeats: .init(.daily)), "2027-11-06", "2027-11-09") == ["2027-11-06 09:00", "2027-11-07 09:00", "2027-11-08 09:00"])
    }
    @Test func aTimeThatDoesNotExistMovesForward() {      // 02:30 on 14 March 2027 is skipped in Toronto
        #expect(starts(item("A", "2027-03-13 02:30", repeats: .init(.daily)), "2027-03-14", "2027-03-15") == ["2027-03-14 03:00"])
    }
    @Test func everySecondDay() { #expect(starts(item("A", "2027-01-01 08:00", repeats: .init(.daily, interval: 2)), "2027-01-01", "2027-01-08").count == 4) }
    @Test func weeklyOnChosenDays() {
        #expect(starts(item("Gym", "2027-01-04 18:00", repeats: .init(.weekly, weekdays: [2, 4, 6])), "2027-01-04", "2027-01-11") == ["2027-01-04 18:00", "2027-01-06 18:00", "2027-01-08 18:00"])
    }
    @Test func everyOtherWeek() {
        #expect(starts(item("A", "2027-01-04 18:00", repeats: .init(.weekly, interval: 2)), "2027-01-04", "2027-02-02") == ["2027-01-04 18:00", "2027-01-18 18:00", "2027-02-01 18:00"])
    }
    @Test func theThirtyFirstFallsOnTheLastDay() {
        #expect(starts(item("Rent", "2027-01-31 09:00", repeats: .init(.monthly)), "2027-01-01", "2027-05-01") == ["2027-01-31 09:00", "2027-02-28 09:00", "2027-03-31 09:00", "2027-04-30 09:00"])
    }
    @Test func stopsAtItsEndDate() {
        #expect(starts(item("A", "2027-01-01 09:00", repeats: .init(.daily, until: at("2027-01-03 09:00"))), "2027-01-01", "2027-02-01").count == 3)
    }
    @Test func neverStartsBeforeItsFirstDay() { #expect(starts(item("A", "2027-01-10 09:00", repeats: .init(.daily)), "2027-01-01", "2027-01-12").count == 2) }
    @Test func skippingRemovesOneDay() {
        var i = item("A", "2027-01-01 09:00", repeats: .init(.daily)); i.skipped = ["2027-01-02"]
        #expect(starts(i, "2027-01-01", "2027-01-04") == ["2027-01-01 09:00", "2027-01-03 09:00"])
    }
    @Test func movingOneOccurrenceLeavesTheOthers() {
        let i = item("A", "2027-01-01 09:00", repeats: .init(.daily)).moving(day: "2027-01-02", to: at("2027-01-02 15:00"))
        #expect(starts(i, "2027-01-01", "2027-01-04") == ["2027-01-01 09:00", "2027-01-02 15:00", "2027-01-03 09:00"])
    }
    @Test func anOccurrenceMovedToAnotherWeekShowsThere() {
        let i = item("A", "2027-01-04 09:00", repeats: .init(.weekly)).moving(day: "2027-01-04", to: at("2027-01-20 09:00"))
        #expect(starts(i, "2027-01-20", "2027-01-21") == ["2027-01-20 09:00"])
        #expect(starts(i, "2027-01-04", "2027-01-05").isEmpty)
    }
    @Test func travellingShowsTheSameMoment() {
        let i = item("Call", "2027-01-05 10:00", repeats: .init(.daily))
        #expect(starts(i, "2027-01-05", "2027-01-06", zone: "Europe/London") == ["2027-01-05 15:00"])
    }
    @Test func anItemPastMidnightBelongsToBothDays() {
        let i = item("Night", "2027-01-05 23:30", 60)
        #expect(i.occurrences(in: day("2027-01-05")).count == 1 && i.occurrences(in: day("2027-01-06")).count == 1)
    }
    @Test func anItemEndingAtMidnightDoesNot() { #expect(item("Late", "2027-01-05 23:00", 60).occurrences(in: day("2027-01-06")).isEmpty) }
    @Test func completionIsPerDay() {
        var i = item("A", "2027-01-01 09:00", repeats: .init(.daily)); i.completed = ["2027-01-01"]
        #expect(i.occurrences(in: DateInterval(start: at("2027-01-01 00:00"), end: at("2027-01-03 00:00"))).map(\.done) == [true, false])
    }
    @Test(arguments: ["America/Toronto", "Asia/Kolkata", "Asia/Kathmandu", "Australia/Lord_Howe", "Pacific/Apia", "Europe/London", "UTC"])
    func everyDayForAYearInManyZones(zone: String) {
        let i = item("A", "2027-01-01 07:30", repeats: .init(.daily), zone: zone)
        let all = starts(i, "2027-01-01", "2028-01-01", zone: zone)
        #expect(all.count == 365 && all.allSatisfy { $0.hasSuffix("07:30") })
    }
    @Test(arguments: [("", 30), ("   ", 30)]) func aNameIsRequired(title: String, minutes: Int) {
        #expect(throws: PlanItem.Problem.noTitle) { try PlanItem(title: title, category: .work, start: .now, minutes: minutes).validated() }
    }
    @Test(arguments: [0, -5, 1441]) func theLengthMustMakeSense(minutes: Int) {
        #expect(throws: PlanItem.Problem.length) { try PlanItem(title: "A", category: .work, start: .now, minutes: minutes).validated() }
    }
    @Test func labelsReadNaturally() {
        #expect(Recurrence(.daily).label == "Every day" && Recurrence(.weekly, weekdays: [2, 4]).label == "Every week · Mon Wed" && Recurrence(.monthly, interval: 3).label == "Every 3 months")
    }
}

@Suite struct TaskTests {
    @Test func completingClosesATask() { #expect(TaskItem(title: "A").completing(at: at("2027-01-01 09:00")).completedAt != nil) }
    @Test func completingARepeatingTaskMovesItOn() {
        let t = TaskItem(title: "Bins", due: at("2027-01-04 20:00"), recurrence: .init(.weekly)).completing(at: at("2027-01-04 19:00"), calendar: toronto)
        #expect(t.completedAt == nil && t.due == at("2027-01-11 20:00"))
    }
    @Test func aLongOverdueRepeatingTaskSkipsToTheFuture() {
        let t = TaskItem(title: "Bins", due: at("2027-01-04 20:00"), recurrence: .init(.weekly)).completing(at: at("2027-02-03 19:00"), calendar: toronto)
        #expect(t.due == at("2027-02-08 20:00"))
    }
    @Test func orderIsPriorityThenDueThenAge() {
        let a = TaskItem(title: "a", createdAt: at("2027-01-01 01:00")), b = TaskItem(title: "b", due: at("2027-01-09 01:00"), createdAt: at("2027-01-02 01:00"))
        let c = TaskItem(title: "c", priority: .high, createdAt: at("2027-01-03 01:00")), d = TaskItem(title: "d", due: at("2027-01-05 01:00"), createdAt: at("2027-01-04 01:00"))
        #expect(TaskItem.ordered([a, b, c, d]).map(\.title) == ["c", "d", "b", "a"])
    }
}

@Suite struct PlannerTests {
    func list(_ items: [PlanItem]) -> [Occurrence] { Planner.occurrences(items, in: day("2027-01-05")) }
    let morning = at("2027-01-05 07:00"), night = at("2027-01-05 22:00")

    @Test func touchingItemsDoNotClash() { #expect(Planner.conflicts(list([item("A", "2027-01-05 09:00"), item("B", "2027-01-05 10:00")])).isEmpty) }
    @Test func overlappingItemsClash() { #expect(Planner.conflicts(list([item("A", "2027-01-05 09:00"), item("B", "2027-01-05 09:59")])).count == 1) }
    @Test func aLongItemClashesWithEverythingInside() {
        #expect(Planner.conflicts(list([item("A", "2027-01-05 09:00", 240), item("B", "2027-01-05 10:00", 15), item("C", "2027-01-05 11:00", 15)])).count == 2)
    }
    @Test func theFreeSlotIsTheFirstGapThatFits() {
        let busy = list([item("A", "2027-01-05 09:00"), item("B", "2027-01-05 10:30")])
        #expect(Planner.freeSlot(minutes: 30, from: at("2027-01-05 09:10"), until: night, busy: busy) == at("2027-01-05 10:00"))
        #expect(Planner.freeSlot(minutes: 45, from: at("2027-01-05 09:10"), until: night, busy: busy) == at("2027-01-05 11:30"))
    }
    @Test func thereMayBeNoFreeSlot() { #expect(Planner.freeSlot(minutes: 120, from: at("2027-01-05 21:00"), until: night, busy: []) == nil) }
    @Test func theLowerPriorityItemMoves() {
        let c = Planner.proposal(day: list([item("Gym", "2027-01-05 17:30", 60, .workout, .low), item("Interview", "2027-01-05 17:45", 30, .meeting, .high)]), now: morning, dayEnd: night)
        #expect(c.map(\.occurrence.title) == ["Gym"] && c.first?.to == at("2027-01-05 18:15"))
    }
    @Test func appleCalendarEventsNeverMove() {
        let external = Occurrence(itemID: nil, day: "x", title: "Dentist", category: .meeting, priority: .low, start: at("2027-01-05 10:00"), end: at("2027-01-05 11:00"), externalID: "e1")
        let c = Planner.proposal(day: list([item("Work", "2027-01-05 10:00", 60, .work, .high)]) + [external], now: morning, dayEnd: night)
        #expect(c.map(\.occurrence.title) == ["Work"])
    }
    @Test func bedtimeNeverMoves() {
        let c = Planner.proposal(day: list([item("Bed", "2027-01-05 21:00", 60, .sleep, .low), item("Reading", "2027-01-05 20:30", 60, .personal, .high)]), now: morning, dayEnd: at("2027-01-05 23:30"))
        #expect(c.map(\.occurrence.title) == ["Reading"])
    }
    @Test func aMissedItemIsOfferedLaterToday() {
        let c = Planner.proposal(day: list([item("Study", "2027-01-05 09:00", 60, .study)]), now: at("2027-01-05 12:10"), dayEnd: night)
        #expect(c.first?.to == at("2027-01-05 12:15") && c.first?.reason == "Missed earlier today")
    }
    @Test func aMissedMealIsNotRescheduled() { #expect(Planner.proposal(day: list([item("Lunch", "2027-01-05 12:00", 30, .meal)]), now: at("2027-01-05 15:00"), dayEnd: night).isEmpty) }
    @Test func aFullDayProposesNothing() {
        let c = Planner.proposal(day: list([item("A", "2027-01-05 08:00", 840, .work, .high), item("B", "2027-01-05 09:00", 60)]), now: morning, dayEnd: night)
        #expect(c.isEmpty)
    }
    @Test func applyingOneOccurrenceLeavesTheSeries() {
        let gym = item("Gym", "2027-01-05 17:30", repeats: .init(.daily)), o = list([gym])[0]
        let r = Planner.apply([Change(occurrence: o, to: at("2027-01-05 18:15"), reason: "")], to: [gym])
        #expect(r[0].occurrences(in: day("2027-01-05"))[0].start == at("2027-01-05 18:15"))
        #expect(r[0].occurrences(in: day("2027-01-06"))[0].start == at("2027-01-06 17:30"))
    }
    @Test func nextIsTheOneUnderWayThenTheNextAhead() {
        let l = list([item("A", "2027-01-05 09:00"), item("B", "2027-01-05 11:00")])
        #expect(Planner.next(l, now: at("2027-01-05 09:30"))?.title == "A" && Planner.next(l, now: at("2027-01-05 10:00"))?.title == "B" && Planner.next(l, now: at("2027-01-05 12:00")) == nil)
    }

    /// 1,000 random days. A proposal may only move movable items, only into the future, only inside the day, and
    /// must never leave more clashes than it found.
    @Test func randomizedDaysNeverGetWorse() {
        for seed in 0..<1000 {
            var rng = Seeded(seed + 77)
            let items = (0..<Int.random(in: 1...9, using: &rng)).map { n in
                PlanItem(title: "i\(n)", category: AvenureKit.Category.allCases.randomElement(using: &rng)!, start: at("2027-01-05 00:00").addingTimeInterval(Double(Int.random(in: 28...84, using: &rng)) * 900),
                         minutes: Int.random(in: 1...12, using: &rng) * 15, timeZone: "America/Toronto", priority: Priority.allCases.randomElement(using: &rng)!)
            }
            let before = list(items), now = at("2027-01-05 00:00").addingTimeInterval(Double(Int.random(in: 24...80, using: &rng)) * 900)
            let changes = Planner.proposal(day: before, now: now, dayEnd: night)
            let moved = Planner.apply(changes, to: items), ids = Set(moved.map(\.id))
            let after = list(moved + items.filter { !ids.contains($0.id) })
            #expect(after.count == before.count, "seed \(seed)")
            #expect(Planner.conflicts(after).count <= Planner.conflicts(before).count, "seed \(seed): more clashes")
            for c in changes {
                #expect(c.occurrence.category != .sleep && c.to >= now && c.to.addingTimeInterval(Double(c.occurrence.minutes) * 60) <= night, "seed \(seed)")
                #expect(!Planner.conflicts(after).contains { $0.0.id == c.id || $0.1.id == c.id }, "seed \(seed): moved into a clash")
            }
        }
    }
}

@Suite struct ReminderTests {
    @Test(arguments: [("21:00", true), ("23:59", true), ("07:59", true), ("08:00", false), ("20:59", false)]) func quietHoursCrossMidnight(time: String, quiet: Bool) {
        #expect(ReminderRules().isQuiet(at("2027-01-05 " + time), calendar: toronto) == quiet)
    }
    @Test func quietHoursInsideOneDay() {
        var r = ReminderRules(); r.quietFrom = 13 * 60; r.quietUntil = 14 * 60
        #expect(r.isQuiet(at("2027-01-05 13:30"), calendar: toronto) && !r.isQuiet(at("2027-01-05 14:00"), calendar: toronto))
    }
    func scheduled(_ i: PlanItem, rules: ReminderRules = .init(), now: String = "2027-01-05 07:00") -> [ReminderRules.Reminder] {
        rules.reminders(Planner.occurrences([i], in: day("2027-01-05")), items: [i], now: at(now), calendar: toronto)
    }
    @Test func remindersComeBeforeTheStart() {
        var i = item("Gym", "2027-01-05 18:15", 60, .workout); i.reminder = 15
        #expect(scheduled(i).map(\.at) == [at("2027-01-05 18:00")])
    }
    @Test func aSwitchedOffKindIsSilent() {
        var i = item("Gym", "2027-01-05 18:15", 60, .workout), r = ReminderRules(); i.reminder = 15; r.workouts = false
        #expect(scheduled(i, rules: r).isEmpty)
    }
    @Test func pastQuietDoneAndUnsetRemindersAreNotScheduled() {
        var i = item("Gym", "2027-01-05 18:15"); #expect(scheduled(i).isEmpty)
        i.reminder = 15; #expect(scheduled(i, now: "2027-01-05 18:01").isEmpty)
        i.completed = ["2027-01-05"]; #expect(scheduled(i).isEmpty)
        var late = item("Late", "2027-01-05 22:00"); late.reminder = 0; #expect(scheduled(late).isEmpty)
    }
    @Test func theSoonestSixtyAreKept() {
        var i = item("A", "2027-01-05 09:00", 5, repeats: .init(.daily)); i.reminder = 0
        let r = ReminderRules().reminders(i.occurrences(in: DateInterval(start: at("2027-01-05 00:00"), duration: 90 * 86_400)), items: [i], now: at("2027-01-05 07:00"), calendar: toronto)
        #expect(r.count == 60 && r.first?.at == at("2027-01-05 09:00"))
    }
}
