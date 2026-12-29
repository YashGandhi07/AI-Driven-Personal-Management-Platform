import AvenureKit
import CryptoKit
import SwiftUI

/// Everything on screen comes from here, and every change goes through `save` or `remove`: to the encrypted
/// database first, then to memory. A failed write leaves memory as it was and says so.
@Observable final class Store {
    let db: Database
    private(set) var profile = Profile()
    private(set) var items: [PlanItem] = []
    private(set) var tasks: [TaskItem] = []
    private(set) var focus: [FocusSession] = []
    private(set) var notices: [Notice] = []
    private(set) var meals: [Meal] = []
    private(set) var planned: [PlannedMeal] = []
    private(set) var groceries: [GroceryItem] = []
    private(set) var plans: [WorkoutPlan] = []
    private(set) var workouts: [WorkoutSession] = []
    private(set) var cards: [WalletCard] = []
    private(set) var expenses: [Expense] = []
    private(set) var recurring: [RecurringExpense] = []
    private(set) var budgets: [Budget] = []
    var problem: String?
    /// Set by the account when signed in; called after every change.
    @ObservationIgnored var changed: () -> Void = {}

    init(db: Database) throws { self.db = db; try load() }

    static func onDevice() throws -> Store {
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-uitest") {
            let path = FileManager.default.temporaryDirectory.appending(path: "uitest.sqlite").path
            if !ProcessInfo.processInfo.arguments.contains("-keep") { for s in ["", "-wal", "-shm"] { try? FileManager.default.removeItem(atPath: path + s) } }
            let s = try Store(db: Database(path: path, key: SymmetricKey(data: Data(repeating: 7, count: 32))))
            if ProcessInfo.processInfo.arguments.contains("-sample") { try Sample.fill(s) }
            return s
        }
        #endif
        let folder = URL.applicationSupportDirectory.appending(path: "Avenure", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        #if os(iOS)
        try FileManager.default.setAttributes([.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication], ofItemAtPath: folder.path)
        #endif
        return try Store(db: Database(path: folder.appending(path: "avenure.sqlite").path, key: Keychain.databaseKey()))
    }

    func load() throws {
        profile = try db.get(Profile.self, Profile.fixedID) ?? Profile()
        items = try db.all(PlanItem.self); tasks = try db.all(TaskItem.self); focus = try db.all(FocusSession.self); notices = try db.all(Notice.self)
        meals = try db.all(Meal.self); planned = try db.all(PlannedMeal.self); groceries = try db.all(GroceryItem.self)
        plans = try db.all(WorkoutPlan.self); workouts = try db.all(WorkoutSession.self)
        cards = try db.all(WalletCard.self).sorted { $0.order < $1.order }
        expenses = try db.all(Expense.self); recurring = try db.all(RecurringExpense.self); budgets = try db.all(Budget.self)
    }

    /// True if everything was written. All records of one call are written together or not at all.
    @discardableResult func save<T: Record>(_ records: T...) -> Bool { save(records) }
    @discardableResult func save<T: Record>(_ records: [T]) -> Bool {
        attempt {
            #if DEBUG
            if Self.failNextSave, records.count == 1, records is [PlanItem] { Self.failNextSave = false; throw DatabaseError(message: "Test failure") }
            #endif
            try db.put(records)
            for r in records { place(r) }
        }
    }
    @discardableResult func remove<T: Record>(_ records: T...) -> Bool { remove(records) }
    @discardableResult func remove<T: Record>(_ records: [T]) -> Bool {
        attempt { try db.transaction { for r in records { try db.delete(T.self, r.id) } }; try load() }
    }
    @discardableResult func settle(_ c: Database.Conflict, useOther: Bool) -> Bool { attempt { try db.settle(c, useOther: useOther); try load() } }
    @discardableResult private func attempt(_ work: () throws -> Void) -> Bool {
        do { try work(); changed(); return true }
        catch { problem = "That couldn't be saved. " + error.localizedDescription; return false }
    }
    #if DEBUG
    static var failNextSave = ProcessInfo.processInfo.arguments.contains("-failsave")
    #endif

    private func place<T: Record>(_ r: T) {
        func into<R: Record>(_ list: inout [R]) {
            guard let x = r as? R else { return }
            if let i = list.firstIndex(where: { $0.id == x.id }) { list[i] = x } else { list.append(x) }
        }
        if let p = r as? Profile { profile = p }
        into(&items); into(&tasks); into(&focus); into(&notices); into(&meals); into(&planned); into(&groceries); into(&plans); into(&workouts)
        into(&cards); into(&expenses); into(&recurring); into(&budgets)
        if r is WalletCard { cards.sort { $0.order < $1.order } }
    }

