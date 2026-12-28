import AvenureKit
import SwiftUI

func hours(_ minutes: Int) -> String { minutes < 60 ? "\(minutes) min" : minutes % 60 == 0 ? "\(minutes / 60) hr" : "\(minutes / 60) hr \(minutes % 60) min" }
extension Date {
    var time: String { formatted(date: .omitted, time: .shortened) }
    /// "Tue, Jan 28"
    var short: String { formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day()) }
    var relative: String { Calendar.current.isDateInToday(self) ? "Today, " + time : Calendar.current.isDateInYesterday(self) ? "Yesterday, " + time : short + ", " + time }
}
extension Occurrence { var range: String { "\(start.time) – \(end.time)" } }

struct TodayView: View {
    @Environment(Store.self) private var store
    @Environment(Nav.self) private var nav
    @Environment(Services.self) private var services
    @Environment(TimerModel.self) private var timer

    var body: some View {
        TimelineView(.everyMinute) { t in content(t.date) }
    }
    private func content(_ now: Date) -> some View {
        let day = store.day(now), ahead = day.filter { !$0.done && $0.end > now }, next = ahead.first, later = Array(ahead.dropFirst().prefix(4))
        let changes = Planner.proposal(day: day, now: now, dayEnd: dayEnd(now))
        return ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                HStack { Brand(); Spacer(); MoreMenu() }.foregroundStyle(.white).padding(.bottom, 172)
                Text(greeting(now)).font(.system(size: 34, weight: .bold)).foregroundStyle(.white).shadow(color: .black.opacity(0.5), radius: 8).accessibilityAddTraits(.isHeader)
                HStack(spacing: 12) {
                    WeatherTile()
                    ZStack(alignment: .trailing) {
                        Button { nav.go(.schedule) } label: {
                            Tile(symbol: "calendar", title: now.short, detail: day.count == 1 ? "1 event" : "\(day.count) events", room: 30)
                        }
                        .buttonStyle(.quiet).accessibilityIdentifier("open-schedule")
                        IconButton(symbol: "bell", label: "Notifications", badge: store.notices.contains { !$0.read }) { nav.go(.notifications) }.padding(.trailing, 4)
                    }
                }
                if let next {
                    Text("Up next").font(.section).padding(.top, 4)
                    NextCard(o: next, now: now)
                    if !later.isEmpty { Rows { ForEach(later) { o in OccurrenceRow(o: o) } } }
                } else {
                    Card { VStack(spacing: 12) {
                        Text(day.isEmpty ? "Your day is open" : "You're done for today").font(.section)
                        Text(day.isEmpty ? "Add an event or start a focus session." : "\(day.count { $0.done }) of \(day.count) finished.").foregroundStyle(Ink.quiet)
                        HStack { Button("Add event") { nav.sheet = .event(nil, nil) }.buttonStyle(.main); Button("Start focus") { nav.tab = .focus }.buttonStyle(.outline) }
                    }.frame(maxWidth: .infinity) }
                }
                if !changes.isEmpty {
                    Button { nav.sheet = .review(changes) } label: {
                        Rows { Row("Review changes", icon: "slider.horizontal.3", detail: changes.count == 1 ? "1 item could move to a better time" : "\(changes.count) items could move to a better time") }
                    }
                    .buttonStyle(.quiet)
                }
                Tasks(now: now)
                Summary(now: now, day: day)
            }
            .padding(.horizontal, 20).padding(.bottom, 24).frame(maxWidth: 620).frame(maxWidth: .infinity)
            .background(alignment: .top) { Hero(name: hero(now)).frame(height: 430).padding(.top, -70) }
        }
        .scrollIndicators(.hidden).background(Ink.ground).foregroundStyle(Ink.text).toolbar(.hidden)
        .refreshable { await services.becameActive() }
    }
    private func dayEnd(_ now: Date) -> Date {
        let c = Calendar.current, p = store.profile
        return c.date(bySettingHour: p.bed > p.wake ? p.bed / 60 : 23, minute: p.bed > p.wake ? p.bed % 60 : 45, second: 0, of: now)!
    }
    private func greeting(_ now: Date) -> String {
        let h = Calendar.current.component(.hour, from: now), g = h < 5 ? "Good night" : h < 12 ? "Good morning" : h < 18 ? "Good afternoon" : "Good evening"
        return store.profile.name.isEmpty ? g : g + ",\n" + store.profile.name
    }
    private func hero(_ now: Date) -> String { let h = Calendar.current.component(.hour, from: now); return (6..<20).contains(h) ? "hero-sunrise" : "hero-night" }
}

struct MoreMenu: View {
    @Environment(Nav.self) private var nav
    var body: some View {
        Menu {
            Button("Tasks", systemImage: "checklist") { nav.go(.tasks) }
            Button("Weather", systemImage: "cloud.sun") { nav.go(.weather) }
            Button("Settings", systemImage: "gearshape") { nav.go(.settings) }
        } label: { Image(systemName: "ellipsis").font(.title3).frame(width: 40, height: 44).contentShape(.rect) }
        .menuStyle(.button).buttonStyle(.quiet).menuIndicator(.hidden).accessibilityLabel("More")
    }
}

