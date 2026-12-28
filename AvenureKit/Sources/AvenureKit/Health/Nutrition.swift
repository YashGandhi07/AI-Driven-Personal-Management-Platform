import Foundation

// Nutrition tracking. The rules that keep it honest:
//  - A value Avenure doesn't know is `nil`, never 0. Totals say when they are incomplete.
//  - Every logged food says where its numbers came from (a database entry, a package label, the user, or an
//    estimate) and estimates are always labelled as such.
//  - Numbers come from a named source or from the user, never from a model.
//  - Calories eaten and calories burned are different quantities and are never mixed into one figure here.
//  - No medical advice: goals are the user's own, optional, and Avenure doesn't prescribe them.

// MARK: - Nutrients

/// The nutrients Avenure tracks, in fixed units: energy in kcal, sodium in mg, water in ml, everything else in g.
public enum Nutrient: String, Codable, Sendable, CaseIterable, Identifiable {
    case energy, protein, carbohydrate, fat, sugar, fibre, sodium, water
    public var id: String { rawValue }
    public var label: String {
        switch self {
        case .energy: "Calories"
        case .protein: "Protein"
        case .carbohydrate: "Carbohydrates"
        case .fat: "Fat"
        case .sugar: "Sugar"
        case .fibre: "Fibre"
        case .sodium: "Sodium"
        case .water: "Water"
        }
    }
    public var unit: String {
        switch self {
        case .energy: "kcal"
        case .sodium: "mg"
        case .water: "ml"
        default: "g"
        }
    }
    /// Highest believable amount per 100 g of any food (pure fat is ~900 kcal; table salt ~39,000 mg sodium).
    var maxPer100g: Double {
        switch self {
        case .energy: 902
        case .sodium: 39_500
        case .water: 100     // ml per 100 g: water itself
        default: 100
        }
    }
}

/// Amounts of each nutrient. `nil` means unknown, which is different from zero.
public struct NutrientAmounts: Codable, Sendable, Equatable {
    public private(set) var values: [Nutrient: Double]

    public init(_ values: [Nutrient: Double] = [:]) { self.values = values }

    public subscript(n: Nutrient) -> Double? {
        get { values[n] }
        set { values[n] = newValue }
    }

    public func scaled(by factor: Double) -> NutrientAmounts {
        NutrientAmounts(values.mapValues { $0 * factor })
    }

    // Stored with string keys so the file stays readable and stable across versions.
    public init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode([String: Double].self)
        var v: [Nutrient: Double] = [:]
        for (k, x) in raw { if let n = Nutrient(rawValue: k) { v[n] = x } }   // unknown future keys are ignored
        values = v
    }
    public func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        try c.encode(Dictionary(uniqueKeysWithValues: values.map { ($0.key.rawValue, $0.value) }))
    }
}

/// A sum over several foods: the known total for each nutrient, and which nutrients were missing for some foods
/// (so the screen can say "at least 42 g" instead of a confident number).
public struct NutrientTotals: Sendable, Equatable {
    public var amounts = NutrientAmounts()
    public var incomplete: Set<Nutrient> = []
    public var itemCount = 0

    public init() {}

    public mutating func add(_ a: NutrientAmounts, tracking nutrients: [Nutrient] = Nutrient.allCases.filter { $0 != .water }) {
        itemCount += 1
        for n in nutrients {
            if let x = a[n] { amounts[n] = (amounts[n] ?? 0) + x } else { incomplete.insert(n) }
        }
    }

    /// True when the value for `n` is a lower bound because some foods didn't report it.
    public func isLowerBound(_ n: Nutrient) -> Bool { incomplete.contains(n) && amounts[n] != nil }
}

// MARK: - Sources

/// Where a food's numbers came from. Shown next to every value.
public enum NutritionSource: Codable, Sendable, Equatable {
    /// A published database entry, e.g. ("USDA FoodData Central", "2345678") or ("Canadian Nutrient File", "4321").
    case database(name: String, id: String)
    /// Read from the Nutrition Facts table on the package (typed or scanned, then confirmed by the user).
    case label
    /// Typed in by the user.
    case manual
    /// An estimate, e.g. a database value with a portion the user guessed, or a homemade recipe. Always labelled.
    case estimate(basis: String)

