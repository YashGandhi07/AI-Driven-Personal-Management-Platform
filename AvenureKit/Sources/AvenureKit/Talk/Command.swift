import Foundation

/// Everything Talk can do. A model may only choose from this list; it can't add to it.
public enum Command: Equatable, Sendable {
    case addEvent(PlanItem)
    case addTask(TaskItem)
    case move(Occurrence, to: Date)
    case cancel(Occurrence)
    case completeTask(TaskItem)
    case startFocus(title: String, minutes: Int)
    case addExpense(Expense)
    case logRecipe(String, MealType)
    // Questions, answered from the person's own data
    case schedule(Date)
    case next
    case tasks
    case spending(Period, SpendCategory?)
    case focusTime(Period)
    case eatenToday
    case workouts(Period)
    case freeTime(Date, minutes: Int)

    public var changesSomething: Bool {
        switch self {
        case .addEvent, .addTask, .move, .cancel, .completeTask, .startFocus, .addExpense, .logRecipe: true
        default: false
        }
    }
}

public enum Reading: Equatable, Sendable {
    case command(Command)
    case ask(String)                      // something is missing
    case unsupported(String)              // understood, and not something Avenure does
    case chat                             // not a command: conversation
}

/// What Talk may look at for one request.
public struct Snapshot: Sendable {
    public var now: Date
    public var calendar: Calendar
    public var profile: Profile
    public var occurrences: [Occurrence]          // today and the next two weeks
    public var tasks: [TaskItem]
    public var expenses: [Expense]
    public var focus: [FocusSession]
    public var meals: [Meal]
    public var workouts: [WorkoutSession]
    public init(now: Date, calendar: Calendar, profile: Profile = Profile(), occurrences: [Occurrence] = [], tasks: [TaskItem] = [], expenses: [Expense] = [],
                focus: [FocusSession] = [], meals: [Meal] = [], workouts: [WorkoutSession] = []) {
        self.now = now; self.calendar = calendar; self.profile = profile; self.occurrences = occurrences; self.tasks = tasks; self.expenses = expenses
        self.focus = focus; self.meals = meals; self.workouts = workouts
    }
}

