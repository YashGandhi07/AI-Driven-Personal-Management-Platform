import AvenureKit
import SwiftUI

struct HealthView: View {
    enum Part: String, CaseIterable { case workout, nutrition, cook }
    @AppStorage("healthPart") private var part = Part.workout
    @Environment(Store.self) private var store
    @Environment(Nav.self) private var nav
    var body: some View {
        Screen("Health", top: .brand) {
            Segments(options: Part.allCases.map { ($0, $0.rawValue.capitalized) }, choice: $part, lime: false)
            switch part {
            case .workout: WorkoutPart()
            case .nutrition: NutritionPart()
            case .cook: CookPart()
            }
        } trailing: {
            IconButton(symbol: "calendar", label: part == .workout ? "Workout progress" : "Meal planner") { nav.go(part == .workout ? .progress : .planner) }
            IconButton(symbol: "bell", label: "Notifications", badge: store.notices.contains { !$0.read }) { nav.go(.notifications) }
        }
    }
}

extension Exercise {
    var photo: String {
        switch id { case "bench", "squat", "rdl": "exercise-barbell"; case "pullup": "exercise-pullup"; case "goblet": "exercise-kettlebell"; default: equipment == .bodyweight ? "exercise-floor" : "exercise-dumbbell" }
    }
    var symbol: String { switch area { case "core": "figure.core.training"; case "lower": "figure.strengthtraining.functional"; default: equipment == .bodyweight ? "figure.wrestling" : "dumbbell" } }
}

private struct WorkoutPart: View {
    @Environment(Store.self) private var store
    @Environment(TimerModel.self) private var timer
    @Environment(Services.self) private var services
    @Environment(Nav.self) private var nav
    /// The plan after the one done last, so the week rotates.
    private var plan: WorkoutPlan? {
        let all = store.workoutPlans
        guard let last = store.workouts.max(by: { $0.startedAt < $1.startedAt }), let i = all.firstIndex(where: { $0.id == last.planID }) else { return all.first }
        return all[(i + 1) % all.count]
    }
    var body: some View {
        if let w = timer.workout {
            Button { nav.sheet = .exercise } label: { Rows { Row("Continue \(w.name)", icon: "play.circle", detail: "\(w.doneSets) sets done · started \(w.startedAt.relative)") } }.buttonStyle(.quiet)
        }
        if let plan {
            Photo(name: "exercise-dumbbell", symbol: "dumbbell").frame(height: 280)
                .overlay { LinearGradient(colors: [.clear, .black.opacity(0.85)], startPoint: .center, endPoint: .bottom) }
                .overlay(alignment: .bottom) {
                    VStack(alignment: .leading, spacing: 12) {
                        Button { nav.go(.workout(plan.id)) } label: {
                            HStack { VStack(alignment: .leading, spacing: 2) { Text(plan.name).font(.title.weight(.bold)); Text("\(plan.items.count) exercises · \(plan.minutes) min").font(.subheadline) }; Spacer(); Image(systemName: "chevron.right") }.foregroundStyle(.white).contentShape(.rect)
                        }
                        .buttonStyle(.quiet)
                        Button("Start workout") { timer.begin(plan); nav.sheet = .exercise }.buttonStyle(.main).disabled(timer.workout != nil).environment(\.colorScheme, .dark)
                    }
                    .padding(14)
                }
                .clipShape(.rect(cornerRadius: 16)).overlay { RoundedRectangle(cornerRadius: 16).strokeBorder(Ink.line) }
            Rows { ForEach(plan.items) { i in if let e = Exercise.named(i.exercise) {
                NavigationLink(value: Route.workout(plan.id)) { Row(e.name, icon: e.symbol, detail: "\(i.sets) sets × \(i.reps) reps") }.buttonStyle(.quiet)
            } } }
            let others = store.workoutPlans.filter { $0.id != plan.id }
            if !others.isEmpty {
                Text("Other workouts").font(.section)
                Rows { ForEach(others) { p in NavigationLink(value: Route.workout(p.id)) { Row(p.name, icon: "dumbbell", detail: "\(p.items.count) exercises · \(p.minutes) min") }.buttonStyle(.quiet) } }
            }
        }
        if services.health.state == .off {
            Button { Task { await services.health.connect() } } label: { Rows { Row("Connect Apple Health", icon: "heart.text.square", detail: "See steps, energy and sleep. They stay on this device.") } }.buttonStyle(.quiet)
        } else if services.health.state == .failed {
            Text("Apple Health couldn't be connected on this build.").foregroundStyle(Ink.quiet)
        } else if services.health.state == .on {
            let h = services.health
            Text("Today").font(.section)
            Rows {
                Row("Steps", icon: "figure.walk", value: h.steps.map { Int($0).formatted() } ?? "No data", chevron: false)
                Row("Active energy", icon: "flame", value: h.energy.map { "\(Int($0)) kcal" } ?? "No data", chevron: false)
                Row("Sleep", icon: "bed.double", value: h.sleep.map(hoursAndMinutes) ?? "No data", chevron: false)
            }
        }
    }
}