    func update(_ change: (inout Profile) -> Void) { var p = profile; change(&p); if p != profile || !p.onboarded { save(p) } }

    // MARK: The day

    /// Apple Calendar events, filled in by CalendarLink when the person connected it.
    var external: [Occurrence] = []

    func occurrences(in i: DateInterval) -> [Occurrence] {
        (Planner.occurrences(items, in: i) + external.filter { $0.start < i.end && $0.end > i.start }).sorted { ($0.start, $0.title) < ($1.start, $1.title) }
    }
    func day(_ d: Date) -> [Occurrence] {
        // Planner returns what touches the day; the list shows what starts on it, plus what is still running.
        occurrences(in: Calendar.current.dateInterval(of: .day, for: d)!)
    }
    func item(_ o: Occurrence) -> PlanItem? { items.first { $0.id == o.itemID } }

    func setDone(_ o: Occurrence, _ done: Bool) {
        guard var i = item(o) else { return }
        if done { i.completed.insert(o.day) } else { i.completed.remove(o.day) }
        save(i)
    }
    /// One occurrence of a repeating item is skipped; a single item is deleted.
    @discardableResult func cancel(_ o: Occurrence) -> Bool {
        guard var i = item(o) else { return false }
        if i.recurrence == nil { return remove(i) }
        i.skipped.insert(o.day); return save(i)
    }
    /// Does `work` and returns how to take it back. The way back is refused if one of the entries was changed since.
    func undoable(_ work: () -> Void) -> (() -> Bool)? {
        let (i, t, e) = (items, tasks, expenses); work()
        let steps = [back(i, \.items), back(t, \.tasks), back(e, \.expenses)].compactMap(\.self)
        return steps.isEmpty ? nil : { steps.allSatisfy { $0() } }
    }
    private func back<T: Record & Equatable>(_ before: [T], _ list: KeyPath<Store, [T]>) -> (() -> Bool)? {
        let after = self[keyPath: list], new = after.filter { a in !before.contains(a) }, old = before.filter { b in !after.contains(b) }
        guard !(new.isEmpty && old.isEmpty) else { return nil }
        let added = new.filter { n in !before.contains { $0.id == n.id } }
        return { [unowned self] in
            let now = self[keyPath: list]
            guard new.allSatisfy(now.contains), old.allSatisfy({ o in new.contains { $0.id == o.id } || !now.contains { $0.id == o.id } }) else { return false }
            return (old.isEmpty || save(old)) && (added.isEmpty || remove(added))
        }
    }
    func apply(_ changes: [Change]) -> Bool { save(Planner.apply(changes, to: items)) }

    func snapshot(now: Date = .now) -> Snapshot {
        let c = Calendar.current
        return Snapshot(now: now, calendar: c, profile: profile, occurrences: occurrences(in: DateInterval(start: c.startOfDay(for: now), duration: 14 * 86_400)),
                        tasks: tasks, expenses: expenses, focus: focus, meals: meals, workouts: workouts)
    }

    /// Work that depends on the clock: missed items become notices, repeating expenses are entered on their day.
    func catchUp(now: Date = .now) {
        let c = Calendar.current
        let recent = Planner.occurrences(items, in: DateInterval(start: c.date(byAdding: .day, value: -1, to: c.startOfDay(for: now))!, end: now))
        let fresh = Notice.missed(recent, existing: Set(notices.map(\.id)), now: now, calendar: c)
        if !fresh.isEmpty { save(fresh) }
        let due = recurring.flatMap { $0.due(by: now, existing: expenses) }
        if !due.isEmpty { save(due) }
    }

    var workoutPlans: [WorkoutPlan] {
        // The person's own plans replace a starter of the same name.
        plans + WorkoutPlan.starter(profile.training).filter { s in !plans.contains { $0.id == s.id } }
    }
}

/// Choices that belong to this device, not to the account.
enum Prefs {
    static let appearance = "appearance", textScale = "textScale", deviceText = "deviceText", contrast = "contrast", still = "still", solid = "solid", captions = "captions"
    static let lock = "lock", weather = "weather.enabled", calendar = "calendar.enabled", reminders = "reminders.enabled", rules = "rules", checkIns = "checkIns"
    static let sync = "sync", ask = "external.ask", foodLookup = "food.lookup"
    static var on: UserDefaults { .standard }
    static var reminderRules: ReminderRules {
        get { on.data(forKey: rules).flatMap { try? JSONDecoder().decode(ReminderRules.self, from: $0) } ?? ReminderRules() }
        set { on.set(try? JSONEncoder().encode(newValue), forKey: rules) }
    }
}

extension EnvironmentValues { @Entry var still = false }