struct Tile: View {
    let symbol: String; let title: String; let detail: String; var room: CGFloat = 0
    var body: some View {
        HStack(spacing: 11) {
            Image(systemName: symbol).font(.title3).symbolRenderingMode(symbol == "calendar" ? .monochrome : .multicolor).frame(width: 28).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) { Text(title).font(.subheadline.weight(.semibold)); Text(detail).font(.footnote).foregroundStyle(Ink.quiet) }.lineLimit(1).minimumScaleFactor(0.7)
            Spacer(minLength: room)
        }
        .padding(.horizontal, 12).frame(minHeight: 62).background(Ink.card, in: .rect(cornerRadius: 14)).overlay { RoundedRectangle(cornerRadius: 14).strokeBorder(Ink.line) }.contentShape(.rect).accessibilityElement(children: .combine)
    }
}

extension WeatherService {
    /// In the person's units.
    static func degrees(_ c: Double, metric: Bool, unit: Bool = false) -> String { "\(Int((metric ? c : c * 9 / 5 + 32).rounded()))°" + (unit ? (metric ? "C" : "F") : "") }
}

private struct WeatherTile: View {
    @Environment(Services.self) private var services
    @Environment(Store.self) private var store
    @Environment(Nav.self) private var nav
    var body: some View {
        Button { nav.go(.weather) } label: {
            if let w = services.weather.current {
                Tile(symbol: w.condition.symbol(isDay: w.isDay), title: WeatherService.degrees(w.temperature, metric: store.profile.metric, unit: true), detail: services.weather.placeName ?? w.condition.label)
            } else { Tile(symbol: "cloud.sun", title: "Weather", detail: services.weather.isEnabled ? "Not available" : "Off") }
        }
        .buttonStyle(.quiet)
    }
}

private struct NextCard: View {
    let o: Occurrence; let now: Date
    @Environment(Nav.self) private var nav
    @Environment(Store.self) private var store
    @Environment(TimerModel.self) private var timer
    var body: some View {
        ViewThatFits(in: .horizontal) { HStack(spacing: 12) { label; Spacer(minLength: 4); action }; VStack(alignment: .leading, spacing: 10) { label; action } }
            .padding(.leading, 18).padding(.trailing, 12).padding(.vertical, 14).frame(maxWidth: .infinity, alignment: .leading).background(Ink.card)
            .overlay(alignment: .leading) { Rectangle().fill(Ink.lime).frame(width: 5) }
            .clipShape(.rect(cornerRadius: 14)).overlay { RoundedRectangle(cornerRadius: 14).strokeBorder(Ink.line) }
    }
    private var label: some View {
        Button { open(o, nav, store) } label: {
            HStack(spacing: 14) {
                Image(systemName: o.category.symbol).font(.title3).frame(width: 28).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) { Text(o.title).font(.headline).lineLimit(2); Text(o.start <= now ? "Now, until \(o.end.time)" : "\(o.start.time) • \(hours(o.minutes))").font(.subheadline).foregroundStyle(Ink.quiet) }
            }
            .multilineTextAlignment(.leading).contentShape(.rect)
        }
        .buttonStyle(.quiet)
    }
    private var action: some View {
        Button { act() } label: { Text(title).font(.subheadline.weight(.semibold)).lineLimit(1).fixedSize().padding(.horizontal, 15).frame(minHeight: 44).foregroundStyle(Ink.onButton).background(Ink.button, in: .rect(cornerRadius: 11)) }.buttonStyle(.quiet)
    }
    private var title: String { switch o.category { case .workout: "Start workout"; case .meal: "Log meal"; case .focus, .study, .work: "Start focus"; default: o.itemID == nil ? "View" : "Mark done" } }
    private func act() {
        switch o.category {
        case .workout: nav.open(.health)
        case .meal: nav.sheet = .addMeal(.suggested(for: o.start))
        case .focus, .study, .work: timer.start(o); nav.tab = .focus
        default: if o.itemID == nil { nav.go(.schedule) } else { store.setDone(o, true) }
        }
    }
}

/// An Avenure item opens its editor; an Apple Calendar event is read only here, so it opens the day.
func open(_ o: Occurrence, _ nav: Nav, _ store: Store) {
    if let i = store.item(o) { nav.sheet = .event(i, o) } else { nav.go(.schedule) }
}

struct OccurrenceRow: View {
    let o: Occurrence
    @Environment(Nav.self) private var nav
    @Environment(Store.self) private var store
    var body: some View { Button { open(o, nav, store) } label: { Row(o.title, icon: o.category.symbol, detail: o.range) }.buttonStyle(.quiet) }
}