/// A plan can be changed freely; changing a suggested one saves it as the person's own.
struct WorkoutPlanView: View {
    let id: UUID
    @Environment(Store.self) private var store
    @Environment(TimerModel.self) private var timer
    @Environment(Nav.self) private var nav
    @Environment(\.dismiss) private var dismiss
    @State private var plan: WorkoutPlan?
    var body: some View {
        Screen(plan?.name ?? "Workout") {
            if let p = plan {
                Text("\(p.items.count) exercises · about \(p.minutes) min").foregroundStyle(Ink.quiet)
                Rows { HStack { Text("Name").font(.row); TextField("Name", text: Binding(get: { p.name }, set: { plan?.name = String($0.prefix(40)) })).multilineTextAlignment(.trailing).textFieldStyle(.plain) }.padding(.horizontal, 14).frame(minHeight: 54) }
                ForEach(Array(p.items.enumerated()), id: \.element.id) { i, item in
                    if let e = Exercise.named(item.exercise) {
                        Card { VStack(alignment: .leading, spacing: 8) {
                            HStack {
                                VStack(alignment: .leading, spacing: 2) { Text(e.name).font(.headline); Text(e.muscles).font(.subheadline).foregroundStyle(Ink.quiet) }
                                Spacer()
                                Menu {
                                    if i > 0 { Button("Move up", systemImage: "arrow.up") { plan?.items.swapAt(i, i - 1) } }
                                    if i < p.items.count - 1 { Button("Move down", systemImage: "arrow.down") { plan?.items.swapAt(i, i + 1) } }
                                    Button("Remove", systemImage: "trash", role: .destructive) { plan?.items.remove(at: i) }
                                } label: { Image(systemName: "ellipsis").frame(width: 44, height: 44).contentShape(.rect) }.menuStyle(.button).buttonStyle(.quiet).accessibilityLabel("Change \(e.name)")
                            }
                            Stepper("\(item.sets) sets", value: Binding(get: { item.sets }, set: { plan?.items[i].sets = $0 }), in: 1...10)
                            Stepper("\(item.reps) reps", value: Binding(get: { item.reps }, set: { plan?.items[i].reps = $0 }), in: 1...50)
                            ForEach(e.cues, id: \.self) { Text("• " + $0).font(.footnote).foregroundStyle(Ink.quiet) }
                        } }
                    }
                }
                Menu { ForEach(Exercise.library.filter { e in !p.items.contains { $0.exercise == e.id } }) { e in Button(e.name) { plan?.items.append(.init(e.id, sets: 3, reps: 8)) } } }
                    label: { Label("Add exercise", systemImage: "plus.circle").font(.headline).frame(maxWidth: .infinity, minHeight: 54).overlay { RoundedRectangle(cornerRadius: 14).strokeBorder(Ink.strongLine) }.contentShape(.rect) }.menuStyle(.button).buttonStyle(.quiet)
                Rows { Stepper(value: Binding(get: { p.restSeconds }, set: { plan?.restSeconds = $0 }), in: 15...300, step: 15) { HStack { Text("Rest").font(.row); Spacer(); Text("\(p.restSeconds) s").foregroundStyle(Ink.quiet) } }.padding(.horizontal, 14).frame(minHeight: 54) }
                if store.plans.contains(where: { $0.id == p.id }) { Button("Go back to the suggested plan") { store.remove(p); dismiss() }.buttonStyle(.outline) }
            }
        } bottom: {
            if let p = plan {
                if p != store.workoutPlans.first(where: { $0.id == id }) { Button("Save changes") { store.save(p) }.buttonStyle(.main).disabled(p.items.isEmpty || p.name.isEmpty) }
                else { Button("Start workout") { timer.begin(p); nav.sheet = .exercise }.buttonStyle(.main).disabled(timer.workout != nil) }
            }
        }
        .onAppear { plan = plan ?? store.workoutPlans.first { $0.id == id } }
    }
}

