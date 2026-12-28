import Foundation
import Testing
@testable import AvenureKit

// Test foods use made-up round numbers and a fake source: they test arithmetic, not nutrition facts.
private func food(_ id: String, kcal: Double? = 300, p: Double? = 10, c: Double? = 50, f: Double? = 6.7,
                  portions: [Portion] = [], density: Double? = nil, source: NutritionSource = .database(name: "Test DB", id: "1")) -> Food {
    var a = NutrientAmounts()
    a[.energy] = kcal; a[.protein] = p; a[.carbohydrate] = c; a[.fat] = f
    return Food(id: id, name: id, per100g: a, portions: portions, gramsPerMillilitre: density, source: source)
}

@Suite struct NutritionUnitTests {
    @Test func massAndVolumeConversions() throws {
        #expect(abs(MassUnit.ounce.grams - 28.3495) < 0.001)
        #expect(MassUnit.pound.grams == 453.59237)
        #expect(VolumeUnit.cup.millilitres == 250)          // metric cup
        #expect(abs(VolumeUnit.usCup.millilitres - 236.588) < 0.001)
        let milk = food("milk", density: 1.03)
        #expect(abs(try ServingAmount.volume(1, .cup).grams(portions: [], gramsPerMillilitre: milk.gramsPerMillilitre) - 257.5) < 0.001)
    }

    @Test func volumeWithoutDensityIsRefusedNotGuessed() {
        #expect(throws: ServingError.volumeNeedsDensity) { try ServingAmount.volume(1, .cup).grams(portions: [], gramsPerMillilitre: nil) }
    }

    @Test func portionsMustBeKnown() throws {
        let roti = food("roti", portions: [Portion(name: "roti", grams: 40)])
        #expect(try ServingAmount.portions(2, name: "Roti").grams(portions: roti.portions, gramsPerMillilitre: nil) == 80)
        #expect(throws: ServingError.unknownPortion("bowl")) { try ServingAmount.portions(1, name: "bowl").grams(portions: roti.portions, gramsPerMillilitre: nil) }
    }

    @Test func servingLimits() {
        #expect(throws: ServingError.notPositive) { try ServingAmount.mass(0, .gram).grams(portions: [], gramsPerMillilitre: nil) }
        #expect(throws: ServingError.notPositive) { try ServingAmount.mass(-.infinity, .gram).grams(portions: [], gramsPerMillilitre: nil) }
        #expect(throws: ServingError.implausiblyLarge) { try ServingAmount.mass(6, .kilogram).grams(portions: [], gramsPerMillilitre: nil) }
    }

    @Test func nutrientsScaleWithGrams() throws {
        let item = try LoggedFood(food: food("rice"), amount: .mass(150, .gram), portionIsEstimated: false)
        #expect(item.nutrients[.energy] == 450)
        #expect(item.nutrients[.protein] == 15)
        #expect(item.nutrients[.sugar] == nil)              // unknown stays unknown
    }
}

@Suite struct NutritionValidationTests {
    @Test func impossibleValuesAreRefused() {
        #expect(throws: FoodValidationError.negative(.protein)) { try FoodValidator.check(food("x", p: -1)) }
        #expect(throws: FoodValidationError.implausible(.energy)) { try FoodValidator.check(food("x", kcal: 1500)) }
        #expect(throws: FoodValidationError.implausible(.carbohydrate)) { try FoodValidator.check(food("x", kcal: nil, p: 60, c: 60, f: 0)) }
        var sugary = food("x"); sugary.per100g[.sugar] = 70
        #expect(throws: FoodValidationError.implausible(.sugar)) { try FoodValidator.check(sugary) }
    }

    @Test func kilojoulesTypedAsCaloriesAreCaught() {
        // 300 kcal food typed as 1255 (its kJ) is out of range; 600 typed for a 300 kcal food doesn't match 4/4/9.
        #expect(throws: FoodValidationError.energyDoesNotMatch) { try FoodValidator.check(food("x", kcal: 600)) }
        #expect(throws: Never.self) { try FoodValidator.check(food("x", kcal: 300)) }
        #expect(throws: Never.self) { try FoodValidator.check(food("x", kcal: 340)) }    // within label rounding/fibre slack
    }

    @Test func mealsInTheFutureOrEmptyAreRefused() throws {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        #expect(throws: FoodValidationError.empty) { _ = try FoodValidator.validated(Meal(type: .lunch, eatenAt: now, items: []), now: now) }
        let item = try LoggedFood(food: food("rice"), amount: .mass(100, .gram), portionIsEstimated: false)
        #expect(throws: FoodValidationError.inTheFuture) { _ = try FoodValidator.validated(Meal(type: .lunch, eatenAt: now.addingTimeInterval(3600), items: [item]), now: now) }
        // Water on its own is a valid entry.
        _ = try FoodValidator.validated(Meal(type: .drink, eatenAt: now, items: [], waterMillilitres: 500), now: now)
    }
}