    public var label: String {
        switch self {
        case .database(let name, _): name
        case .label: "Nutrition label"
        case .manual: "Entered by you"
        case .estimate: "Estimate"
        }
    }
    public var isEstimate: Bool { if case .estimate = self { true } else { false } }
}

// MARK: - Units and servings

public enum MassUnit: String, Codable, Sendable, CaseIterable {
    case gram = "g", kilogram = "kg", milligram = "mg", ounce = "oz", pound = "lb"
    public var grams: Double {
        switch self {
        case .gram: 1
        case .kilogram: 1000
        case .milligram: 0.001
        case .ounce: 28.349523125
        case .pound: 453.59237
        }
    }
}

public enum VolumeUnit: String, Codable, Sendable, CaseIterable {
    // Canadian/metric cup (250 ml) is used for "cup"; the US cup is separate because labels use both.
    case millilitre = "ml", litre = "l", teaspoon = "tsp", tablespoon = "tbsp", cup = "cup", usCup = "US cup", fluidOunce = "fl oz"
    public var millilitres: Double {
        switch self {
        case .millilitre: 1
        case .litre: 1000
        case .teaspoon: 5
        case .tablespoon: 15
        case .cup: 250
        case .usCup: 236.5882365
        case .fluidOunce: 29.5735295625
        }
    }
}

/// A named portion with a known weight, e.g. "1 roti" = 40 g. Only portions with a weight from the source
/// (or confirmed by the user) are allowed: Avenure never guesses how much "a bowl" weighs.
public struct Portion: Codable, Sendable, Equatable, Hashable {
    public var name: String
    public var grams: Double
    public init(name: String, grams: Double) { self.name = name; self.grams = grams }
}

public enum ServingError: Error, Equatable, Sendable {
    case notPositive, implausiblyLarge, unknownPortion(String), volumeNeedsDensity
}

/// How much of a food was eaten.
public enum ServingAmount: Codable, Sendable, Equatable {
    case mass(Double, MassUnit)
    case volume(Double, VolumeUnit)
    case portions(Double, name: String)

    /// The amount in grams. Volumes need the food's density (g per ml), which only liquids from a source have.
    public func grams(portions: [Portion], gramsPerMillilitre: Double?) throws -> Double {
        let g: Double
        switch self {
        case .mass(let x, let u): g = x * u.grams
        case .volume(let x, let u):
            guard let d = gramsPerMillilitre, d > 0 else { throw ServingError.volumeNeedsDensity }
            g = x * u.millilitres * d
        case .portions(let x, let name):
            guard let p = portions.first(where: { $0.name.caseInsensitiveCompare(name) == .orderedSame })
            else { throw ServingError.unknownPortion(name) }
            g = x * p.grams
        }
        guard g.isFinite, g > 0 else { throw ServingError.notPositive }
        guard g <= FoodValidator.maxGramsPerItem else { throw ServingError.implausiblyLarge }
        return g
    }
}

// MARK: - Foods and meals

/// Whether values are for the food raw, cooked, dry (e.g. uncooked lentils or rice) or as sold. Cooking changes
/// weight (rice roughly triples, meat loses water), so 100 g of cooked rice and 100 g of dry rice are different foods.
public enum FoodState: String, Codable, Sendable, CaseIterable {
    case raw, cooked, dry, asSold
    public var label: String { self == .asSold ? "as sold" : rawValue }
}

/// A food with values per 100 g, as published by its source.
public struct Food: Codable, Sendable, Equatable, Identifiable {
    public var id: String          // source-specific, e.g. "fdc:2345678"; user foods use "user:<uuid>"
    public var name: String
    public var per100g: NutrientAmounts
    public var portions: [Portion]
    public var gramsPerMillilitre: Double?
    public var source: NutritionSource
    public var barcode: String?
    /// nil when the source doesn't say (older saved foods too).
    public var state: FoodState?