public enum Interpreter {
    public static func read(_ text: String, _ s: Snapshot) -> Reading {
        let raw = String(text.prefix(500)).replacing("’", with: "'").trimmingCharacters(in: .whitespacesAndNewlines)
        var t = raw.replacing(/(?i)^(?:hey |ok |okay )?avenure[,:]?\s+/, with: "")
        t = t.replacing(/(?i)^(?:please |can you |could you |would you |will you |i want you to |i want to |i'd like to |i would like to |i need to |let's |help me |just )+/, with: "")
        t = t.replacing(/(?i)[,\s]+(?:please|thanks|thank you)[.!?]*$/, with: "")
        // Other ways to ask for a reminder.
        if let m = t.firstMatch(of: /(?i)[,.]?\s+(?:and |so |please )?(?:remind me|set (?:a |the )?(?:reminder|event))$/) { t = "remind me about " + t[..<m.range.lowerBound] }
        t = t.replacing(/(?i)^(?:please )?(?:(?:be sure|remember|don't forget|you) to )?(?:remind me|be reminded|(?:send|give) me a (?:reminder|remainder)|a reminder|set (?:me )?(?:a |an |up a )?(?:reminder|remainder|notification)|(?:make|create|add) (?:an? )?(?:event )?reminder|remember(?: me)? to|tell me to|(?:let me know|notify me|notification) (?:of|about))\b/, with: "remind me")
        let l = t.lowercased()
        func starts(_ p: String) -> Bool { l.firstMatch(of: try! Regex("^(?:\(p))\\b")) != nil }
        func has(_ p: String) -> Bool { l.firstMatch(of: try! Regex("\\b(?:\(p))\\b")) != nil }

        // "Book coffee with Priya at 3" is a calendar entry. A table, a flight or a haircut is a booking with someone else.
        let bookable = starts("book me") && !has("tickets?|flights?|tables?|hotels?|taxi|cab|uber") || starts("book") && has("meeting|appointment|\\d{1,2}(?::\\d\\d)? ?(?:am|pm)|at \\d{1,2}(?::\\d\\d)?|noon") && !has("tables?|flights?|hotels?|rooms?|tickets?|uber|taxi|cab|seats?|trains?|restaurant|haircut|court")
        // Understood and refused, said plainly instead of guessed at. "Remind me to call Sam" is a task, not a call.
        let isNote = starts("remind|add|create|schedule|put|plan|set|make|new|i have|note|block|log|complete|finish|mark|move|cancel|reschedule") || bookable
        if !isNote {
            if starts("pay|transfer|send money|wire|e-?transfer") || has("send .*(?:\\$|dollars|money)") { return .unsupported("I can't move money. I can record the payment as an expense.") }
            if starts("buy|order|purchase|book") { return .unsupported("I can't buy or book things. I can add a task or an event for it.") }
            if starts("send|text|message|email|reply|call|phone|dial") { return .unsupported("I can't contact people for you. I can remind you to do it.") }
            if starts("post|tweet|share") { return .unsupported("I can't post or share anything for you.") }
            if starts("turn (?:on|off)|open|unlock|lock|play") { return .unsupported("I can't control other apps or devices.") }
            if starts("diagnose|prescribe") || has("what (?:dose|dosage)|should i (?:take|stop taking) .*(?:mg|pills?|medication|medicine)") { return .unsupported("I can't give medical advice. Please ask a doctor or pharmacist.") }
        }
        if has("delete (?:all|everything|my account)|erase (?:all|everything)") { return .unsupported("Deleting everything is done in Settings, under Security & privacy, where I can check it's you.") }

        if let q = question(l, t, s) { return q }

        // Spending: "spent 12.50 on lunch", "log $40 for groceries yesterday"
        if starts("i? ?(?:just )?(?:spent|paid|bought)|add (?:an? )?expense|log (?:an? )?(?:expense|purchase)|record (?:an? )?(?:expense|purchase)|expense") || (starts("add|log|record") && t.contains(/[$€£₹]\s*\d/)) {
            return expense(t, s)
        }
        if starts("i (?:got paid|earned|received)|add (?:an? )?income|log (?:an? )?income|record (?:an? )?income") { return expense(t, s, income: true) }

        // Food
        if starts("i (?:had|ate)|log|add") || starts("record"), let r = Recipe.all.first(where: { l.contains($0.name.lowercased()) }), !has("remind|schedule|calendar|event|plan") {
            let type = MealType.allCases.first { $0 != .other && l.contains($0.rawValue) } ?? MealType.suggested(for: s.now, calendar: s.calendar)
            return .command(.logRecipe(r.id, type))
        }

        // Focus
        if starts("start|begin") && has("focus|focusing|study|studying|session|timer|pomodoro|deep work|working on") || starts("focus|time to focus") {
            let w = When.read(t, now: s.now, calendar: s.calendar)
            let title = w.rest.replacing(/(?i)^(?:start|begin)\s+/, with: "").replacing(/(?i)^(?:an?|my|the)\s+/, with: "")
                .replacing(/(?i)^(?:focus(?:ing)?|timer|session|pomodoro)(?:\s+(?:session|timer))?\b/, with: "").replacing(/(?i)^\s*(?:on|for|to)\s+/, with: "")
            return .command(.startFocus(title: tidy(title, "Focus"), minutes: min(max(w.minutes ?? 25, 1), 240)))
        }

        // Moving and cancelling
        if starts("move|reschedule|push|shift|change|postpone|bring forward|delay") {
            let w = When.read(t, now: s.now, calendar: s.calendar)
            let name = w.rest.replacing(/(?i)^(?:move|reschedule|push|shift|change|postpone|bring forward|delay)\s+/, with: "").replacing(/(?i)(?:\s+(?:back|forward|earlier|later|up|by|to|until|for|time|on))+$/, with: "")
            guard let o = find(name, in: s, day: nil) else { return .ask(missing(name)) }
            if l.contains(/\bby\b/), let m = w.minutes {
                return .command(.move(o, to: o.start.addingTimeInterval(Double(l.contains(/\b(?:forward|earlier|up)\b/) ? -m : m) * 60)))
            }
            let c = s.calendar.dateComponents([.hour, .minute], from: o.start)
            guard w.minuteOfDay != nil || w.day != nil || w.exact != nil else { return .ask("What time should I move \(o.title) to?") }
            // "Move gym to 6" keeps its day; "move gym to Friday" keeps its time.
            var target = w; target.day = w.day ?? s.calendar.startOfDay(for: o.start); target.minuteOfDay = w.minuteOfDay ?? (c.hour! * 60 + c.minute!)
            guard let to = target.date(now: s.now, calendar: s.calendar) else { return .ask("What time should I move \(o.title) to?") }
            guard to > s.now else { return .ask("That time has already passed. What time should I use?") }
            return .command(.move(o, to: to))
        }
        if starts("cancel|delete|remove|skip|drop") {
            let w = When.read(t, now: s.now, calendar: s.calendar)
            let name = w.rest.replacing(/(?i)^(?:cancel|delete|remove|skip|drop)\s+/, with: "").replacing(/(?i)\s+(?:from|on|in|off) (?:my |the )?(?:calendar|schedule|day|plan)\b/, with: "")
            guard let o = find(name, in: s, day: w.day) else { return .ask(missing(name)) }
            return .command(.cancel(o))
        }
        if !starts("mark (?:my|the) calendar"), starts("complete|finish|mark|tick off|check off|i finished|i've finished|i did|done with") {
            let name = t.replacing(/(?i)^(?:complete|finish|mark|tick off|check off|i finished|i've finished|i did|done with)\s+/, with: "").replacing(/(?i)\s+(?:as )?(?:done|complete|completed|finished)$/, with: "")
            guard let task = best(name, s.tasks.filter { $0.completedAt == nil }, \.title) else { return .ask("I couldn't find an open task called “\(tidy(name, "that"))”.") }
            return .command(.completeTask(task))
        }

        // Tasks and reminders
        if starts("remind me|reminder|set (?:a )?reminder|add (?:an? )?(?:new )?(?:task|to-?do|reminder)|create (?:an? )?(?:new )?(?:task|to-?do|reminder)|new (?:task|to-?do)|note to self") || has("to my (?:to-?do|task)s?(?: list)?") {
            let w = When.read(t, now: s.now, calendar: s.calendar)
            var title = w.rest.replacing(/(?i)^(?:remind me|reminder|set (?:a )?reminder|(?:add|create|new)(?: an?)?(?: new)?(?: (?:task|to-?do|reminder))?|note to self)[:,]?\s*/, with: "")
            title = title.replacing(/(?i)\s*\b(?:to|on) my (?:to-?do|task)s?(?: list)?/, with: "").replacing(/(?i)^(?:(?:called|named|to|that|about|for|of)\s+)+(?:there is (?:an?\s+)?|i have (?:an?\s+)?)?/, with: "")
            guard !title.isEmpty else { return .ask("What should I remind you about?") }
            let due = due(w, s)
            return .command(.addTask(TaskItem(title: tidy(title, "Task"), due: due, priority: has("urgent|important|asap") ? .high : .normal, minutes: w.minutes, recurrence: due == nil ? nil : w.recurrence, createdAt: s.now)))
        }

        // Events
        let anEvent = has("events?|meet|meetings?|appointments?|therapist|doctor|prayer|birthday|anniversary|party|wedding|breakfast|lunch|dinner|brunch|class|lecture|interview|conference|ceremony|graduation|holiday|practice|calendar")
        if starts("add|create|schedule|put|book me|plan|set up|make|new|i have|block") || bookable || anEvent && starts("set|i need|an?|meet|go to|i'll be|i am|i'm|i've got|we have|we're|mark|there is|there's") {
            let w = When.read(t, now: s.now, calendar: s.calendar)
            var title = w.rest.replacing(/(?i)^(?:add|create|schedule|put|book me|book|plan|set up|make|new|i have|block)\s+/, with: "")
            title = title.replacing(/(?i)\s*\b(?:to|in|on|into) (?:my )?(?:calendar|schedule|day|plan)\b/, with: "").replacing(/(?i)^(?:set|i need|there is|there's|i've got|we have|mark)\s+/, with: "").replacing(/(?i)^my calendar\s+/, with: "").replacing(/(?i)^(?:(?:an?|my|the|new|event|entry|calendar|out|time|for|called|named|starting|that)\s+)+/, with: "").replacing(/(?i)\s+(?:at|on|for|from|to|in)$/, with: "")
            guard !title.isEmpty else { return .ask("What should I call it?") }
            guard var start = w.date(now: s.now, calendar: s.calendar) else {
                return .ask(w.day == nil ? "When should I add \(tidy(title, "it"))?" : "What time should \(tidy(title, "it")) start?")
            }
            if let r = w.recurrence, r.frequency == .weekly, w.day == nil, !r.weekdays.isEmpty {
                while !r.weekdays.contains(s.calendar.component(.weekday, from: start)) { start = s.calendar.date(byAdding: .day, value: 1, to: start)! }
            }
            let c = category(title)
            let item = PlanItem(title: tidy(title, "Event"), category: c, start: start, minutes: w.minutes ?? (c == .meal ? 45 : c == .workout ? s.profile.training.minutes : 60),
                                timeZone: s.calendar.timeZone.identifier, recurrence: w.recurrence, reminder: 10)
            guard let ok = try? item.validated() else { return .ask("How long should it be? It can be up to 24 hours.") }
            return .command(.addEvent(ok))
        }
        return .chat
    }

    private static func question(_ l: String, _ t: String, _ s: Snapshot) -> Reading? {
        func has(_ p: String) -> Bool { l.firstMatch(of: try! Regex("\\b(?:\(p))")) != nil }
        let period: Period = has("this year") ? .year : has("this month") ? .month : has("this week|week") ? .week : .today
        guard has("^(?:what|when|how|do i|am i|show|tell|list|is there|where|which|give|any|summari[sz]e|find)") || l.hasSuffix("?") else { return nil }
        let isMoney = has("spen[dt]|spending|expenses?|cost me")
        if isMoney, has("how much|what|show|summari|tell|list|give") {
            let c = SpendCategory.allCases.first { !$0.isIncome && $0 != .other && l.contains($0 == .food ? "food" : $0.rawValue) }
            return .command(.spending(period == .today && !has("today") ? .month : period, c))
        }
        if has("how (?:much|long)|show|what|summari"), has("focus|focused|deep work|studied") { return .command(.focusTime(period)) }
        if has("calories|protein|eaten|did i eat|nutrition") { return .command(.eatenToday) }
        if has("how many workouts|workouts? (?:have|did) i|did i (?:work ?out|train)") { return .command(.workouts(period == .today ? .week : period)) }
        if has("free time|when am i free|am i free|is there time|free slot|find (?:me )?(?:time|a time|a slot|\\d+)|fit in") {
            let w = When.read(t, now: s.now, calendar: s.calendar)
            return .command(.freeTime(w.day ?? s.calendar.startOfDay(for: s.now), minutes: w.minutes ?? 60))
        }
        if has("(?:what's|what is|whats) (?:next|up next|coming up)|next (?:event|meeting|up)|do next") { return .command(.next) }
        if has("tasks?|to-?dos?|reminders|need to do") { return .command(.tasks) }
        if has("schedule|calendar|agenda|plan(?:s|ned)?\\b|my day|on (?:today|tomorrow|for)|do i have|events?|meetings?|look like") {
            return .command(.schedule(When.read(t, now: s.now, calendar: s.calendar).day ?? s.calendar.startOfDay(for: s.now)))
        }
        return nil
    }

    private static func expense(_ t: String, _ s: Snapshot, income: Bool = false) -> Reading {
        guard let m = t.firstMatch(of: /(?:CA?\$|US\$|[$€£₹])?\s*(\d[\d,]*(?:\.\d{1,2})?)\s*(?:dollars|bucks|cad|usd)?/.ignoresCase()), let cents = parseCents(String(m.1)), cents > 0 else { return .ask(income ? "How much was it?" : "How much did you spend?") }
        var rest = t; rest.replaceSubrange(m.range, with: " ")
        var date = s.now
        if let y = rest.firstMatch(of: /(?i)\byesterday\b/) { date = s.calendar.date(byAdding: .day, value: -1, to: s.now)!; rest.removeSubrange(y.range) }
        rest = rest.replacing(/(?i)\b(?:today|just now|this (?:morning|afternoon|evening))\b/, with: "")
        rest = rest.trimmingCharacters(in: .whitespaces).replacing(/(?i)^(?:i )?(?:just )?(?:spent|paid|bought|got paid|earned|received|(?:add|log|record)(?: an?)?(?: (?:expense|purchase|income))?|expense)\b/, with: "")
        rest = rest.replacing(/(?i)^\s*(?:(?:of|on|for|at|to|from|in|an?|the|as)\s+)+/, with: "").replacing(/(?i)\s+(?:for|on|at|of|to|from)\s*[.!]*$/, with: "")
        let title = tidy(rest, income ? "Income" : "Expense")
        guard let e = try? Expense(title: title, cents: cents, currency: s.profile.currency, category: income ? .salary : spend(title), date: date).validated() else { return .ask("I couldn't read that amount. How much was it?") }
        return .command(.addExpense(e))
    }

    /// A day without a time means 9:00; if that has passed today, the reminder has no time rather than one in the past.
    private static func due(_ w: When, _ s: Snapshot) -> Date? {
        let d = w.date(now: s.now, calendar: s.calendar, default: w.day == nil ? nil : 9)
        return w.minuteOfDay == nil && w.exact == nil && d.map { $0 <= s.now } == true ? nil : d
    }

    static func tidy(_ s: String, _ fallback: String) -> String {
        let c = s.split(whereSeparator: \.isWhitespace).joined(separator: " ").trimmingCharacters(in: CharacterSet(charactersIn: " ,.?!:;\"“”"))
        return c.isEmpty ? fallback : c.prefix(1).uppercased() + c.dropFirst().prefix(118)
    }
    private static func missing(_ name: String) -> String { "I couldn't find “\(tidy(name, "that"))” in the next two weeks. Which one do you mean?" }

    private static let categories: [(Category, String)] = [
        (.workout, "gym|workout|work out|training|train|run|yoga|swim|lift|exercise|pilates|hike"), (.meal, "breakfast|lunch|dinner|brunch|meal|cook|coffee"),
        (.sleep, "sleep|bed|bedtime|wind down|nap"), (.study, "study|studying|class|lecture|exam|homework|revision|assignment|tutorial"),
        (.meeting, "meeting|sync|call|interview|appointment|standup|1:1|dentist|doctor"), (.focus, "focus|deep work|writing|prep"), (.work, "work|shift|project"),
        (.personal, "family|friend|birthday|date|laundry|clean|read|reading|walk")]
    public static func category(_ title: String) -> Category {
        let l = title.lowercased()
        return categories.first { l.firstMatch(of: try! Regex("\\b(?:\($0.1))\\b")) != nil }?.0 ?? .other
    }
    private static let spends: [(SpendCategory, String)] = [
        (.groceries, "grocer\\w*|whole foods|loblaws|no frills|costco|metro|supermarket"), (.food, "coffee|lunch|dinner|breakfast|restaurant|pizza|snacks?|food|drinks?|tim hortons|starbucks|takeout|burger|sushi"),
        (.transport, "uber|lyft|taxi|bus|train|gas|fuel|parking|transit|presto|subway"), (.housing, "rent|mortgage"), (.bills, "phone|internet|electricity|hydro|water|bill|insurance|subscription|netflix|spotify"),
        (.health, "pharmacy|doctor|dentist|gym|medicine"), (.education, "books?|textbooks?|tuition|course"), (.fun, "movies?|concert|games?|tickets?|cinema"), (.shopping, "clothes|shoes|amazon|jacket|shirt"), (.travel, "flight|hotel|airbnb|trip")]
    public static func spend(_ title: String) -> SpendCategory {
        let l = title.lowercased()
        return spends.first { l.firstMatch(of: try! Regex("\\b(?:\($0.1))\\b")) != nil }?.0 ?? .other
    }

    public enum Intent: String, Sendable, CaseIterable { case addEvent, addReminder, move, cancel, startFocus, recordSpending }
    /// A language model may say what kind of request it was and what it was about. Days, times, lengths and amounts
    /// are read from the person's own words here, never from the model. nil if the two don't fit together.
    public static func build(_ intent: Intent, about title: String, said: String, _ s: Snapshot) -> Reading? {
        let l = said.lowercased()
        guard l.firstMatch(of: /\b(?:all|every(?:thing)?|both) (?:of )?(?:my |the )?(?:events?|plans?|tasks?|meetings?)|\beverything\b/) == nil else { return .unsupported("I change one thing at a time. Which one do you mean?") }
        // Asking about something is not asking for it to be added.
        if intent == .addEvent || intent == .addReminder, l.firstMatch(of: /^(?:(?:hey |ok )?avenure[,:]? )?(?:what|when|where|who|why|how|which|is|are|was|were|have you|has|did|does|do (?:i|we|you))\b/) != nil { return nil }
        let known = words(l), name = title.split(separator: " ").map(String.init)
        // At least one word of the name must have been said.
        guard name.contains(where: { !words($0).isDisjoint(with: known) }) else { return nil }
        let w = When.read(said, now: s.now, calendar: s.calendar)
        func item() -> Occurrence? { find(title, in: s, day: intent == .cancel ? w.day : nil) }
        switch intent {
        case .addEvent, .addReminder:
            let c = category(title)
            if intent == .addReminder {
                return .command(.addTask(TaskItem(title: tidy(title, "Task"), due: due(w, s), minutes: w.minutes, createdAt: s.now)))
            }
            guard let start = w.date(now: s.now, calendar: s.calendar) else { return .ask("When should I add \(tidy(title, "it"))?") }
            return (try? PlanItem(title: tidy(title, "Event"), category: c, start: start, minutes: w.minutes ?? (c == .meal ? 45 : 60), timeZone: s.calendar.timeZone.identifier, recurrence: w.recurrence, reminder: 10).validated()).map { .command(.addEvent($0)) }
        case .move:
            guard let o = item(), w.minuteOfDay != nil || w.day != nil || w.exact != nil else { return nil }
            let c = s.calendar.dateComponents([.hour, .minute], from: o.start)
            var target = w; target.day = w.day ?? s.calendar.startOfDay(for: o.start); target.minuteOfDay = w.minuteOfDay ?? (c.hour! * 60 + c.minute!)
            return target.date(now: s.now, calendar: s.calendar).flatMap { $0 > s.now ? .command(.move(o, to: $0)) : nil }
        case .cancel: return item().map { .command(.cancel($0)) }
        case .startFocus: return .command(.startFocus(title: tidy(title, "Focus"), minutes: min(max(w.minutes ?? 25, 1), 240)))
        case .recordSpending:
            guard case .command(.addExpense(var e)) = expense(said, s) else { return nil }
            e.title = tidy(title, "Expense"); e.category = spend(e.title)
            return .command(.addExpense(e))
        }
    }

    private static func words(_ s: String) -> Set<String> { Set(s.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init)).subtracting(["my", "the", "a", "an", "to", "event", "session", "at", "on", "with", "task", "i", "have", "scheduled", "for", "of", "next"]) }
    static func best<T>(_ name: String, _ list: [T], _ title: (T) -> String) -> T? {
        let w = words(name)
        guard !w.isEmpty else { return nil }
        // Every word said must be there; the closest title wins.
        return list.filter { w.isSubset(of: words(title($0))) }.min { words(title($0)).count < words(title($1)).count }
    }
    static func find(_ name: String, in s: Snapshot, day: Date?) -> Occurrence? {
        let ahead = s.occurrences.filter { !$0.done && $0.end > s.now && $0.itemID != nil && (day == nil || s.calendar.isDate($0.start, inSameDayAs: day!)) }.sorted { $0.start < $1.start }
        if let o = best(name, ahead, \.title) { return o }
        // A general word finds the next item of its kind ("my workout" finds "Upper body"). A specific one never does:
        // "cancel yoga" must not offer to cancel the gym.
        let general: [String: Category] = ["workout": .workout, "gym": .workout, "training": .workout, "exercise": .workout, "meeting": .meeting, "meal": .meal, "focus": .focus, "study": .study, "studying": .study]
        let w = words(name)
        guard w.count == 1, let c = general[w.first!] else { return nil }
        return ahead.first { $0.category == c }
    }
}
