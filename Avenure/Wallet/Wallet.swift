import AvenureKit
import CoreImage.CIFilterBuiltins
import PhotosUI
import SwiftUI

struct WalletView: View {
    @Environment(Store.self) private var store
    @Environment(Nav.self) private var nav
    var body: some View {
        Screen(top: .centered) {
            HStack {
                Text("Wallet").font(.screen).accessibilityAddTraits(.isHeader)
                Spacer()
                Menu {
                    Button("Manage cards", systemImage: "rectangle.stack") { nav.go(.cards) }
                    Button("Budgets and repeating", systemImage: "chart.pie") { nav.go(.budgets) }
                    if !store.expenses.isEmpty { ShareLink("Export spending", item: CSVFile(text: Spending.csv(store.expenses, cards: store.cards)), preview: SharePreview("Avenure spending.csv")) }
                } label: { Image(systemName: "ellipsis").font(.title3).frame(width: 44, height: 44).contentShape(.rect) }.menuStyle(.button).buttonStyle(.quiet).accessibilityLabel("Wallet options")
            }
            Button { nav.go(.cards) } label: { Holder(design: store.profile.holder, cards: store.cards).frame(maxWidth: 400).padding(.vertical, 10) }
                .buttonStyle(.quiet).frame(maxWidth: .infinity).accessibilityElement(children: .ignore)
                .accessibilityLabel("Cardholder").accessibilityValue(store.cards.isEmpty ? "Empty" : store.cards.map(\.nickname).joined(separator: ", ")).accessibilityAddTraits(.isButton)
            VStack(spacing: 10) {
                Button { nav.sheet = .card(nil) } label: { Rows { Row("Add card", icon: "plus") } }
                Button { nav.go(.studio) } label: { Rows { Row("Wallet Studio", icon: "square.3.layers.3d") } }
                Button { nav.go(.spending) } label: { Rows { Row("Spending", icon: "chart.bar.fill", value: money(Spending.total(store.expenses, in: Period.month.interval(.now, .current), currency: store.profile.currency), store.profile.currency) + " this month") } }
            }
            .buttonStyle(.quiet)
            Text("Cards here are pictures with a name and the last four digits. They can't pay, and Avenure isn't connected to your bank.").font(.footnote).foregroundStyle(Ink.quiet)
        }
    }
}

struct CSVFile: Transferable {
    let text: String
    static var transferRepresentation: some TransferRepresentation { DataRepresentation(exportedContentType: .commaSeparatedText) { Data($0.text.utf8) }.suggestedFileName("Avenure spending.csv") }
}

// MARK: - The cardholder, drawn in code

struct CardFace: View {
    let card: WalletCard; var small = false; var strip = false
    var body: some View {
        let dark = card.style != .cream, ink: Color = dark ? .white : Color(white: 0.08)
        let name = card.bank.isEmpty ? (card.nickname.isEmpty ? "Card" : card.nickname) : card.bank
        RoundedRectangle(cornerRadius: small ? 7 : 12).fill(LinearGradient(colors: Self.colors(card.style), startPoint: .topLeading, endPoint: .bottomTrailing))
            .overlay(alignment: .topLeading) {
                HStack(alignment: .top) { Text(name).font(small ? .caption2.weight(.semibold) : strip ? .headline : .title3.weight(.semibold)).lineLimit(1); Spacer(minLength: 4); if !small { mark(ink) } }
                    .padding(small ? 9 : 14)
            }
            .overlay(alignment: .bottom) { if !strip { HStack { if !small, !card.lastFour.isEmpty { Text("•••• " + card.lastFour).font(.title3) }; Spacer(); if small { mark(ink).scaleEffect(0.75, anchor: .bottomTrailing) } }.padding(small ? 7 : 18) } }
            .overlay { RoundedRectangle(cornerRadius: small ? 7 : 12).strokeBorder(.white.opacity(0.14)) }
            .foregroundStyle(ink).dynamicTypeSize(...DynamicTypeSize.xLarge)
    }
    static func colors(_ s: WalletCard.Style) -> [Color] {
        switch s {
        case .cream: [Color(red: 0.94, green: 0.91, blue: 0.83), Color(red: 0.87, green: 0.83, blue: 0.73)]
        case .olive: [Color(red: 0.42, green: 0.45, blue: 0.2), Color(red: 0.29, green: 0.32, blue: 0.12)]
        case .graphite: [Color(white: 0.24), Color(white: 0.12)]
        }
    }
    @ViewBuilder private func mark(_ ink: Color) -> some View {
        switch card.network {
        case .mastercard: HStack(spacing: -8) { Circle().fill(Color(red: 0.92, green: 0.16, blue: 0.13)); Circle().fill(Color(red: 0.98, green: 0.62, blue: 0.1)).blendMode(.normal).opacity(0.92) }.frame(width: 38, height: 23).accessibilityLabel("Mastercard")
        case .visa: Text("VISA").font(.headline.weight(.heavy).italic())
        case .amex: Text("AMEX").font(.headline.weight(.heavy).italic())
        case .interac: Text("Interac").font(.headline)
        default: EmptyView()
        }
    }
}

