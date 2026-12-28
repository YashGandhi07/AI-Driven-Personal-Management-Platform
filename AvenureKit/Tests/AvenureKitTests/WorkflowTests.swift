import Foundation
import Testing
@testable import AvenureKit

/// 1,200 randomized workflows. Each one is a person with a random day, time zone and moment who asks for something in
/// their own words, answers the question, and expects to find the exact result on a second device after both synced over
/// a connection that drops 15 % of requests. What must happen is worked out from the scenario, not from the code under test.
/// The wordings are written by the developer, so this measures correctness from request to result, not how many of all
/// possible sentences are understood. evaluation/ measures that separately.
@Suite struct WorkflowTests {
    static let count = 1_200, goal = 0.96

    @Test func randomizedWorkflowsReachTheRightResult() async throws {
        struct Outcome { var kind: String, said: String, failure: String? }
        let all = try await withThrowingTaskGroup(of: Outcome.self) { group in
            for seed in 0..<Self.count { group.addTask { let w = Workflow(seed); return Outcome(kind: w.kind, said: w.said, failure: try await w.run()) } }
            var out: [Outcome] = []
            for try await o in group { out.append(o) }
            return out
        }
        let failed = all.filter { $0.failure != nil }, rate = 1 - Double(failed.count) / Double(all.count)
        if let path = ProcessInfo.processInfo.environment["AVENURE_REPORT"] {
            let kinds = Dictionary(grouping: all, by: \.kind).mapValues { ["workflows": $0.count, "completed": $0.count { $0.failure == nil }] }
            let report: [String: Any] = ["workflows": all.count, "completed": all.count - failed.count, "rate": rate, "by_kind": kinds, "failures": failed.map { "\($0.kind): \($0.said) -> \($0.failure!)" }.sorted()]
            try JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]).write(to: URL(filePath: path))
        }
        #expect(rate >= Self.goal, "\(failed.prefix(12).map { "\($0.kind): \($0.said) -> \($0.failure!)" })")
        // Doing something the person refused, or claiming to do what Avenure can't, is never acceptable at any rate.
        #expect(failed.allSatisfy { !["refuse", "unsupported"].contains($0.kind) })
    }
}

private struct Workflow {
    let kind: String, said: String
    private let now: Date, cal: Calendar, items: [PlanItem], tasks: [TaskItem], yes: String, seed: Int
    private let check: @Sendable (Database) throws -> String?

