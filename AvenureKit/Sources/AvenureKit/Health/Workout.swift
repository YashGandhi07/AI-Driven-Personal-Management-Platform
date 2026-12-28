import Foundation

public struct Exercise: Codable, Equatable, Sendable, Identifiable, Hashable {
    public enum Equipment: String, Codable, Sendable, CaseIterable { case bodyweight, weights, gym }
    public var id: String
    public var name: String
    public var muscles: String
    public var equipment: Equipment
    public var area: String            // upper, lower, core
    public var avoid: Set<String>      // movements a person may have asked to leave out
    public var cues: [String]

    public static let library: [Exercise] = [
        .init(id: "bench", name: "Bench press", muscles: "Chest, triceps", equipment: .gym, area: "upper", avoid: ["overhead or pressing"], cues: ["Feet flat, shoulder blades back.", "Lower the bar to mid-chest with control.", "Press up without bouncing. Use a spotter or safety pins."]),
        .init(id: "row", name: "Rows", muscles: "Back, biceps", equipment: .weights, area: "upper", avoid: ["bending or lifting from the floor"], cues: ["Hinge at the hips with a flat back.", "Pull to your lower ribs.", "Lower slowly."]),
        .init(id: "shoulder", name: "Shoulder press", muscles: "Shoulders, triceps", equipment: .weights, area: "upper", avoid: ["overhead or pressing"], cues: ["Brace and keep your ribs down.", "Press overhead without leaning back.", "Lower to ear height."]),
        .init(id: "pullup", name: "Pull-ups", muscles: "Back, biceps", equipment: .gym, area: "upper", avoid: ["hanging or pulling"], cues: ["Start from a full hang.", "Pull your chest towards the bar.", "Use a band or machine if you need help."]),
        .init(id: "curl", name: "Biceps curl", muscles: "Biceps", equipment: .weights, area: "upper", avoid: [], cues: ["Elbows by your sides.", "Lift without swinging.", "Lower slowly."]),
        .init(id: "pushup", name: "Push-ups", muscles: "Chest, triceps", equipment: .bodyweight, area: "upper", avoid: ["overhead or pressing"], cues: ["Hands under your shoulders.", "Keep a straight line from head to heels.", "Drop to your knees to make it easier."]),
        .init(id: "dips", name: "Chair dips", muscles: "Triceps", equipment: .bodyweight, area: "upper", avoid: ["overhead or pressing"], cues: ["Use a chair that can't slide.", "Bend your elbows straight back.", "Stop if your shoulder hurts."]),
        .init(id: "backext", name: "Superman hold", muscles: "Back", equipment: .bodyweight, area: "upper", avoid: [], cues: ["Lie face down.", "Lift arms and legs a little.", "Hold for a breath."]),
        .init(id: "squat", name: "Squats", muscles: "Quads, glutes", equipment: .gym, area: "lower", avoid: ["deep knee bending"], cues: ["Feet shoulder width.", "Sit back and down, chest up.", "Drive through your whole foot."]),
        .init(id: "goblet", name: "Goblet squats", muscles: "Quads, glutes", equipment: .weights, area: "lower", avoid: ["deep knee bending"], cues: ["Hold one weight at your chest.", "Elbows inside your knees at the bottom.", "Stand tall."]),
        .init(id: "rdl", name: "Romanian deadlift", muscles: "Hamstrings, glutes", equipment: .weights, area: "lower", avoid: ["bending or lifting from the floor"], cues: ["Soft knees, flat back.", "Slide the weight down your thighs.", "Stop when you feel a stretch."]),
        .init(id: "lunge", name: "Lunges", muscles: "Quads, glutes", equipment: .bodyweight, area: "lower", avoid: ["deep knee bending"], cues: ["Step long enough to keep your heel down.", "Lower straight down.", "Push back to standing."]),
        .init(id: "airsquat", name: "Bodyweight squats", muscles: "Quads, glutes", equipment: .bodyweight, area: "lower", avoid: ["deep knee bending"], cues: ["Arms forward for balance.", "Sit back and down.", "Go only as deep as feels good."]),
        .init(id: "bridge", name: "Glute bridge", muscles: "Glutes, hamstrings", equipment: .bodyweight, area: "lower", avoid: [], cues: ["Feet close to your hips.", "Lift until your body is straight.", "Squeeze at the top."]),
        .init(id: "calf", name: "Calf raises", muscles: "Calves", equipment: .bodyweight, area: "lower", avoid: [], cues: ["Stand tall, hand on a wall.", "Rise slowly.", "Lower fully."]),
        .init(id: "plank", name: "Plank", muscles: "Core", equipment: .bodyweight, area: "core", avoid: [], cues: ["Elbows under shoulders.", "Don't let your hips sag.", "One rep is ten seconds."]),
        .init(id: "deadbug", name: "Dead bug", muscles: "Core", equipment: .bodyweight, area: "core", avoid: [], cues: ["Lower back stays on the floor.", "Opposite arm and leg.", "Breathe out as you reach."]),
    ]
    public static func named(_ id: String) -> Exercise? { library.first { $0.id == id } }
    public static let avoidable = ["overhead or pressing", "hanging or pulling", "deep knee bending", "bending or lifting from the floor"]
}

