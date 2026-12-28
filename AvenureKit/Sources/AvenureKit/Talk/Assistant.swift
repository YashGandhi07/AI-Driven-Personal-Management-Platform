import Foundation

public struct ChatMessage: Codable, Equatable, Sendable, Identifiable {
    public enum Role: String, Codable, Sendable { case person, avenure }
    public var id = UUID()
    public var role: Role
    public var text: String
    public var at: Date
    public init(_ role: Role, _ text: String, at: Date = .now) { self.role = role; self.text = text; self.at = at }
}

/// A change waiting for a yes.
public struct Proposal: Equatable, Sendable {
    public var question: String
    public var command: Command
}

public struct Reply: Equatable, Sendable {
    public var text: String
    public var proposal: Proposal?
    public var decision: Decision?
    public init(text: String, proposal: Proposal? = nil, decision: Decision? = nil) { self.text = text; self.proposal = proposal; self.decision = decision }
    public enum Decision: Equatable, Sendable { case confirmed(Command), declined }
}

/// Turns a reading into words. Facts come from the person's records by code; no model writes a number here.
public enum Assistant {
    /// nil: not a command, so it may go to the conversation model.
    public static func reply(to text: String, pending: Proposal?, _ s: Snapshot) -> Reply? {
        let l = text.lowercased().trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters)).replacing("’", with: "'")
        if let pending {
            if l.wholeMatch(of: /(?:yes|yeah|yep|yup|sure|ok|okay|do it|go ahead|confirm|sounds good|yes please|correct|perfect|please do|apply)(?: (?:do it|please|thanks|that's right|go ahead))?/) != nil {
                return Reply(text: done(pending.command, s), decision: .confirmed(pending.command))
            }
            if l.wholeMatch(of: /(?:no|nope|nah|cancel|don't|stop|never ?mind|keep original|leave it|forget it)(?: (?:thanks|thank you|that|don't))?/) != nil {
                return Reply(text: "Okay, nothing changed.", decision: .declined)
            }
            // "make it 7" adjusts what was just proposed.
            if l.contains(/^(?:make it|actually|how about|what about|no,? |at |try )/), let c = adjusted(pending.command, text, s) { return propose(c, s) }
        }
        return reply(Interpreter.read(text, s), s)
    }
    public static func reply(_ r: Reading, _ s: Snapshot) -> Reply? {
        switch r {
        case .chat: return nil
        case .ask(let q): return Reply(text: q)
        case .unsupported(let why): return Reply(text: why)
        case .command(let c): return c.changesSomething ? propose(c, s) : Reply(text: answer(c, s))
        }
    }

    static func adjusted(_ c: Command, _ text: String, _ s: Snapshot) -> Command? {
        let w = When.read(text.replacing(/(?i)^(?:no,? )?(?:make it|actually|how about|what about|try)\s+(?=\d)/, with: "at "), now: s.now, calendar: s.calendar)
        func moved(_ d: Date) -> Date? {
            var t = w; let k = s.calendar.dateComponents([.hour, .minute], from: d)
            guard w.minuteOfDay != nil || w.day != nil || w.exact != nil else { return nil }
            t.day = w.day ?? s.calendar.startOfDay(for: d); t.minuteOfDay = w.minuteOfDay ?? (k.hour! * 60 + k.minute!)
            return t.date(now: s.now, calendar: s.calendar).flatMap { $0 > s.now ? $0 : nil }
        }
        switch c {
        case .addEvent(var i):
            if let m = w.minutes { i.minutes = m }
            if let d = moved(i.start) { i.start = d } else if w.minutes == nil { return nil }
            return (try? i.validated()).map(Command.addEvent)
        case .addTask(var t): guard let d = moved(t.due ?? s.now) else { return nil }; t.due = d; return .addTask(t)
        case .move(let o, let to): return moved(to).map { .move(o, to: $0) }
        case .startFocus(let title, _): return w.minutes.map { .startFocus(title: title, minutes: min(max($0, 1), 240)) }
        default: return nil
        }
    }

    public static func propose(_ c: Command, _ s: Snapshot) -> Reply {
        let q: String
        var note = ""
        switch c {
        case .addEvent(let i):
            q = "Add \(i.title) \(when(i.start, s)) for \(length(i.minutes))\(i.recurrence.map { ", " + $0.label.lowercased() } ?? "")?"
            note = clash(i.start, i.minutes, except: nil, s)
        case .addTask(let t): q = t.due.map { "Remind you to \(lower(t.title)) \(when($0, s))\(t.recurrence.map { ", " + $0.label.lowercased() } ?? "")?" } ?? "Add “\(t.title)” to your tasks?"
        case .move(let o, let to):
            q = s.calendar.isDate(o.start, inSameDayAs: to) ? "Move \(o.title) to \(time(to, s))?" : "Move \(o.title) to \(when(to, s))?"
            note = clash(to, o.minutes, except: o.id, s)
        case .cancel(let o): q = "Cancel \(o.title) \(when(o.start, s))?"
        case .completeTask(let t): q = "Mark “\(t.title)” as done?"
        case .startFocus(let title, let m): q = "Start \(length(m)) of focus on \(title)?"
        case .addExpense(let e): q = "Record \(money(e.cents, e.currency)) \(e.isIncome ? "income from" : "for") \(e.title) under \(e.category.label)?"
        case .logRecipe(let r, let type): q = "Log \(Recipe.named(r)?.name ?? r) as \(type.label.lowercased())?"
        default: return Reply(text: answer(c, s))
        }
        return Reply(text: note.isEmpty ? q : q + " " + note, proposal: Proposal(question: q, command: c))
    }

    private static func clash(_ start: Date, _ minutes: Int, except: String?, _ s: Snapshot) -> String {
        let end = start.addingTimeInterval(Double(minutes) * 60)
        guard let o = s.occurrences.first(where: { $0.id != except && !$0.done && $0.start < end && $0.end > start }) else { return "" }
        return "It overlaps \(o.title) at \(time(o.start, s))."
    }

    static func done(_ c: Command, _ s: Snapshot) -> String {
        switch c {
        case .addEvent(let i): "Added. \(i.title) is \(when(i.start, s))."
        case .addTask: "Added to your tasks."
        case .move(let o, let to): "Done. \(o.title) is now \(when(to, s))."
        case .cancel(let o): "\(o.title) is cancelled."
        case .completeTask: "Marked as done."
        case .startFocus: "Starting now."
        case .addExpense: "Recorded."
        case .logRecipe: "Logged. You can correct the amounts in Nutrition."
        default: "Done."
        }
    }

    static func answer(_ c: Command, _ s: Snapshot) -> String {
        switch c {
        case .schedule(let day):
            let list = s.occurrences.filter { s.calendar.isDate($0.start, inSameDayAs: day) }.sorted { $0.start < $1.start }
            let name = dayName(day, s)
            guard !list.isEmpty else { return "Nothing is planned \(name)." }
            let shown = list.prefix(6).map { "\($0.title) at \(time($0.start, s))" }
            return "\(name.prefix(1).uppercased() + name.dropFirst()): " + shown.formatted(.list(type: .and).locale(Locale(identifier: "en_CA"))) + (list.count > 6 ? ", and \(list.count - 6) more." : ".")
        case .next:
            guard let o = Planner.next(s.occurrences, now: s.now) else { return "Nothing else is planned." }
            return o.start <= s.now ? "\(o.title) is on now, until \(time(o.end, s))." : "Next is \(o.title) \(when(o.start, s))."
        case .tasks:
            let open = TaskItem.ordered(s.tasks.filter { $0.completedAt == nil })
            guard !open.isEmpty else { return "You have no open tasks." }
            return "You have \(open.count) open task\(open.count == 1 ? "" : "s"): " + open.prefix(4).map(\.title).formatted(.list(type: .and).locale(Locale(identifier: "en_CA"))) + (open.count > 4 ? ", and more." : ".")
        case .spending(let p, let cat):
            let cents = Spending.total(s.expenses, in: p.interval(s.now, s.calendar), currency: s.profile.currency, category: cat)
            return "You recorded \(money(cents, s.profile.currency)) of spending\(cat.map { " on " + $0.label.lowercased() } ?? "") \(p == .today ? "today" : "this " + p.rawValue)."
        case .focusTime(let p): return "You focused for \(hoursAndMinutes(FocusStats.total(s.focus, period: p, now: s.now, calendar: s.calendar))) \(p == .today ? "today" : "this " + p.rawValue)."
        case .eatenToday:
            guard let d = NutritionHistory.days(s.meals, ending: s.now, count: 1, calendar: s.calendar).first, d.mealCount > 0 else { return "You haven't logged any food today." }
            func part(_ n: Nutrient) -> String { d.totals.amounts[n].map { "\(d.totals.isLowerBound(n) ? "at least " : "")\(Int($0.rounded())) \(n.unit)" } ?? "unknown" }
            return "Today you logged \(part(.energy)) with \(part(.protein)) of protein\(d.hasEstimates ? ". That includes estimates" : "")."
        case .workouts(let p):
            let n = Int(WorkoutStats.bars(s.workouts, period: p, now: s.now, calendar: s.calendar).reduce(0) { $0 + $1.value })
            return "You logged \(n) workout\(n == 1 ? "" : "s") \(p == .today ? "today" : "this " + p.rawValue)."
        case .freeTime(let day, let minutes):
            let start = s.calendar.startOfDay(for: day)
            let from = max(s.now, start.addingTimeInterval(Double(s.profile.wake) * 60))
            let until = start.addingTimeInterval(Double(s.profile.bed > s.profile.wake ? s.profile.bed : 1440) * 60)
            guard let slot = Planner.freeSlot(minutes: minutes, from: from, until: until, busy: s.occurrences) else { return "There isn't \(length(minutes)) free \(dayName(day, s))." }
            return "You have \(length(minutes)) free \(dayName(day, s)) at \(time(slot, s))."
        default: return ""
        }
    }

    // Words
    static func time(_ d: Date, _ s: Snapshot) -> String {
        let c = s.calendar.dateComponents([.hour, .minute], from: d), h = c.hour! % 12 == 0 ? 12 : c.hour! % 12
        return (c.minute! == 0 ? "\(h)" : String(format: "%d:%02d", h, c.minute!)) + (c.hour! < 12 ? " AM" : " PM")
    }
    static func dayName(_ d: Date, _ s: Snapshot) -> String {
        let n = s.calendar.dateComponents([.day], from: s.calendar.startOfDay(for: s.now), to: s.calendar.startOfDay(for: d)).day!
        if n == 0 { return "today" }; if n == 1 { return "tomorrow" }; if n == -1 { return "yesterday" }
        if (2..<7).contains(n) { return "on " + When.weekdays[s.calendar.component(.weekday, from: d) - 1].capitalized }
        return "on \(When.months[s.calendar.component(.month, from: d) - 1].capitalized) \(s.calendar.component(.day, from: d))"
    }
    static func when(_ d: Date, _ s: Snapshot) -> String { "\(dayName(d, s)) at \(time(d, s))" }
    static func length(_ m: Int) -> String { m % 60 == 0 ? (m == 60 ? "1 hour" : "\(m / 60) hours") : m > 60 ? "\(m / 60) h \(m % 60) min" : "\(m) minute\(m == 1 ? "" : "s")" }
    private static func lower(_ s: String) -> String { s.dropFirst().first?.isUppercase == true ? s : s.prefix(1).lowercased() + s.dropFirst() }
}
