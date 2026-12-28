import Foundation

/// A picture of a card for the holder: a name and the last four digits. It can't pay, and there is no field for a
/// full number, an expiry date, a security code or a password.
public struct WalletCard: Record {
    public static let kind = "card"
    public enum Style: String, Codable, Sendable, CaseIterable, Identifiable { case cream, olive, graphite; public var id: String { rawValue } }
    public enum Network: String, Codable, Sendable, CaseIterable, Identifiable {
        case none, visa, mastercard, amex, interac, membership, student
        public var id: String { rawValue }
        public var label: String { ["none": "None", "visa": "Visa", "mastercard": "Mastercard", "amex": "Amex", "interac": "Interac", "membership": "Membership", "student": "Student ID"][rawValue]! }
    }
    public var id = UUID()
    public var nickname: String
    public var bank: String
    public var lastFour: String
    public var network: Network
    public var style: Style
    public var order: Int
    public init(nickname: String, bank: String, lastFour: String, network: Network = .none, style: Style = .olive, order: Int = 0) {
        self.nickname = nickname; self.bank = bank; self.lastFour = lastFour; self.network = network; self.style = style; self.order = order
    }

    public enum Problem: Error, LocalizedError, Equatable {
        case noName, lastFour, fullNumber
        public var errorDescription: String? {
            switch self {
            case .noName: "Give the card a nickname."
            case .lastFour: "Enter only the last four digits."
            case .fullNumber: "That looks like a full card number. Avenure only keeps the last four digits."
            }
        }
    }
    public func validated() throws -> WalletCard {
        var c = self
        c.nickname = nickname.trimmingCharacters(in: .whitespacesAndNewlines); c.bank = bank.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !c.nickname.isEmpty else { throw Problem.noName }
        for t in [c.nickname, c.bank, lastFour] where SensitiveText.containsCardNumber(t) { throw Problem.fullNumber }
        let needsDigits = network != .membership && network != .student
        guard lastFour.isEmpty && !needsDigits || lastFour.count == 4 && lastFour.allSatisfy({ $0.isASCII && $0.isNumber }) else { throw Problem.lastFour }
        return c
    }
}

/// Finds card numbers in free text so they are never stored or shown to a model.
public enum SensitiveText {
    public static func containsCardNumber(_ s: String) -> Bool { !cardRanges(s).isEmpty }

    static func cardRanges(_ s: String) -> [Range<String.Index>] {
        s.ranges(of: /[0-9](?:[ \-]?[0-9]){12,18}/).filter { luhn(s[$0].compactMap(\.wholeNumberValue)) }
    }
    static func luhn(_ d: [Int]) -> Bool {
        (13...19).contains(d.count) && Set(d).count > 1 && d.reversed().enumerated().reduce(0) { sum, x in
            let v = x.offset % 2 == 1 ? x.element * 2 : x.element
            return sum + (v > 9 ? v - 9 : v)
        } % 10 == 0
    }
    /// Card numbers and anything given as a password, PIN, code or key are replaced.
    public static func redacted(_ s: String) -> String {
        var out = s
        for r in cardRanges(s).reversed() { out.replaceSubrange(r, with: "[card number removed]") }
        return out.replacing(/(?i)\b(password|passcode|pin|cvv|cvc|security code|api key|secret)(\s*(?:is|:|=)\s*)\S+/) { "\($0.1)\($0.2)[removed]" }
    }
}

public enum SpendCategory: String, Codable, Sendable, CaseIterable, Identifiable {
    case food, groceries, transport, housing, bills, health, education, fun, shopping, travel, other, salary, gift, refund
    public var id: String { rawValue }
    public var isIncome: Bool { [.salary, .gift, .refund].contains(self) }
    public var label: String { ["food": "Food & drink", "fun": "Entertainment"][rawValue] ?? rawValue.capitalized }
    public var symbol: String {
        switch self {
        case .food: "fork.knife"
        case .groceries: "cart"
        case .transport: "car"
        case .housing: "house"
        case .bills: "doc.text"
        case .health: "heart"
        case .education: "book"
        case .fun: "ticket"
        case .shopping: "bag"
        case .travel: "airplane"
        case .other: "circle.grid.2x2"
        case .salary: "banknote"
        case .gift: "gift"
        case .refund: "arrow.uturn.backward"
        }
    }
}

/// One entry the person typed in. Amounts are whole cents: money is never a floating point number here.
public struct Expense: Record {
    public static let kind = "expense"
    public var id = UUID()
    public var title: String
    public var cents: Int
    public var currency: String
    public var category: SpendCategory
    public var date: Date
    public var cardID: UUID?
    public var note = ""
    public var recurringKey: String?                 // which recurring entry made it, and for which day
    public var isIncome: Bool { category.isIncome }
    public init(title: String, cents: Int, currency: String = "CAD", category: SpendCategory, date: Date, cardID: UUID? = nil, note: String = "") {
        self.title = title; self.cents = cents; self.currency = currency; self.category = category; self.date = date; self.cardID = cardID; self.note = note
    }

