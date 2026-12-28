import Foundation

public enum Category: String, Codable, Sendable, CaseIterable, Identifiable {
    case focus, study, work, meeting, workout, meal, sleep, personal, other
    public var id: String { rawValue }
    public var label: String { self == .sleep ? "Bedtime" : rawValue.capitalized }
    public var symbol: String {
        switch self {
        case .focus: "laptopcomputer"
        case .study: "book"
        case .work: "briefcase"
        case .meeting: "calendar"
        case .workout: "dumbbell"
        case .meal: "fork.knife"
        case .sleep: "bed.double"
        case .personal: "person"
        case .other: "circle"
        }
    }
}

public enum Priority: Int, Codable, Sendable, CaseIterable, Comparable, Identifiable {
    case low = 0, normal, high
    public var id: Int { rawValue }
    public var label: String { ["Low", "Normal", "High"][rawValue] }
    public static func < (a: Self, b: Self) -> Bool { a.rawValue < b.rawValue }
}

public struct Recurrence: Codable, Equatable, Sendable, Hashable {
    public enum Frequency: String, Codable, Sendable, CaseIterable, Identifiable {
        case daily, weekly, monthly
        public var id: String { rawValue }
    }
    public var frequency: Frequency
    public var interval: Int
    public var weekdays: Set<Int>       // Calendar weekdays, 1 = Sunday; weekly only, empty = the start's weekday
    public var until: Date?
    public init(_ frequency: Frequency, interval: Int = 1, weekdays: Set<Int> = [], until: Date? = nil) {
        self.frequency = frequency; self.interval = max(1, interval); self.weekdays = weekdays; self.until = until
    }

    public var label: String {
        let every = interval == 1 ? "Every" : "Every \(interval)"
        switch frequency {
        case .daily: return interval == 1 ? "Every day" : "\(every) days"
        case .weekly:
            let names = weekdays.sorted().map { Calendar(identifier: .gregorian).shortWeekdaySymbols[$0 - 1] }.joined(separator: " ")
            return (interval == 1 ? "Every week" : "\(every) weeks") + (names.isEmpty ? "" : " · \(names)")
        case .monthly: return interval == 1 ? "Every month" : "\(every) months"
        }
    }
}

/// Something with a place in the day. Repeating items keep their wall-clock time in their own time zone, so 9:00
/// stays 9:00 across daylight saving.
public struct PlanItem: Record {
    public static let kind = "plan"
    public var id = UUID()
    public var title: String
    public var category: Category
    public var start: Date
    public var minutes: Int
    public var timeZone: String
    public var recurrence: Recurrence?
    public var priority = Priority.normal
    public var reminder: Int?                       // minutes before the start; nil = none
    public var notes = ""
    /// Per occurrence, keyed by its original day ("2027-01-23" in the item's time zone).
    public var moved: [String: Date] = [:]
    public var skipped: Set<String> = []
    public var completed: Set<String> = []
    public var link: String?                        // recipe or workout this item opens

    public init(title: String, category: Category, start: Date, minutes: Int, timeZone: String = TimeZone.current.identifier,
                recurrence: Recurrence? = nil, priority: Priority = .normal, reminder: Int? = nil, link: String? = nil) {
        self.title = title; self.category = category; self.start = start; self.minutes = minutes; self.timeZone = timeZone
        self.recurrence = recurrence; self.priority = priority; self.reminder = reminder; self.link = link
    }

    public enum Problem: Error, LocalizedError, Equatable {
        case noTitle, length, longTitle
        public var errorDescription: String? {
            switch self {
            case .noTitle: "Give it a name."
            case .length: "The length must be between 1 minute and 24 hours."
            case .longTitle: "Keep the name under 120 characters."
            }
        }
    }
    public func validated() throws -> PlanItem {
        var c = self
        c.title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !c.title.isEmpty else { throw Problem.noTitle }
        guard c.title.count <= 120 else { throw Problem.longTitle }
        guard (1...1440).contains(minutes) else { throw Problem.length }
        return c
    }
}

public struct Occurrence: Equatable, Sendable, Identifiable, Hashable {
    public var itemID: UUID?                        // nil: from Apple Calendar, read only here
    public var day: String                          // which occurrence of the item
    public var title: String
    public var category: Category
    public var priority: Priority
    public var start: Date
    public var end: Date
    public var done: Bool
    public var externalID: String?
    public var id: String { (itemID?.uuidString ?? externalID ?? title) + "|" + day }
    public var minutes: Int { Int((end.timeIntervalSince(start) / 60).rounded()) }
    public init(itemID: UUID?, day: String, title: String, category: Category, priority: Priority = .normal, start: Date, end: Date,
                done: Bool = false, externalID: String? = nil) {
        self.itemID = itemID; self.day = day; self.title = title; self.category = category; self.priority = priority
        self.start = start; self.end = end; self.done = done; self.externalID = externalID
    }
    public func overlaps(_ o: Occurrence) -> Bool { start < o.end && o.start < end }
}

