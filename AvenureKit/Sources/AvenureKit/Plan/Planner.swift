import Foundation

/// A proposed move. Nothing changes until the person applies it.
public struct Change: Equatable, Sendable, Identifiable {
    public var occurrence: Occurrence
    public var to: Date
    public var reason: String
    public var id: String { occurrence.id }
    public init(occurrence: Occurrence, to: Date, reason: String) { self.occurrence = occurrence; self.to = to; self.reason = reason }
}

public enum Planner {
    public static func occurrences(_ items: [PlanItem], in interval: DateInterval) -> [Occurrence] {
        items.flatMap { $0.occurrences(in: interval) }.sorted { ($0.start, $0.title) < ($1.start, $1.title) }
    }

    /// Pairs that overlap, earliest first. Finished items don't clash with anything.
    public static func conflicts(_ list: [Occurrence]) -> [(Occurrence, Occurrence)] {
        let open = list.filter { !$0.done }.sorted { $0.start < $1.start }
        var out: [(Occurrence, Occurrence)] = []
        for (i, a) in open.enumerated() {
            for b in open[(i + 1)...] {
                if b.start >= a.end { break }
                if a.overlaps(b) { out.append((a, b)) }
            }
        }
        return out
    }

    /// The earliest gap of `minutes` between `from` and `until`, on a quarter hour.
    public static func freeSlot(minutes: Int, from: Date, until: Date, busy: [Occurrence]) -> Date? {
        let length = Double(minutes) * 60
        var t = quarter(from)
        for b in busy.filter({ !$0.done && $0.end > from }).sorted(by: { $0.start < $1.start }) {
            if t.addingTimeInterval(length) <= b.start { break }
            if b.end > t { t = quarter(b.end) }
        }
        return t.addingTimeInterval(length) <= until ? t : nil
    }

    static func quarter(_ d: Date) -> Date { Date(timeIntervalSinceReferenceDate: (d.timeIntervalSinceReferenceDate / 900).rounded(.up) * 900) }

    /// Moves that would clear the day's clashes and missed items. Apple Calendar events and bedtime stay where they
    /// are; of two clashing items the lower priority one moves (the later one when equal). An item with no room left
    /// today is left alone, so applying a proposal never creates a new clash.
    public static func proposal(day list: [Occurrence], now: Date, dayEnd: Date) -> [Change] {
        var plan = list, changes: [Change] = []
        func move(_ o: Occurrence, from: Date, _ reason: String) {
            guard !changes.contains(where: { $0.id == o.id }) else { return }
            let others = plan.filter { $0.id != o.id }
            guard let slot = freeSlot(minutes: o.minutes, from: max(from, now), until: dayEnd, busy: others), slot != o.start,
                  let i = plan.firstIndex(where: { $0.id == o.id }) else { return }
            plan[i].start = slot; plan[i].end = slot.addingTimeInterval(Double(o.minutes) * 60)
            changes.append(Change(occurrence: o, to: slot, reason: reason))
        }
        func movable(_ o: Occurrence) -> Bool { o.itemID != nil && o.category != .sleep && !o.done }
        for o in list where movable(o) && o.end <= now && o.category != .meal { move(o, from: now, "Missed earlier today") }
        for _ in list {
            guard let (a, b) = conflicts(plan).first(where: { a, b in
                [a, b].contains { x in movable(x) && x.start >= now && !changes.contains { $0.id == x.id } } }) else { break }
            let candidates = [b, a].filter { x in movable(x) && x.start >= now && !changes.contains { $0.id == x.id } }
            guard let loser = candidates.min(by: { $0.priority < $1.priority }) else { break }
            let before = changes.count
            let other = loser.id == a.id ? b : a
            move(loser, from: loser.start, "Overlaps \(other.title)")
            if changes.count == before {                        // no room for this one: stop trying it
                guard let second = candidates.first(where: { $0.id != loser.id }) else { break }
                move(second, from: second.start, "Overlaps \(loser.title)")
                if changes.count == before { break }
            }
        }
        return changes
    }

    /// Applies a proposal to the items it came from.
    public static func apply(_ changes: [Change], to items: [PlanItem]) -> [PlanItem] {
        var byID: [UUID: PlanItem] = [:]
        for c in changes {
            guard let id = c.occurrence.itemID, let item = byID[id] ?? items.first(where: { $0.id == id }) else { continue }
            byID[id] = item.moving(day: c.occurrence.day, to: c.to)
        }
        return Array(byID.values)
    }

    /// What to do next: the item under way, otherwise the next one still ahead.
    public static func next(_ list: [Occurrence], now: Date) -> Occurrence? {
        list.filter { !$0.done && $0.end > now }.min { $0.start < $1.start }
    }
}

/// Which reminders to schedule, honouring the person's switches and quiet hours.
public struct ReminderRules: Codable, Equatable, Sendable {
    public var dailyPlan = true, focus = true, study = true, workouts = true, meals = true
    public var quiet = true
    public var quietFrom = 21 * 60, quietUntil = 8 * 60          // minutes after midnight
    public init() {}

    public func allows(_ c: Category) -> Bool {
        switch c {
        case .focus, .work: focus
        case .study: study
        case .workout: workouts
        case .meal: meals
        case .meeting, .sleep, .personal, .other: dailyPlan
        }
    }
    public func isQuiet(_ d: Date, calendar: Calendar = .current) -> Bool {
        guard quiet, quietFrom != quietUntil else { return false }
        let c = calendar.dateComponents([.hour, .minute], from: d), m = c.hour! * 60 + c.minute!
        return quietFrom < quietUntil ? (quietFrom..<quietUntil).contains(m) : m >= quietFrom || m < quietUntil
    }

    public struct Reminder: Equatable, Sendable { public var id: String; public var title: String; public var body: String; public var at: Date }

    /// iOS keeps at most 64 pending notifications, so the soonest win.
    public func reminders(_ list: [Occurrence], items: [PlanItem], now: Date, calendar: Calendar = .current, limit: Int = 60) -> [Reminder] {
        let lead = Dictionary(uniqueKeysWithValues: items.compactMap { i in i.reminder.map { (i.id, $0) } })
        return list.compactMap { o -> Reminder? in
            guard let id = o.itemID, let minutes = lead[id], !o.done, allows(o.category) else { return nil }
            let at = o.start.addingTimeInterval(Double(-minutes) * 60)
            guard at > now, !isQuiet(at, calendar: calendar) else { return nil }
            var style = Date.FormatStyle(date: .omitted, time: .shortened); style.timeZone = calendar.timeZone
            return Reminder(id: "plan|" + o.id, title: o.title, body: minutes == 0 ? "Starting now" : "Starts at \(o.start.formatted(style))", at: at)
        }.sorted { $0.at < $1.at }.prefix(limit).map { $0 }
    }
}