    public init(id: String, name: String, per100g: NutrientAmounts, portions: [Portion] = [],
                gramsPerMillilitre: Double? = nil, source: NutritionSource, barcode: String? = nil, state: FoodState? = nil) {
        self.id = id; self.name = name; self.per100g = per100g; self.portions = portions
        self.gramsPerMillilitre = gramsPerMillilitre; self.source = source; self.barcode = barcode; self.state = state
    }

    /// Nutrients for `grams` of this food.
    public func nutrients(grams: Double) -> NutrientAmounts { per100g.scaled(by: grams / 100) }
}

public enum MealType: String, Codable, Sendable, CaseIterable, Identifiable {
    case breakfast, lunch, dinner, snack, drink, other
    public var id: String { rawValue }
    public var label: String { rawValue == "other" ? "Other" : rawValue.capitalized }

    /// A sensible default from the local time; the user can always change it before saving.
    public static func suggested(for date: Date, calendar: Calendar = .current) -> MealType {
        switch calendar.component(.hour, from: date) {
        case 5..<11: .breakfast
        case 11..<16: .lunch
        case 17..<22: .dinner
        default: .snack
        }
    }
}

/// One food in a meal, with its values frozen at the time of logging (a later database change doesn't
/// silently rewrite history).
public struct LoggedFood: Codable, Sendable, Equatable, Identifiable {
    public var id: UUID
    public var food: Food
    public var grams: Double
    /// How the amount was given, so the meal can be edited the way it was entered ("2 roti", not "80 g").
    public var amount: ServingAmount
    /// Set when the portion was guessed by the user rather than weighed or read from a package.
    public var portionIsEstimated: Bool

    public init(id: UUID = UUID(), food: Food, amount: ServingAmount, portionIsEstimated: Bool) throws {
        self.id = id; self.food = food; self.amount = amount; self.portionIsEstimated = portionIsEstimated
        grams = try amount.grams(portions: food.portions, gramsPerMillilitre: food.gramsPerMillilitre)
    }

    public var nutrients: NutrientAmounts { food.nutrients(grams: grams) }
    public var isEstimate: Bool { portionIsEstimated || food.source.isEstimate }
}

public struct Meal: Record {
    public static let kind = "meal"
    public var id: UUID
    public var type: MealType
    public var eatenAt: Date
    public var title: String
    public var items: [LoggedFood]
    /// Water drunk with or as this entry, in ml (tracked separately from food water content).
    public var waterMillilitres: Double?
    public var recipe: String?

    public init(id: UUID = UUID(), type: MealType, eatenAt: Date, title: String = "", items: [LoggedFood],
                waterMillilitres: Double? = nil) {
        self.id = id; self.type = type; self.eatenAt = eatenAt; self.title = title; self.items = items
        self.waterMillilitres = waterMillilitres
    }

    public var totals: NutrientTotals {
        var t = NutrientTotals()
        for i in items { t.add(i.nutrients) }
        return t
    }
    public var isEstimate: Bool { items.contains { $0.isEstimate } }

    /// Energy as a range, from each item's uncertainty (EnergyRange). nil when no item has an energy value.
    public var energyRange: EnergyRange? { EnergyRange.of(items) }
}

/// A stated uncertainty for energy, shown with estimates ("about 650 kcal, 520–780"). This is a convention, not a
/// statistical interval: weighed or label amounts from a label or database add nothing; a guessed portion adds ±25 %
/// of that item (portion guesses commonly miss by a quarter or more); an estimated food value (e.g. a homemade
/// recipe) adds ±20 %; both together ±40 %.
public struct EnergyRange: Sendable, Equatable {
    public var low: Double
    public var central: Double
    public var high: Double
    public var isExact: Bool { low == high }

    public static let portionGuess = 0.25
    public static let estimatedValues = 0.20