private struct Tasks: View {
    let now: Date
    @Environment(Store.self) private var store
    @Environment(Services.self) private var services
    @Environment(Nav.self) private var nav
    var body: some View {
        let end = Calendar.current.date(byAdding: .day, value: 1, to: Calendar.current.startOfDay(for: now))!
        let list = TaskItem.ordered((store.tasks.filter { $0.completedAt == nil } + services.calendar.reminders).filter { ($0.due ?? .distantPast) < end }).prefix(3)
        HStack { Text("Priorities").font(.section); Spacer(); Button("All tasks") { nav.go(.tasks) }.buttonStyle(.quiet).foregroundStyle(Ink.limeText).frame(minHeight: 44) }
        if list.isEmpty { Button { nav.sheet = .task(nil) } label: { Rows { Row("Add a task", icon: "plus") } }.buttonStyle(.quiet) }
        else { Rows { ForEach(Array(list)) { TaskRow(task: $0) } } }
    }
}

struct TaskRow: View {
    let task: TaskItem
    @Environment(Store.self) private var store
    @Environment(Services.self) private var services
    @Environment(Nav.self) private var nav
    private var own: Bool { store.tasks.contains { $0.id == task.id } }
    var body: some View {
        HStack(spacing: 4) {
            Button { toggle() } label: { Image(systemName: task.completedAt == nil ? "circle" : "checkmark.circle.fill").font(.title2).foregroundStyle(task.completedAt == nil ? Ink.text : Ink.limeText).frame(width: 48, height: 54).contentShape(.rect) }
                .buttonStyle(.quiet).accessibilityLabel(task.completedAt == nil ? "Mark \(task.title) done" : "Mark \(task.title) not done")
            Button { if own { nav.sheet = .task(task) } } label: {
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) { if task.priority == .high { Image(systemName: "exclamationmark").foregroundStyle(Ink.amber).accessibilityLabel("High priority") }; Text(task.title).font(.row).strikethrough(task.completedAt != nil) }
                    if let d = task.due { Text(own ? d.relative : d.relative + " · Reminders").font(.subheadline).foregroundStyle(d < .now && task.completedAt == nil ? Ink.amber : Ink.quiet) }
                    else if !own { Text("Reminders").font(.subheadline).foregroundStyle(Ink.quiet) }
                }
                .multilineTextAlignment(.leading).padding(.vertical, 10).frame(maxWidth: .infinity, alignment: .leading).contentShape(.rect)
            }
            .buttonStyle(.quiet)
        }
        .padding(.horizontal, 4)
    }
    private func toggle() {
        guard own else { Task { await services.calendar.complete(task) }; return }
        if task.completedAt == nil { store.save(task.completing(at: .now)) } else { var t = task; t.completedAt = nil; store.save(t) }
    }
}

/// Totals from the person's own records for today. A line appears only when there is something to count.
private struct Summary: View {
    let now: Date; let day: [Occurrence]
    @Environment(Store.self) private var store
    @Environment(Services.self) private var services
    @Environment(Nav.self) private var nav
    var body: some View {
        let focus = FocusStats.total(store.focus, period: .today, now: now)
        let eaten = NutritionHistory.days(store.meals, ending: now, count: 1).first
        let spent = Spending.total(store.expenses, in: Period.today.interval(now, .current), currency: store.profile.currency)
        let done = day.count { $0.done }
        if focus > 0 || (eaten?.mealCount ?? 0) > 0 || spent > 0 || done > 0 || services.health.steps != nil {
            Text("Progress").font(.section)
            Rows {
                if !day.isEmpty { Row("Plan", icon: "checkmark.circle", value: "\(done) of \(day.count)", chevron: false) }
                if focus > 0 { Button { nav.tab = .focus; nav.paths[.focus] = [.focusHistory] } label: { Row("Focus", icon: "target", value: hoursAndMinutes(focus)) }.buttonStyle(.quiet) }
                if let e = eaten, e.mealCount > 0, let kcal = e.totals.amounts[.energy] { Button { nav.open(.health) } label: { Row("Food", icon: "fork.knife", value: "\(e.hasEstimates ? "about " : "")\(Int(kcal.rounded())) kcal") }.buttonStyle(.quiet) }
                if spent > 0 { Button { nav.open(.wallet, .spending) } label: { Row("Spent", icon: "creditcard", value: money(spent, store.profile.currency)) }.buttonStyle(.quiet) }
                if let s = services.health.steps { Row("Steps", icon: "figure.walk", value: Int(s).formatted(), chevron: false) }
                if let s = services.health.sleep { Row("Sleep", icon: "bed.double", value: hoursAndMinutes(s), chevron: false) }
            }
        }
    }
}

// MARK: - Schedule