/// The running workout. It is saved after every tap, so leaving this screen or losing the app loses nothing.
struct ExerciseView: View {
    @Environment(Store.self) private var store
    @Environment(TimerModel.self) private var timer
    @Environment(Services.self) private var services
    @Environment(\.dismiss) private var dismiss
    @State private var index = 0
    @State private var finished = false
    @State private var asking = false
    private var kg: Bool { store.profile.training.kilograms }
    var body: some View {
        if let w = timer.workout, !w.exercises.isEmpty {
            if finished { complete(w) } else { exercise(w, min(index, w.exercises.count - 1)) }
        } else {
            Screen { Status(symbol: "dumbbell", title: "No workout running", text: "Start one from Health.") }
        }
    }
    private func exercise(_ w: WorkoutSession, _ i: Int) -> some View {
        let done = w.exercises[i], e = Exercise.named(done.exercise), last = i == w.exercises.count - 1
        return ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                ZStack {
                    HStack { BackButton { if index > 0 { index -= 1 } else { dismiss() } }; Spacer()
                        Button("End") { asking = true }.buttonStyle(.quiet).frame(minWidth: 44, minHeight: 44)
                            .confirmationDialog("End this workout?", isPresented: $asking, titleVisibility: .visible) {
                                if w.doneSets > 0 { Button("Finish and review") { finished = true } }
                                Button("Discard workout", role: .destructive) { _ = timer.finishWorkout(save: false); dismiss() }
                            } }
                    VStack(spacing: 12) { Text("Exercise \(i + 1) of \(w.exercises.count)").font(.headline); Dashes(count: w.exercises.count, on: i + 1).frame(width: 220) }
                }
                Text(e?.name ?? done.exercise).font(.screen).accessibilityAddTraits(.isHeader)
                Photo(name: e?.photo ?? "", symbol: e?.symbol ?? "dumbbell").frame(height: 250).clipShape(.rect(cornerRadius: 14))
                if let e { Text(e.cues.joined(separator: " ")).font(.subheadline).foregroundStyle(Ink.quiet) }
                Rows { ForEach(Array(done.sets.enumerated()), id: \.offset) { n, s in setRow(i, n, s, w) } }
                HStack {
                    Button("Add set") { timer.change { $0.exercises[i].sets.append(.init(kg: done.sets.last?.kg ?? 0, reps: done.sets.last?.reps ?? 8)) } }.buttonStyle(.quiet).foregroundStyle(Ink.limeText).frame(minHeight: 44).disabled(done.sets.count >= 12)
                    Spacer()
                    if done.sets.count > 1 { Button("Remove last") { timer.change { $0.exercises[i].sets.removeLast() } }.buttonStyle(.quiet).foregroundStyle(Ink.quiet).frame(minHeight: 44) }
                }
                rest
            }
            .padding(.horizontal, 20).padding(.vertical, 14).frame(maxWidth: 620).frame(maxWidth: .infinity)
        }
        .scrollIndicators(.hidden).background(Ink.ground).foregroundStyle(Ink.text)
        .safeAreaInset(edge: .bottom) { Button(last ? "Finish workout" : "Next exercise") { if last { finished = true } else { index += 1 } }.buttonStyle(.main).disabled(last && w.doneSets == 0).padding(.horizontal, 20).padding(.vertical, 10).frame(maxWidth: 620).background(Ink.ground) }
        .onAppear { if index == 0, let first = w.exercises.firstIndex(where: { !$0.sets.allSatisfy(\.done) }) { index = first } }
        .sensoryFeedback(.success, trigger: w.doneSets)
    }
    private func setRow(_ i: Int, _ n: Int, _ s: WorkoutSession.SetEntry, _ w: WorkoutSession) -> some View {
        HStack(spacing: 8) {
            Text("Set \(n + 1)").font(.row).fixedSize()
            Spacer(minLength: 2)
            Amount(text: Weight.label(s.kg, kilograms: kg), name: "Weight") { up in
                timer.change { let shown = Weight.shown($0.exercises[i].sets[n].kg, kilograms: kg) + (up ? 1 : -1) * (kg ? 2.5 : 5); $0.exercises[i].sets[n].kg = Weight.stored(min(max(0, shown), 1000), kilograms: kg) }
            }
            Amount(text: "\(s.reps) reps", name: "Repetitions") { up in timer.change { $0.exercises[i].sets[n].reps = min(max(1, $0.exercises[i].sets[n].reps + (up ? 1 : -1)), 100) } }
            Button {
                timer.change { $0.exercises[i].sets[n].done.toggle() }
                if !s.done { timer.rest(store.workoutPlans.first { $0.id == w.planID }?.restSeconds ?? 90) }
            } label: { Image(systemName: s.done ? "checkmark.circle.fill" : "circle").symbolRenderingMode(.palette).foregroundStyle(s.done ? .black : Ink.text, Ink.lime).font(.title).frame(width: 44, height: 44).contentShape(.rect) }
                .buttonStyle(.quiet).accessibilityLabel("Set \(n + 1) done").accessibilityAddTraits(s.done ? .isSelected : [])
        }
        .padding(.leading, 14).padding(.trailing, 6).padding(.vertical, 5)
    }
    @ViewBuilder private var rest: some View {
        TimelineView(.periodic(from: .now, by: 1)) { t in
            let left = max(0, Int((timer.restUntil ?? t.date).timeIntervalSince(t.date).rounded(.up)))
            if left > 0 {
                Card { HStack { Text("Rest").font(.row); Spacer(); Text("\(left / 60):\(String(format: "%02d", left % 60))").font(.system(size: 38, weight: .semibold)).monospacedDigit(); Spacer()
                    Button { timer.skipRest() } label: { Image(systemName: "forward.end.circle").font(.system(size: 38, weight: .light)).foregroundStyle(Ink.limeText).frame(width: 48, height: 48) }.buttonStyle(.quiet).accessibilityLabel("Skip rest") } }
            }
        }
    }
    private func complete(_ w: WorkoutSession) -> some View {
        let done = w.doneExercises, minutes = Int(((w.endedAt ?? .now).timeIntervalSince(w.startedAt) / 60).rounded())
        return Screen {
            VStack(spacing: 10) {
                Image(systemName: "checkmark.circle").font(.system(size: 78, weight: .light)).foregroundStyle(Ink.limeText).accessibilityHidden(true)
                Text("Workout complete").font(.screen).accessibilityAddTraits(.isHeader); Text(w.name).font(.title2.weight(.semibold))
                HStack { figure("\(minutes)", "min"); Divider().frame(height: 48); figure("\(done.count)", "exercises"); Divider().frame(height: 48); figure("\(w.doneSets)", "sets") }.padding(.vertical, 8)
            }
            .frame(maxWidth: .infinity).multilineTextAlignment(.center)
            Rows { ForEach(done) { d in let e = Exercise.named(d.exercise)
                HStack(spacing: 14) { Photo(name: e?.photo ?? "", symbol: e?.symbol ?? "dumbbell").frame(width: 96, height: 66)
                    VStack(alignment: .leading, spacing: 3) { Text(e?.name ?? d.exercise).font(.headline); Text("\(d.sets.count { $0.done }) sets").foregroundStyle(Ink.quiet) }; Spacer() }.accessibilityElement(children: .combine)
            } }
            if w.volume > 0 { Text("Total lifted: \(Weight.label(w.volume, kilograms: kg))").foregroundStyle(Ink.quiet) }
        } bottom: {
            Button("Save workout") { if let s = timer.finishWorkout(save: true) { Task { await services.health.write(s) }; finishPlanned(); dismiss() } }.buttonStyle(.main)
            LinkButton("Back to exercises") { finished = false }
        }
    }
    /// The workout planned for today is done now.
    private func finishPlanned() { if let o = store.day(.now).first(where: { $0.category == .workout && !$0.done && $0.itemID != nil }) { store.setDone(o, true) } }
    private func figure(_ n: String, _ t: String) -> some View { VStack { Text(n).font(.title2.weight(.semibold)); Text(t).font(.subheadline).foregroundStyle(Ink.quiet) }.frame(maxWidth: .infinity).accessibilityElement(children: .combine) }
}

