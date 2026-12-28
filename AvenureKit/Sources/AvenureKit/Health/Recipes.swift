import Foundation

public enum Allergen: String, Codable, Sendable, CaseIterable, Identifiable {
    case dairy, egg, gluten, nuts, soy, fish, meat
    public var id: String { rawValue }
    public var label: String { rawValue.capitalized }
}
public enum Diet: String, Codable, Sendable, CaseIterable, Identifiable {
    case everything, vegetarian, eggetarian, pescatarian, vegan
    public var id: String { rawValue }
    public var label: String { rawValue.capitalized }
    var excludes: Set<Allergen> {
        switch self {
        case .everything: []
        case .vegetarian: [.meat, .fish, .egg]
        case .eggetarian: [.meat, .fish]
        case .pescatarian: [.meat]
        case .vegan: [.meat, .fish, .egg, .dairy]
        }
    }
}

public struct Recipe: Identifiable, Equatable, Sendable, Hashable {
    public struct Ingredient: Equatable, Sendable, Hashable {
        public var food: String?; public var name: String; public var grams: Double
        public var unit: String?; public var perUnit: Double       // "tsp" and grams in one; nil unit = grams
        /// "120 g", "1½ tsp"
        public func amount(servings: Int) -> String {
            let g = grams * Double(servings)
            guard let unit else { return "\(Int(g.rounded())) g" }
            let q = (g / perUnit * 4).rounded() / 4, whole = Int(q), part = ["", "¼", "½", "¾"][Int((q - Double(whole)) * 4)]
            return (whole == 0 && !part.isEmpty ? part : "\(whole)\(part)") + (unit.isEmpty ? "" : " " + unit)
        }
    }
    public struct Step: Equatable, Sendable, Hashable { public var title: String; public var text: String; public var seconds: Int? }
    public var id: String, name: String, cuisine: String, minutes: Int, meal: Set<MealType>, contains: Set<Allergen>
    public var ingredients: [Ingredient], steps: [Step]

    public func fits(diet: Diet, avoiding: Set<Allergen>) -> Bool { contains.isDisjoint(with: diet.excludes.union(avoiding)) }
    /// Every ingredient with measured values, at this recipe's amounts. Spices without values are left out of the sum.
    public func foods(servings: Int = 1) -> [LoggedFood] {
        ingredients.compactMap { i in
            i.food.flatMap(FoodTable.food).flatMap { try? LoggedFood(food: $0, amount: .mass(i.grams * Double(servings), .gram), portionIsEstimated: false) }
        }
    }
    public var nutrition: NutrientTotals { var t = NutrientTotals(); for f in foods() { t.add(f.nutrients) }; return t }
    public var isVegetarian: Bool { fits(diet: .eggetarian, avoiding: []) }
    public var isHighProtein: Bool { (nutrition.amounts[.protein] ?? 0) >= 25 }
    public var isQuick: Bool { minutes <= 20 }

    public static func named(_ id: String) -> Recipe? { all.first { $0.id == id } }
    public static let cuisines = ["Indian", "Mediterranean", "Mexican", "Japanese"]

    /// What to offer first: allowed for this person, their cuisines before others, then the quickest.
    public static func suggested(_ f: FoodPreferences, meal: MealType? = nil) -> [Recipe] {
        all.filter { $0.fits(diet: f.diet, avoiding: f.avoid) && $0.minutes <= f.maxMinutes && (meal == nil || $0.meal.contains(meal!)) }
            .enumerated().sorted { a, b in
                let x = f.cuisines.contains(a.element.cuisine), y = f.cuisines.contains(b.element.cuisine)
                return x != y ? x : a.offset < b.offset
            }.map(\.element)
    }

    private static func g(_ food: String, _ grams: Double, _ name: String? = nil) -> Ingredient { .init(food: food, name: name ?? FoodTable.food(food)?.name ?? food, grams: grams, unit: nil, perUnit: 1) }
    private static func u(_ food: String?, _ n: Double, _ unit: String, _ each: Double, _ name: String? = nil) -> Ingredient { .init(food: food, name: name ?? food.flatMap { FoodTable.food($0)?.name } ?? "", grams: n * each, unit: unit, perUnit: each) }
    private static func s(_ title: String, _ text: String, _ minutes: Double? = nil) -> Step { .init(title: title, text: text, seconds: minutes.map { Int($0 * 60) }) }