struct Holder: View {
    let design: String; let cards: [WalletCard]
    private static let grain: Image? = {
        // Leather grain: blurred noise, made once.
        let n = CIFilter.randomGenerator().outputImage?.cropped(to: CGRect(x: 0, y: 0, width: 500, height: 420)).applyingFilter("CIPhotoEffectMono").applyingGaussianBlur(sigma: 1.1).cropped(to: CGRect(x: 4, y: 4, width: 490, height: 410))
        return n.flatMap { CIContext().createCGImage($0, from: $0.extent) }.map { Image(decorative: $0, scale: 1) }
    }()
    var body: some View {
        GeometryReader { g in
            let w = g.size.width, h = g.size.height, slot = h * 0.145, pocket = h * 0.48
            ZStack(alignment: .top) {
                leather(.init(white: 0.13)).clipShape(.rect(cornerRadius: w * 0.07))
                ForEach(0..<3, id: \.self) { i in
                    if i < cards.count {
                        CardFace(card: cards[i], strip: true).frame(width: w * 0.82, height: slot * 1.6).offset(y: h * 0.06 + CGFloat(i) * slot)
                    }
                    // The lip of each slot covers the lower part of the card behind it.
                    leather(.init(white: 0.12)).frame(width: w * 0.97, height: i == 2 ? pocket : slot * 1.05).overlay(alignment: .top) { Rectangle().fill(.white.opacity(0.16)).frame(height: 1).shadow(color: .black, radius: 3, y: -2) }
                        .overlay { if i == 2 { front(w) } }
                        .clipShape(.rect(bottomLeadingRadius: i == 2 ? w * 0.06 : 0, bottomTrailingRadius: i == 2 ? w * 0.06 : 0))
                        .offset(y: h * 0.06 + CGFloat(i) * slot + slot * 0.94)
                }
            }
            .frame(width: w, height: h, alignment: .top).clipShape(.rect(cornerRadius: w * 0.07))
            .overlay { RoundedRectangle(cornerRadius: w * 0.055).inset(by: w * 0.02).stroke(.white.opacity(0.28), style: StrokeStyle(lineWidth: 1.4, dash: [6, 3.5])) }
            .overlay { RoundedRectangle(cornerRadius: w * 0.07).strokeBorder(.white.opacity(0.16)) }
        }
        .aspectRatio(1.17, contentMode: .fit)
    }
    private func leather(_ c: Color) -> some View { c.overlay { if let g = Self.grain { g.resizable(resizingMode: .tile).blendMode(.overlay).opacity(0.75) } } }
    @ViewBuilder private func front(_ w: CGFloat) -> some View {
        if design == "own", let i = OwnHolder.image { Color.clear.overlay { i.resizable().scaledToFill() }.clipped() }
        else {
            let beige = design == "monogram"
            ZStack {
                if beige { Color(red: 0.76, green: 0.69, blue: 0.56).overlay { if let g = Self.grain { g.resizable(resizingMode: .tile).blendMode(.multiply).opacity(0.5) } } }
                Canvas { c, s in
                    let m = w * 0.2, gap = m * 1.32
                    for row in 0..<4 { for col in -1..<7 {
                        let r = CGRect(x: CGFloat(col) * gap + (row % 2 == 0 ? 0 : gap / 2), y: s.height * 0.08 + CGFloat(row) * m * 0.98, width: m, height: m * 0.86)
                        if beige { c.fill(Mark().path(in: r), with: .color(Color(white: 0.1))) }
                        else { c.fill(Mark().path(in: r.offsetBy(dx: 0, dy: 1.2)), with: .color(.white.opacity(0.13))); c.fill(Mark().path(in: r), with: .color(Color(white: 0.055).opacity(0.85))) }
                    } }
                }
            }
        }
    }
}

