import AvenureKit
import LocalAuthentication
import SwiftUI
import UserNotifications

/// The parts that talk to the system. Views reach them through the environment.
@Observable final class Services {
    let store: Store
    let timer: TimerModel
    let calendar: CalendarLink
    let weather = WeatherService()
    let health = HealthLink()
    let alerts: Alerts
    let account: Account
    let talk: TalkModel
    @ObservationIgnored weak var nav: Nav?

    init(store: Store) {
        self.store = store
        alerts = Alerts(store: store)
        timer = TimerModel(store: store, alerts: alerts)
        calendar = CalendarLink(store: store)
        account = Account(store: store)
        talk = TalkModel(store: store)
        store.changed = { [weak self] in self?.alerts.planSoon(); self?.account.syncSoon() }
        // While something is being typed, an arriving change must not swap the entry underneath it.
        account.editing = { [weak self] in guard let nav = self?.nav else { return false }; return nav.sheet != nil || nav.paths[nav.tab]?.last == .profile }
        account.erased = { [weak self] in self?.timer.forget(); self?.talk.clear(); self?.alerts.cancelAll() }
        account.received = { [weak self] in self?.alerts.planSoon() }
        UNUserNotificationCenter.current().delegate = alerts
        alerts.opened = { [weak self] in self?.open(URL(string: "avenure://" + $0)!) }
        talk.services = self
        Services.current = self
    }
    /// One per process: the window and Siri must see the same data.
    private(set) static var current: Services?
    static func open() -> Result<Services, any Error> { current.map(Result.success) ?? Result { Services(store: try Store.onDevice()) } }

    /// Carries out what the person confirmed. nil when it worked, otherwise why not.
    func perform(_ c: Command) -> String? {
        let saved = switch c {
        case .addEvent(let i): store.save(i)
        case .addTask(let t): store.save(t)
        case .move(let o, let to): store.apply([Change(occurrence: o, to: to, reason: "You asked for it")])
        case .cancel(let o): store.cancel(o)
        case .completeTask(let t): store.save(t.completing(at: .now))
        case .addExpense(let e): store.save(e)
        case .logRecipe(let id, let type):
            Recipe.named(id).map { r in let m = r.logged(type); let ok = store.save(m); if ok { Task { await health.write(m) } }; return ok } ?? false
        case .startFocus(let title, let minutes): { timer.start(title, minutes: minutes); return true }()
        default: true
        }
        if saved { return nil }
        let why = store.problem; store.problem = nil
        return why ?? "That couldn't be saved."
    }

    func becameActive() async {
        store.catchUp()
        timer.catchUp()
        await calendar.load()
        await alerts.plan()
        async let w: () = weather.refresh()
        async let h: () = health.refresh()
        async let s: () = account.sync()
        _ = await (w, h, s)
    }

    func open(_ url: URL) {
        guard let nav, url.scheme == "avenure" else { return }
        switch url.host() {
        case "schedule": nav.open(.today, .schedule)
        case "focus": nav.open(.focus)
        case "talk": nav.open(.talk)
        case "health": nav.open(.health)
        case "wallet": nav.open(.wallet)
        default: nav.open(.today)
        }
    }
}

/// Local notifications only. Everything is planned on the device; nothing is sent by a server.
@Observable final class Alerts: NSObject, UNUserNotificationCenterDelegate {
    @ObservationIgnored private let store: Store
    @ObservationIgnored var opened: (String) -> Void = { _ in }
    @ObservationIgnored private var waiting: Task<Void, Never>?
    private(set) var allowed: Bool?
    init(store: Store) { self.store = store }
    private var center: UNUserNotificationCenter { .current() }

    @discardableResult func ask() async -> Bool {
        let ok = (try? await center.requestAuthorization(options: [.alert, .sound, .badge])) ?? false
        allowed = ok
        if ok { Prefs.on.set(true, forKey: Prefs.reminders); await plan() }
        return ok
    }
    func planSoon() {
        waiting?.cancel()
        waiting = Task { try? await Task.sleep(for: .milliseconds(400)); if !Task.isCancelled { await plan() } }
    }

