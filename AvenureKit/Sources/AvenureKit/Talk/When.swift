import Foundation

/// Reads dates, times and lengths out of a sentence and returns what is left. Deterministic: the same words at the
/// same moment always mean the same thing.
public struct When: Equatable, Sendable {
    public var day: Date?                 // start of the day, if one was named
    public var minuteOfDay: Int?
    public var exact: Date?               // "in 20 minutes"
    public var minutes: Int?              // "for 45 minutes"
    public var recurrence: Recurrence?
    public var rest: String

    static let numbers: [String: Double] = ["a": 1, "an": 1, "one": 1, "two": 2, "three": 3, "four": 4, "five": 5, "six": 6, "seven": 7, "eight": 8, "nine": 9, "ten": 10,
                                            "eleven": 11, "twelve": 12, "fifteen": 15, "twenty": 20, "thirty": 30, "forty": 40, "forty-five": 45, "fifty": 50, "sixty": 60, "ninety": 90, "half": 0.5]
    static func number(_ s: Substring) -> Double? { Double(s) ?? numbers[s.lowercased()] }
    static let weekdays = ["sunday", "monday", "tuesday", "wednesday", "thursday", "friday", "saturday"]
    static let months = ["january", "february", "march", "april", "may", "june", "july", "august", "september", "october", "november", "december"]

    private static let small = ["one", "two", "three", "four", "five", "six", "seven", "eight", "nine", "ten", "eleven", "twelve", "thirteen", "fourteen", "fifteen", "sixteen", "seventeen", "eighteen", "nineteen"]
    private static let ordinals = ["first", "second", "third", "fourth", "fifth", "sixth", "seventh", "eighth", "ninth", "tenth", "eleventh", "twelfth", "thirteenth", "fourteenth", "fifteenth", "sixteenth", "seventeenth", "eighteenth", "nineteenth"]
    /// "twenty first" and "twenty one" are 21.
    private static func count(_ s: Substring) -> Int? {
        if let n = Int(s) { return n }
        return s.lowercased().split(whereSeparator: { $0 == " " || $0 == "-" }).reduce(Int?(0)) { sum, word in
            let w = String(word), tens = ["twenty": 20, "thirty": 30, "forty": 40, "fifty": 50, "twentieth": 20, "thirtieth": 30][w]
            guard let sum, let n = tens ?? small.firstIndex(of: w).map({ $0 + 1 }) ?? ordinals.firstIndex(of: w).map({ $0 + 1 }) ?? (w == "oh" ? 0 : nil) else { return nil }
            return sum + n
        }
    }
    /// Spelled-out dates and times as digits, only where a date or a time is meant: "at ten thirty", "five p. m.", "the twenty first of May",
    /// "6th March". "The first meeting" and "two coffees" stay as they are.
    static func digits(_ text: String) -> String {
        func rx(_ s: String) -> Regex<AnyRegexOutput> { try! Regex(s).ignoresCase() }
        func part(_ m: Regex<AnyRegexOutput>.Match, _ i: Int) -> Substring? { m.output[i].substring }
        let month = "(" + months.joined(separator: "|") + ")", hour = "(" + small.prefix(12).joined(separator: "|") + ")"
        let minute = "((?:twenty|thirty|forty|fifty)(?:[ -](?:" + small.prefix(9).joined(separator: "|") + "))?|oh (?:" + small.prefix(9).joined(separator: "|") + ")|" + small.suffix(10).joined(separator: "|") + ")"
        let day = "((?:twenty|thirty)[ -](?:" + (small.prefix(9) + ordinals.prefix(9)).joined(separator: "|") + ")|" + (small + ordinals).joined(separator: "|") + "|twentieth|thirtieth|twenty|thirty)"
        var t = text.replacing(rx("\\b([ap])\\. ?m\\b\\.?")) { m in part(m, 1)!.lowercased() + "m" }
        t = t.replacing(rx("\\btwelve (noon|midnight)\\b")) { m in String(part(m, 1)!) }
        t = t.replacing(rx("\\b" + hour + "(?: " + minute + ")? ?(am|pm|o'?clock)\\b")) { m in
            "\(count(part(m, 1)!)!)" + (part(m, 2).flatMap(count).map { String(format: ":%02d", $0) } ?? "") + (part(m, 3)!.lowercased().hasPrefix("o") ? " o'clock" : " " + part(m, 3)!)
        }
        t = t.replacing(rx("\\b(at|by) " + hour + " " + minute + "\\b(?! ?(?:minutes?|mins?|hours?))")) { m in "\(part(m, 1)!) \(count(part(m, 2)!)!)" + String(format: ":%02d", count(part(m, 3)!) ?? 0) }
        t = t.replacing(rx("\\b(?:at |by )?(\\d{1,2}) o'?clock\\b")) { m in "at \(part(m, 1)!)" }
        t = t.replacing(rx("\\b(?:the )?(?:" + day + "|(\\d{1,2})(?:st|nd|rd|th)?)(?: of)? " + month + "\\b(?! \\d)")) { m in
            (part(m, 1).flatMap(count) ?? part(m, 2).flatMap { Int($0) }).map { "\(part(m, 3)!) \($0)" } ?? String(part(m, 0)!)
        }
        t = t.replacing(rx("\\b" + month + " (?:the )?" + day + "\\b")) { m in part(m, 2).flatMap(count).map { "\(part(m, 1)!) \($0)" } ?? String(part(m, 0)!) }
        t = t.replacing(rx("\\bthe ((?:twenty|thirty)[ -](?:" + ordinals.prefix(9).joined(separator: "|") + ")|" + ordinals.joined(separator: "|") + "|twentieth|thirtieth)(?=\\s*$|[,.]| at | from | in my | for )")) { m in count(part(m, 1)!).map { "the \($0)th" } ?? String(part(m, 0)!) }
        return t
    }