/// The person's own cardholder picture. It stays on this device.
enum OwnHolder {
    private static var url: URL { URL.applicationSupportDirectory.appending(path: "Avenure/holder.jpg") }
    static var image: Image? { (try? Data(contentsOf: url)).flatMap(Pictures.image) }
    static func save(_ d: Data) -> Bool { guard let j = Pictures.jpeg(d, longest: 1200) else { return false }; return (try? j.write(to: url, options: .atomic)) != nil }
    static func remove() { try? FileManager.default.removeItem(at: url) }
}

struct StudioView: View {
    @Environment(Store.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var choice = ""
    @State private var pick: PhotosPickerItem?
    @State private var version = 0
    @State private var message: String?
    var body: some View {
        Screen("Wallet Studio", top: .backCentered, note: "Choose a design for your cardholder.") {
            ForEach(["graphite", "monogram"] + (OwnHolder.image == nil ? [] : ["own"]), id: \.self) { d in
                Button { choice = d } label: {
                    Holder(design: d, cards: []).frame(maxWidth: 250).padding(18).frame(maxWidth: .infinity).background(Ink.card, in: .rect(cornerRadius: 14))
                        .overlay { RoundedRectangle(cornerRadius: 14).strokeBorder(choice == d ? Ink.limeText : Ink.line, lineWidth: choice == d ? 2.5 : 1) }
                        .overlay(alignment: .topTrailing) { Image(systemName: choice == d ? "checkmark.circle.fill" : "circle").symbolRenderingMode(.palette).foregroundStyle(choice == d ? .black : Ink.text, Ink.lime).font(.title).padding(12) }.contentShape(.rect)
                }
                .buttonStyle(.quiet).accessibilityElement(children: .ignore).accessibilityLabel(["graphite": "Black leather", "monogram": "Beige monogram", "own": "Your picture"][d]!).accessibilityAddTraits(choice == d ? [.isButton, .isSelected] : .isButton)
            }
            .id(version)
            if let message { Text(message).foregroundStyle(Ink.redText) }
        } bottom: {
            Button("Apply design") { store.update { $0.holder = choice }; dismiss() }.buttonStyle(.main).disabled(choice == store.profile.holder)
            PhotosPicker("Import your own", selection: $pick, matching: .images).buttonStyle(Outline(filled: true))
        }
        .onAppear { if choice.isEmpty { choice = store.profile.holder } }
        .onChange(of: pick) { Task {
            guard let d = try? await pick?.loadTransferable(type: Data.self) else { return }
            pick = nil
            if OwnHolder.save(d) { choice = "own"; version += 1; message = nil } else { message = "That picture couldn't be opened." }
        } }
    }
}

struct CardsView: View {
    @Environment(Store.self) private var store
    @Environment(Nav.self) private var nav
    @State private var dragging: UUID?
    @State private var order: [WalletCard] = []
    @State private var moved: CGFloat = 0
    private let height: CGFloat = 104
    var body: some View {
        Screen("Manage cards", top: .backCentered, note: "Reorder your cards for quick access.") {
            if order.isEmpty { Status(symbol: "creditcard", title: "No cards yet", text: "Add a membership, student or bank card to recognise it at a glance.") }
            VStack(spacing: 10) {
                ForEach(order) { c in
                    HStack(spacing: 14) {
                        Button { nav.sheet = .card(c) } label: {
                            HStack(spacing: 16) { CardFace(card: c, small: true).frame(width: 118, height: 70)
                                VStack(alignment: .leading, spacing: 4) { Text(c.nickname).font(.headline); if !c.lastFour.isEmpty { Text("•••• " + c.lastFour).foregroundStyle(Ink.quiet) } }; Spacer(minLength: 0) }.contentShape(.rect)
                        }
                        .buttonStyle(.quiet).accessibilityElement(children: .ignore).accessibilityLabel(c.nickname + (c.lastFour.isEmpty ? "" : ", ending \(c.lastFour)")).accessibilityAddTraits(.isButton)
                        .accessibilityAction(named: "Move up") { move(c, -1); keep() }.accessibilityAction(named: "Move down") { move(c, 1); keep() }
                        Image(systemName: "line.3.horizontal").font(.title2).foregroundStyle(Ink.quiet).frame(width: 48, height: 70).contentShape(.rect).accessibilityHidden(true)
                            .highPriorityGesture(DragGesture(minimumDistance: 3, coordinateSpace: .global).onChanged { v in
                                if dragging == nil { dragging = c.id; moved = 0 }
                                let steps = Int(((v.translation.height - moved) / (height + 10)).rounded())
                                if steps != 0, move(c, steps) { moved += CGFloat(steps) * (height + 10) }
                            }.onEnded { _ in dragging = nil; keep() })
                    }
                    .padding(.leading, 12).frame(height: height).background(dragging == c.id ? Ink.raised : Ink.card, in: .rect(cornerRadius: 14)).overlay { RoundedRectangle(cornerRadius: 14).strokeBorder(Ink.line) }
                }
            }
            .animation(.snappy(duration: 0.2), value: order.map(\.id))
        } bottom: { Button("Add card") { nav.sheet = .card(nil) }.buttonStyle(.main) }
        .onChange(of: store.cards, initial: true) { order = store.cards }
    }
    @discardableResult private func move(_ c: WalletCard, _ by: Int) -> Bool {
        guard let i = order.firstIndex(where: { $0.id == c.id }) else { return false }
        let to = min(max(0, i + by), order.count - 1)
        guard to != i else { return false }
        order.insert(order.remove(at: i), at: to); return true
    }
    private func keep() { store.save(order.enumerated().map { var c = $1; c.order = $0; return c }) }
}

struct LabeledField<Extra: View>: View {
    let title: String; @Binding var text: String; var digits = false
    @ViewBuilder var extra: Extra
    var body: some View {
        HStack {
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.subheadline).foregroundStyle(Ink.quiet).accessibilityHidden(true)
                TextField("", text: $text).textFieldStyle(.plain).font(.row).accessibilityLabel(title)
                    #if os(iOS)
                    .keyboardType(digits ? .decimalPad : .default)
                    #endif
            }
            extra
        }
        .padding(.horizontal, 14).padding(.vertical, 10).background(Ink.card, in: .rect(cornerRadius: 14)).overlay { RoundedRectangle(cornerRadius: 14).strokeBorder(Ink.line) }
    }
}
extension LabeledField where Extra == EmptyView { init(_ title: String, text: Binding<String>, digits: Bool = false) { self.init(title: title, text: text, digits: digits) { EmptyView() } } }