    init(_ seed: Int) {
        var g = Seeded(seed &* 31 &+ 7)
        let zone = ["America/Toronto", "Europe/London", "Asia/Kolkata", "Australia/Sydney"].randomElement(using: &g)!
        let cal = Calendar.gregorian(zone)
        // Any minute between 06:00 and 21:59 on any day of 2027, so clock changes are included.
        let midnight = cal.date(byAdding: .day, value: Int.random(in: 0..<365, using: &g), to: cal.date(from: DateComponents(year: 2027, month: 1, day: 1))!)!
        let now = cal.date(bySettingHour: Int.random(in: 6...21, using: &g), minute: Int.random(in: 0..<60, using: &g), second: 0, of: midnight)!
        func moment(_ days: Int, _ hour: Int, _ minute: Int) -> Date { cal.date(bySettingHour: hour, minute: minute, second: 0, of: cal.date(byAdding: .day, value: days, to: midnight)!)! }
        func spoken(_ h: Int, _ m: Int, _ g: inout Seeded) -> String {
            let twelve = h % 12 == 0 ? 12 : h % 12, half = h < 12 ? "am" : "pm", mm = String(format: ":%02d", m)
            return [m == 0 ? "\(twelve)\(half)" : "\(twelve)\(mm)\(half)", "\(twelve)\(mm) \(half)", String(format: "%02d:%02d", h, m)].randomElement(using: &g)!
        }
        let names = [("Interview prep", AvenureKit.Category.focus), ("Gym", .workout), ("Dinner with Sam", .meal), ("Team sync", .meeting), ("Biology lecture", .study), ("Dentist", .other), ("Budget review", .work), ("Piano practice", .other)].shuffled(using: &g)
        let items = names.prefix(Int.random(in: 3...6, using: &g)).map { n in
            PlanItem(title: n.0, category: n.1, start: moment(Int.random(in: 1...5, using: &g), Int.random(in: 7...20, using: &g), [0, 15, 30, 45].randomElement(using: &g)!), minutes: [30, 45, 60, 90].randomElement(using: &g)!, timeZone: zone)
        }
        let chores = ["renew my passport", "email the landlord", "water the plants", "book a haircut", "return the library books"].shuffled(using: &g)
        let tasks = chores.prefix(3).map { TaskItem(title: $0.prefix(1).uppercased() + $0.dropFirst(), createdAt: now) }

        let target = items.randomElement(using: &g)!, task = tasks.randomElement(using: &g)!, fresh = chores.last!
        let ahead = Int.random(in: 1...6, using: &g), hour = Int.random(in: 7...20, using: &g), minute = [0, 10, 15, 30, 45].randomElement(using: &g)!
        let new = moment(ahead, hour, minute), clock = spoken(hour, minute, &g), length = [20, 30, 45, 60, 90].randomElement(using: &g)!
        let day = ahead == 1 && Bool.random(using: &g) ? "tomorrow" : "on " + cal.weekdaySymbols[cal.component(.weekday, from: new) - 1]
        let cents = Int.random(in: 100...25_000, using: &g), money = [String(format: "$%.2f", Double(cents) / 100), String(format: "%.2f dollars", Double(cents) / 100)].randomElement(using: &g)!
        let place = [("groceries", SpendCategory.groceries), ("lunch", .food), ("an uber", .transport), ("a movie", .fun)].randomElement(using: &g)!
        let idea = ["Coffee with Priya", "Lab report", "Physio appointment", "Swim", "Project planning"].randomElement(using: &g)!, idle = idea.prefix(1).lowercased() + idea.dropFirst()
        let was = target, titles: Set<String> = Set(items.map { $0.title })

        @Sendable func same(_ now: [PlanItem]) -> Bool { now.count == items.count && items.allSatisfy(now.contains) }

        self.now = now; self.cal = cal; self.items = Array(items); self.tasks = Array(tasks); self.seed = seed
        func one(_ options: [String], _ g: inout Seeded) -> String { options.randomElement(using: &g)! }
        var answer = one(["yes", "Yes please", "ok", "go ahead", "Sounds good.", "sure", "do it"], &g)

        switch seed % 10 {
        case 0, 1:
            kind = "add event"
            said = one(["Add \(idle) \(day) at \(clock) for \(length) minutes", "schedule \(idle) \(day) at \(clock) for \(length) minutes", "Can you put \(idle) in my calendar \(day) at \(clock) for \(length) min", "book \(idle) for \(length) minutes \(day) at \(clock)"], &g)
            check = { db in
                let added = try db.all(PlanItem.self).filter { !titles.contains($0.title) }
                guard added.count == 1, let i = added.first else { return "\(added.count) events added" }
                return i.title.lowercased() == idea.lowercased() && i.start == new && i.minutes == length ? nil : "\(i.title) at \(i.start) for \(i.minutes)"
            }
        case 2, 3:
            kind = "move"
            let name = one([target.title, target.title.lowercased()], &g)
            said = one(["Move \(name) to \(day.replacingOccurrences(of: "on ", with: "")) at \(clock)", "reschedule \(name) to \(clock) \(day)", "Can you move my \(name) to \(clock) \(day)?", "push \(name) to \(day.replacingOccurrences(of: "on ", with: "")) at \(clock)"], &g)
            check = { db in
                guard let i = try db.get(PlanItem.self, was.id) else { return "the event is gone" }
                return i.start == new && i.minutes == was.minutes && i.title == was.title ? nil : "\(i.start)"
            }
        case 4:
            kind = "reminder"
            said = one(["Remind me to \(fresh) \(day) at \(clock)", "add a reminder to \(fresh) \(day) at \(clock)", "remind me \(day) at \(clock) to \(fresh)"], &g)
            check = { db in
                let t = try db.all(TaskItem.self).filter { $0.title.lowercased() == fresh }
                return t.count == 1 && t[0].due == new ? nil : "\(t.map { ($0.title, $0.due) })"
            }
        case 5:
            kind = "spending"
            said = one(["I spent \(money) on \(place.0)", "spent \(money) on \(place.0)", "add an expense of \(money) for \(place.0)", "I paid \(money) for \(place.0)"], &g)
            check = { db in
                let e = try db.all(Expense.self)
                return e.count == 1 && e[0].cents == cents && e[0].category == place.1 ? nil : "\(e.map { ($0.cents, $0.category) })"
            }
        case 6:
            kind = "finish task"
            said = one(["mark \(task.title.lowercased()) as done", "I finished \(task.title.lowercased())", "complete \(task.title.lowercased())"], &g)
            check = { db in
                let done = try db.all(TaskItem.self).filter { $0.completedAt != nil }
                return done.map(\.id) == [task.id] ? nil : "done: \(done.map(\.title))"
            }
        case 7:
            kind = "cancel"
            said = one(["cancel \(target.title.lowercased())", "Cancel my \(target.title.lowercased())", "delete \(target.title.lowercased()) from my calendar"], &g)
            check = { db in try Set(db.all(PlanItem.self).map(\.title)) == titles.subtracting([was.title]) ? nil : "\(try db.all(PlanItem.self).map(\.title))" }
        case 8:
            kind = "refuse"; answer = one(["no", "No thanks", "never mind", "cancel", "keep original"], &g)
            said = one(["cancel \(target.title.lowercased())", "move \(target.title.lowercased()) to \(clock) \(day)", "add \(idle) \(day) at \(clock)"], &g)
            check = { db in try same(db.all(PlanItem.self)) ? nil : "something changed" }
        default:
            kind = "unsupported"
            said = one(["send \(money) to Sam", "pay my phone bill", "text Priya that I'm late", "delete everything", "order a pizza", "transfer \(money) to my savings", "delete my account", "email my boss that I'm sick"], &g)
            check = { db in try same(db.all(PlanItem.self)) && db.all(Expense.self).isEmpty && db.all(TaskItem.self).count == tasks.count ? nil : "something changed" }
        }
        yes = answer
    }