@Suite struct NutritionHistoryTests {
    @Test func totalsMarkUnknownNutrientsAsLowerBounds() throws {
        var t = NutrientTotals()
        t.add(food("a").nutrients(grams: 100))
        t.add(food("b", p: nil).nutrients(grams: 100))
        #expect(t.amounts[.protein] == 10)
        #expect(t.isLowerBound(.protein))
        #expect(!t.isLowerBound(.energy))
        #expect(t.amounts[.energy] == 600)
    }

    @Test func daysFollowTheLocalCalendarAcrossDST() throws {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "America/Toronto")!
        // 2026-03-08 is the spring-forward day in Toronto (23 hours long).
        let comps = DateComponents(year: 2026, month: 3, day: 8, hour: 23, minute: 30)
        let lateOnDSTDay = cal.date(from: comps)!
        let nextMorning = cal.date(from: DateComponents(year: 2026, month: 3, day: 9, hour: 0, minute: 30))!
        let item = try LoggedFood(food: food("rice"), amount: .mass(100, .gram), portionIsEstimated: false)
        let meals = [Meal(type: .snack, eatenAt: lateOnDSTDay, items: [item]), Meal(type: .snack, eatenAt: nextMorning, items: [item])]
        let days = NutritionHistory.days(meals, ending: nextMorning, count: 2, calendar: cal)
        #expect(days.count == 2)
        #expect(days[0].mealCount == 1 && days[1].mealCount == 1)
        #expect(days[0].totals.amounts[.energy] == 300)
    }

    @Test func averagesSkipDaysWithNothingLogged() throws {
        let cal = Calendar(identifier: .gregorian)
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let item = try LoggedFood(food: food("rice"), amount: .mass(100, .gram), portionIsEstimated: false)
        let days = NutritionHistory.days([Meal(type: .lunch, eatenAt: now, items: [item])], ending: now, count: 7, calendar: cal)
        #expect(days.count == 7)
        #expect(NutritionHistory.averagePerLoggedDay(days, .energy) == 300)   // not 300/7
        #expect(NutritionHistory.averagePerLoggedDay(NutritionHistory.days([], ending: now, count: 7, calendar: cal), .energy) == nil)
    }

    @Test func goalsAreOptionalAndBounded() {
        #expect(GoalProgress.of(consumed: 500, goal: nil) == .noGoal)
        #expect(GoalProgress.of(consumed: 1500, goal: 2000) == .remaining(500))
        #expect(GoalProgress.of(consumed: 2100, goal: 2000) == .over(100))
        #expect(NutritionGoals(energy: 20_000).validated() == nil)
        #expect(NutritionGoals(energy: 1000).validated()?.showsLowEnergyNotice == true)
        #expect(NutritionGoals().validated() == NutritionGoals())
    }

}

@Suite struct LabelReaderTests {
    @Test func canadianBilingualLabel() {
        let r = LabelReader.read(["Nutrition Facts", "Valeur nutritive", "Per 1 cup (250 mL)", "pour 1 tasse (250 mL)",
                                  "Calories 110", "% Daily Value*", "Fat / Lipides 0 g 0 %", "Saturated / saturés 0 g",
                                  "+ Trans / trans 0 g", "Carbohydrate / Glucides 26 g", "Fibre / Fibres 0 g 0 %",
                                  "Sugars / Sucres 22 g 22 %", "Protein / Protéines 2 g", "Cholesterol / Cholestérol 0 mg",
                                  "Sodium 10 mg 0 %", "Potassium 450 mg 10 %"])
        #expect(r.servingMillilitres == 250 && r.servingGrams == nil)
        #expect(r.perServing[.energy] == 110)
        #expect(r.perServing[.fat] == 0)
        #expect(r.perServing[.carbohydrate] == 26)
        #expect(r.perServing[.fibre] == 0)
        #expect(r.perServing[.sugar] == 22)
        #expect(r.perServing[.protein] == 2)
        #expect(r.perServing[.sodium] == 10)
        #expect(r.per100g() == nil)                                   // ml without a confirmed density
        #expect(r.per100g(assumingGramsPerMillilitre: 1)?[.energy] == 44)
    }

