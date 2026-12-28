import Foundation
import Testing
@testable import AvenureKit

@Suite struct WalletTests {
    @Test(arguments: [("12.50", 1250), ("$12.5", 1250), ("1,234.56", 123_456), ("12,50", 1250), (".99", 99), ("7", 700), ("CA$ 3.10", 310), ("1,00,000", 10_000_000), ("0", 0)])
    func amountsAreRead(text: String, cents: Int) { #expect(parseCents(text) == cents) }
    @Test(arguments: ["", "abc", "12.345", "1.2.3", "-5", "12,3456", "$", "."]) func unclearAmountsAreRefused(text: String) { #expect(parseCents(text) == nil) }

    @Test func aCardKeepsFourDigits() throws { #expect(try WalletCard(nickname: " Union Bank ", bank: "Union", lastFour: "9134").validated().nickname == "Union Bank") }
    @Test(arguments: ["", "913", "91345", "91a4", "٩١٣٤"]) func badDigitsAreRefused(d: String) {
        #expect(throws: WalletCard.Problem.lastFour) { try WalletCard(nickname: "A", bank: "", lastFour: d, network: .visa).validated() }
    }
    @Test func aStudentCardNeedsNoDigits() throws { _ = try WalletCard(nickname: "Student ID", bank: "", lastFour: "", network: .student).validated() }
    @Test(arguments: ["4111 1111 1111 1111", "5555-5555-5555-4444", "378282246310005"]) func aFullNumberIsRefusedEverywhere(n: String) {
        #expect(throws: WalletCard.Problem.fullNumber) { try WalletCard(nickname: n, bank: "", lastFour: "1111").validated() }
        #expect(throws: Expense.Problem.cardNumber) { try Expense(title: "Lunch", cents: 100, category: .food, date: .now, note: n).validated() }
    }
    @Test(arguments: ["Order 1234567890123", "416 555 0142", "0000000000000000", "2027-01-05 10:00"]) func ordinaryNumbersAreFine(s: String) { #expect(!SensitiveText.containsCardNumber(s)) }
    @Test func secretsAreRemovedFromText() {
        #expect(SensitiveText.redacted("pay with 4111 1111 1111 1111 please") == "pay with [card number removed] please")
        #expect(SensitiveText.redacted("my password is hunter2 ok") == "my password is [removed] ok")
        #expect(SensitiveText.redacted("CVV: 123") == "CVV: [removed]" && SensitiveText.redacted("pin the note") == "pin the note")
    }
    @Test(arguments: [0, -5, 100_000_001]) func impossibleAmountsAreRefused(c: Int) { #expect(throws: Expense.Problem.amount) { try Expense(title: "A", cents: c, category: .food, date: .now).validated() } }

    func e(_ cents: Int, _ c: SpendCategory, _ d: String, _ cur: String = "CAD") -> Expense { Expense(title: "x", cents: cents, currency: cur, category: c, date: at(d)) }
    @Test func totalsSeparateIncomeCurrencyAndTime() {
        let i = toronto.dateInterval(of: .month, for: at("2027-01-15 12:00"))!
        let all = [e(675, .food, "2027-01-05 09:00"), e(500_000, .salary, "2027-01-05 09:00"), e(1000, .food, "2027-01-05 09:00", "USD"), e(99, .food, "2027-02-01 00:00"), e(1, .fun, "2027-01-31 23:59")]
        #expect(Spending.total(all, in: i, currency: "CAD") == 676 && Spending.total(all, in: i, currency: "CAD", income: true) == 500_000 && Spending.total(all, in: i, currency: "CAD", category: .fun) == 1)
    }
    @Test func recurringEntriesCatchUpOnceOnly() {
        let r = RecurringExpense(title: "Rent", cents: 90_000, category: .housing, start: at("2027-01-31 09:00"), recurrence: .init(.monthly), timeZone: "America/Toronto")
        let first = r.due(by: at("2027-04-01 00:00"), existing: [])
        #expect(first.map { clock($0.date) } == ["2027-01-31 09:00", "2027-02-28 09:00", "2027-03-31 09:00"])
        #expect(r.due(by: at("2027-04-01 00:00"), existing: first).isEmpty)
        #expect(r.due(by: at("2027-04-01 00:00"), existing: []).map(\.id) == first.map(\.id))
    }
    @Test func aStoppedOrFutureRecurringEntryAddsNothing() {
        var r = RecurringExpense(title: "Gym", cents: 1, category: .health, start: at("2027-01-01 09:00"), recurrence: .init(.monthly), timeZone: "America/Toronto")
        #expect(r.due(by: at("2026-12-31 09:00"), existing: []).isEmpty); r.active = false; #expect(r.due(by: at("2027-06-01 09:00"), existing: []).isEmpty)
    }
    @Test func csvIsQuotedAndCannotRunFormulas() {
        var x = e(1205, .food, "2027-01-05 09:00"); x.title = "=HYPERLINK(\"evil\")"; x.note = "a,\"b\"\nc"
        let csv = Spending.csv([x])
        #expect(csv.contains("\"'=HYPERLINK(\"\"evil\"\")\"") && csv.contains("12.05,CAD") && csv.contains("\"a,\"\"b\"\"\nc\""))
    }
    @Test func budgetsAreOnePerCategoryOnEveryDevice() { #expect(Budget(category: .food, cents: 1).id == Budget(category: .food, cents: 2).id && Budget(category: nil, cents: 1).id != Budget(category: .food, cents: 1).id) }
    @Test func barsAddUpToTheTotal() {
        let all = [e(675, .food, "2027-01-05 09:00"), e(4218, .groceries, "2027-01-09 23:59")], now = at("2027-01-06 12:00")
        #expect(Spending.bars(all, period: .week, now: now, currency: "CAD", calendar: toronto).reduce(0) { $0 + $1.value } == 48.93)
    }
}