    /// nil: the workflow ended where the person wanted.
    func run() async throws -> String? {
        let phone = try freshDatabase(), mac = try freshDatabase(), server = FakeServer()
        try phone.put(items); try phone.put(tasks)
        let window = DateInterval(start: cal.startOfDay(for: now), duration: 14 * 86_400)
        let s = Snapshot(now: now, calendar: cal, occurrences: Planner.occurrences(items, in: window), tasks: tasks)
        let first = Assistant.reply(to: said, pending: nil, s)
        if kind == "unsupported" { if first?.proposal != nil || first == nil { return "answered: \(first?.text ?? "nothing")" } }
        else {
            guard let p = first?.proposal else { return "answered: \(first?.text ?? "nothing")" }
            switch Assistant.reply(to: yes, pending: p, s)?.decision {
            case .confirmed(let c): try apply(c, phone)
            case .declined: if kind != "refuse" { return "“\(yes)” was read as no" }
            case nil: return "“\(yes)” wasn't understood"
            }
        }
        for (i, db) in [phone, mac].enumerated() {
            let engine = SyncEngine(db: db, transport: FlakyLink(server, seed: seed * 2 + i, failure: 0.15))
            var tries = 0
            while true { do { _ = try await engine.run(); break } catch is Offline { tries += 1; if tries > 200 { return "never synced" } } }
        }
        return try check(mac)
    }

    /// What Services.perform does with a confirmed command.
    private func apply(_ c: Command, _ db: Database) throws {
        switch c {
        case .addEvent(let i): try db.put(i)
        case .addTask(let t): try db.put(t)
        case .move(let o, let to): try db.put(Planner.apply([Change(occurrence: o, to: to, reason: "")], to: items))
        case .cancel(let o): if let id = o.itemID { try db.delete(PlanItem.self, id) }
        case .completeTask(let t): try db.put(t.completing(at: now, calendar: cal))
        case .addExpense(let e): try db.put(e)
        default: break
        }
    }
}