    @Test func usLabelSkipsDailyValuesAndSubtypes() {
        let r = LabelReader.read(["Serving size 2/3 cup (55g)", "Calories 230", "Total Fat 8g 10%", "Saturated Fat 1g 5%",
                                  "Trans Fat 0g", "Sodium 160mg 7%", "Total Carbohydrate 37g 13%", "Dietary Fiber 4g 14%",
                                  "Total Sugars 12g", "Includes 10g Added Sugars 20%", "Protein 3g"])
        #expect(r.servingGrams == 55)
        #expect(r.perServing[.fat] == 8 && r.perServing[.sodium] == 160 && r.perServing[.sugar] == 12)
        #expect(r.perServing[.carbohydrate] == 37 && r.perServing[.fibre] == 4 && r.perServing[.protein] == 3)
        let per100 = r.per100g()!
        #expect(abs(per100[.energy]! - 418.18) < 0.01)
    }

    @Test func kilojoulesAndUnitsAreHandled() {
        #expect(LabelReader.amount(" 1046 kJ 250 kcal", for: .energy) == 250)
        #expect(LabelReader.amount(" 0.4 g", for: .sodium) == 400)
        #expect(LabelReader.amount(" 500 mg", for: .protein) == 0.5)
        #expect(LabelReader.amount(" 15 % 3 g", for: .fat) == 3)
        #expect(!LabelReader.read(["hello", "world"]).foundAnything)
    }
}

@Suite struct PhotoFoodTests {
    @Test func onlyConfidentSpecificFoodsAreSuggested() {
        let s = PhotoFood.suggestions([("rice", 0.82), ("curry", 0.61), ("food", 0.95), ("naan", 0.31), ("table", 0.9),
                                       ("samosa", 0.12), ("goldfish", 0.7), ("rice", 0.5)])
        #expect(s.foods == ["rice", "curry", "naan"])        // no duplicates, no non-food, nothing under 30 %
        #expect(!s.genericFoodOnly)
    }

    @Test func genericFoodIsReportedAsSuch() {
        let s = PhotoFood.suggestions([("food", 0.9), ("dessert", 0.5)])
        #expect(s.foods.isEmpty && s.genericFoodOnly)
        #expect(PhotoFood.suggestions([("car", 0.9)]).isEmpty)
        #expect(PhotoFood.suggestions([("pepper_veggie", 0.9), ("tea_drink", 0.8)]).foods == ["pepper", "tea"])
        #expect(PhotoFood.suggestions([("pizza", .nan)]).isEmpty)
    }

    @Test func suggestionsAreCapped() {
        let many = ["apple", "banana", "grape", "kiwi", "mango", "pear"].map { ($0, Float(0.9)) }
        #expect(PhotoFood.suggestions(many).foods.count == PhotoFood.maxSuggestions)
    }
}

// Response shapes follow each source's documentation; the numbers are made up for the tests.
@Suite struct FoodSourceTests {
    let all = FoodSourceConsent(approved: Set(FoodSourceID.allCases))

    @Test func nothingIsRequestedWithoutApproval() {
        #expect(throws: FoodSourceError.notApproved) { try FoodSources.fdcSearch("rice", apiKey: "k", consent: FoodSourceConsent()) }
        #expect(throws: FoodSourceError.notApproved) { try FoodSources.offProduct("0123456789012", consent: FoodSourceConsent()) }
        #expect(throws: FoodSourceError.notApproved) { try FoodSources.cnfNutrients(foodCode: 1, consent: FoodSourceConsent()) }
        #expect(throws: FoodSourceError.missingKey) { try FoodSources.fdcSearch("rice", apiKey: nil, consent: all) }
    }

    @Test func requestsCarryOnlyTheFoodOrBarcode() throws {
        let r = try FoodSources.fdcSearch("basmati rice; DROP TABLE\n<script>", apiKey: "SECRET", consent: all)
        #expect(!r.url!.absoluteString.contains("SECRET"))                 // key in a header, never the URL
        #expect(r.value(forHTTPHeaderField: "X-Api-Key") == "SECRET")
        #expect(r.url!.absoluteString.contains("query=basmati%20rice%20DROP%20TABLE"))
        #expect(r.timeoutInterval == FoodSources.timeout)
        let o = try FoodSources.offProduct("0123456789012", consent: all)
        #expect(o.url!.host == "world.openfoodfacts.org")
        #expect(o.value(forHTTPHeaderField: "User-Agent") == FoodSources.userAgent)
        #expect(!FoodSources.userAgent.contains("@"))                        // no personal contact
        #expect(throws: FoodSourceError.badQuery) { try FoodSources.offProduct("12ab", consent: all) }
        #expect(throws: FoodSourceError.badQuery) { try FoodSources.offProduct("١٢٣٤٥٦٧٨٩", consent: all) }   // non-ASCII digits
        #expect(throws: FoodSourceError.badQuery) { try FoodSources.fdcSearch("!", apiKey: "k", consent: all) }
    }

