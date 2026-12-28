import AvenureKit
import SwiftUI

struct FocusView: View {
    @Environment(TimerModel.self) private var timer
    @Environment(Store.self) private var store
    @Environment(Services.self) private var services
    @Environment(Nav.self) private var nav
    @Environment(\.still) private var still
    @State private var title = ""
    @State private var minutes = 25
    @State private var rounds = 1

    var body: some View {
        Screen(top: .brand) {
            if let f = timer.focus { running(f) } else { idle }
        } trailing: {
            IconButton(symbol: "chart.bar", label: "Focus history") { nav.go(.focusHistory) }
        }
    }

    private func running(_ f: FocusTimer) -> some View {
        VStack(spacing: 22) {
            TimelineView(.periodic(from: .now, by: 1)) { t in
                let left = Int(f.remaining(t.date).rounded(.up)), clock = String(format: "%d:%02d", left / 60, left % 60)
                ZStack {
                    Circle().stroke(Ink.raised, lineWidth: 10)
                    Circle().trim(from: 0, to: 1 - f.progress(t.date)).stroke(Ink.lime, style: StrokeStyle(lineWidth: 10, lineCap: .round)).rotationEffect(.degrees(-90))
                        .animation(still ? nil : .linear(duration: 1), value: left)
                    Text(clock).font(.system(size: 78, weight: .regular)).monospacedDigit().minimumScaleFactor(0.4).lineLimit(1).padding(30).contentTransition(still ? .identity : .numericText(countsDown: true))
                }
                .accessibilityElement(children: .ignore).accessibilityLabel(f.onBreak ? "Break time left" : "Focus time left").accessibilityValue("\(left / 60) minutes \(left % 60) seconds")
                .onChange(of: t.date) { timer.tick(t.date) }
            }
            .aspectRatio(1, contentMode: .fit).frame(maxWidth: 380).padding(.top, 26)
            VStack(spacing: 10) {
                Text(f.onBreak ? "Break" : f.title).font(.title.weight(.semibold)).multilineTextAlignment(.center)
                Text("Session \(f.round) of \(f.rounds)" + (f.isPaused ? " · Paused" : "")).foregroundStyle(Ink.quiet)
            }
            .accessibilityElement(children: .combine)
            HStack(spacing: 12) {
                Button { timer.toggle() } label: { Label(f.isPaused ? "Resume" : "Pause", systemImage: f.isPaused ? "play.fill" : "pause.fill") }.buttonStyle(.main)
                Button { timer.end() } label: { Label("End", systemImage: "stop.fill") }.buttonStyle(Outline(filled: true))
            }
        }
        .frame(maxWidth: .infinity).sensoryFeedback(.impact, trigger: f.isPaused).sensoryFeedback(.success, trigger: f.round)
    }

    @ViewBuilder private var idle: some View {
        if let s = timer.lastFinished {
            Card { HStack(spacing: 14) { Image(systemName: "checkmark.circle.fill").font(.title).foregroundStyle(Ink.limeText); VStack(alignment: .leading) { Text(s.completed ? "Session complete" : "Session saved").font(.headline); Text("\(s.title) · \(hoursAndMinutes(s.seconds))").foregroundStyle(Ink.quiet) } } }
        }
        ZStack {
            Circle().stroke(Ink.raised, lineWidth: 10)
            VStack(spacing: 4) { Text("\(minutes):00").font(.system(size: 78)).monospacedDigit().minimumScaleFactor(0.4).lineLimit(1); if rounds > 1 { Text("\(rounds) sessions, 5 min breaks").foregroundStyle(Ink.quiet) } }.padding(30)
        }
        .aspectRatio(1, contentMode: .fit).frame(maxWidth: 300).frame(maxWidth: .infinity).padding(.top, 10).accessibilityElement(children: .combine)
        Field("What are you working on?", text: $title)
        Rows {
            Stepper(value: $minutes, in: 5...120, step: 5) { HStack { Text("Length").font(.row); Spacer(); Text("\(minutes) min").foregroundStyle(Ink.quiet) } }.padding(.horizontal, 14).frame(minHeight: 54)
            Stepper(value: $rounds, in: 1...8) { HStack { Text("Sessions").font(.row); Spacer(); Text("\(rounds)").foregroundStyle(Ink.quiet) } }.padding(.horizontal, 14).frame(minHeight: 54)
        }
        Button("Start focus") {
            let t = title.trimmingCharacters(in: .whitespaces)
            timer.start(t.isEmpty ? "Focus" : String(t.prefix(80)), category: Interpreter.category(t) == .study ? .study : .focus, minutes: minutes, rounds: rounds); title = ""
            if services.alerts.allowed == nil { Task { await services.alerts.ask() } }
        }
        .buttonStyle(.main)
        let next = store.day(.now).filter { [.focus, .study, .work].contains($0.category) && !$0.done && $0.end > .now && $0.itemID != nil }
        if !next.isEmpty {
            Text("Planned today").font(.section)
            Rows { ForEach(next) { o in Button { timer.start(o) } label: { Row(o.title, icon: o.category.symbol, detail: o.range, value: "Start") }.buttonStyle(.quiet) } }
        }
    }
}

struct FocusHistoryView: View {
    @Environment(Store.self) private var store
    @State private var period = Period.week
    var body: some View {
        let now = Date.now, bars = FocusStats.bars(store.focus, period: period, now: now), total = bars.reduce(0) { $0 + $1.value }
        let i = period.interval(now, .current), list = store.focus.filter { i.contains($0.startedAt) }.sorted { $0.startedAt > $1.startedAt }
        Screen("Focus", top: .backBrand) {
            Segments(options: [Period.today, .week, .month].map { ($0, $0.label) }, choice: $period)
            VStack(alignment: .leading, spacing: 2) { Text(hoursAndMinutes(total)).font(.system(size: 38, weight: .bold)); Text(period == .today ? "Focused time today" : "Focused time this \(period.rawValue)").foregroundStyle(Ink.quiet) }.accessibilityElement(children: .combine)
            Bars(bars: bars, label: { period.name($0) }, value: hoursAndMinutes, spoken: "Focused time")
            Text("Recent sessions").font(.section)
            if list.isEmpty { Text("Finished sessions appear here.").foregroundStyle(Ink.quiet) }
            ForEach(list.prefix(50)) { s in
                Rows { Row(s.title, icon: s.category.symbol, detail: "\(hoursAndMinutes(s.seconds)) · \(s.startedAt.relative)" + (s.completed ? "" : " · Ended early"), chevron: false) }
                    .contextMenu { Button("Delete", systemImage: "trash", role: .destructive) { store.remove(s) } }
            }
        }
    }
}

extension Period {
    func name(_ d: Date) -> String {
        switch self {
        case .today: d.formatted(.dateTime.hour())
        case .week: d.formatted(.dateTime.weekday(.abbreviated))
        case .month: d.formatted(.dateTime.month(.abbreviated).day())
        case .year: d.formatted(.dateTime.month(.narrow))
        }
    }
}