    public static func uncertainty(_ i: LoggedFood) -> Double {
        (i.portionIsEstimated ? portionGuess : 0) + (i.food.source.isEstimate ? estimatedValues : 0) - (i.portionIsEstimated && i.food.source.isEstimate ? 0.05 : 0)
    }

    public static func of(_ items: [LoggedFood]) -> EnergyRange? {
        var lo = 0.0, mid = 0.0, hi = 0.0, any = false
        for i in items {
            guard let e = i.nutrients[.energy] else { continue }
            any = true
            let u = uncertainty(i)
            lo += e * (1 - u); mid += e; hi += e * (1 + u)
        }
        return any ? EnergyRange(low: lo, central: mid, high: hi) : nil
    }
}

// MARK: - Validation

public enum FoodValidationError: Error, Equatable, Sendable {
    case negative(Nutrient), implausible(Nutrient), energyDoesNotMatch, empty, inTheFuture, tooOld, tooMuchWater
}

public enum FoodValidator {
    public static let maxGramsPerItem: Double = 5_000
    public static let maxItemsPerMeal = 40
    public static let maxWaterPerEntry: Double = 5_000
    public static let maxAge: TimeInterval = 400 * 86_400
    public static let maxTitleLength = 80

    /// Checks values per 100 g: nothing negative or physically impossible, sugar and fibre not above carbohydrate,
    /// and, when every macronutrient is known, energy roughly matching 4/4/9 kcal per gram (labels round and use
    /// other factors, so the window is wide; a mismatch beyond it is usually a typo such as kJ entered as kcal).
    public static func check(_ food: Food) throws {
        let v = food.per100g
        for n in Nutrient.allCases {
            guard let x = v[n] else { continue }
            guard x.isFinite, x >= 0 else { throw FoodValidationError.negative(n) }
            guard x <= n.maxPer100g else { throw FoodValidationError.implausible(n) }
        }
        let macroGrams = (v[.protein] ?? 0) + (v[.carbohydrate] ?? 0) + (v[.fat] ?? 0)
        if macroGrams > 100.5 { throw FoodValidationError.implausible(.carbohydrate) }
        if let c = v[.carbohydrate], let s = v[.sugar], s > c + 0.5 { throw FoodValidationError.implausible(.sugar) }
        if let e = v[.energy], let p = v[.protein], let c = v[.carbohydrate], let f = v[.fat] {
            let expected = 4 * p + 4 * c + 9 * f
            // Fibre and alcohol make real foods differ; allow ±25% plus 20 kcal.
            if abs(e - expected) > 0.25 * max(e, expected) + 20 { throw FoodValidationError.energyDoesNotMatch }
        }
    }

    public static func validated(_ m: Meal, now: Date) throws -> Meal {
        guard !m.items.isEmpty || (m.waterMillilitres ?? 0) > 0 else { throw FoodValidationError.empty }
        guard m.items.count <= maxItemsPerMeal else { throw FoodValidationError.empty }
        guard m.eatenAt <= now.addingTimeInterval(5 * 60) else { throw FoodValidationError.inTheFuture }
        guard m.eatenAt >= now.addingTimeInterval(-maxAge) else { throw FoodValidationError.tooOld }
        if let w = m.waterMillilitres { guard w.isFinite, w >= 0, w <= maxWaterPerEntry else { throw FoodValidationError.tooMuchWater } }
        for i in m.items { try check(i.food) }
        var clean = m
        clean.title = String(m.title.split(whereSeparator: \.isWhitespace).joined(separator: " ").prefix(maxTitleLength))
        return clean
    }
}

// MARK: - Goals

/// The user's own daily targets. All optional and off by default: Avenure never picks a calorie number for anyone.
public struct NutritionGoals: Codable, Sendable, Equatable {
    public var energy: Double?
    public var protein: Double?
    public var water: Double?

    public init(energy: Double? = nil, protein: Double? = nil, water: Double? = nil) {
        self.energy = energy; self.protein = protein; self.water = water
    }