struct CardEditor: View {
    let card: WalletCard?
    @State private var c = WalletCard(nickname: "", bank: "", lastFour: "")
    @State private var message: String?
    @State private var asking = false
    @Environment(Store.self) private var store
    @Environment(\.dismiss) private var dismiss
    private let banks = ["RBC", "TD", "Scotiabank", "BMO", "CIBC", "National Bank", "Tangerine", "Simplii", "EQ Bank", "Wealthsimple", "Desjardins"]
    var body: some View {
        Screen(card == nil ? "Add card" : "Edit card", top: .backCentered, note: "Save a card to your wallet.") {
            CardFace(card: c).aspectRatio(1.75, contentMode: .fit).frame(maxWidth: 360).frame(maxWidth: .infinity).accessibilityHidden(true)
            LabeledField("Nickname", text: $c.nickname)
            LabeledField(title: "Bank", text: $c.bank) {
                Menu { ForEach(banks, id: \.self) { b in Button(b) { c.bank = b } } } label: { Image(systemName: "chevron.right").frame(width: 44, height: 44).contentShape(.rect) }.menuStyle(.button).buttonStyle(.quiet).accessibilityLabel("Choose a bank")
            }
            LabeledField("Last four digits", text: $c.lastFour, digits: true)
            Picked("Type", WalletCard.Network.allCases.map { ($0, $0.label) }, $c.network)
            Picked("Colour", WalletCard.Style.allCases.map { ($0, $0.rawValue.capitalized) }, $c.style)
            Text("Only these four digits are kept. There is no place for a full number, an expiry date or a security code.").font(.footnote).foregroundStyle(Ink.quiet)
            if let message { Text(message).foregroundStyle(Ink.redText) }
            if let card { Button("Remove card") { asking = true }.buttonStyle(Outline(color: Ink.redText)).confirmationDialog("Remove this card?", isPresented: $asking) { Button("Remove", role: .destructive) { if store.remove(card) { dismiss() } } } }
        } bottom: {
            Button("Save card") {
                do { var ok = try c.validated(); if card == nil { ok.order = (store.cards.map(\.order).max() ?? -1) + 1 }; if store.save(ok) { dismiss() } }
                catch { message = error.localizedDescription }
            }
            .buttonStyle(.main)
        }
        .onAppear { if let card { c = card } }
    }
}

