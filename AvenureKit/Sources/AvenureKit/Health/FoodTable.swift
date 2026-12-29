import Foundation

/// The bundled foods: measured values from public nutrient files (scripts/build-foods.py), so recipes and photo
/// estimates work offline.
public enum FoodTable {
    struct Entry: Decodable {
        var key: String, code: Int, source: String, name: String, standIn: Bool, portion: Double, labels: [String], per100g: NutrientAmounts
    }
    static let entries: [Entry] = {
        let url = Bundle.module.url(forResource: "foods", withExtension: "json")!
        return try! JSONDecoder().decode([Entry].self, from: Data(contentsOf: url))      // ships with the app; checked by tests
    }()
    private static let byKey = Dictionary(uniqueKeysWithValues: entries.map { ($0.key, $0) })
    private static let byLabel = Dictionary(entries.flatMap { e in e.labels.map { ($0, e) } }, uniquingKeysWith: { a, _ in a })

    static func food(_ e: Entry) -> Food {
        Food(id: "table:" + e.key, name: e.name, per100g: e.per100g, portions: [Portion(name: "portion", grams: e.portion)],
             source: e.standIn ? .estimate(basis: "Closest measured food in \(e.source)") : .database(name: e.source, id: String(e.code)))
    }
    public static func food(_ key: String) -> Food? { byKey[key].map(food) }
    public static func usualGrams(_ key: String) -> Double? { byKey[key]?.portion }
    /// A first guess at an amount, for the person to correct.
    public static func startingGrams(_ f: Food) -> Double { entries.first { food($0).id == f.id }?.portion ?? f.portions.first?.grams ?? 100 }
    public static var all: [Food] { entries.map(food).sorted { $0.name < $1.name } }

    /// Every word typed must start a word of the name.
    public static func search(_ query: String) -> [Food] {
        let q = query.lowercased().split(separator: " ")
        guard !q.isEmpty else { return all }
        return all.filter { f in
            let words = f.name.lowercased().split { !$0.isLetter && !$0.isNumber }
            return q.allSatisfy { t in words.contains { $0.hasPrefix(t) } }
        }
    }

    /// A starting point from what the photo classifier saw: known foods at their usual portion, always marked as an
    /// estimate. A label without measured values is returned by name so the person can add it.
    public static func estimate(from s: PhotoFoodSuggestions) -> (items: [LoggedFood], maybe: [LoggedFood], unknown: [String]) {
        var items: [LoggedFood] = [], maybe: [LoggedFood] = [], unknown: [String] = []
        for (n, label) in (s.foods + s.maybe).enumerated() {
            guard let e = byLabel[label] else { if n < s.foods.count { unknown.append(label) }; continue }
            guard !(items + maybe).contains(where: { $0.food.id == "table:" + e.key }) else { continue }
            if let i = try? LoggedFood(food: food(e), amount: .mass(e.portion, .gram), portionIsEstimated: true) { if n < s.foods.count { items.append(i) } else { maybe.append(i) } }
        }
        return (items, maybe, unknown)
    }
}
