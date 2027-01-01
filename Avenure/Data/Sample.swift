#if DEBUG
import AvenureKit
import Foundation

/// Made-up entries for screenshots and UI tests (launch arguments -uitest -sample). Never compiled into a release.
enum Sample {
    static func fill(_ s: Store) throws {
        guard s.items.isEmpty else { return }
        let c = Calendar.current, now = Date.now, today = c.startOfDay(for: now)
        func at(_ h: Int, _ m: Int = 0, day: Int = 0) -> Date { c.date(bySettingHour: h, minute: m, second: 0, of: c.date(byAdding: .day, value: day, to: today)!)! }
        var p = Profile(); p.name = "Yash"; p.onboarded = true; p.goals = [.focus, .strength, .nutrition]; p.country = "CA"; p.currency = "CAD"
        p.food.cuisines = ["Indian"]; p.training.equipment = .fullGym; p.training.level = .intermediate; p.training.minutes = 60
        s.save(p)
        let daily = Recurrence(.daily)
        s.save([PlanItem(title: "Interview prep", category: .focus, start: at(10, day: -3), minutes: 60, recurrence: daily, reminder: 10),
                PlanItem(title: "Team sync", category: .meeting, start: at(13, day: -3), minutes: 30, recurrence: daily, reminder: 10),
                PlanItem(title: "Gym", category: .workout, start: at(18, 15, day: -3), minutes: 60, recurrence: daily, reminder: 10, link: "workout"),
                PlanItem(title: "Dinner", category: .meal, start: at(19, 30, day: -3), minutes: 45, recurrence: daily)])
        s.save([TaskItem(title: "Send the reading list", due: at(17), priority: .high), TaskItem(title: "Renew passport")])
        s.save((0..<6).map { d in
            let a = at(9 + d % 3 * 3, day: -d)
            return FocusSession(title: ["Deep work", "Project sprint", "Planning"][d % 3], category: d % 3 == 2 ? .study : .focus, startedAt: a, segments: [FocusTimer.Segment(start: a, end: a.addingTimeInterval(Double(50 + 12 * d) * 60))], plannedMinutes: 75, completed: true)
        })
        for (r, h, d) in [("masala-omelette", 8, 0), ("paneer-tikka-bowl", 12, 0), ("dal-rice", 19, -1)] {
            let recipe = Recipe.named(r)!
            if at(h, day: d) < now { var m = Meal(type: .suggested(for: at(h, day: d)), eatenAt: at(h, day: d), title: recipe.name, items: recipe.foods()); m.recipe = r; s.save(m) }
        }
        for (i, r) in ["paneer-tikka-bowl", "rajma-chawal", "chickpea-salad"].enumerated() { s.save(PlannedMeal(day: c.dayKey(c.date(byAdding: .day, value: i, to: today)!), type: .dinner, recipe: r)) }
        s.save(GroceryItem.list(for: s.planned, existing: []))
        s.save([WalletCard(nickname: "Membership", bank: "", lastFour: "", network: .membership, style: .cream, order: 0),
                WalletCard(nickname: "Bank", bank: "Example Bank", lastFour: "4826", network: .visa, style: .olive, order: 1),
                WalletCard(nickname: "Student ID", bank: "", lastFour: "", network: .student, style: .cream, order: 2)])
        s.save([Expense(title: "Coffee", cents: 675, category: .food, date: at(8, 30)), Expense(title: "Groceries", cents: 4218, category: .groceries, date: at(17, day: -1)),
                Expense(title: "Uber", cents: 1840, category: .transport, date: at(20, day: -2)), Expense(title: "Textbook", cents: 6400, category: .education, date: at(12, day: -3))])
        for d in [1, 3, 6] {
            var w = WorkoutSession(plan: WorkoutPlan.starter(p.training)[0], history: s.workouts, now: at(18, 15, day: -d))
            for e in w.exercises.indices { for i in w.exercises[e].sets.indices { w.exercises[e].sets[i] = .init(kg: 40 + Double(e * 5), reps: 8, done: true) } }
            w.endedAt = w.startedAt.addingTimeInterval(Double(42 + d) * 60); s.save(w)
        }
        s.catchUp(now: now)
    }
}

/// Opens one screen at launch: -route <name>, for screenshots.
extension Nav {
    func debugRoute(_ store: Store) {
        let a = ProcessInfo.processInfo.arguments
        guard let i = a.firstIndex(of: "-route"), a.indices.contains(i + 1) else { return }
        let routes: [String: (Tab, Route)] = [
            "schedule": (.today, .schedule), "notifications": (.today, .notifications), "weather": (.today, .weather), "tasks": (.today, .tasks), "history": (.focus, .focusHistory),
            "progress": (.health, .progress), "planner": (.health, .planner), "groceries": (.health, .groceries), "indian": (.health, .collection("Indian")), "recipe": (.health, .recipe("paneer-tikka-bowl")),
            "studio": (.wallet, .studio), "cards": (.wallet, .cards), "spending": (.wallet, .spending), "budgets": (.wallet, .budgets), "settings": (.today, .settings), "reminders": (.today, .reminderSettings),
            "accessibility": (.today, .accessibility), "security": (.today, .security), "ai": (.today, .privacyAI), "subscription": (.today, .subscription), "delete": (.today, .deleteAccount), "permissions": (.today, .permissions), "legal": (.today, .legal("Privacy Policy")), "support": (.today, .support), "profile": (.today, .profile), "sync": (.today, .sync), "conflicts": (.today, .conflicts), "two-factor": (.today, .twoFactor), "devices": (.today, .devices), "passkeys": (.today, .passkeys), "password": (.today, .password)]
        if a[i + 1] == "exercise", Services.current?.timer.workout == nil { Services.current?.timer.begin(WorkoutPlan.starter(store.profile.training)[0]) }
        if a[i + 1] == "conflicts", let t = store.tasks.first { var o = t; o.title += " (from the Mac)"; o.due = .now; try? store.db.recordConflict(kind: TaskItem.kind, id: t.id, kept: nil, other: Wire.encoder.encode(o)) }
        if let r = routes[a[i + 1]] { open(r.0, r.1) } else if let t = Tab(rawValue: a[i + 1]) { tab = t }
        let sheets: [String: Sheet] = ["event": .event(store.items.first, nil), "new-event": .event(nil, nil), "task": .task(nil), "add-card": .card(nil), "expense": .expense(nil), "scan": .scan(.dinner), "add-meal": .addMeal(.lunch),
                                       "exercise": .exercise, "cook-step": .cook(Recipe.all[0], 2), "create": .account(.create), "sign-in": .account(.signIn),
                                       "review": .review(store.day(.now).filter { $0.category == .workout }.map { Change(occurrence: $0, to: $0.start.addingTimeInterval(2700), reason: "Overlaps Dinner") })]
        if let s = sheets[a[i + 1]] { sheet = s }
        // -say "text": sends it to Talk at launch.
        if let k = a.firstIndex(of: "-say"), a.indices.contains(k + 1) { Task { await Services.current?.talk.say(a[k + 1]) } }
    }
}
#endif