// MARK: - Spending

struct SpendingView: View {
    @Environment(Store.self) private var store
    @Environment(Nav.self) private var nav
    @State private var period = Period.week
    @State private var all = false
    var body: some View {
        let cur = store.profile.currency, now = Date.now, i = period.interval(now, .current)
        let spent = Spending.total(store.expenses, in: i, currency: cur), earned = Spending.total(store.expenses, in: i, currency: cur, income: true)
        let list = store.expenses.sorted { $0.date > $1.date }.filter { i.contains($0.date) }
        Screen("Spending", top: .backCentered) {
            Segments(options: [Period.week, .month, .year].map { ($0, $0.label) }, choice: $period)
            VStack(alignment: .leading, spacing: 2) { Text(money(spent, cur)).font(.system(.largeTitle, weight: .bold)).monospacedDigit(); Text("This \(period.rawValue)" + (earned > 0 ? " · \(money(earned, cur)) received" : "")).foregroundStyle(Ink.quiet) }.accessibilityElement(children: .combine)
            Card { Bars(bars: Spending.bars(store.expenses, period: period, now: now, currency: cur), label: { period.name($0) }, value: { money(Int(($0 * 100).rounded()), cur) }, spoken: "Spending") }
            ForEach(store.budgets.sorted { ($0.category?.label ?? "") < ($1.category?.label ?? "") }) { b in BudgetBar(budget: b) }
            Button { nav.go(.budgets) } label: { Rows { Row("Budgets and repeating", icon: "chart.pie") } }.buttonStyle(.quiet)
            Text("Recent purchases").font(.section)
            if list.isEmpty { Text("Nothing entered for this \(period.rawValue).").foregroundStyle(Ink.quiet) }
            else {
                Rows { ForEach(all ? list : Array(list.prefix(12))) { e in
                    Button { nav.sheet = .expense(e) } label: { Row(e.title, icon: e.category.symbol, detail: day(e.date), value: (e.isIncome ? "+" : "") + money(e.cents, e.currency)) }.buttonStyle(.quiet)
                } }
                if !all, list.count > 12 { LinkButton("Show all \(list.count)") { all = true }.frame(maxWidth: .infinity) }
            }
            if store.expenses.contains(where: { $0.currency != cur }) { Text("Totals count entries in \(cur) only. Avenure doesn't convert currencies.").font(.footnote).foregroundStyle(Ink.quiet) }
        } bottom: { Button("Add expense") { nav.sheet = .expense(nil) }.buttonStyle(.main) }
    }
    private func day(_ d: Date) -> String { Calendar.current.isDateInToday(d) ? "Today" : Calendar.current.isDateInYesterday(d) ? "Yesterday" : d.short }
}

private struct BudgetBar: View {
    let budget: Budget
    @Environment(Store.self) private var store
    var body: some View {
        let cur = store.profile.currency, spent = Spending.total(store.expenses, in: Period.month.interval(.now, .current), currency: cur, category: budget.category), over = spent > budget.cents
        Card { VStack(alignment: .leading, spacing: 8) {
            HStack { Text(budget.category?.label ?? "Everything").font(.row); Spacer(); Text("\(money(spent, cur)) of \(money(budget.cents, cur))").foregroundStyle(over ? Ink.redText : Ink.quiet) }
            GeometryReader { g in ZStack(alignment: .leading) { Capsule().fill(Ink.raised); Capsule().fill(over ? Ink.red : Ink.lime).frame(width: g.size.width * min(1, Double(spent) / Double(max(1, budget.cents)))) } }.frame(height: 6)
            Text(over ? "Over by \(money(spent - budget.cents, cur)) this month" : "\(money(budget.cents - spent, cur)) left this month").font(.footnote).foregroundStyle(Ink.quiet)
        } }.accessibilityElement(children: .combine)
    }
}