    /// Amounts are for one serving.
    public static let all: [Recipe] = [
        .init(id: "paneer-tikka-bowl", name: "Paneer tikka bowl", cuisine: "Indian", minutes: 25, meal: [.lunch, .dinner], contains: [.dairy],
              ingredients: [g("paneer", 120), g("rice", 150, "Cooked rice"), g("yogurt", 80), u("pepper", 0.5, "", 160, "Pepper"), u("oil", 1, "tsp", 4.5), u("curry_powder", 1, "tsp", 2, "Tikka spices")],
              steps: [s("Marinate the paneer", "Mix the spices with half the yogurt. Turn the paneer and pepper in it.", 10), s("Sear the paneer", "Turn the cubes until golden on each side.", 6), s("Cook the peppers", "Toss in the same pan until just soft.", 3), s("Build the bowl", "Rice first, then paneer and peppers. Spoon over the rest of the yogurt.")]),
        .init(id: "egg-bhurji-wrap", name: "Egg bhurji wrap", cuisine: "Indian", minutes: 15, meal: [.breakfast, .lunch], contains: [.egg, .gluten],
              ingredients: [u("egg", 2, "", 50), u("roti", 2, "", 45), g("onion", 40), g("tomato", 60), u("chilli", 1, "", 5), u("oil", 1, "tsp", 4.5), u("curry_powder", 0.5, "tsp", 2)],
              steps: [s("Soften the onion", "Cook in the oil until see-through.", 3), s("Add tomato and spices", "Stir until the tomato breaks down.", 2), s("Scramble the eggs", "Stir gently until fully set.", 3), s("Wrap", "Warm the rotis, fill and roll.")]),
        .init(id: "chicken-tikka", name: "Chicken tikka", cuisine: "Indian", minutes: 35, meal: [.dinner], contains: [.dairy, .meat],
              ingredients: [g("chicken_raw", 180), g("yogurt", 60), g("onion", 50), g("rice", 150, "Cooked rice"), u("lemon_juice", 1, "tbsp", 15), u("oil", 1, "tsp", 4.5), u("curry_powder", 2, "tsp", 2, "Tikka spices")],
              steps: [s("Marinate", "Coat the chicken in yogurt, lemon and spices.", 15), s("Heat the grill", "Set the oven grill to high and line a tray."), s("Grill the chicken", "Turn once. It is ready at 74 °C inside, with no pink left.", 14), s("Rest and serve", "Rest the chicken, then serve over rice with onion.", 3)]),
        .init(id: "handvo", name: "Handvo", cuisine: "Indian", minutes: 45, meal: [.breakfast, .snack], contains: [.dairy, .gluten],
              ingredients: [g("semolina", 50), g("besan", 20), g("yogurt", 80), g("zucchini", 80, "Grated zucchini"), g("carrot", 30, "Grated carrot"), u("oil", 2, "tsp", 4.5), u(nil, 1, "tsp", 3, "Mustard and sesame seeds"), u(nil, 0.5, "tsp", 2, "Baking soda")],
              steps: [s("Rest the batter", "Mix semolina, flour, yogurt and vegetables. Leave to swell.", 15), s("Crackle the seeds", "Heat the oil in a small pan and add the seeds until they pop.", 1), s("Cook the first side", "Stir in the baking soda, pour over the seeds, cover and cook on low.", 12), s("Turn and finish", "Flip and cook until a knife comes out clean.", 10)]),
        .init(id: "rajma-chawal", name: "Rajma chawal", cuisine: "Indian", minutes: 35, meal: [.lunch, .dinner], contains: [],
              ingredients: [g("kidney_beans", 180, "Cooked kidney beans"), g("rice", 180, "Cooked rice"), g("canned_tomato", 120), g("onion", 60), g("ginger", 5), g("garlic", 5), u("oil", 2, "tsp", 4.5), u("curry_powder", 1.5, "tsp", 2, "Rajma spices")],
              steps: [s("Brown the onion", "Cook in the oil until deep golden.", 8), s("Cook the tomato", "Add ginger, garlic, tomato and spices until the oil separates.", 7), s("Simmer the beans", "Add beans and a splash of water. Mash a few to thicken.", 15), s("Serve", "Spoon over the rice.")]),
        .init(id: "moong-chilla", name: "Moong chilla", cuisine: "Indian", minutes: 20, meal: [.breakfast], contains: [],
              ingredients: [g("mung_dry", 60, "Moong beans, soaked overnight"), g("onion", 30), u("chilli", 1, "", 5), g("ginger", 5), g("coriander", 5), u("oil", 2, "tsp", 4.5)],
              steps: [s("Blend the batter", "Drain the beans and blend with ginger, chilli and a little water."), s("Heat the pan", "Medium heat, a few drops of oil.", 2), s("Cook the first side", "Spread thin, scatter onion and coriander.", 3), s("Turn", "Cook until golden and set through.", 2)]),
        .init(id: "chicken-curry", name: "Chicken curry", cuisine: "Indian", minutes: 40, meal: [.dinner], contains: [.meat],
              ingredients: [g("chicken_raw", 180), g("canned_tomato", 120), g("onion", 80), g("ginger", 5), g("garlic", 5), u("oil", 2, "tsp", 4.5), u("curry_powder", 2, "tsp", 2), g("rice", 150, "Cooked rice")],
              steps: [s("Brown the onion", "Cook in the oil until golden.", 8), s("Add spices and tomato", "Stir until thick.", 5), s("Simmer the chicken", "Cover and cook until 74 °C inside, with no pink left.", 20), s("Serve", "Spoon over rice.")]),
        .init(id: "palak-paneer", name: "Palak paneer", cuisine: "Indian", minutes: 25, meal: [.lunch, .dinner], contains: [.dairy, .gluten],
              ingredients: [g("spinach", 200), g("paneer", 100), g("onion", 50), g("garlic", 5), u("oil", 1, "tsp", 4.5), u("curry_powder", 1, "tsp", 2), u("roti", 2, "", 45)],
              steps: [s("Wilt the spinach", "Blanch, drain and blend.", 2), s("Cook the onion", "With garlic and spices, until golden.", 6), s("Combine", "Add spinach and paneer and warm through.", 5), s("Serve", "With warm rotis.")]),
        .init(id: "masala-omelette", name: "Masala omelette", cuisine: "Indian", minutes: 10, meal: [.breakfast], contains: [.egg],
              ingredients: [u("egg", 3, "", 50), g("onion", 30), g("tomato", 40), u("chilli", 1, "", 5), g("coriander", 3), u("oil", 1, "tsp", 4.5)],
              steps: [s("Beat the eggs", "With onion, tomato, chilli and coriander."), s("Cook the first side", "Medium heat until the edges set.", 3), s("Turn", "Fold or flip and cook until fully set.", 2)]),
        .init(id: "dal-rice", name: "Dal & rice", cuisine: "Indian", minutes: 30, meal: [.lunch, .dinner], contains: [.dairy],
              ingredients: [g("lentils", 200), g("rice", 180, "Cooked rice"), g("onion", 40), g("tomato", 60), g("garlic", 5), u("butter", 2, "tsp", 4.7), u("curry_powder", 1, "tsp", 2, "Turmeric and cumin")],
              steps: [s("Warm the lentils", "Simmer with turmeric and water until creamy.", 12), s("Make the tadka", "Melt the butter and brown the garlic and onion.", 5), s("Combine", "Add tomato, then stir into the dal.", 5), s("Serve", "Over rice.")]),
        .init(id: "yogurt-berries", name: "Yogurt & berries", cuisine: "Mediterranean", minutes: 5, meal: [.breakfast, .snack], contains: [.dairy, .nuts, .gluten],
              ingredients: [g("greek_yogurt", 200), g("blueberry", 50), g("raspberry", 50), g("granola", 30), u("honey", 1, "tsp", 7)],
              steps: [s("Spoon the yogurt", "Into a bowl."), s("Top", "Add berries, granola and honey.")]),
        .init(id: "chickpea-salad", name: "Chickpea salad", cuisine: "Mediterranean", minutes: 10, meal: [.lunch], contains: [.dairy],
              ingredients: [g("chickpeas", 160), g("cucumber", 100), g("tomato", 100), g("feta", 40), g("olives", 25), g("onion", 20), u("olive_oil", 2, "tsp", 4.5), u("lemon_juice", 1, "tbsp", 15)],
              steps: [s("Chop", "Cucumber, tomato and onion into small pieces."), s("Dress", "Toss everything with oil and lemon."), s("Finish", "Crumble over the feta.")]),
        .init(id: "hummus-plate", name: "Falafel plate", cuisine: "Mediterranean", minutes: 20, meal: [.lunch, .dinner], contains: [.gluten],
              ingredients: [g("falafel", 120), g("hummus", 60), g("tomato", 80), g("cucumber", 80), g("lettuce", 40), u("lemon_juice", 1, "tbsp", 15)],
              steps: [s("Heat the falafel", "In the oven at 200 °C until crisp.", 12), s("Chop the salad", "Tomato, cucumber and lettuce with lemon."), s("Plate", "Spread the hummus and add the rest.")]),
        .init(id: "bean-tacos", name: "Bean & corn tacos", cuisine: "Mexican", minutes: 15, meal: [.lunch, .dinner], contains: [],
              ingredients: [u("corn_tortilla", 3, "", 25), g("kidney_beans", 130), g("corn", 60), g("tomato", 60), g("avocado", 50), g("onion", 20), u("oil", 1, "tsp", 4.5), u("lemon_juice", 1, "tbsp", 15, "Lime or lemon juice")],
              steps: [s("Fry the beans", "With oil and a pinch of chilli, crushing a few.", 5), s("Char the corn", "In a hot dry pan.", 3), s("Warm the tortillas", "Thirty seconds a side.", 1), s("Fill", "Beans, corn, tomato, avocado, onion and lime.")]),
        .init(id: "beef-tacos", name: "Beef tacos", cuisine: "Mexican", minutes: 20, meal: [.dinner], contains: [.meat, .dairy],
              ingredients: [u("corn_tortilla", 3, "", 25), g("beef", 110, "Ground beef, cooked weight"), g("lettuce", 30), g("tomato", 60), g("cheddar", 20), g("onion", 20)],
              steps: [s("Brown the beef", "Break it up and cook until 71 °C, with no pink left.", 8), s("Season", "Add onion and spices.", 3), s("Warm the tortillas", "Thirty seconds a side.", 1), s("Fill", "Beef, lettuce, tomato and cheese.")]),
        .init(id: "salmon-rice-bowl", name: "Salmon rice bowl", cuisine: "Japanese", minutes: 25, meal: [.lunch, .dinner], contains: [.fish, .soy, .gluten],
              ingredients: [g("salmon", 130, "Salmon, cooked weight"), g("rice", 160, "Cooked rice"), g("cucumber", 60), g("avocado", 50), u("soy_sauce", 2, "tsp", 6), g("nori", 2)],
              steps: [s("Bake the salmon", "At 200 °C until it flakes, 63 °C inside.", 13), s("Slice", "Cucumber and avocado."), s("Build", "Rice, salmon, vegetables, then soy sauce and nori.")]),
        .init(id: "tofu-noodles", name: "Tofu noodle bowl", cuisine: "Japanese", minutes: 15, meal: [.lunch, .dinner], contains: [.soy, .gluten],
              ingredients: [g("tofu", 150), g("rice_noodles", 180), g("cabbage", 60), g("carrot", 40), g("mushroom", 50), u("soy_sauce", 1, "tbsp", 18), u("oil", 1, "tsp", 4.5)],
              steps: [s("Crisp the tofu", "In the oil, turning now and then.", 6), s("Add vegetables", "Stir-fry until just tender.", 3), s("Toss", "Add noodles and soy sauce.", 2)]),
        .init(id: "veg-stir-fry", name: "Tofu & quinoa bowl", cuisine: "Japanese", minutes: 15, meal: [.lunch, .dinner], contains: [.soy, .gluten],
              ingredients: [g("tofu", 150), g("quinoa", 150), g("broccoli", 80), g("pepper", 60), u("soy_sauce", 1, "tbsp", 18), u("oil", 1, "tsp", 4.5)],
              steps: [s("Crisp the tofu", "In the oil until golden.", 6), s("Steam the broccoli", "Until bright green.", 4), s("Build", "Quinoa, tofu, broccoli and pepper with soy sauce.")]),
    ]
}