struct ScheduleView: View {
    @Environment(Store.self) private var store
    @Environment(Services.self) private var services
    @Environment(Nav.self) private var nav
    @State private var date = Date.now
    @State private var choosing = false
    var body: some View {
        let c = Calendar.current
        let monday = c.date(byAdding: .day, value: -((c.component(.weekday, from: date) + 5) % 7), to: c.startOfDay(for: date))!
        let list = store.day(date), clashes = Set(Planner.conflicts(list.filter { !$0.done }).flatMap { [$0.0.id, $0.1.id] })
        Screen(c.isDateInToday(date) ? "Today" : date.formatted(.dateTime.weekday(.wide)), top: .backBrand) {
            Text(date.short).font(.headline)
            HStack(spacing: 6) {
                ForEach(0..<7) { i in
                    let d = c.date(byAdding: .day, value: i, to: monday)!, on = c.isDate(d, inSameDayAs: date)
                    Button { date = d } label: {
                        VStack(spacing: 4) { Text(d.formatted(.dateTime.weekday(.abbreviated))).font(.caption); Text(d.formatted(.dateTime.day())).font(.headline) }.lineLimit(1).minimumScaleFactor(0.6)
                            .frame(maxWidth: .infinity, minHeight: 60).foregroundStyle(on ? .black : Ink.text).background(on ? Ink.lime : Ink.card, in: .rect(cornerRadius: 10)).contentShape(.rect)
                    }
                    .buttonStyle(.quiet).accessibilityLabel(d.formatted(date: .complete, time: .omitted)).accessibilityAddTraits(on ? .isSelected : [])
                }
            }
            .gesture(DragGesture(minimumDistance: 30).onEnded { if abs($0.translation.width) > abs($0.translation.height) { date = c.date(byAdding: .day, value: $0.translation.width < 0 ? 7 : -7, to: date)! } })
            if list.isEmpty {
                Status(symbol: "calendar", title: "Your day is open", text: "Add an event or start a focus session.")
                LinkButton("Start focus") { nav.tab = .focus }.frame(maxWidth: .infinity)
            }
            ForEach(list) { o in card(o, clash: clashes.contains(o.id)) }
            if !Prefs.on.bool(forKey: Prefs.calendar) { Button { Task { if await !services.calendar.connect() { nav.go(.permissions) } } } label: { Rows { Row("Connect Apple Calendar", icon: "calendar.badge.plus", detail: "See your events here and avoid clashes") } }.buttonStyle(.quiet) }
        } trailing: {
            IconButton(symbol: "calendar", label: "Choose a date") { choosing = true }
                .popover(isPresented: $choosing) { DatePicker("Date", selection: $date, displayedComponents: .date).datePickerStyle(.graphical).labelsHidden().padding().frame(minWidth: 320).presentationCompactAdaptation(.popover).onChange(of: date) { choosing = false } }
            MoreMenu()
        } bottom: {
            Button { nav.sheet = .event(new(), nil) } label: { Label("Add event", systemImage: "plus") }.buttonStyle(.main)
        }
    }
    /// The editor starts on the day being looked at.
    private func new() -> PlanItem? {
        guard !Calendar.current.isDateInToday(date) else { return nil }
        return PlanItem(title: "", category: .other, start: Calendar.current.date(bySettingHour: 9, minute: 0, second: 0, of: date)!, minutes: 60, reminder: 10)
    }
    private func card(_ o: Occurrence, clash: Bool) -> some View {
        Button { if let i = store.item(o) { nav.sheet = .event(i, o) } } label: {
            HStack(spacing: 14) {
                RoundedRectangle(cornerRadius: 2).fill(o.done ? Ink.raised : Ink.lime).frame(width: 4, height: 44)
                Image(systemName: o.done ? "checkmark.circle.fill" : o.category.symbol).font(.title3).foregroundStyle(o.done ? Ink.limeText : Ink.text).frame(width: 30).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 4) {
                    Text(o.range).font(.subheadline).foregroundStyle(Ink.quiet)
                    Text(o.title).font(.headline).strikethrough(o.done)
                    if clash { Label("Overlaps another item", systemImage: "exclamationmark.triangle").font(.footnote).foregroundStyle(Ink.amber) }
                    if o.itemID == nil { Text("Apple Calendar").font(.footnote).foregroundStyle(Ink.quiet) }
                }
                .multilineTextAlignment(.leading)
                Spacer(minLength: 0)
                if o.itemID != nil { Image(systemName: "chevron.right").accessibilityHidden(true) }
            }
            .padding(14).background(Ink.card, in: .rect(cornerRadius: 14)).overlay { RoundedRectangle(cornerRadius: 14).strokeBorder(Ink.line) }.contentShape(.rect).accessibilityElement(children: .combine)
        }
        .buttonStyle(.quiet)
        .contextMenu {
            if o.itemID != nil {
                Button(o.done ? "Mark not done" : "Mark done", systemImage: "checkmark") { store.setDone(o, !o.done) }
                if [.focus, .study, .work].contains(o.category) { Button("Start focus", systemImage: "target") { services.timer.start(o); nav.tab = .focus } }
                Button("Remove", systemImage: "trash", role: .destructive) { store.cancel(o) }
            }
        }
        .accessibilityAction(named: o.done ? "Mark not done" : "Mark done") { store.setDone(o, !o.done) }
    }
}

// MARK: - Event editor

struct EventEditor: View {
    let original: PlanItem?; let occurrence: Occurrence?
    var draft: ((PlanItem?) -> Void)?                       // onboarding edits a plan that isn't saved yet
    @State private var i: PlanItem
    @State private var message: String?
    @State private var failed = false
    @State private var asking = false
    @State private var moving = false
    @Environment(Store.self) private var store
    @Environment(Services.self) private var services
    @Environment(\.dismiss) private var dismiss

