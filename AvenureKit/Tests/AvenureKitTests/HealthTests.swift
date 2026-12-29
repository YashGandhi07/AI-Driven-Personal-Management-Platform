import Foundation
import Testing
@testable import AvenureKit

@Suite struct FoodTableTests {
    @Test func everyBundledFoodIsPlausibleAndSourced() throws {
        #expect(FoodTable.entries.count >= 80 && Set(FoodTable.entries.map(\.key)).count == FoodTable.entries.count)
        for e in FoodTable.entries {
            #expect(e.code > 0 && e.portion > 0 && e.per100g[.energy] != nil, "\(e.key)")
            #expect(throws: Never.self, "\(e.key)") { try FoodValidator.check(FoodTable.food(e)) }
        }
    }
    @Test func theStandInIsLabelledAnEstimate() { #expect(FoodTable.food("paneer")!.source.isEstimate && !FoodTable.food("rice")!.source.isEstimate) }
    @Test func searchMatchesWordStarts() {
        #expect(FoodTable.search("cook ri").map(\.name) == ["Cooked brown rice", "Cooked rice", "Cooked rice noodles"] && FoodTable.search("ice").isEmpty && FoodTable.search("zzz").isEmpty)
    }
    @Test func photoLabelsBecomeCorrectableEstimates() {
        let r = FoodTable.estimate(from: PhotoFoodSuggestions(foods: ["rice", "curry", "omelet", "egg"], genericFoodOnly: false, maybe: ["banana", "rice", "curry"]))
        #expect(r.items.map(\.food.name) == ["Cooked rice", "Scrambled egg"] && r.items.allSatisfy(\.isEstimate) && r.unknown == ["curry"])
        #expect(r.maybe.count == 1 && r.maybe[0].food.name.contains("anana"))
    }
    @Test func everyPhotoLabelIsOneTheClassifierCanGive() {
        let known = Set(PhotoFood.specific.values)
        for l in FoodTable.entries.flatMap(\.labels) where !["salmon", "beef", "fried egg", "scrambled eggs", "bread", "white bread"].contains(l) { #expect(known.contains(l), "\(l)") }
    }
}

@Suite struct RecipeTests {
    @Test(arguments: Recipe.all) func eachRecipeIsComplete(r: Recipe) {
        #expect(r.steps.count >= 2 && r.minutes > 0 && !r.meal.isEmpty && Recipe.cuisines.contains(r.cuisine))
        #expect(r.ingredients.allSatisfy { !$0.name.isEmpty && $0.grams > 0 && ($0.food == nil || FoodTable.food($0.food!) != nil) })
        #expect(r.foods().count == r.ingredients.count { $0.food != nil })
        let kcal = r.nutrition.amounts[.energy] ?? 0
        #expect((150...1100).contains(kcal), "\(Int(kcal)) kcal")
        #expect(Double(r.steps.compactMap(\.seconds).reduce(0, +)) / 60 <= Double(r.minutes) + 1, "timers are longer than the recipe")
    }
    /// The allergen list is safety information, so it is checked against the ingredients themselves.
    @Test(arguments: Recipe.all) func allergensMatchTheIngredients(r: Recipe) {
        let holds: [Allergen: Set<String>] = [
            .dairy: ["paneer", "yogurt", "greek_yogurt", "butter", "feta", "cheddar", "milk"], .egg: ["egg", "cooked_egg", "pancake", "waffle"],
            .gluten: ["roti", "naan", "tortilla", "whole_wheat", "semolina", "bread", "pasta", "soy_sauce", "granola", "falafel"], .nuts: ["almonds", "cashews", "granola"],
            .soy: ["soy_sauce", "tofu"], .fish: ["salmon"], .meat: ["chicken", "chicken_raw", "beef", "burger"]]
        for (a, foods) in holds {
            #expect(r.contains.contains(a) == r.ingredients.contains { $0.food.map(foods.contains) ?? false }, "\(a)")
        }
    }
    @Test func dietsAndAllergiesAreRespected() {
        for d in Diet.allCases { for a in Allergen.allCases {
            var f = FoodPreferences(); f.diet = d; f.avoid = [a]; f.maxMinutes = 90
            #expect(Recipe.suggested(f).allSatisfy { !$0.contains.contains(a) && $0.contains.isDisjoint(with: d.excludes) })
        } }
    }
    @Test func favouriteCuisinesComeFirst() { var f = FoodPreferences(); f.cuisines = ["Japanese"]; #expect(Recipe.suggested(f).prefix(3).allSatisfy { $0.cuisine == "Japanese" }) }
    @Test func amountsScaleAndReadWell() {
        let r = Recipe.named("paneer-tikka-bowl")!
        #expect(r.ingredients[0].amount(servings: 1) == "120 g" && r.ingredients[0].amount(servings: 3) == "360 g")
        #expect(r.ingredients[3].amount(servings: 1) == "½" && r.ingredients[3].amount(servings: 3) == "1½" && r.ingredients[4].amount(servings: 2) == "2 tsp")
    }
    @Test func groceriesAddUpAcrossMealsAndKeepTicks() {
        let meals = [PlannedMeal(day: "2027-01-05", type: .lunch, recipe: "paneer-tikka-bowl"), PlannedMeal(day: "2027-01-06", type: .dinner, recipe: "paneer-tikka-bowl", servings: 2)]
        var l = GroceryItem.list(for: meals)
        #expect(l.first { $0.name == "Paneer" }?.amount == "360 g" && Set(l.map(\.name)).count == l.count)
        let i = l.firstIndex { $0.name == "Paneer" }!; l[i].checked = true
        #expect(GroceryItem.list(for: meals, existing: l)[i].checked)
        #expect(!GroceryItem.list(for: meals + [PlannedMeal(day: "2027-01-07", type: .lunch, recipe: "palak-paneer")], existing: l).first { $0.name == "Paneer" }!.checked)
    }
    @Test func onePlanPerSlotOnEveryDevice() { #expect(PlannedMeal(day: "d", type: .lunch, recipe: "a").id == PlannedMeal(day: "d", type: .lunch, recipe: "b").id) }
}

@Suite struct WorkoutTests {
    static let everyTraining: [Training] = Training.Level.allCases.flatMap { l in Training.Kit.allCases.flatMap { k in Training.Location.allCases.flatMap { loc in [20, 45, 90].map { m in
        var t = Training(); t.level = l; t.equipment = k; t.location = loc; t.minutes = m; return t } } } }
    @Test func plansFitTheTimeAndTheKit() {
        for t in Self.everyTraining { for p in WorkoutPlan.starter(t) {
            #expect(!p.items.isEmpty && (p.minutes <= t.minutes || p.items.count == 1), "\(t) \(p.name) \(p.minutes)")
            if t.equipment != .fullGym { #expect(p.items.allSatisfy { Exercise.named($0.exercise)!.equipment != .gym }) }
            if t.equipment == .none, t.location == .home { #expect(p.items.allSatisfy { Exercise.named($0.exercise)!.equipment == .bodyweight }) }
        } }
    }
    @Test(arguments: Exercise.avoidable) func avoidedMovementsNeverAppear(m: String) {
        var t = Training(); t.equipment = .fullGym; t.avoid = [m]
        #expect(WorkoutPlan.starter(t).flatMap(\.items).allSatisfy { !Exercise.named($0.exercise)!.avoid.contains(m) })
    }
    @Test func theGymPlanMatchesTheDesign() {
        var t = Training(); t.equipment = .fullGym; t.minutes = 60; t.level = .intermediate
        #expect(WorkoutPlan.starter(t)[0].items.map(\.exercise) == ["bench", "pullup", "row", "shoulder", "curl"])
    }
    @Test func aSessionStartsFromLastTime() {
        let plan = WorkoutPlan(name: "U", items: [.init("bench", sets: 3, reps: 8)])
        var last = WorkoutSession(plan: plan, history: [], now: at("2027-01-01 10:00")); #expect(last.exercises[0].sets[0].kg == 0)
        last.exercises[0].sets = [.init(kg: 80, reps: 8, done: true), .init(kg: 85, reps: 6, done: true), .init(kg: 200, reps: 1)]
        #expect(WorkoutSession(plan: plan, history: [last]).exercises[0].sets.map(\.kg) == [80, 85, 85])
        #expect(last.doneSets == 2 && last.volume == 80 * 8 + 85 * 6)
    }
    @Test func poundsAreOnlyADisplay() {
        #expect(Weight.label(80, kilograms: true) == "80 kg" && Weight.label(Weight.stored(175, kilograms: false), kilograms: false) == "175 lb")
        #expect(abs(Weight.stored(Weight.shown(80, kilograms: false), kilograms: false) - 80) < 0.2)
    }
    @Test func barsCountSessionsPerDay() {
        var s = WorkoutSession(plan: WorkoutPlan(name: "U", items: []), history: [], now: at("2027-01-05 23:59")); s.endedAt = at("2027-01-06 00:41")
        #expect(s.minutes == 42 && WorkoutStats.bars([s], period: .week, now: at("2027-01-06 12:00"), calendar: toronto).map(\.value) == [0, 0, 1, 0, 0, 0, 0])
    }
}

@Suite struct SpanTests {
    @Test func overlappingSleepIsCountedOnce() {
        func i(_ a: String, _ b: String) -> DateInterval { DateInterval(start: at("2027-01-05 " + a), end: at("2027-01-05 " + b)) }
        #expect(Span.union([i("02:00", "05:00"), i("01:00", "04:00"), i("02:30", "03:00"), i("06:00", "07:00")]) == 5 * 3600 && Span.union([]) == nil)
    }
}

@Suite struct FirstDayTests {
    func profile(_ g: Set<Profile.Goal>, _ change: (inout Profile) -> Void = { _ in }) -> Profile { var p = Profile(); p.goals = g; p.bed = 23 * 60; change(&p); return p }
    let tuesday = at("2027-01-05 08:00")
    @Test func eachGoalGetsAPlace() {
        let p = profile([.focus, .nutrition, .strength]) { $0.training.days = [3]; $0.food.cuisines = ["Indian"] }
        let d = FirstDay.plan(p, day: tuesday, calendar: toronto)
        #expect(d.map(\.title) == ["Morning focus", "Paneer tikka bowl", "Strength training"] && d.map { clock($0.start) } == ["2027-01-05 09:00", "2027-01-05 12:30", "2027-01-05 18:15"])
    }
    @Test func aFreeDayStaysFree() { #expect(FirstDay.plan(profile([.focus, .strength]) { $0.keepFree = [3] }, day: tuesday, calendar: toronto).isEmpty) }
    @Test func workHoursAreLeftAlone() {
        let d = FirstDay.plan(profile([.focus]) { $0.workFrom = 540; $0.workUntil = 1020 }, day: tuesday, calendar: toronto)
        #expect(clock(d[0].start) == "2027-01-05 17:00")
    }
    @Test func nothingIsPlannedWithoutGoals() { #expect(FirstDay.plan(profile([]), day: tuesday, calendar: toronto).isEmpty) }
    @Test func theLunchRespectsTheDiet() {
        let d = FirstDay.plan(profile([.nutrition]) { $0.food.diet = .vegan; $0.food.cuisines = ["Indian"] }, day: tuesday, calendar: toronto)
        #expect(d.first?.title == "Rajma chawal")
    }
    @Test func randomizedProfilesNeverOverlapOrLeaveTheDay() {
        for seed in 0..<300 {
            var rng = Seeded(seed + 5)
            let p = profile(Set(Profile.Goal.allCases.filter { _ in Bool.random(using: &rng) })) {
                $0.wake = Int.random(in: 4...11, using: &rng) * 60; $0.bed = [21, 22, 23, 0, 1, 2].randomElement(using: &rng)! * 60
                $0.training.days = [3]; $0.training.minutes = [30, 45, 90].randomElement(using: &rng)!; $0.study = Profile.DayPart.allCases.randomElement(using: &rng)!
                if Bool.random(using: &rng) { $0.workFrom = 540; $0.workUntil = 1020 }
            }
            let d = FirstDay.plan(p, day: tuesday, calendar: toronto)
            let o = Planner.occurrences(d.filter { $0.category != .sleep }, in: DateInterval(start: at("2027-01-05 00:00"), duration: 2 * 86_400))
            #expect(Planner.conflicts(o).isEmpty, "seed \(seed)")
            #expect(o.allSatisfy { $0.start >= at("2027-01-05 00:00").addingTimeInterval(Double(p.wake) * 60) }, "seed \(seed)")
        }
    }
}

@Suite struct NoticeTests {
    @Test func missedItemsAreListedOnce() {
        let i = item("Gym", "2027-01-05 17:30", 60, .workout), o = i.occurrences(in: day("2027-01-05")), now = at("2027-01-05 20:00")
        let n = Notice.missed(o, existing: [], now: now, calendar: toronto)
        #expect(n.count == 1 && n[0].body.hasPrefix("Gym at 5:30") && Notice.missed(o, existing: Set(n.map(\.id)), now: now).isEmpty)
        #expect(Notice.missed(o, existing: [], now: at("2027-01-05 18:00")).isEmpty && Notice.missed(o, existing: [], now: at("2027-01-07 18:00")).isEmpty)
    }
}