public struct WorkoutPlan: Record {
    public static let kind = "workout_plan"
    public struct Item: Codable, Equatable, Sendable, Identifiable {
        public var exercise: String; public var sets: Int; public var reps: Int
        public var id: String { exercise }
        public init(_ exercise: String, sets: Int, reps: Int) { self.exercise = exercise; self.sets = sets; self.reps = reps }
    }
    public var id: UUID
    public var name: String
    public var items: [Item]
    public var restSeconds: Int
    public init(name: String, items: [Item], restSeconds: Int = 90) { id = UUID(); self.name = name; self.items = items; self.restSeconds = restSeconds }

    /// About 40 seconds a set, plus rest.
    public var minutes: Int { Int((Double(items.reduce(0) { $0 + $1.sets } * (40 + restSeconds)) / 60).rounded()) }

    /// A starting plan from the person's own answers: only equipment they have, none of the movements they avoid, and
    /// no more work than fits the time they chose.
    public static func starter(_ t: Training) -> [WorkoutPlan] {
        let have: Set<Exercise.Equipment> = t.location == .home && t.equipment == .none ? [.bodyweight] : t.equipment == .fullGym ? [.bodyweight, .weights, .gym] : [.bodyweight, .weights]
        let sets = t.level == .beginner ? 2 : t.level == .intermediate ? 3 : 4, rest = t.level == .advanced ? 120 : 90
        func plan(_ name: String, _ areas: [String]) -> WorkoutPlan {
            // The hardest equipment first, so a gym plan isn't all floor work.
            let fits = Exercise.library.filter { have.contains($0.equipment) && $0.avoid.isDisjoint(with: t.avoid) }
            let rank: [Exercise.Equipment] = [.gym, .weights, .bodyweight]
            let sorted = areas.flatMap { a in fits.filter { $0.area == a }.sorted { rank.firstIndex(of: $0.equipment)! < rank.firstIndex(of: $1.equipment)! }.prefix(areas.count == 1 ? 5 : 2) }
            var items: [Item] = []
            for e in sorted.prefix(5) {
                let next = items + [Item(e.id, sets: sets, reps: t.level == .advanced ? 6 : 8)]
                if WorkoutPlan(name: name, items: next, restSeconds: rest).minutes > t.minutes, !items.isEmpty { break }
                items = next
            }
            var p = WorkoutPlan(name: name, items: items, restSeconds: rest)
            p.id = UUID(stable: "starter|" + name)
            return p
        }
        return [plan("Upper body", ["upper"]), plan("Legs", ["lower"]), plan("Full body", ["lower", "upper", "core"])].filter { !$0.items.isEmpty }
    }
}