    init(item: PlanItem?, occurrence: Occurrence?, draft: ((PlanItem?) -> Void)? = nil) {
        // An item without a title is a new one with a chosen day.
        original = item?.title.isEmpty == false ? item : nil; self.occurrence = occurrence; self.draft = draft
        var x = item ?? PlanItem(title: "", category: .other, start: Planner.freeSlot(minutes: 60, from: .now, until: .now.addingTimeInterval(86_400), busy: []) ?? .now, minutes: 60, reminder: 10)
        // A repeating event shows the day that was tapped, not the day it first happened.
        if let occurrence { x.start = occurrence.start }
        _i = State(initialValue: x)
    }
    private var clash: Occurrence? {
        let end = i.start.addingTimeInterval(Double(i.minutes) * 60)
        return store.occurrences(in: DateInterval(start: i.start, end: end)).first { $0.itemID != i.id && !$0.done && $0.start < end && $0.end > i.start }
    }
    var body: some View {
        Screen(original == nil ? "New event" : "Edit event", top: .backBrand) {
            if failed {
                VStack(spacing: 10) {
                    Image(systemName: "exclamationmark.triangle").font(.system(size: 48)).foregroundStyle(Ink.amber).accessibilityHidden(true)
                    Text("Couldn't save changes").font(.title3.weight(.semibold)); Text("Your draft is still here.").foregroundStyle(Ink.quiet)
                }
                .frame(maxWidth: .infinity).padding(.vertical, 12)
            }
            Field("Title", text: $i.title).onChange(of: i.title) { if original == nil, i.category == .other { i.category = Interpreter.category(i.title) } }
            Rows {
                DatePicker(selection: $i.start) { Label(i.category == .workout ? "Workout time" : "Starts", systemImage: i.category.symbol).font(.row) }.padding(.horizontal, 14).frame(minHeight: 56)
                Stepper(value: $i.minutes, in: 5...1440, step: i.minutes < 60 ? 5 : 15) { HStack { Label("Duration", systemImage: "clock").font(.row); Spacer(); Text(hours(i.minutes)).foregroundStyle(Ink.quiet) } }.padding(.horizontal, 14).frame(minHeight: 56)
            }
            if let clash { Label("Overlaps \(clash.title), \(clash.range)", systemImage: "exclamationmark.triangle").font(.subheadline).foregroundStyle(Ink.amber) }
            Picked("Type", Category.allCases.map { ($0, $0.label) }, $i.category)
            Picked("Repeat", Repeat.allCases.map { ($0, $0.label) }, Binding(get: { Repeat(i.recurrence) }, set: { i.recurrence = $0.recurrence(from: i.start) }))
            Picked("Priority", Priority.allCases.map { ($0, $0.label) }, $i.priority)
            Picked("Reminder", [(nil, "None"), (0, "At the start"), (5, "5 min before"), (10, "10 min before"), (30, "30 min before"), (60, "1 hr before")] as [(Int?, String)], $i.reminder)
            TextField("Notes", text: $i.notes, axis: .vertical).textFieldStyle(.plain).lineLimit(3...8).padding(14).background(Ink.card, in: .rect(cornerRadius: 14)).overlay { RoundedRectangle(cornerRadius: 14).strokeBorder(Ink.line) }
            if let message { Text(message).foregroundStyle(Ink.redText) }
            if let original, draft == nil {
                if services.calendar.connected { Button("Copy to Apple Calendar") { if services.calendar.export(i) { message = "Copied to Apple Calendar." } }.buttonStyle(.outline) }
                Button("Delete event") { if original.recurrence == nil { store.remove(original); dismiss() } else { asking = true } }.buttonStyle(Outline(color: Ink.redText))
                    .confirmationDialog("This event repeats.", isPresented: $asking, titleVisibility: .visible) {
                        if let occurrence { Button("Remove only this one") { store.cancel(occurrence); dismiss() } }
                        Button("Delete all", role: .destructive) { store.remove(original); dismiss() }
                    }
            }
        } bottom: {
            Button(failed ? "Retry" : "Save") { save() }.buttonStyle(.main).disabled(i.title.trimmingCharacters(in: .whitespaces).isEmpty)
            if failed { LinkButton("Keep editing") { failed = false } }
        }
        .confirmationDialog("Change the time of", isPresented: $moving, titleVisibility: .visible) { Button("Only this one") { write(onlyThis: true) }; Button("All of them") { write(onlyThis: false) } }
        .interactiveDismissDisabled(i.title != (original?.title ?? "") || i.notes != (original?.notes ?? ""))
    }
    private var movedRepeat: Bool { original?.recurrence != nil && i.recurrence != nil && occurrence.map { $0.start != i.start } == true }
    private func save() { if movedRepeat, draft == nil { moving = true } else { write(onlyThis: false) } }
    private func write(onlyThis: Bool) {
        do {
            var ok = try i.validated()
            if let draft { draft(ok); dismiss(); return }
            if let original, let occurrence, original.recurrence != nil, i.recurrence != nil {
                // `i.start` is this occurrence's; the series keeps its own first day and moves by the same amount.
                ok.start = onlyThis ? original.start : original.start.addingTimeInterval(i.start.timeIntervalSince(occurrence.start))
                if onlyThis { ok = ok.moving(day: occurrence.day, to: i.start) }
            }
            if store.save(ok) {
                if services.alerts.allowed == nil, ok.reminder != nil { Task { await services.alerts.ask() } }   // asked when it first matters
                dismiss()
            } else { store.problem = nil; failed = true }
        } catch { message = error.localizedDescription }
    }
}