    public enum Problem: Error, LocalizedError, Equatable {
        case noTitle, amount, cardNumber
        public var errorDescription: String? {
            switch self {
            case .noTitle: "Add a name for this entry."
            case .amount: "Enter an amount between 0.01 and 1,000,000."
            case .cardNumber: "That looks like a full card number. Remove it before saving."
            }
        }
    }
    public func validated() throws -> Expense {
        var c = self
        c.title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !c.title.isEmpty else { throw Problem.noTitle }
        guard (1...100_000_000).contains(cents) else { throw Problem.amount }
        guard !SensitiveText.containsCardNumber(title), !SensitiveText.containsCardNumber(note) else { throw Problem.cardNumber }
        return c
    }
}

public struct RecurringExpense: Record {
    public static let kind = "recurring"
    public var id = UUID()
    public var title: String
    public var cents: Int
    public var currency: String
    public var category: SpendCategory
    public var start: Date
    public var recurrence: Recurrence
    public var timeZone: String
    public var active = true
    public init(title: String, cents: Int, currency: String = "CAD", category: SpendCategory, start: Date, recurrence: Recurrence, timeZone: String = TimeZone.current.identifier) {
        self.title = title; self.cents = cents; self.currency = currency; self.category = category; self.start = start; self.recurrence = recurrence; self.timeZone = timeZone
    }

    /// Entries due by `now` that don't exist yet. The entry's id comes from the rule and the day, so two devices
    /// that both catch up create the same record, not two.
    public func due(by now: Date, existing: [Expense]) -> [Expense] {
        guard active, start <= now else { return [] }
        let have = Set(existing.compactMap(\.recurringKey))
        return PlanItem(title: title, category: .other, start: start, minutes: 1, timeZone: timeZone, recurrence: recurrence)
            .occurrences(in: DateInterval(start: start, end: now.addingTimeInterval(0.001)))
            .compactMap { o in
                let key = "\(id.uuidString)|\(o.day)"
                guard !have.contains(key) else { return nil }
                var e = Expense(title: title, cents: cents, currency: currency, category: category, date: o.start)
                e.id = UUID(stable: key); e.recurringKey = key
                return e
            }
    }
}

public struct Budget: Record {
    public static let kind = "budget"
    public var id: UUID
    public var category: SpendCategory?              // nil = everything
    public var cents: Int
    public init(category: SpendCategory?, cents: Int) { id = UUID(stable: "budget|" + (category?.rawValue ?? "all")); self.category = category; self.cents = cents }
}

public enum Spending {
    public static func total(_ e: [Expense], in i: DateInterval, currency: String, income: Bool = false, category: SpendCategory? = nil) -> Int {
        e.filter { $0.currency == currency && $0.isIncome == income && $0.date >= i.start && $0.date < i.end && (category == nil || $0.category == category) }
            .reduce(0) { $0 + $1.cents }
    }
    public static func bars(_ e: [Expense], period: Period, now: Date, currency: String, calendar: Calendar = .current) -> [ChartBar] {
        period.buckets(now, calendar).map { ChartBar(start: $0.start, value: Double(total(e, in: $0, currency: currency)) / 100) }
    }

    /// For spreadsheets. Fields are quoted, and text a spreadsheet would run as a formula is made harmless.
    public static func csv(_ e: [Expense], cards: [WalletCard] = []) -> String {
        func field(_ s: String) -> String {
            let safe = s.first.map { "=+-@\t\r".contains($0) } == true ? "'" + s : s
            return "\"" + safe.replacing("\"", with: "\"\"") + "\""
        }
        let names = Dictionary(cards.map { ($0.id, $0.nickname) }, uniquingKeysWith: { a, _ in a })
        return (["Date,Type,Name,Category,Amount,Currency,Card,Note"] + e.sorted { $0.date < $1.date }.map { x in
            [x.date.formatted(.iso8601), x.isIncome ? "Income" : "Expense", field(x.title), field(x.category.label),
             String(format: "%d.%02d", x.cents / 100, x.cents % 100), x.currency, field(x.cardID.flatMap { names[$0] } ?? ""), field(x.note)].joined(separator: ",")
        }).joined(separator: "\r\n") + "\r\n"
    }
}

/// "12.50", "$12.5", "1,234.56" and "12,50" as whole cents; nil for anything unclear.
public func parseCents(_ text: String) -> Int? {
    var s = text.trimmingCharacters(in: .whitespaces).replacing(/^(?:CA?\$|US\$|\$|€|£|₹)\s*/, with: "")
    if s.wholeMatch(of: /[0-9]+,[0-9]{1,2}/) != nil { s = s.replacing(",", with: ".") }
    else if s.wholeMatch(of: /[0-9]{1,3}(?:,[0-9]{2,3})+(?:\.[0-9]{1,2})?/) != nil { s = s.replacing(",", with: "") }
    guard let m = s.wholeMatch(of: /([0-9]{0,9})(?:\.([0-9]{0,2}))?/), !(m.1.isEmpty && (m.2 ?? "").isEmpty) else { return nil }
    let c = String(m.2 ?? "")
    return (Int(m.1) ?? 0) * 100 + (Int(c.padding(toLength: 2, withPad: "0", startingAt: 0)) ?? 0)
}

public func money(_ cents: Int, _ currency: String) -> String { (Decimal(cents) / 100).formatted(.currency(code: currency).presentation(.narrow)) }
