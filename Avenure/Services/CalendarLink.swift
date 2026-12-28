import AvenureKit
@preconcurrency import EventKit
import SwiftUI

/// Apple Calendar and Reminders, only after the person connects them. Events are shown and checked for clashes;
/// they are never copied into Avenure's database or synced.
@Observable final class CalendarLink {
    @ObservationIgnored private let events = EKEventStore()
    @ObservationIgnored private let store: Store
    private(set) var reminders: [TaskItem] = []
    @ObservationIgnored private var identifiers: [UUID: String] = [:]
    @ObservationIgnored private var observer: (any NSObjectProtocol)?

    init(store: Store) {
        self.store = store
        observer = NotificationCenter.default.addObserver(forName: .EKEventStoreChanged, object: events, queue: .main) { [weak self] _ in Task { @MainActor in await self?.load() } }
    }
    var connected: Bool { Prefs.on.bool(forKey: Prefs.calendar) && EKEventStore.authorizationStatus(for: .event) == .fullAccess }

    /// Returns false if access was refused.
    func connect() async -> Bool {
        let e = (try? await events.requestFullAccessToEvents()) ?? false
        let r = (try? await events.requestFullAccessToReminders()) ?? false
        Prefs.on.set(e || r, forKey: Prefs.calendar)
        await load()
        return e || r
    }
    func disconnect() { Prefs.on.set(false, forKey: Prefs.calendar); store.external = []; reminders = [] }

    func load(now: Date = .now) async {
        guard Prefs.on.bool(forKey: Prefs.calendar) else { if !store.external.isEmpty { store.external = [] }; return }
        if EKEventStore.authorizationStatus(for: .event) == .fullAccess {
            let c = Calendar.current, start = c.date(byAdding: .day, value: -8, to: c.startOfDay(for: now))!
            let found = events.events(matching: events.predicateForEvents(withStart: start, end: start.addingTimeInterval(45 * 86_400), calendars: nil))
            // All-day entries aren't appointments: they would clash with everything.
            store.external = found.filter { !$0.isAllDay && $0.endDate > $0.startDate }.map {
                Occurrence(itemID: nil, day: c.dayKey($0.startDate), title: $0.title ?? "Event", category: Interpreter.category($0.title ?? ""), start: $0.startDate, end: $0.endDate,
                           externalID: ($0.eventIdentifier ?? "") + "\($0.startDate.timeIntervalSince1970)")
            }
        }
        if EKEventStore.authorizationStatus(for: .reminder) == .fullAccess {
            let p = events.predicateForIncompleteReminders(withDueDateStarting: nil, ending: nil, calendars: nil)
            let list: [(String, String, Date?)] = await withCheckedContinuation { k in
                events.fetchReminders(matching: p) { @Sendable r in k.resume(returning: (r ?? []).prefix(100).map { ($0.calendarItemIdentifier, $0.title ?? "Reminder", $0.dueDateComponents.flatMap { Calendar.current.date(from: $0) }) }) }
            }
            identifiers = [:]
            reminders = list.map { id, title, due in var t = TaskItem(title: title, due: due); t.id = UUID(stable: "reminder|" + id); identifiers[t.id] = id; return t }
        }
    }
    func complete(_ t: TaskItem) async {
        guard let id = identifiers[t.id], let r = events.calendarItem(withIdentifier: id) as? EKReminder else { return }
        r.isCompleted = true
        do { try events.save(r, commit: true) } catch { store.problem = "Reminders didn't accept the change. " + error.localizedDescription }
        await load()
    }
    /// Copies one Avenure event to the default Apple calendar, only when asked.
    func export(_ i: PlanItem) -> Bool {
        let e = EKEvent(eventStore: events)
        e.title = i.title; e.startDate = i.start; e.endDate = i.start.addingTimeInterval(Double(i.minutes) * 60); e.notes = i.notes; e.calendar = events.defaultCalendarForNewEvents
        do { try events.save(e, span: .thisEvent); return true } catch { store.problem = "Apple Calendar didn't accept the event. " + error.localizedDescription; return false }
    }
}