enum Repeat: CaseIterable, Hashable {
    case never, daily, weekdays, weekly, biweekly, monthly
    var label: String { switch self { case .never: "Never"; case .daily: "Every day"; case .weekdays: "Weekdays"; case .weekly: "Every week"; case .biweekly: "Every 2 weeks"; case .monthly: "Every month" } }
    init(_ r: Recurrence?) {
        switch r?.frequency { case nil: self = .never; case .daily: self = .daily; case .monthly: self = .monthly
        case .weekly: self = r!.weekdays == [2, 3, 4, 5, 6] ? .weekdays : r!.interval == 2 ? .biweekly : .weekly }
    }
    func recurrence(from start: Date) -> Recurrence? {
        switch self { case .never: nil; case .daily: Recurrence(.daily); case .weekdays: Recurrence(.weekly, weekdays: [2, 3, 4, 5, 6]); case .weekly: Recurrence(.weekly)
        case .biweekly: Recurrence(.weekly, interval: 2); case .monthly: Recurrence(.monthly) }
    }
}

// MARK: - Tasks

struct TasksView: View {
    @Environment(Store.self) private var store
    @Environment(Services.self) private var services
    @Environment(Nav.self) private var nav
    @State private var done = false
    var body: some View {
        let list = done ? store.tasks.filter { $0.completedAt != nil }.sorted { $0.completedAt! > $1.completedAt! } : TaskItem.ordered(store.tasks.filter { $0.completedAt == nil } + services.calendar.reminders)
        Screen("Tasks", top: .backBrand) {
            Segments(options: [(false, "Open"), (true, "Done")], choice: $done)
            if list.isEmpty { Status(symbol: "checklist", title: done ? "Nothing finished yet" : "No open tasks", text: done ? "Finished tasks appear here." : "Add one, or ask in Talk.") }
            else { Rows { ForEach(list) { TaskRow(task: $0) } } }
        } bottom: { Button { nav.sheet = .task(nil) } label: { Label("Add task", systemImage: "plus") }.buttonStyle(.main) }
    }
}

struct TaskEditor: View {
    let original: TaskItem?
    @State private var t: TaskItem
    @Environment(Store.self) private var store
    @Environment(\.dismiss) private var dismiss
    init(task: TaskItem?) { original = task; _t = State(initialValue: task ?? TaskItem(title: "")) }
    var body: some View {
        Screen(original == nil ? "New task" : "Edit task", top: .backBrand) {
            Field("Task", text: $t.title)
            Rows {
                Toggle(isOn: Binding(get: { t.due != nil }, set: { t.due = $0 ? Calendar.current.date(bySettingHour: 17, minute: 0, second: 0, of: .now) : nil; if !$0 { t.recurrence = nil } })) { Text("Due date").font(.row) }.tint(Color(red: 0.70, green: 0.86, blue: 0.1)).padding(.horizontal, 14).frame(minHeight: 54)
                if let due = t.due { DatePicker(selection: Binding(get: { due }, set: { t.due = $0 })) { Text("Due").font(.row) }.padding(.horizontal, 14).frame(minHeight: 54) }
            }
            if let due = t.due { Picked("Repeat", Repeat.allCases.map { ($0, $0.label) }, Binding(get: { Repeat(t.recurrence) }, set: { t.recurrence = $0.recurrence(from: due) })) }
            Picked("Priority", Priority.allCases.map { ($0, $0.label) }, $t.priority)
            TextField("Notes", text: $t.notes, axis: .vertical).textFieldStyle(.plain).lineLimit(3...8).padding(14).background(Ink.card, in: .rect(cornerRadius: 14)).overlay { RoundedRectangle(cornerRadius: 14).strokeBorder(Ink.line) }
            Button("Find time for it") { schedule() }.buttonStyle(.outline).disabled(blank)
            if let original { Button("Delete task") { if store.remove(original) { dismiss() } }.buttonStyle(Outline(color: Ink.redText)) }
        } bottom: { Button("Save") { t.title = String(t.title.prefix(120)); if store.save(t) { dismiss() } }.buttonStyle(.main).disabled(blank) }
    }
    private var blank: Bool { t.title.trimmingCharacters(in: .whitespaces).isEmpty }
    /// Puts the task into the first gap in waking hours over the next week.
    private func schedule() {
        let c = Calendar.current, p = store.profile, m = t.minutes ?? 30
        for d in 0..<7 {
            let day = c.date(byAdding: .day, value: d, to: c.startOfDay(for: .now))!
            let from = max(.now, day.addingTimeInterval(Double(p.wake + 60) * 60)), until = day.addingTimeInterval(Double(p.bed > p.wake ? p.bed - 30 : 1410) * 60)
            if let s = Planner.freeSlot(minutes: m, from: from, until: until, busy: store.day(day)) {
                t.title = String(t.title.prefix(120)); t.due = s
                if store.save(t), store.save(PlanItem(title: t.title, category: Interpreter.category(t.title), start: s, minutes: m, priority: t.priority, reminder: 10)) { dismiss() }
                return
            }
        }
        store.problem = "There is no free time in the next week."
    }
}