    @Test func fdcSearchIsParsedWithSourceAndUnits() throws {
        let json = #"""
        {"foods":[
          {"fdcId":111,"description":"Rice, white, cooked","dataType":"SR Legacy","foodNutrients":[
            {"nutrientId":1008,"unitName":"KCAL","value":130},{"nutrientId":1003,"unitName":"G","value":2.7},
            {"nutrientId":1005,"unitName":"G","value":28.2},{"nutrientId":1004,"unitName":"G","value":0.3},
            {"nutrientId":1093,"unitName":"MG","value":1}]},
          {"fdcId":222,"description":"Lentils","dataType":"Foundation","foodNutrients":[
            {"nutrientId":2047,"unitName":"KCAL","value":116},{"nutrientId":1003,"unitName":"G","value":9}]},
          {"fdcId":333,"description":"No energy","foodNutrients":[{"nutrientId":1003,"unitName":"G","value":5}]},
          {"fdcId":444,"description":"Typo","foodNutrients":[{"nutrientId":1008,"unitName":"KCAL","value":4000}]},
          {"fdcId":555,"description":"Crackers","brandOwner":"Brand","gtinUpc":"0001","servingSize":30,"servingSizeUnit":"g",
           "foodNutrients":[{"nutrientId":1008,"unitName":"KCAL","value":450}]}
        ]}
        """#
        let foods = try FoodSources.parseFDCSearch(Data(json.utf8))
        #expect(foods.map(\.id) == ["fdc:111", "fdc:222", "fdc:555"])       // missing or impossible energy dropped
        #expect(foods[0].per100g[.energy] == 130 && foods[0].per100g[.sodium] == 1 && foods[0].per100g[.sugar] == nil)
        #expect(foods[0].source == .database(name: "USDA FoodData Central", id: "111"))
        #expect(foods[1].per100g[.energy] == 116)                            // Atwater energy for Foundation foods
        #expect(foods[2].portions == [Portion(name: "serving", grams: 30)] && foods[2].barcode == "0001")
        #expect(foods[2].name == "Brand – Crackers")
        #expect(throws: FoodSourceError.unreadable) { try FoodSources.parseFDCSearch(Data("<html>".utf8)) }
    }

    @Test func openFoodFactsSodiumIsConvertedAndMissingProductsAreNotGuessed() throws {
        let json = #"""
        {"status":1,"product":{"code":"0123456789012","product_name":"Oat bar","brands":"Acme, Acme Foods",
         "serving_quantity":"40","nutriments":{"energy-kcal_100g":400,"proteins_100g":"8","carbohydrates_100g":60,
         "fat_100g":14,"sugars_100g":20,"fiber_100g":6,"sodium_100g":0.2}}}
        """#
        let f = try FoodSources.parseOFFProduct(Data(json.utf8))
        #expect(f.name == "Acme – Oat bar" && f.barcode == "0123456789012")
        #expect(f.per100g[.sodium] == 200 && f.per100g[.protein] == 8)
        #expect(f.portions == [Portion(name: "serving", grams: 40)])
        #expect(throws: FoodSourceError.notFound) { try FoodSources.parseOFFProduct(Data(#"{"status":0}"#.utf8)) }
        #expect(throws: FoodSourceError.notFound) {
            try FoodSources.parseOFFProduct(Data(#"{"status":1,"product":{"code":"1","nutriments":{"proteins_100g":3}}}"#.utf8))
        }
    }

    @Test func canadianNutrientFileAmounts() throws {
        let json = #"[{"nutrient_name_id":208,"nutrient_value":116},{"nutrient_name_id":203,"nutrient_value":9.0},{"nutrient_name_id":999,"nutrient_value":5}]"#
        let f = try FoodSources.parseCNFNutrients(Data(json.utf8), foodCode: 3333, name: "Lentils, boiled")
        #expect(f.per100g[.energy] == 116 && f.per100g[.protein] == 9 && f.per100g.values.count == 2)
        #expect(f.source == .database(name: "Canadian Nutrient File", id: "3333"))
        #expect(FoodSourceID.canadianNutrientFile.attribution.contains("Open Government Licence – Canada"))
    }
}

/// Reference cases from docs/ACCURACY.md. Expected values were worked out by hand and re-computed with a separate
/// Python calculation, not with Avenure's code. Do not change an expected value to make a test pass.