struct Dashes: View {
    let count: Int; let on: Int
    var body: some View { HStack(spacing: 7) { ForEach(0..<count, id: \.self) { Capsule().fill($0 < on ? Ink.lime : Ink.raised).frame(height: 6) } }.accessibilityHidden(true) }
}

/// A value with up and down arrows, as drawn in the design. VoiceOver adjusts it by swiping.
struct Amount: View {
    let text: String; let name: String; let change: (Bool) -> Void
    var body: some View {
        HStack(spacing: 2) {
            Text(text).font(.subheadline.weight(.medium)).lineLimit(1).fixedSize().padding(.leading, 10)
            VStack(spacing: 0) {
                Button { change(true) } label: { Image(systemName: "chevron.up").font(.caption.bold()).frame(width: 34, height: 22).contentShape(.rect) }
                Button { change(false) } label: { Image(systemName: "chevron.down").font(.caption.bold()).frame(width: 34, height: 22).contentShape(.rect) }
            }
            .buttonStyle(.quiet).buttonRepeatBehavior(.enabled)
        }
        .overlay { Capsule().strokeBorder(Ink.strongLine) }
        .accessibilityElement(children: .ignore).accessibilityLabel(name).accessibilityValue(text)
        .accessibilityAdjustableAction { change($0 == .increment) }
    }
}

