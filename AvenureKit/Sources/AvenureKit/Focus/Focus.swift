import Foundation

/// A running focus session. It stores moments, not a ticking counter, so it is right after the app was closed,
/// crashed or slept, and a running session is saved to disk after every change.
public struct FocusTimer: Codable, Equatable, Sendable {
    public var title: String
    public var category: Category
    public var occurrence: String?
    public var roundMinutes: Int
    public var breakMinutes: Int
    public var rounds: Int
    public private(set) var round = 1
    public private(set) var onBreak = false
    public private(set) var startedAt: Date
    public private(set) var segments: [Segment] = []
    private var phaseElapsed: Double = 0                // finished running time in this phase
    private var runningSince: Date?

    public struct Segment: Codable, Equatable, Sendable { public var start: Date; public var end: Date
        public init(start: Date, end: Date) { self.start = start; self.end = end } }

    public init(title: String, category: Category = .focus, occurrence: String? = nil, roundMinutes: Int = 25, breakMinutes: Int = 5, rounds: Int = 3, now: Date = .now) {
        self.title = title; self.category = category; self.occurrence = occurrence
        self.roundMinutes = min(max(roundMinutes, 1), 240); self.breakMinutes = min(max(breakMinutes, 0), 60); self.rounds = min(max(rounds, 1), 12)
        startedAt = now; runningSince = now
    }

    public var isPaused: Bool { runningSince == nil }
    public var phaseLength: Double { Double(onBreak ? breakMinutes : roundMinutes) * 60 }
    private func elapsed(_ now: Date) -> Double { phaseElapsed + (runningSince.map { max(0, now.timeIntervalSince($0)) } ?? 0) }
    public func remaining(_ now: Date = .now) -> Double { max(0, phaseLength - elapsed(now)) }
    public func progress(_ now: Date = .now) -> Double { phaseLength == 0 ? 1 : min(1, elapsed(now) / phaseLength) }
    /// When the current phase will end if left running.
    public func phaseEnd(_ now: Date = .now) -> Date? { isPaused ? nil : now.addingTimeInterval(remaining(now)) }

    public mutating func pause(_ now: Date = .now) {
        guard let s = runningSince else { return }
        let end = max(s, now)
        if !onBreak { segments.append(Segment(start: s, end: min(end, s.addingTimeInterval(phaseLength - phaseElapsed)))) }
        phaseElapsed += end.timeIntervalSince(s)
        runningSince = nil
    }
    public mutating func resume(_ now: Date = .now) { if runningSince == nil { runningSince = now } }

    /// Moves through any phases that ended by `now`. Returns true once the last round is over.
    @discardableResult public mutating func advance(_ now: Date = .now) -> Bool {
        while let s = runningSince, elapsed(now) >= phaseLength {
            let ended = s.addingTimeInterval(phaseLength - phaseElapsed)
            if !onBreak { segments.append(Segment(start: s, end: ended)) }
            phaseElapsed = 0
            if !onBreak, round == rounds { runningSince = nil; phaseElapsed = phaseLength; return true }
            if onBreak || breakMinutes == 0 { round += 1; onBreak = false } else { onBreak = true }
            runningSince = ended
        }
        return false
    }

    public func finished(_ now: Date = .now) -> FocusSession {
        var c = self
        let complete = c.advance(now)
        c.pause(now)
        return FocusSession(title: title, category: category, startedAt: startedAt, segments: c.segments.filter { $0.end > $0.start },
                            plannedMinutes: roundMinutes * rounds, completed: complete || (c.round == rounds && !c.onBreak && c.phaseElapsed >= c.phaseLength))
    }
}

public struct FocusSession: Record {
    public static let kind = "focus"
    public var id = UUID()
    public var title: String
    public var category: Category
    public var startedAt: Date
    public var segments: [FocusTimer.Segment]           // time actually spent, breaks and pauses left out
    public var plannedMinutes: Int
    public var completed: Bool
    public init(title: String, category: Category, startedAt: Date, segments: [FocusTimer.Segment], plannedMinutes: Int, completed: Bool) {
        self.title = title; self.category = category; self.startedAt = startedAt; self.segments = segments
        self.plannedMinutes = plannedMinutes; self.completed = completed
    }
    public var seconds: Double { segments.reduce(0) { $0 + $1.end.timeIntervalSince($1.start) } }
}

public struct ChartBar: Equatable, Sendable, Identifiable { public var start: Date; public var value: Double; public var id: Date { start }
    public init(start: Date, value: Double) { self.start = start; self.value = value } }

public enum Period: String, CaseIterable, Sendable, Identifiable {
    case today, week, month, year
    public var id: String { rawValue }
    public var label: String { rawValue.capitalized }
    public func interval(_ now: Date, _ c: Calendar) -> DateInterval {
        c.dateInterval(of: self == .today ? .day : self == .week ? .weekOfYear : self == .month ? .month : .year, for: now)!
    }
    /// The chart's buckets: two-hour blocks, days, weeks of the month, or months.
    public func buckets(_ now: Date, _ c: Calendar) -> [DateInterval] {
        let whole = interval(now, c)
        var out: [DateInterval] = [], t = whole.start
        while t < whole.end {
            let next = switch self {
            case .today: c.date(byAdding: .hour, value: 2, to: t)!
            case .week: c.date(byAdding: .day, value: 1, to: t)!
            case .month: c.date(byAdding: .day, value: 7, to: t)!
            case .year: c.date(byAdding: .month, value: 1, to: t)!
            }
            out.append(DateInterval(start: t, end: min(next, whole.end))); t = next
        }
        return out
    }
}

public enum FocusStats {
    /// Seconds of focus in each bucket, split exactly where a session crosses a boundary.
    public static func bars(_ sessions: [FocusSession], period: Period, now: Date, calendar: Calendar = .current) -> [ChartBar] {
        let segments = sessions.flatMap(\.segments).filter { $0.end >= $0.start }.map { DateInterval(start: $0.start, end: $0.end) }
        return period.buckets(now, calendar).map { b in
            ChartBar(start: b.start, value: segments.reduce(0) { $0 + ($1.intersection(with: b)?.duration ?? 0) })
        }
    }
    public static func total(_ sessions: [FocusSession], period: Period, now: Date, calendar: Calendar = .current) -> Double {
        bars(sessions, period: period, now: now, calendar: calendar).reduce(0) { $0 + $1.value }
    }
}

public func hoursAndMinutes(_ seconds: Double) -> String {
    let m = Int((seconds / 60).rounded(.down))
    return m < 60 ? "\(m)m" : "\(m / 60)h \(String(format: "%02d", m % 60))m"
}