    public static let energyRange: ClosedRange<Double> = 800...6000
    public static let proteinRange: ClosedRange<Double> = 10...400
    public static let waterRange: ClosedRange<Double> = 250...8000
    /// Below this, the goal screen suggests talking to a doctor or dietitian. It doesn't refuse: it's the user's goal.
    public static let lowEnergyNotice: Double = 1200

    /// Out-of-range numbers are refused (a slip like 20000 shouldn't become a goal).
    public func validated() -> NutritionGoals? {
        if let e = energy, !Self.energyRange.contains(e) { return nil }
        if let p = protein, !Self.proteinRange.contains(p) { return nil }
        if let w = water, !Self.waterRange.contains(w) { return nil }
        return self
    }
    public var showsLowEnergyNotice: Bool { (energy ?? .infinity) < Self.lowEnergyNotice }
}

/// "Remaining" relative to the user's own goal. Over the goal is reported plainly, without judgement.
public enum GoalProgress: Equatable, Sendable {
    case noGoal
    case remaining(Double)
    case over(Double)

    public static func of(consumed: Double, goal: Double?) -> GoalProgress {
        guard let g = goal else { return .noGoal }
        return consumed <= g ? .remaining(g - consumed) : .over(consumed - g)
    }
}

// MARK: - History

public struct NutritionDay: Sendable, Equatable, Identifiable {
    public var day: Date            // start of the local day
    public var totals: NutrientTotals
    public var water: Double        // ml logged as drinks/water
    public var mealCount: Int
    public var hasEstimates: Bool
    public var id: Date { day }
}

public enum NutritionHistory {
    /// Per-day totals for the `days` local days ending today, oldest first. Days are calendar days in the user's
    /// time zone, so DST changes (23- or 25-hour days) and travel are handled by the calendar, not by 86,400 s.
    public static func days(_ meals: [Meal], ending now: Date, count days: Int, calendar: Calendar = .current) -> [NutritionDay] {
        let today = calendar.startOfDay(for: now)
        guard days > 0, let first = calendar.date(byAdding: .day, value: -(days - 1), to: today) else { return [] }
        var buckets: [Date: [Meal]] = [:]
        for m in meals where m.eatenAt >= first && m.eatenAt <= now {
            buckets[calendar.startOfDay(for: m.eatenAt), default: []].append(m)
        }
        return (0..<days).compactMap { i in
            guard let d = calendar.date(byAdding: .day, value: i, to: first) else { return nil }
            let ms = buckets[d] ?? []
            var t = NutrientTotals()
            for m in ms { for item in m.items { t.add(item.nutrients) } }
            return NutritionDay(day: d, totals: t, water: ms.reduce(0) { $0 + ($1.waterMillilitres ?? 0) },
                                mealCount: ms.count, hasEstimates: ms.contains { $0.isEstimate })
        }
    }

    /// Where the energy came from: protein and carbohydrate at 4 kcal/g, fat at 9 kcal/g (Atwater factors),
    /// averaged over logged days, as shares that add up to 1. nil without all three macros logged. This is a
    /// calculation from logged grams, so it can differ from the logged calorie total.
    public static func macroEnergyShare(_ days: [NutritionDay]) -> (protein: Double, carbohydrate: Double, fat: Double)? {
        guard let p = averagePerLoggedDay(days, .protein), let c = averagePerLoggedDay(days, .carbohydrate),
              let f = averagePerLoggedDay(days, .fat) else { return nil }
        let pe = p * 4, ce = c * 4, fe = f * 9, total = pe + ce + fe
        guard total > 0 else { return nil }
        return (pe / total, ce / total, fe / total)
    }

    /// Average per logged day (days with nothing logged are left out, not counted as zero-calorie days).
    public static func averagePerLoggedDay(_ days: [NutritionDay], _ n: Nutrient) -> Double? {
        let logged = days.filter { $0.mealCount > 0 }
        guard !logged.isEmpty else { return nil }
        let values = logged.compactMap { $0.totals.amounts[n] }
        guard !values.isEmpty else { return nil }
        return values.reduce(0, +) / Double(values.count)
    }
}