    /// Replaces every planned reminder with the current truth, so a moved or finished item can't ring.
    func plan(now: Date = .now) async {
        let status = await center.notificationSettings().authorizationStatus
        allowed = status == .authorized || status == .provisional ? true : status == .denied ? false : nil
        let old = await center.pendingNotificationRequests().map(\.identifier).filter { $0.hasPrefix("plan|") || $0.hasPrefix("checkin|") || $0.hasPrefix("task|") }
        center.removePendingNotificationRequests(withIdentifiers: old)
        guard allowed == true, Prefs.on.bool(forKey: Prefs.reminders) else { return }
        let c = Calendar.current, rules = Prefs.reminderRules
        let ahead = Planner.occurrences(store.items, in: DateInterval(start: now, duration: 14 * 86_400))
        for r in rules.reminders(ahead, items: store.items, now: now, limit: 48) { await add(r.id, r.title, r.body, at: r.at, open: "schedule") }
        if rules.dailyPlan {
            for t in store.tasks.filter({ $0.completedAt == nil && ($0.due ?? .distantPast) > now && !rules.isQuiet($0.due!) }).sorted(by: { $0.due! < $1.due! }).prefix(8) {
                await add("task|\(t.id)", t.title, "Due now", at: t.due!, open: "schedule")
            }
        }
        // Check-ins: a notification that opens Talk. Avenure doesn't place phone calls.
        let days: Set<Int> = switch Prefs.on.string(forKey: Prefs.checkIns) ?? "off" { case "daily": Set(1...7); case "weekdays": [2, 3, 4, 5, 6]; case "weekly": [2]; default: [] }
        for d in 0..<7 {
            guard let day = c.date(byAdding: .day, value: d, to: c.startOfDay(for: now)), days.contains(c.component(.weekday, from: day)),
                  let at = c.date(bySettingHour: store.profile.wake / 60, minute: store.profile.wake % 60, second: 0, of: day)?.addingTimeInterval(1800), at > now else { continue }
            await add("checkin|\(d)", "Avenure check-in", "Talk through your day.", at: at, open: "talk")
        }
    }
    func add(_ id: String, _ title: String, _ body: String, at: Date, open: String) async {
        let c = UNMutableNotificationContent()
        c.title = title; c.body = body; c.sound = .default; c.userInfo = ["open": open]
        let when = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute, .second], from: at)
        try? await center.add(UNNotificationRequest(identifier: id, content: c, trigger: UNCalendarNotificationTrigger(dateMatching: when, repeats: false)))
    }
    func cancel(_ id: String) { center.removePendingNotificationRequests(withIdentifiers: [id]) }
    func cancelAll() { center.removeAllPendingNotificationRequests(); center.removeAllDeliveredNotifications() }

    nonisolated func userNotificationCenter(_ c: UNUserNotificationCenter, willPresent n: UNNotification) async -> UNNotificationPresentationOptions { [.banner, .sound, .list] }
    nonisolated func userNotificationCenter(_ c: UNUserNotificationCenter, didReceive r: UNNotificationResponse) async {
        let where_ = r.notification.request.content.userInfo["open"] as? String ?? "today"
        await MainActor.run { opened(where_) }
    }
}

/// The running focus session and the running workout. Both are saved after every change, so closing or crashing the
/// app loses neither.
@Observable final class TimerModel {
    @ObservationIgnored private let store: Store
    @ObservationIgnored private let alerts: Alerts
    private(set) var focus: FocusTimer?
    private(set) var workout: WorkoutSession?
    var restUntil: Date?
    var lastFinished: FocusSession?

    init(store: Store, alerts: Alerts) {
        self.store = store; self.alerts = alerts
        focus = try? store.db.local("focus", as: FocusTimer.self)
        workout = try? store.db.local("workout", as: WorkoutSession.self)
    }
    private func keep() {
        do { try store.db.setLocal("focus", focus); try store.db.setLocal("workout", workout) }
        catch { store.problem = "The running session couldn't be saved. " + error.localizedDescription }
    }
    private func ring() {
        alerts.cancel("focus")
        guard let f = focus, let end = f.phaseEnd() else { return }
        let last = f.round == f.rounds && !f.onBreak
        Task { await alerts.add("focus", f.onBreak ? "Break over" : last ? "Focus complete" : "Time for a break", f.title, at: end, open: "focus") }
    }