// MARK: - Review changes

struct ReviewChanges: View {
    let changes: [Change]
    @State private var off: Set<String> = []
    @Environment(Store.self) private var store
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        let day = store.day(changes.first?.occurrence.start ?? .now).filter { o in !o.done && (o.end > .now || changes.contains { $0.id == o.id }) }
        Screen("Review changes", top: .brand, note: "Avenure can update your schedule to better fit your day.") {
            Rows {
                ForEach(day) { o in
                    if let c = changes.first(where: { $0.id == o.id }) {
                        Button { if off.remove(c.id) == nil { off.insert(c.id) } } label: {
                            HStack(spacing: 14) {
                                Image(systemName: o.category.symbol).font(.title3).frame(width: 30).accessibilityHidden(true)
                                VStack(alignment: .leading, spacing: 3) { Text(o.title).font(.row); Text(off.contains(c.id) ? "Keep as is" : c.reason).font(.subheadline).foregroundStyle(Ink.quiet) }.multilineTextAlignment(.leading)
                                Spacer(minLength: 6)
                                Text(o.start.time).font(.subheadline)
                                if !off.contains(c.id) { Image(systemName: "arrow.right").font(.caption).accessibilityLabel("to"); Text(c.to.time).font(.subheadline.weight(.semibold)).foregroundStyle(.black).padding(.horizontal, 9).padding(.vertical, 5).background(Ink.lime, in: .rect(cornerRadius: 10)) }
                            }
                            .padding(14).contentShape(.rect).accessibilityElement(children: .combine)
                        }
                        .buttonStyle(.quiet).accessibilityHint("Switches between moving and keeping this item")
                    } else { Row(o.title, icon: o.category.symbol, detail: o.itemID == nil ? "Apple Calendar" : "Unchanged", value: o.start.time, chevron: false) }
                }
            }
            Button("Apply changes") { if store.apply(changes.filter { !off.contains($0.id) }) { dismiss() } }.buttonStyle(.main).disabled(off.count == changes.count)
            Button("Keep original") { dismiss() }.buttonStyle(.outline)
        } trailing: { IconButton(symbol: "xmark", label: "Close") { dismiss() } }
    }
}

// MARK: - Notifications, weather

struct NoticesView: View {
    @Environment(Store.self) private var store
    @Environment(Services.self) private var services
    @Environment(Nav.self) private var nav
    @State private var unread = false
    var body: some View {
        let list = store.notices.filter { !unread || !$0.read }.sorted { $0.at > $1.at }
        Screen("Notifications", top: .backBrand) {
            Segments(options: [(false, "All"), (true, "Unread")], choice: $unread)
            if services.alerts.allowed != true {
                Button { Task { if await !services.alerts.ask() { nav.go(.permissions) } } } label: { Rows { Row("Turn on reminders", icon: "bell.badge", detail: "Get told before things start") } }.buttonStyle(.quiet)
            }
            if list.isEmpty { Status(symbol: "bell", title: "All caught up", text: "Missed items appear here.") }
            else {
                HStack { Text("Recent").font(.headline); Spacer(); Button("Mark all read") { store.save(list.filter { !$0.read }.map { var n = $0; n.read = true; return n }) }.buttonStyle(.quiet).foregroundStyle(Ink.limeText).frame(minHeight: 44) }
            }
            ForEach(list) { n in
                Button { var x = n; x.read = true; store.save(x); nav.go(.schedule) } label: {
                    HStack(spacing: 14) {
                        Image(systemName: "bell").font(.title3).frame(width: 30).accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 4) { Text(n.title).font(.row); Text(n.body).font(.subheadline).foregroundStyle(Ink.quiet) }.multilineTextAlignment(.leading)
                        Spacer(minLength: 0)
                        VStack(alignment: .trailing, spacing: 8) { Text(Calendar.current.isDateInToday(n.at) ? n.at.time : n.at.short).font(.footnote).foregroundStyle(Ink.quiet); Circle().fill(n.read ? .clear : Ink.red).frame(width: 9, height: 9).accessibilityLabel(n.read ? "Read" : "Unread") }
                    }
                    .padding(14).background(Ink.card, in: .rect(cornerRadius: 14)).overlay { RoundedRectangle(cornerRadius: 14).strokeBorder(Ink.line) }.contentShape(.rect).accessibilityElement(children: .combine)
                }
                .buttonStyle(.quiet).contextMenu { Button("Delete", systemImage: "trash", role: .destructive) { store.remove(n) } }
            }
        } trailing: { IconButton(symbol: "gearshape", label: "Notification settings") { nav.go(.reminderSettings) } }
    }
}