    public static func read(_ text: String, now: Date, calendar cal: Calendar) -> When {
        var w = When(rest: " " + text + " ")
        let today = cal.startOfDay(for: now)
        func add(_ days: Int) -> Date { cal.date(byAdding: .day, value: days, to: today)! }
        /// The first match is handled and cut out of the sentence.
        func take<O>(_ r: Regex<O>, _ use: (Regex<O>.Match) -> Bool) {
            if let m = w.rest.firstMatch(of: r.ignoresCase()), use(m) { w.rest.replaceSubrange(m.range, with: " ") }
        }
        let num = "(\\d+(?:\\.\\d+)?|an?|one|two|three|four|five|six|seven|eight|nine|ten|eleven|twelve|fifteen|twenty|thirty|forty-five|forty|fifty|sixty|ninety|half)"
        func rx(_ s: String) -> Regex<AnyRegexOutput> { try! Regex(s) }
        func group(_ m: Regex<AnyRegexOutput>.Match, _ i: Int) -> Substring? { i < m.output.count ? m.output[i].substring : nil }

        w.rest = digits(w.rest)
        // "on Fri", "Mon at 5": short names count only where a day is meant, so "sun cream" and "sat exam" stay as they are.
        func whole(_ short: Substring) -> String { weekdays.first { $0.hasPrefix(short.lowercased().prefix(3)) }! }
        let short = "(mon|tues?|weds?|thu(?:rs?)?|fri|sat|sun)\\b\\.?"
        for shape in ["\\b(on |by |next |this |every |to |until )\(short)", "(\\b)\(short)(?= (?:at |morning|afternoon|evening|night|\\d))", "(day(?:,? and |, ))\(short)"] {
            w.rest.replace(rx(shape).ignoresCase()) { m in String(group(m, 1) ?? "") + whole(group(m, 2)!) }
        }

        // Repeats
        take(rx("\\bevery ?day\\b|\\bdaily\\b")) { _ in w.recurrence = Recurrence(.daily); return true }
        take(rx("\\b(?:every )?weekdays?\\b")) { _ in w.recurrence = Recurrence(.weekly, weekdays: [2, 3, 4, 5, 6]); return true }
        take(rx("\\bevery ((?:(?:sun|mon|tues|wednes|thurs|fri|satur)day(?:,? and |, | )?)+)")) { m in
            let days = Set(weekdays.enumerated().filter { group(m, 1)!.lowercased().contains($0.element) }.map { $0.offset + 1 })
            w.recurrence = Recurrence(.weekly, weekdays: days)
            w.day = (0..<7).map(add).first { days.contains(cal.component(.weekday, from: $0)) }
            return true
        }
        take(rx("\\bevery week\\b|\\bweekly\\b")) { _ in w.recurrence = Recurrence(.weekly); return true }
        take(rx("\\bevery month\\b|\\bmonthly\\b")) { _ in w.recurrence = Recurrence(.monthly); return true }

        // "in 20 minutes" before "for 20 minutes"
        take(rx("\\bin (?:half an hour|\(num)(?: and a (half))? ?(minutes?|mins?|hours?|hrs?|days?|weeks?)(?: and a (half))?)\\b")) { m in
            guard let unit = group(m, 3)?.lowercased() else { w.exact = now.addingTimeInterval(1800); return true }
            guard let n = number(group(m, 1)!).map({ $0 + (group(m, 2) == nil && group(m, 4) == nil ? 0 : 0.5) }) else { return false }
            if unit.hasPrefix("m") { w.exact = now.addingTimeInterval(n * 60) } else if unit.hasPrefix("h") { w.exact = now.addingTimeInterval(n * 3600) }
            else { w.day = add(Int(n) * (unit.hasPrefix("w") ? 7 : 1)) }
            return true
        }
        // Lengths: "for 45 minutes", "a 45 minute", "for an hour and a half", "2h"
        take(rx("\\b(?:for |a |an )?(?:about )?half an hour\\b")) { _ in w.minutes = 30; return true }
        take(rx("\\b(?:for )?(?:a )?\(num)(?: and a (half))?[ -]?(hours?|hrs?|h)\\b(?: and a (half)| (?:and )?(\\d+) ?(?:minutes?|mins?|m)\\b)?")) { m in
            guard let n = number(group(m, 1)!) else { return false }
            let half = group(m, 2) != nil || group(m, 4) != nil
            w.minutes = Int(n * 60) + (half ? 30 : 0) + (group(m, 5).flatMap { Int($0) } ?? 0); return true
        }
        take(rx("\\b(?:for )?(?:a )?\(num)[ -]?(?:minutes?|mins?|min)\\b")) { m in
            guard w.minutes == nil, let n = number(group(m, 1)!) else { return false }
            w.minutes = Int(n); return true
        }

        // Ranges and times
        func clock(_ h: Int, _ m: Int, _ half: String?) -> Int? {
            guard h <= 24, m < 60 else { return nil }
            if let half { guard (1...12).contains(h) else { return nil }; return (h % 12 + (half.hasPrefix("p") ? 12 : 0)) * 60 + m }
            return h % 24 * 60 + m
        }
        var ambiguous = false
        let t = "(\\d{1,2})(?:[:.h](\\d{2}))? ?(a\\.?m\\.?|p\\.?m\\.?)?"
        take(rx("\\b(?:from |at |between )?\(t) ?(?:-|–|to|until|and) ?\(t)(?=[\\s,.?!]|$)")) { m in
            guard let h1 = group(m, 1).flatMap({ Int($0) }), let h2 = group(m, 4).flatMap({ Int($0) }) else { return false }
            let p1 = group(m, 3)?.lowercased(), p2 = group(m, 6)?.lowercased()
            guard p1 != nil || p2 != nil || group(m, 2) != nil || group(m, 5) != nil || m.output[0].substring!.lowercased().hasPrefix("from") || m.output[0].substring!.lowercased().hasPrefix("between") else { return false }
            guard var a = clock(h1, Int(group(m, 2) ?? "0")!, p1 ?? p2), var b = clock(h2, Int(group(m, 5) ?? "0")!, p2) else { return false }
            if p1 == nil, p2 != nil, a >= b { a -= 720 }                          // "11 to 1pm"
            if p1 == nil, p2 == nil, h1 < 7 { a += 720 }
            while b <= a { b += 720 }
            guard a >= 0, b - a <= 720 else { return false }
            w.minuteOfDay = a; w.minutes = b - a; return true
        }
        if w.minuteOfDay == nil {
            take(rx("\\b(?:at |by |around )?(?:noon|midday)\\b")) { _ in w.minuteOfDay = 720; return true }
            take(rx("\\b(?:at |by )?midnight\\b")) { _ in w.minuteOfDay = 0; w.day = w.day ?? add(1); return true }
            take(rx("\\b(?:at |by |to |around )?(half past|quarter past|quarter to) (\(num))\\b")) { m in
                guard let h = number(group(m, 2)!) else { return false }
                let k = group(m, 1)!.lowercased(); ambiguous = true
                w.minuteOfDay = Int(h) * 60 + (k == "half past" ? 30 : k == "quarter past" ? 15 : -15); return true
            }
        }
        if w.minuteOfDay == nil {
            take(rx("\\b(?:at |by |to |around |for )?(\\d{1,2})(?:[:.h](\\d{2}))? ?(a\\.?m\\b\\.?|p\\.?m\\b\\.?)")) { m in
                w.minuteOfDay = clock(Int(group(m, 1)!)!, Int(group(m, 2) ?? "0")!, group(m, 3)!.lowercased()); return w.minuteOfDay != nil
            }
        }
        if w.minuteOfDay == nil {
            take(rx("\\b(?:at |by |to |around |for )?(\\d{1,2}):(\\d{2})\\b")) { m in
                w.minuteOfDay = clock(Int(group(m, 1)!)!, Int(group(m, 2)!)!, nil); ambiguous = Int(group(m, 1)!)! <= 12 && group(m, 1)!.first != "0"; return w.minuteOfDay != nil
            }
        }
        if w.minuteOfDay == nil {
            take(rx("\\b(?:at|by|to|around) (\\d{1,2}|one|two|three|four|five|six|seven|eight|nine|ten|eleven|twelve)(?: o'?clock)?(?=[\\s,.?!]|$)")) { m in
                guard let h = number(group(m, 1)!), h <= 24 else { return false }
                w.minuteOfDay = Int(h) % 24 * 60; ambiguous = h <= 12 && h > 0; return true
            }
        }

        // Days
        var part: Int?
        take(rx("\\b(?:the )?day after tomorrow\\b")) { _ in w.day = add(2); return true }
        take(rx("\\btomorrow(?:'s)?\\b")) { _ in w.day = add(1); return true }
        take(rx("\\btonight\\b")) { _ in w.day = today; part = 20 * 60; return true }
        take(rx("\\b(?:today(?:'s)?|this day)\\b")) { _ in w.day = today; return true }
        take(rx("\\b(?:in |this |at )?(?:the )?(morning|afternoon|evening)\\b")) { m in
            switch group(m, 1)!.lowercased() { case "morning": part = 540; case "afternoon": part = 840; default: part = 1140 }
            return w.minuteOfDay != nil || w.day != nil || m.output[0].substring!.contains(" ")
        }
        take(rx("\\b(?:on |by )?(next |this )?(sunday|monday|tuesday|wednesday|thursday|friday|saturday)(?:'?s)?\\b")) { m in
            guard w.day == nil else { return false }
            let target = weekdays.firstIndex(of: group(m, 2)!.lowercased())! + 1, now = cal.component(.weekday, from: today)
            var d = (target - now + 7) % 7
            if d == 0, group(m, 1)?.lowercased().hasPrefix("next") == true { d = 7 }
            w.day = add(d); return true
        }
        take(rx("\\b(?:on |by )?(?:the )?(january|february|march|april|may|june|july|august|september|october|november|december) (\\d{1,2})(?:st|nd|rd|th)?\\b|\\b(?:on |by )?the (\\d{1,2})(?:st|nd|rd|th)\\b(?: of (january|february|march|april|may|june|july|august|september|october|november|december))?")) { m in
            guard w.day == nil, let d = (group(m, 2) ?? group(m, 3)).flatMap({ Int($0) }), (1...31).contains(d) else { return false }
            var c = cal.dateComponents([.year, .month], from: today); c.day = d
            if let name = (group(m, 1) ?? group(m, 4))?.lowercased() { c.month = months.firstIndex(of: name)! + 1 }
            guard let first = cal.date(from: c), cal.component(.day, from: first) == d else { return false }
            w.day = first >= today ? first : cal.date(byAdding: group(m, 1) == nil && group(m, 4) == nil ? .month : .year, value: 1, to: first); return true
        }

        if ambiguous, let m = w.minuteOfDay {
            // No am or pm: the part of day decides; otherwise the first of the two that is within 7:00–21:59 and, for
            // today, still ahead.
            let base = m % 720
            let choices = [base, base + 720]
            if let part { w.minuteOfDay = part < 720 ? base : base + 720 } else {
                let isToday = w.day == nil || w.day == today, minuteNow = cal.component(.hour, from: now) * 60 + cal.component(.minute, from: now)
                let sensible = choices.filter { (420..<1320).contains($0) }
                w.minuteOfDay = sensible.first { !isToday || $0 > minuteNow } ?? sensible.first ?? choices[1]
            }
        } else if w.minuteOfDay == nil { w.minuteOfDay = part }
        w.rest = w.rest.split(whereSeparator: \.isWhitespace).joined(separator: " ").trimmingCharacters(in: CharacterSet(charactersIn: " ,.?!"))
        return w
    }

    /// The moment meant. A bare time that has already passed today means tomorrow.
    public func date(now: Date, calendar cal: Calendar, default hour: Int? = nil) -> Date? {
        if let exact { return exact }
        guard let m = minuteOfDay ?? hour.map({ $0 * 60 }) else { return nil }
        let base = day ?? cal.startOfDay(for: now)
        guard let d = cal.date(bySettingHour: m / 60, minute: m % 60, second: 0, of: base) else { return nil }
        return day == nil && d <= now ? cal.date(byAdding: .day, value: 1, to: d) : d
    }
}
