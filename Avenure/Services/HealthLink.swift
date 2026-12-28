import AvenureKit
import SwiftUI
#if canImport(HealthKit)
import HealthKit
#endif

/// Apple Health, read and written only after the person connects it. Statistics queries merge iPhone and Watch
/// samples, so steps aren't counted twice. Health data stays on the device: it is never stored in Avenure's
/// database, synced or given to a language model.
@Observable final class HealthLink {
    enum State: Equatable { case unavailable, off, on, failed }
    private(set) var state = State.unavailable
    private(set) var steps: Double?
    private(set) var energy: Double?
    private(set) var exercise: Double?
    private(set) var sleep: TimeInterval?
    var writes: Bool { didSet { Prefs.on.set(writes, forKey: "health.write") } }

    init() {
        writes = Prefs.on.bool(forKey: "health.write")
        #if canImport(HealthKit)
        if HKHealthStore.isHealthDataAvailable() { state = Prefs.on.bool(forKey: "health.on") ? .on : .off }
        #endif
    }
    func disconnect() { Prefs.on.set(false, forKey: "health.on"); if state != .unavailable { state = .off }; steps = nil; energy = nil; exercise = nil; sleep = nil }

    #if canImport(HealthKit)
    private let store = HKHealthStore()
    private static let food: [(Nutrient, HKQuantityTypeIdentifier, HKUnit)] = [
        (.energy, .dietaryEnergyConsumed, .kilocalorie()), (.protein, .dietaryProtein, .gram()), (.carbohydrate, .dietaryCarbohydrates, .gram()),
        (.fat, .dietaryFatTotal, .gram()), (.sugar, .dietarySugar, .gram()), (.fibre, .dietaryFiber, .gram()), (.sodium, .dietarySodium, .gramUnit(with: .milli))]

    func connect() async {
        let read: Set<HKObjectType> = [HKQuantityType(.stepCount), HKQuantityType(.activeEnergyBurned), HKQuantityType(.appleExerciseTime), HKCategoryType(.sleepAnalysis)]
        let share = Set(Self.food.map { HKQuantityType($0.1) as HKSampleType }).union([HKObjectType.workoutType()])
        do { try await store.requestAuthorization(toShare: share, read: read); Prefs.on.set(true, forKey: "health.on"); state = .on; await refresh() }
        catch { state = .failed }
    }
    func refresh(now: Date = .now) async {
        guard state == .on else { return }
        let day = Calendar.current.startOfDay(for: now)
        func sum(_ id: HKQuantityTypeIdentifier, _ u: HKUnit) async -> Double? {
            let q = HKStatisticsQueryDescriptor(predicate: .quantitySample(type: HKQuantityType(id), predicate: HKQuery.predicateForSamples(withStart: day, end: now)), options: .cumulativeSum)
            return try? await q.result(for: store)?.sumQuantity()?.doubleValue(for: u)
        }
        steps = await sum(.stepCount, .count()); energy = await sum(.activeEnergyBurned, .kilocalorie()); exercise = await sum(.appleExerciseTime, .minute())
        let night = HKQuery.predicateForSamples(withStart: day.addingTimeInterval(-6 * 3600), end: day.addingTimeInterval(12 * 3600))
        let samples = (try? await HKSampleQueryDescriptor(predicates: [.categorySample(type: HKCategoryType(.sleepAnalysis), predicate: night)], sortDescriptors: [SortDescriptor(\.startDate)]).result(for: store)) ?? []
        let asleep = Set(HKCategoryValueSleepAnalysis.allAsleepValues.map(\.rawValue))
        sleep = Span.union(samples.filter { asleep.contains($0.value) }.map { DateInterval(start: $0.startDate, end: $0.endDate) })
    }
    func write(_ w: WorkoutSession) async {
        guard state == .on, writes, let end = w.endedAt, end > w.startedAt, store.authorizationStatus(for: HKObjectType.workoutType()) == .sharingAuthorized else { return }
        let c = HKWorkoutConfiguration(); c.activityType = .traditionalStrengthTraining
        let b = HKWorkoutBuilder(healthStore: store, configuration: c, device: .local())
        _ = try? await b.beginCollection(at: w.startedAt); try? await b.endCollection(at: end); _ = try? await b.finishWorkout()
    }
    /// The sync identifier makes an edited meal replace its old samples.
    func write(_ m: Meal) async {
        guard state == .on, writes else { return }
        let samples = Self.food.compactMap { n, id, unit -> HKQuantitySample? in
            guard let v = m.totals.amounts[n], v > 0, store.authorizationStatus(for: HKQuantityType(id)) == .sharingAuthorized else { return nil }
            return HKQuantitySample(type: HKQuantityType(id), quantity: HKQuantity(unit: unit, doubleValue: v), start: m.eatenAt, end: m.eatenAt,
                                    metadata: [HKMetadataKeySyncIdentifier: "avenure.\(m.id).\(n.rawValue)", HKMetadataKeySyncVersion: Int(Date.now.timeIntervalSince1970)])
        }
        if !samples.isEmpty { try? await store.save(samples) }
    }
    func removeWritten(_ m: Meal) async {
        guard state == .on else { return }
        for (n, id, _) in Self.food {
            _ = try? await store.deleteObjects(of: HKQuantityType(id), predicate: HKQuery.predicateForObjects(withMetadataKey: HKMetadataKeySyncIdentifier, allowedValues: ["avenure.\(m.id).\(n.rawValue)"]))
        }
    }
    #else
    func connect() async {}
    func refresh() async {}
    func write(_ w: WorkoutSession) async {}
    func write(_ m: Meal) async {}
    func removeWritten(_ m: Meal) async {}
    #endif
}