public struct TaskItem: Record {
    public static let kind = "task"
    public var id = UUID()
    public var title: String
    public var due: Date?
    public var priority = Priority.normal
    public var minutes: Int?
    public var recurrence: Recurrence?
    public var completedAt: Date?
    public var createdAt: Date
    public var notes = ""
    public init(title: String, due: Date? = nil, priority: Priority = .normal, minutes: Int? = nil, recurrence: Recurrence? = nil, createdAt: Date = .now) {
        self.title = title; self.due = due; self.priority = priority; self.minutes = minutes; self.recurrence = recurrence; self.createdAt = createdAt
    }

    /// Completing a repeating task moves it to its next date instead of closing it.
    public func completing(at now: Date, calendar: Calendar = .current) -> TaskItem {
        var t = self
        if let r = recurrence, let due, let next = PlanItem(title: title, category: .other, start: due, minutes: 1, timeZone: calendar.timeZone.identifier, recurrence: r)
            .occurrences(in: DateInterval(start: max(due, now), duration: 400 * 86_400)).first(where: { $0.start > max(due, now) }) {
            t.due = next.start
        } else { t.completedAt = now }
        return t
    }

    /// High priority first, then whatever is due soonest; undated tasks last.
    public static func ordered(_ tasks: [TaskItem]) -> [TaskItem] {
        tasks.sorted { a, b in
            if a.priority != b.priority { return a.priority > b.priority }
            if a.due != b.due { return (a.due ?? .distantFuture) < (b.due ?? .distantFuture) }
            return a.createdAt < b.createdAt
        }
    }
}

public extension Calendar {
    static func gregorian(_ zone: String) -> Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: zone) ?? .current
        return c
    }
    /// "2027-01-23"
    func dayKey(_ d: Date) -> String {
        let c = dateComponents([.year, .month, .day], from: d)
        return String(format: "%04d-%02d-%02d", c.year!, c.month!, c.day!)
    }
}

public extension PlanItem {
    /// Every occurrence that touches `interval`, with moves, skips and completions applied.
    func occurrences(in interval: DateInterval) -> [Occurrence] {
        let cal = Calendar.gregorian(timeZone)
        func make(_ original: Date) -> Occurrence? {
            let day = cal.dayKey(original)
            guard !skipped.contains(day) else { return nil }
            let s = moved[day] ?? original
            let o = Occurrence(itemID: id, day: day, title: title, category: category, priority: priority, start: s,
                               end: s.addingTimeInterval(Double(minutes) * 60), done: completed.contains(day))
            return o.start < interval.end && o.end > interval.start ? o : nil
        }
        guard let r = recurrence else { return make(start).map { [$0] } ?? [] }

        var out: [Occurrence] = []
        // An occurrence moved into the interval may belong to a day outside it.
        let days = Set(moved.filter { interval.start.addingTimeInterval(-86_400) <= $0.value && $0.value < interval.end }.keys)
        let first = cal.startOfDay(for: start)
        let time = cal.dateComponents([.hour, .minute, .second], from: start)
        var day = max(first, cal.startOfDay(for: interval.start.addingTimeInterval(-86_400)))
        let end = min(interval.end, r.until.map { $0.addingTimeInterval(1) } ?? .distantFuture)
        func at(_ d: Date) -> Date? {
            // A time skipped by daylight saving moves forward to the next real one.
            cal.date(bySettingHour: time.hour!, minute: time.minute!, second: time.second!, of: d, matchingPolicy: .nextTime)
        }
        while day < end {
            if matches(day, first: first, r, cal), let s = at(day), s >= start, s < end, let o = make(s) { out.append(o) }
            guard let next = cal.date(byAdding: .day, value: 1, to: day) else { break }
            day = next
        }
        for key in days where !out.contains(where: { $0.day == key }) {
            let p = key.split(separator: "-").compactMap { Int($0) }
            if p.count == 3, let d = cal.date(from: DateComponents(year: p[0], month: p[1], day: p[2])), matches(d, first: first, r, cal),
               let s = at(d), s >= start, r.until.map({ s <= $0 }) ?? true, let o = make(s) { out.append(o) }
        }
        return out.sorted { $0.start < $1.start }
    }

    private func matches(_ day: Date, first: Date, _ r: Recurrence, _ cal: Calendar) -> Bool {
        guard day >= first else { return false }
        switch r.frequency {
        case .daily: return cal.dateComponents([.day], from: first, to: day).day! % r.interval == 0
        case .weekly:
            let wanted = r.weekdays.isEmpty ? [cal.component(.weekday, from: start)] : r.weekdays
            guard wanted.contains(cal.component(.weekday, from: day)) else { return false }
            let w0 = cal.dateInterval(of: .weekOfYear, for: first)!.start, w1 = cal.dateInterval(of: .weekOfYear, for: day)!.start
            return cal.dateComponents([.weekOfYear], from: w0, to: w1).weekOfYear! % r.interval == 0
        case .monthly:
            let a = cal.dateComponents([.year, .month, .day], from: start), b = cal.dateComponents([.year, .month, .day], from: day)
            let months = (b.year! - a.year!) * 12 + b.month! - a.month!
            // The 31st falls on the last day of shorter months.
            return months % r.interval == 0 && b.day! == min(a.day!, cal.range(of: .day, in: .month, for: day)!.count)
        }
    }

    /// Moves one occurrence of a repeating item, or the whole item when it happens once.
    func moving(day: String, to date: Date) -> PlanItem {
        var c = self
        if recurrence == nil { c.start = date } else { c.moved[day] = date }
        return c
    }
}