struct ProgressScreen: View {
    @Environment(Store.self) private var store
    @State private var period = Period.week
    var body: some View {
        let now = Date.now, bars = WorkoutStats.bars(store.workouts, period: period, now: now), n = Int(bars.reduce(0) { $0 + $1.value })
        let i = period.interval(now, .current), list = store.workouts.filter { i.contains($0.startedAt) }.sorted { $0.startedAt > $1.startedAt }
        Screen("Progress") {
            Segments(options: [Period.week, .month, .year].map { ($0, $0.label) }, choice: $period, lime: false)
            Text("\(n) workout\(n == 1 ? "" : "s")").font(.title.weight(.semibold))
            Bars(bars: bars, label: { period.name($0) }, value: { "\(Int($0))" }, spoken: "Workouts")
            Text("Recent sessions").font(.section)
            if list.isEmpty { Text("Saved workouts appear here.").foregroundStyle(Ink.quiet) }
            else { Rows { ForEach(list.prefix(50)) { w in
                NavigationLink { SessionView(session: w) } label: {
                    HStack(spacing: 14) { Photo(name: Exercise.named(w.exercises.first?.exercise ?? "")?.photo ?? "", symbol: "dumbbell").frame(width: 104, height: 70)
                        VStack(alignment: .leading, spacing: 3) { Text(w.name).font(.headline); Text("\(w.minutes) min · \(w.startedAt.short)").foregroundStyle(Ink.quiet) }; Spacer(); Image(systemName: "chevron.right").padding(.trailing, 14).accessibilityHidden(true) }.contentShape(.rect).accessibilityElement(children: .combine)
                }
                .buttonStyle(.quiet)
            } } }
        }
    }
}

private struct SessionView: View {
    let session: WorkoutSession
    @Environment(Store.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var asking = false
    var body: some View {
        Screen(session.name) {
            Text("\(session.startedAt.relative) · \(session.minutes) min").foregroundStyle(Ink.quiet)
            ForEach(session.exercises) { d in
                Text(Exercise.named(d.exercise)?.name ?? d.exercise).font(.headline)
                Rows { ForEach(Array(d.sets.enumerated()), id: \.offset) { n, s in Row("Set \(n + 1)", value: "\(Weight.label(s.kg, kilograms: store.profile.training.kilograms)) × \(s.reps)", chevron: false) } }
            }
            Button("Delete session") { asking = true }.buttonStyle(Outline(color: Ink.redText))
                .confirmationDialog("Delete this session?", isPresented: $asking) { Button("Delete", role: .destructive) { if store.remove(session) { dismiss() } } }
        }
    }
}
