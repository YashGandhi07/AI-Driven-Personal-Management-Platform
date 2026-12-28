import Foundation

/// The person's own answers from onboarding. One record with a fixed id, so devices merge it field by field.
public struct Profile: Record {
    public static let kind = "profile"
    public static let fixedID = UUID(stable: "profile")
    public var id = Profile.fixedID
    public var name = ""
    public var country = Locale.current.region?.identifier ?? "CA"
    public var language = Locale.current.language.languageCode?.identifier ?? "en"
    public var timeZone = TimeZone.current.identifier
    public var metric = Locale.current.measurementSystem == .metric
    public var currency = Locale.current.currency?.identifier ?? "CAD"
    public var goals: Set<Goal> = []
    public var roles: Set<Role> = []
    public var wake = 7 * 60 + 30, bed = 23 * 60                 // minutes after midnight
    public var workFrom: Int?, workUntil: Int?                   // nil = varies
    public var study: DayPart = .morning
    public var keepFree: Set<Int> = [1]                          // weekdays, 1 = Sunday
    public var training = Training()
    public var food = FoodPreferences()
    public var savedRecipes: Set<String> = []
    public var nutritionGoals = NutritionGoals()
    public var holder = "graphite"                               // cardholder design
    public var onboarded = false
    public init() {}

    public enum Goal: String, Codable, Sendable, CaseIterable, Identifiable {
        case focus, career, strength, nutrition, sleep, spending, reading, mindfulness, family
        public var id: String { rawValue }
        public var label: String { rawValue.capitalized }
        public static let main: [Goal] = [.focus, .career, .strength, .nutrition, .sleep, .spending]
    }
    public enum Role: String, Codable, Sendable, CaseIterable, Identifiable { case student, employed, other; public var id: String { rawValue }; public var label: String { rawValue.capitalized } }
    public enum DayPart: String, Codable, Sendable, CaseIterable, Identifiable {
        case morning, afternoon, evening
        public var id: String { rawValue }
        public var label: String { rawValue.capitalized }
        public var hour: Int { self == .morning ? 9 : self == .afternoon ? 14 : 19 }
    }
}

public enum FirstDay {
    /// A suggested first day built only from the answers: something for each chosen goal, inside waking hours, never
    /// overlapping, and nothing but bedtime on a day kept free.
    public static func plan(_ p: Profile, day: Date, calendar: Calendar = .current) -> [PlanItem] {
        let start = calendar.startOfDay(for: day)
        func time(_ minutes: Int) -> Date { calendar.date(bySettingHour: minutes / 60 % 24, minute: minutes % 60, second: 0, of: start)! }
        func make(_ title: String, _ c: Category, _ at: Int, _ m: Int, link: String? = nil) -> PlanItem {
            PlanItem(title: title, category: c, start: time(at), minutes: m, timeZone: calendar.timeZone.identifier, reminder: 10, link: link)
        }
        var wanted: [PlanItem] = []
        let weekday = calendar.component(.weekday, from: day)
        if !p.keepFree.contains(weekday) {
            if p.goals.contains(.focus) || p.goals.contains(.career) || p.roles.contains(.student) {
                wanted.append(make(p.roles.contains(.student) ? "Study session" : "\(p.study.label) focus", p.roles.contains(.student) ? .study : .focus, p.study.hour * 60, 60))
            }
            if p.goals.contains(.nutrition), let r = Recipe.suggested(p.food, meal: .lunch).first { wanted.append(make(r.name, .meal, 12 * 60 + 30, 45, link: "recipe:" + r.id)) }
            if p.goals.contains(.strength), p.training.days.contains(weekday) || p.training.days.isEmpty { wanted.append(make("Strength training", .workout, 18 * 60 + 15, p.training.minutes, link: "workout")) }
            if p.goals.contains(.reading) { wanted.append(make("Reading", .personal, 20 * 60, 30)) }
        }
        if p.goals.contains(.sleep) { wanted.append(make("Wind down", .sleep, (p.bed + 1440 - 30) % 1440, 30)) }

        var out: [PlanItem] = []
        let wake = time(p.wake), bed = p.bed > p.wake ? time(p.bed) : time(p.bed).addingTimeInterval(86_400)
        for var i in wanted {
            let busy = out.flatMap { $0.occurrences(in: DateInterval(start: start, duration: 2 * 86_400)) }
            if i.category != .sleep {
                // Work hours, when they are fixed, are for work.
                var from = max(i.start, wake)
                if let a = p.workFrom, let b = p.workUntil, a < b, i.category != .meal, from < time(b), from.addingTimeInterval(Double(i.minutes) * 60) > time(a) { from = time(b) }
                guard let s = Planner.freeSlot(minutes: i.minutes, from: from, until: bed, busy: busy) else { continue }
                i.start = s
            }
            out.append(i)
        }
        return out.sorted { $0.start < $1.start }
    }
}

/// A line in the notification centre inside the app.
public struct Notice: Record {
    public static let kind = "notice"
    public var id: UUID
    public var title: String
    public var body: String
    public var at: Date
    public var read = false
    public init(key: String, title: String, body: String, at: Date) { id = UUID(stable: "notice|" + key); self.title = title; self.body = body; self.at = at }

    /// Things that were planned today or yesterday, are over, and were never marked done.
    public static func missed(_ list: [Occurrence], existing: Set<UUID>, now: Date, calendar: Calendar = .current) -> [Notice] {
        var style = Date.FormatStyle(date: .omitted, time: .shortened); style.timeZone = calendar.timeZone
        return list.filter { $0.itemID != nil && !$0.done && $0.end <= now && $0.end > now.addingTimeInterval(-86_400) }.compactMap { o in
            let n = Notice(key: "missed|" + o.id, title: "Missed reminder", body: "\(o.title) at \(o.start.formatted(style))", at: o.end)
            return existing.contains(n.id) ? nil : n
        }
    }
}