public struct FoodPreferences: Codable, Equatable, Sendable {
    public var cuisines: Set<String> = []
    public var diet = Diet.everything
    public var avoid: Set<Allergen> = []
    public var maxMinutes = 45
    public init() {}
}

/// One planned meal. The id is the day and the meal, so two devices planning the same slot meet in one record.
public struct PlannedMeal: Record {
    public static let kind = "meal_plan"
    public var id: UUID
    public var day: String
    public var type: MealType
    public var recipe: String
    public var servings: Int
    public init(day: String, type: MealType, recipe: String, servings: Int = 1) {
        id = UUID(stable: "meal|\(day)|\(type.rawValue)"); self.day = day; self.type = type; self.recipe = recipe; self.servings = servings
    }
}

public struct GroceryItem: Record {
    public static let kind = "grocery"
    public var id: UUID
    public var name: String
    public var amount: String
    public var checked = false
    public init(name: String, amount: String) { id = UUID(stable: "grocery|" + name.lowercased()); self.name = name; self.amount = amount }

    /// One line per ingredient across all planned meals, amounts added up. Ticks survive a rebuild when the amount
    /// hasn't changed.
    public static func list(for meals: [PlannedMeal], existing: [GroceryItem] = []) -> [GroceryItem] {
        var sums: [String: Recipe.Ingredient] = [:]
        for m in meals {
            for i in Recipe.named(m.recipe)?.ingredients ?? [] {
                var x = i; x.grams = i.grams * Double(m.servings)
                let key = i.name + "|" + (i.unit ?? "g")
                if let have = sums[key] { x.grams += have.grams }
                sums[key] = x
            }
        }
        let ticks = Dictionary(existing.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        // The same food in two units becomes one line: "80 g + 2 tsp".
        return Dictionary(grouping: sums.values, by: \.name).map { name, parts in
            var item = GroceryItem(name: name, amount: parts.sorted { ($0.unit ?? "") < ($1.unit ?? "") }.map { $0.amount(servings: 1) }.joined(separator: " + "))
            if let old = ticks[item.id], old.amount == item.amount { item.checked = old.checked }
            return item
        }.sorted { $0.name < $1.name }
    }
}