struct WeatherView: View {
    @Environment(Services.self) private var services
    @Environment(Store.self) private var store
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        let w = services.weather, metric = store.profile.metric
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 12) { BackButton { dismiss() }; Brand(); Spacer() }.foregroundStyle(.white)
                Text("Weather").font(.screen).foregroundStyle(.white).accessibilityAddTraits(.isHeader)
                if let s = w.current {
                    VStack(alignment: .leading, spacing: 6) {
                        Label(w.placeName ?? "Your area", systemImage: "location").labelStyle(.titleAndIcon).font(.headline)
                        Text(WeatherService.degrees(s.temperature, metric: metric)).font(.system(size: 60, weight: .semibold))
                        Label(s.condition.label, systemImage: s.condition.symbol(isDay: s.isDay)).font(.headline)
                        Text("Feels like \(WeatherService.degrees(s.apparentTemperature, metric: metric))").font(.subheadline)
                    }
                    .foregroundStyle(.white).shadow(color: .black.opacity(0.6), radius: 6).padding(.bottom, 90)
                    Text("Hourly").font(.headline)
                    Card { ScrollView(.horizontal) { HStack(spacing: 20) { ForEach(s.hours, id: \.time) { h in
                        VStack(spacing: 9) { Text(h.time.formatted(.dateTime.hour())).font(.footnote); Image(systemName: WeatherCondition(code: h.code).symbol(isDay: day(h.time, s))).symbolRenderingMode(.multicolor).frame(height: 22); Text(WeatherService.degrees(h.temperature, metric: metric)).font(.subheadline.weight(.semibold)) }
                            .accessibilityElement(children: .ignore).accessibilityLabel("\(h.time.formatted(.dateTime.hour())), \(WeatherCondition(code: h.code).label), \(WeatherService.degrees(h.temperature, metric: metric))")
                    } } }.scrollIndicators(.hidden) }
                    Text("3 day forecast").font(.headline)
                    Rows { ForEach(Array(s.days.dropFirst().prefix(3)), id: \.date) { d in
                        HStack { Text(d.date.formatted(.dateTime.weekday(.abbreviated))).frame(width: 56, alignment: .leading); Spacer(); Image(systemName: WeatherCondition(code: d.code).symbol(isDay: true)).symbolRenderingMode(.multicolor).accessibilityLabel(WeatherCondition(code: d.code).label); Spacer()
                            Text("\(WeatherService.degrees(d.high, metric: metric)) / \(WeatherService.degrees(d.low, metric: metric))") }.padding(.horizontal, 14).frame(minHeight: 48).accessibilityElement(children: .combine)
                    } }
                    Text("Updated \(s.fetchedAt.time). Weather data by Open-Meteo.com (CC BY 4.0).").font(.footnote).foregroundStyle(Ink.quiet)
                    Button("Turn off weather") { w.setEnabled(false) }.buttonStyle(.outline)
                } else {
                    Spacer(minLength: 250)
                    if case .failed(let why) = w.status { Text(why).foregroundStyle(Ink.quiet) }
                    if w.isEnabled {
                        if w.status == .locating || w.status == .loading { ProgressView("Getting your forecast…").frame(maxWidth: .infinity) }
                        else { Button("Try again") { Task { await w.refresh(userAsked: true) } }.buttonStyle(.main) }
                        Button("Turn off weather") { w.setEnabled(false) }.buttonStyle(.outline)
                    } else {
                        Text("See the forecast beside your day. Your position is rounded to about 11 km and sent to Open-Meteo, with nothing that identifies you.").foregroundStyle(Ink.quiet)
                        Button("Turn on weather") { w.setEnabled(true) }.buttonStyle(.main)
                    }
                }
            }
            .padding(.horizontal, 20).padding(.bottom, 24).frame(maxWidth: 620).frame(maxWidth: .infinity)
            .background(alignment: .top) { Hero(name: hero).frame(height: 500).padding(.top, -70) }
        }
        .scrollIndicators(.hidden).background(Ink.ground).foregroundStyle(Ink.text).toolbar(.hidden)
        #if os(iOS)
        .navigationBarBackButtonHidden()
        #endif
    }
    private var hero: String {
        guard let s = services.weather.current else { return "hero-winter" }
        return !s.isDay ? "hero-night" : [.clear, .mostlyClear].contains(s.condition) ? "hero-sunrise" : "hero-winter"
    }
    private func day(_ t: Date, _ s: WeatherSnapshot) -> Bool {
        s.days.first { Calendar.current.isDate($0.date, inSameDayAs: t) }.map { t >= $0.sunrise && t < $0.sunset } ?? true
    }
}