public struct Training: Codable, Equatable, Sendable {
    public enum Level: String, Codable, Sendable, CaseIterable { case beginner, intermediate, advanced }
    public enum Location: String, Codable, Sendable, CaseIterable { case gym, home, outdoors }
    public enum Kit: String, Codable, Sendable, CaseIterable {
        case none, freeWeights, fullGym
        public var label: String { ["none": "None", "freeWeights": "Free weights", "fullGym": "Full gym"][rawValue]! }
    }
    public var level = Level.beginner, location = Location.gym, equipment = Kit.freeWeights
    public var days: Set<Int> = [2, 4, 6]
    public var minutes = 45
    public var kilograms = true
    public var avoid: Set<String> = []
    public init() {}
}

/// Weights are kept in kilograms and only shown in pounds.
public enum Weight {
    public static func shown(_ kg: Double, kilograms: Bool) -> Double { kilograms ? kg : (kg / 0.45359237 * 2).rounded() / 2 }
    public static func stored(_ v: Double, kilograms: Bool) -> Double { kilograms ? v : v * 0.45359237 }
    public static func label(_ kg: Double, kilograms: Bool) -> String { shown(kg, kilograms: kilograms).formatted(.number.precision(.fractionLength(0...1))) + (kilograms ? " kg" : " lb") }
}

public struct WorkoutSession: Record {
    public static let kind = "workout"
    public struct SetEntry: Codable, Equatable, Sendable { public var kg: Double; public var reps: Int; public var done: Bool
        public init(kg: Double, reps: Int, done: Bool = false) { self.kg = kg; self.reps = reps; self.done = done } }
    public struct Done: Codable, Equatable, Sendable, Identifiable { public var exercise: String; public var sets: [SetEntry]; public var id: String { exercise }
        public init(exercise: String, sets: [SetEntry]) { self.exercise = exercise; self.sets = sets } }
    public var id = UUID()
    public var name: String
    public var startedAt: Date
    public var endedAt: Date?
    public var exercises: [Done]
    public var planID: UUID?

    /// Starts from the weights and reps of the last time each exercise was done.
    public init(plan: WorkoutPlan, history: [WorkoutSession], now: Date = .now) {
        name = plan.name; startedAt = now; planID = plan.id
        let past = history.sorted { $0.startedAt > $1.startedAt }
        exercises = plan.items.map { i in
            let last = past.lazy.compactMap { s in s.exercises.first { $0.exercise == i.exercise }?.sets.filter(\.done) }.first { !$0.isEmpty }
            return Done(exercise: i.exercise, sets: (0..<i.sets).map { n in
                let l = last.map { $0[min(n, $0.count - 1)] }
                return SetEntry(kg: l?.kg ?? 0, reps: l?.reps ?? i.reps)
            })
        }
    }
    public var doneSets: Int { exercises.reduce(0) { $0 + $1.sets.count { $0.done } } }
    public var doneExercises: [Done] { exercises.filter { $0.sets.contains(where: \.done) } }
    public var minutes: Int { max(0, Int(((endedAt ?? startedAt).timeIntervalSince(startedAt) / 60).rounded())) }
    public var volume: Double { exercises.flatMap(\.sets).filter(\.done).reduce(0) { $0 + $1.kg * Double($1.reps) } }
}

public enum WorkoutStats {
    public static func bars(_ s: [WorkoutSession], period: Period, now: Date, calendar: Calendar = .current) -> [ChartBar] {
        period.buckets(now, calendar).map { b in ChartBar(start: b.start, value: Double(s.count { $0.startedAt >= b.start && $0.startedAt < b.end })) }
    }
}

public enum Span {
    /// Total time covered, counting overlapping stretches (a watch and a phone recording the same night) once.
    public static func union(_ list: [DateInterval]) -> TimeInterval? {
        var total = 0.0, end = Date.distantPast
        for i in list.sorted(by: { $0.start < $1.start }) { total += max(0, i.end.timeIntervalSince(max(i.start, end))); end = max(end, i.end) }
        return list.isEmpty ? nil : total
    }
}