struct ExpenseEditor: View {
    let expense: Expense?
    @State private var income = false
    @State private var e = Expense(title: "", cents: 0, category: .food, date: .now)
    @State private var amount = ""
    @State private var again: Recurrence.Frequency?
    @State private var message: String?
    @State private var asking = false
    @Environment(Store.self) private var store
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        Screen(expense == nil ? "Add expense" : "Edit entry", top: .backCentered) {
            Segments(options: [(false, "Expense"), (true, "Income")], choice: Binding(get: { income }, set: { income = $0; e.category = $0 ? .salary : .food }))
            LabeledField("Amount in \(e.currency)", text: $amount, digits: true)
            LabeledField("Name", text: $e.title)
            Picked("Category", SpendCategory.allCases.filter { $0.isIncome == income }.map { ($0, $0.label) }, $e.category)
            Rows { DatePicker(selection: $e.date) { Text("Date").font(.row) }.padding(.horizontal, 14).frame(minHeight: 54) }
            if !store.cards.isEmpty { Picked("Card", [(nil, "None")] + store.cards.map { ($0.id as UUID?, $0.nickname) }, $e.cardID) }
            if expense == nil { Picked("Repeats", [(nil, "Never"), (.weekly, "Every week"), (.monthly, "Every month")] as [(Recurrence.Frequency?, String)], $again) }
            LabeledField("Note", text: $e.note)
            if let message { Text(message).foregroundStyle(Ink.redText) }
            if let expense { Button("Delete entry") { asking = true }.buttonStyle(Outline(color: Ink.redText)).confirmationDialog("Delete this entry?", isPresented: $asking) { Button("Delete", role: .destructive) { if store.remove(expense) { dismiss() } } } }
            Text("This is your own record. No money moves.").font(.footnote).foregroundStyle(Ink.quiet)
        } bottom: { Button("Save") { save() }.buttonStyle(.main) }
        .onAppear {
            if let expense { e = expense; income = expense.isIncome; amount = String(format: "%d.%02d", expense.cents / 100, expense.cents % 100) } else { e.currency = store.profile.currency }
        }
    }
    private func save() {
        guard let cents = parseCents(amount) else { message = "Enter an amount such as 12.50."; return }
        e.cents = cents
        do {
            let ok = try e.validated()
            if let again {
                // The rule creates its own entries, the first one now if its date has come.
                guard store.save(RecurringExpense(title: ok.title, cents: ok.cents, currency: ok.currency, category: ok.category, start: ok.date, recurrence: Recurrence(again))) else { return }
                store.catchUp(); dismiss()
            } else if store.save(ok) { dismiss() }
        } catch { message = error.localizedDescription }
    }
}

struct BudgetsView: View {
    @Environment(Store.self) private var store
    @State private var category: SpendCategory?
    @State private var amount = ""
    @State private var message: String?
    var body: some View {
        let cur = store.profile.currency
        Screen("Budgets", top: .backCentered, note: "Monthly limits you set yourself.") {
            ForEach(store.budgets) { b in HStack { BudgetBar(budget: b); Button { store.remove(b) } label: { Image(systemName: "xmark").frame(width: 44, height: 44).contentShape(.rect) }.buttonStyle(.quiet).accessibilityLabel("Remove budget for \(b.category?.label ?? "everything")") } }
            Picked("For", [(nil, "Everything")] + SpendCategory.allCases.filter { !$0.isIncome }.map { ($0 as SpendCategory?, $0.label) }, $category)
            LabeledField("Limit for a month in \(cur)", text: $amount, digits: true)
            if let message { Text(message).foregroundStyle(Ink.redText) }
            Button("Set budget") { if let c = parseCents(amount), c > 0 { if store.save(Budget(category: category, cents: c)) { amount = ""; message = nil } } else { message = "Enter an amount such as 300." } }.buttonStyle(.main)
            Text("Repeating").font(.section)
            if store.recurring.isEmpty { Text("Rent, a phone plan or your salary: choose Repeats when you add an entry.").foregroundStyle(Ink.quiet) }
            else { Rows { ForEach(store.recurring) { r in
                HStack { SwitchRow(r.title, icon: r.category.symbol, detail: "\(money(r.cents, r.currency)) · \(r.recurrence.label)", on: Binding(get: { r.active }, set: { on in
                    var x = r; x.active = on
                    // Switching it back on starts from today; the paused time isn't entered afterwards.
                    if on, x.start < .now, let next = nextDate(r) { x.start = next }
                    store.save(x)
                })); Button { store.remove(r) } label: { Image(systemName: "xmark").frame(width: 44, height: 44).contentShape(.rect) }.buttonStyle(.quiet).accessibilityLabel("Stop and remove \(r.title)") }
            } } }
        }
    }
    private func nextDate(_ r: RecurringExpense) -> Date? {
        PlanItem(title: r.title, category: .other, start: r.start, minutes: 1, timeZone: r.timeZone, recurrence: r.recurrence).occurrences(in: DateInterval(start: .now, duration: 400 * 86_400)).first?.start
    }
}