    func start(_ title: String, category: AvenureKit.Category = .focus, minutes: Int = 25, rounds: Int = 1, breaks: Int = 5, occurrence: String? = nil) {
        if focus != nil { end() }
        lastFinished = nil
        focus = FocusTimer(title: title, category: category, occurrence: occurrence, roundMinutes: minutes, breakMinutes: breaks, rounds: rounds)
        keep(); ring()
    }
    /// An hour becomes two 25-minute rounds with breaks, not one long stretch.
    func start(_ o: Occurrence) {
        let rounds = max(1, min(4, Int((Double(o.minutes) / 30).rounded(.down))))
        start(o.title, category: o.category, minutes: rounds == 1 ? min(max(o.minutes, 5), 50) : 25, rounds: rounds, occurrence: o.id)
    }
    func toggle() { guard var f = focus else { return }; if f.isPaused { f.resume() } else { f.pause() }; focus = f; keep(); ring() }
    func tick(_ now: Date = .now) {
        guard var f = focus else { return }
        let before = (f.round, f.onBreak)
        if f.advance(now) { focus = f; end(now) } else if before != (f.round, f.onBreak) { focus = f; keep(); ring() }
    }
    func end(_ now: Date = .now) {
        guard let f = focus else { return }
        let s = f.finished(now)
        focus = nil; keep(); alerts.cancel("focus")
        guard s.seconds >= 60 else { return }              // a session under a minute isn't worth a record
        store.save(s); lastFinished = s
        if s.completed, let id = f.occurrence, let o = store.day(f.startedAt).first(where: { $0.id == id }) { store.setDone(o, true) }
    }
    func catchUp() { tick(); if let r = restUntil, r < .now { restUntil = nil } }

    func begin(_ plan: WorkoutPlan) { workout = WorkoutSession(plan: plan, history: store.workouts); keep() }
    func change(_ edit: (inout WorkoutSession) -> Void) { guard var w = workout else { return }; edit(&w); workout = w; keep() }
    func rest(_ seconds: Int) {
        let until = Date.now.addingTimeInterval(Double(seconds)); restUntil = until
        Task { await alerts.add("rest", "Rest is over", "Next set", at: until, open: "health") }
    }
    func skipRest() { restUntil = nil; alerts.cancel("rest") }
    /// Drops what is running without saving it, when all data is erased.
    func forget() { focus = nil; workout = nil; restUntil = nil; lastFinished = nil; keep() }
    /// nil means it was thrown away.
    func finishWorkout(save: Bool) -> WorkoutSession? {
        guard var w = workout else { return nil }
        w.endedAt = w.endedAt ?? .now
        if save { w.exercises = w.doneExercises; guard !w.exercises.isEmpty, store.save(w) else { return nil } }
        workout = nil; skipRest(); keep()
        return save ? w : nil
    }
}

struct LockScreen: View {
    let unlocked: () -> Void
    @State private var message: String?
    var body: some View {
        VStack(spacing: 22) {
            Spacer()
            Mark().fill(Ink.red).frame(width: 92, height: 80)
            Text("Avenure is locked").font(.title2.weight(.semibold))
            if let message { Text(message).foregroundStyle(Ink.quiet).multilineTextAlignment(.center) }
            Spacer()
            Button("Unlock") { Task { await unlock() } }.buttonStyle(.main)
        }
        .padding(24).foregroundStyle(Ink.text).task { await unlock() }
    }
    private func unlock() async { if await Identity.confirm("Open Avenure") { unlocked() } else { message = "Use Face ID, Touch ID or your passcode to continue." } }
}

enum Identity {
    static var name: String {
        let c = LAContext(); _ = c.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: nil)
        return switch c.biometryType { case .faceID: "Face ID"; case .touchID: "Touch ID"; case .opticID: "Optic ID"; default: "Device passcode" }
    }
    static var available: Bool { LAContext().canEvaluatePolicy(.deviceOwnerAuthentication, error: nil) }
    /// Biometrics first, then the device passcode, so nobody is locked out of their own data.
    static func confirm(_ reason: String) async -> Bool {
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-uitest") { return true }        // no face to show in the simulator
        #endif
        return (try? await LAContext().evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason)) ?? false
    }
}
