import AvenureKit
import SwiftUI

extension Meal { var photoName: String { recipe.map { "recipe-" + $0 } ?? "" } }
func kcal(_ m: [LoggedFood]) -> String {
    guard let r = EnergyRange.of(m) else { return "Calories unknown" }
    // A range, because a guessed portion is not one number.
    return r.isExact ? "\(Int(r.central.rounded())) kcal" : "about \(Int((r.low / 10).rounded() * 10))–\(Int((r.high / 10).rounded() * 10)) kcal"
}

struct NutritionPart: View {
    @Environment(Store.self) private var store
    @Environment(Nav.self) private var nav
    @State private var date = Date.now
    @State private var choosing = false
    var body: some View {
        let c = Calendar.current, key = c.dayKey(date), logged = store.meals.filter { c.isDate($0.eatenAt, inSameDayAs: date) }.sorted { $0.eatenAt < $1.eatenAt }
        HStack {
            Menu { ForEach(0..<7) { d in let day = c.date(byAdding: .day, value: -d, to: .now)!; Button(name(day)) { date = day } } }
                label: { HStack { Text(name(date)).font(.title3.weight(.semibold)); Image(systemName: "chevron.down").font(.subheadline) }.frame(minHeight: 44).contentShape(.rect) }.menuStyle(.button).buttonStyle(.quiet)
            Spacer()
            IconButton(symbol: "calendar", label: "Choose a date") { choosing = true }.overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(Ink.line) }
                .popover(isPresented: $choosing) { DatePicker("Date", selection: $date, in: ...Date.now, displayedComponents: .date).datePickerStyle(.graphical).labelsHidden().padding().frame(minWidth: 320).presentationCompactAdaptation(.popover).onChange(of: date) { choosing = false } }
        }
        ForEach([MealType.breakfast, .lunch, .dinner]) { t in
            let mine = logged.filter { $0.type == t }
            if mine.isEmpty {
                let plan = store.planned.first { $0.day == key && $0.type == t }.flatMap { Recipe.named($0.recipe) }
                Button { if let plan { nav.go(.recipe(plan.id)) } else { nav.sheet = .addMeal(t) } } label: {
                    MealCard(photo: plan.map { "recipe-" + $0.id } ?? "meal-empty", top: plan == nil ? t.label : t.label + " · planned", title: plan?.name ?? "Add \(t.label.lowercased())", detail: nil, symbol: plan == nil ? "plus.circle" : "chevron.right")
                }
                .buttonStyle(.quiet)
            }
            ForEach(mine) { card($0) }
        }
        ForEach(logged.filter { ![.breakfast, .lunch, .dinner].contains($0.type) }) { card($0) }
        if let d = NutritionHistory.days(logged, ending: c.isDateInToday(date) ? .now : date, count: 1).first, d.mealCount > 0 {
            Rows {
                Row("Total", value: kcal(logged.flatMap(\.items)), chevron: false)
                ForEach([Nutrient.protein, .carbohydrate, .fat, .fibre]) { n in Row(n.label, value: d.totals.amounts[n].map { (d.totals.isLowerBound(n) ? "at least " : "") + "\(Int($0.rounded())) \(n.unit)" } ?? "Unknown", chevron: false) }
            }
            Text("Estimates from public nutrient data and the amounts you confirmed. Not medical or dietary advice.").font(.footnote).foregroundStyle(Ink.quiet)
        }
        Button { nav.sheet = .scan(.suggested(for: .now)) } label: { Label("Scan food", systemImage: "camera.viewfinder") }.buttonStyle(.main)
        Button { nav.go(.planner) } label: { HStack { Text("Meal planner").font(.row); Image(systemName: "chevron.right").font(.subheadline) }.frame(maxWidth: .infinity, minHeight: 44).contentShape(.rect) }.buttonStyle(.quiet)
    }
    private func name(_ d: Date) -> String { Calendar.current.isDateInToday(d) ? "Today" : Calendar.current.isDateInYesterday(d) ? "Yesterday" : d.short }
    private func card(_ m: Meal) -> some View {
        NavigationLink { ReviewMeal(meal: m) } label: { MealCard(photo: m.photoName, saved: m.id, top: m.type.label, title: m.title.isEmpty ? "Meal" : m.title, detail: kcal(m.items), symbol: "chevron.right") }.buttonStyle(.quiet)
    }
}

/// Photos taken while logging, kept on this device only and never synced.
enum MealPhoto {
    private static func url(_ id: UUID) -> URL { URL.applicationSupportDirectory.appending(path: "Avenure/meals/\(id.uuidString).jpg") }
    static func save(_ d: Data, _ id: UUID) {
        guard let small = Pictures.jpeg(d, longest: 1000) else { return }
        try? FileManager.default.createDirectory(at: url(id).deletingLastPathComponent(), withIntermediateDirectories: true)
        #if os(iOS)
        try? small.write(to: url(id), options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        #else
        try? small.write(to: url(id), options: .atomic)
        #endif
    }
    static func load(_ id: UUID) -> Image? { (try? Data(contentsOf: url(id))).flatMap(Pictures.image) }
    static func remove(_ id: UUID) { try? FileManager.default.removeItem(at: url(id)) }
    static func removeAll() { try? FileManager.default.removeItem(at: url(UUID()).deletingLastPathComponent()) }
}

struct MealCard: View {
    let photo: String; var saved: UUID?; let top: String; let title: String; let detail: String?; let symbol: String
    var body: some View {
        ZStack(alignment: .leading) {
            if let saved, let own = MealPhoto.load(saved) { Color.clear.overlay { own.resizable().scaledToFill() }.clipped() } else { Photo(name: photo, symbol: "fork.knife") }
            LinearGradient(colors: [.black.opacity(0.85), .black.opacity(0.1)], startPoint: .leading, endPoint: .trailing)
            HStack {
                VStack(alignment: .leading, spacing: 5) { Text(top).font(.subheadline); Text(title).font(.title3.weight(.semibold)); if let detail { Text(detail).font(.footnote).opacity(0.85) } }.multilineTextAlignment(.leading)
                Spacer()
                Image(systemName: symbol).font(symbol == "plus.circle" ? .system(size: 38, weight: .light) : .headline).accessibilityHidden(true)
            }
            .foregroundStyle(.white).padding(18)
        }
        .frame(height: 124).clipShape(.rect(cornerRadius: 14)).overlay { RoundedRectangle(cornerRadius: 14).strokeBorder(Ink.line) }.contentShape(.rect).accessibilityElement(children: .combine)
    }
}

// MARK: - Adding and correcting a meal

struct FoodSearch: View {
    let pick: (Food) -> Void
    @Environment(Store.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var writing = false
    var body: some View {
        // Foods from earlier meals first (this is also where scanned products are found again), then the bundled table.
        let past = Array(Dictionary(store.meals.flatMap(\.items).map { ($0.food.id, $0.food) }, uniquingKeysWith: { a, _ in a }).values).filter { $0.source != .manual || !query.isEmpty }
            .filter { f in query.isEmpty ? f.barcode != nil : f.name.localizedCaseInsensitiveContains(query) }.sorted { $0.name < $1.name }
        let table = query.isEmpty ? FoodTable.all : FoodTable.search(query)
        let list = past + table.filter { t in !past.contains { $0.id == t.id } }
        Screen("Add food") {
            Field("Search foods", text: $query)
            if list.isEmpty { Text("No match. Scan its barcode or label, or enter it yourself.").foregroundStyle(Ink.quiet) }
            LazyVStack(spacing: 0) { ForEach(list) { f in
                Button { pick(f); dismiss() } label: { Row(f.name, detail: "\(Int((f.per100g[.energy] ?? 0).rounded())) kcal per 100 g · \(f.source.label)", chevron: false) }.buttonStyle(.quiet)
                Rectangle().fill(Ink.line).frame(height: 1)
            } }
            Button("Enter it yourself") { writing = true }.buttonStyle(.outline)
        }
        .sheet(isPresented: $writing) { ManualFood(name: query) { f in pick(f); writing = false; dismiss() }.presentationBackground(Ink.ground) }
    }
}

struct ManualFood: View {
    @State var name: String
    var amounts = NutrientAmounts()
    var source = NutritionSource.manual
    var portion: Portion?
    let done: (Food) -> Void
    @State private var values: [Nutrient: String] = [:]
    @State private var message: String?
    var body: some View {
        Screen(source == .label ? "Check the label" : "Your food", note: "Values per 100 g. Leave unknown ones empty.") {
            Field("Name", text: $name)
            Rows { ForEach([Nutrient.energy, .protein, .carbohydrate, .fat, .sugar, .fibre, .sodium]) { n in
                HStack { Text(n.label).font(.row); Spacer(); TextField("–", text: Binding(get: { values[n] ?? "" }, set: { values[n] = $0 })).multilineTextAlignment(.trailing).textFieldStyle(.plain).frame(width: 90)
                    #if os(iOS)
                    .keyboardType(.decimalPad)
                    #endif
                    .accessibilityLabel(n.label)
                    Text(n.unit).foregroundStyle(Ink.quiet).frame(width: 38, alignment: .leading) }.padding(.horizontal, 14).frame(minHeight: 50)
            } }
            if let message { Text(message).foregroundStyle(Ink.redText) }
        } bottom: { Button("Add food") { add() }.buttonStyle(.main) }
        .onAppear { for (n, v) in amounts.values { values[n] = v.formatted(.number.precision(.fractionLength(0...1)).grouping(.never)) } }
    }
    private func add() {
        var a = NutrientAmounts()
        for (n, t) in values where !t.trimmingCharacters(in: .whitespaces).isEmpty {
            guard let v = Double(t.replacing(",", with: ".")) else { message = "\(n.label) isn't a number."; return }
            a[n] = v
        }
        let title = name.trimmingCharacters(in: .whitespaces)
        guard !title.isEmpty, a[.energy] != nil else { message = "Add a name and the calories."; return }
        let f = Food(id: "user:\(UUID())", name: String(title.prefix(80)), per100g: a, portions: portion.map { [$0] } ?? [], source: source)
        do { try FoodValidator.check(f); done(f) }
        catch FoodValidationError.energyDoesNotMatch { message = "The calories don't fit the protein, carbohydrates and fat. Check whether they are kilojoules." }
        catch { message = "One of these values isn't possible for 100 g of food." }
    }
}

struct AddMealView: View {
    let type: MealType
    @Environment(Store.self) private var store
    @Environment(Nav.self) private var nav
    @State private var searching = false
    @State private var draft: Meal?
    var body: some View {
        NavigationStack {
            Screen("Add \(type == .other ? "meal" : type.label.lowercased())") {
                Button { nav.sheet = .scan(type) } label: { Rows { Row("Scan food", icon: "camera.viewfinder", detail: "Meal photo, barcode or label") } }.buttonStyle(.quiet)
                Button { searching = true } label: { Rows { Row("Search foods", icon: "magnifyingglass", detail: "\(FoodTable.all.count) common foods, plus yours") } }.buttonStyle(.quiet)
                let recent = Array(Dictionary(store.meals.sorted { $0.eatenAt < $1.eatenAt }.map { ($0.title, $0) }, uniquingKeysWith: { $1 }).values).sorted { $0.eatenAt > $1.eatenAt }.prefix(5)
                if !recent.isEmpty {
                    Text("Recent").font(.section)
                    Rows { ForEach(Array(recent)) { m in Button { var x = Meal(type: type, eatenAt: .now, title: m.title, items: m.items); x.recipe = m.recipe; draft = x } label: { Row(m.title, detail: kcal(m.items)) }.buttonStyle(.quiet) } }
                }
                Text("Recipes").font(.section)
                Rows { ForEach(Recipe.suggested(store.profile.food, meal: type == .other || type == .drink ? nil : type)) { r in Button { draft = r.logged(type) } label: { Row(r.name, detail: "\(r.minutes) min · \(r.cuisine)") }.buttonStyle(.quiet) } }
            }
            .navigationDestination(isPresented: $searching) { FoodSearch { f in draft = first(f) } }
            .navigationDestination(item: $draft) { ReviewMeal(meal: $0, new: true) }
        }
    }
    private func first(_ f: Food) -> Meal {
        let g = FoodTable.startingGrams(f)
        return Meal(type: type, eatenAt: .now, title: f.name, items: (try? LoggedFood(food: f, amount: .mass(g, .gram), portionIsEstimated: true)).map { [$0] } ?? [])
    }
}
extension Meal: @retroactive Hashable { public func hash(into h: inout Hasher) { h.combine(id) } }
extension Recipe {
    func logged(_ type: MealType, servings: Int = 1) -> Meal { var m = Meal(type: type, eatenAt: .now, title: name, items: foods(servings: servings)); m.recipe = id; return m }
}

/// Every meal passes through here before it is saved, whatever it came from, so each amount can be corrected.
struct ReviewMeal: View {
    @State private var meal: Meal
    let new: Bool; let photo: Data?; let unknown: [String]
    @State private var maybe: [LoggedFood]
    @State private var adding = false
    @State private var asking = false
    @State private var message: String?
    @Environment(Store.self) private var store
    @Environment(Services.self) private var services
    @Environment(Nav.self) private var nav
    @Environment(\.dismiss) private var dismiss
    init(meal: Meal, new: Bool = false, photo: Data? = nil, maybe: [LoggedFood] = [], unknown: [String] = []) { _maybe = State(initialValue: maybe); _meal = State(initialValue: meal); self.new = new; self.photo = photo; self.unknown = unknown }
    var body: some View {
        Screen("Review meal") {
            Group {
                if let own = photo.flatMap(Pictures.image) ?? MealPhoto.load(meal.id) { Color.clear.overlay { own.resizable().scaledToFill() }.clipped() } else { Photo(name: meal.photoName, symbol: "fork.knife") }
            }
            .frame(height: meal.photoName.isEmpty && photo == nil && MealPhoto.load(meal.id) == nil ? 90 : 230).clipShape(.rect(cornerRadius: 14)).accessibilityHidden(true)
            TextField("Meal name", text: $meal.title).font(.title2.weight(.bold)).textFieldStyle(.plain)
            Text(kcal(meal.items)).foregroundStyle(Ink.quiet)
            if !unknown.isEmpty { Label("Also seen, but without nutrition data here: \(unknown.joined(separator: ", ")). Add its ingredients yourself.", systemImage: "info.circle").font(.subheadline).foregroundStyle(Ink.amber) }
            Text(meal.isEstimate ? "Estimated portions" : "Portions").font(.headline)
            ForEach(meal.items) { i in
                HStack {
                    VStack(alignment: .leading, spacing: 2) { Text(i.food.name).font(.row); if i.food.source.isEstimate { Text("Estimated values").font(.caption).foregroundStyle(Ink.quiet) } }
                    Spacer()
                    Amount(text: "\(Int(i.grams.rounded())) g", name: i.food.name) { up in change(i, up) }
                    Button { meal.items.removeAll { $0.id == i.id } } label: { Image(systemName: "xmark").font(.footnote).frame(width: 40, height: 44).contentShape(.rect) }.buttonStyle(.quiet).foregroundStyle(Ink.quiet).accessibilityLabel("Remove \(i.food.name)")
                }
                .padding(.leading, 14).background(Ink.card, in: .rect(cornerRadius: 14)).overlay { RoundedRectangle(cornerRadius: 14).strokeBorder(Ink.line) }
            }
            if !maybe.isEmpty {
                Text("Is any of this on the plate?").font(.headline)
                ForEach(maybe) { i in
                    Button { meal.items.append(i); maybe.removeAll { $0.id == i.id } } label: { Label { Text(i.food.name) } icon: { Image(systemName: "plus.circle").foregroundStyle(Ink.limeText) } }.buttonStyle(.outline).accessibilityLabel("Add \(i.food.name)")
                }
            }
            if meal.isEstimate { Text("Sizes from a photo or a recipe are estimates. Changing an amount marks it as checked by you.").font(.footnote).foregroundStyle(Ink.quiet) }
            Button { adding = true } label: { Label { Text("Add ingredient") } icon: { Image(systemName: "plus.circle").foregroundStyle(Ink.limeText) } }.buttonStyle(.outline)
            Picked("Meal", MealType.allCases.filter { $0 != .other }.map { ($0, $0.label) }, $meal.type)
            Rows { DatePicker(selection: $meal.eatenAt, in: ...Date.now.addingTimeInterval(300)) { Text("Eaten").font(.row) }.padding(.horizontal, 14).frame(minHeight: 54) }
            if let message { Text(message).foregroundStyle(Ink.redText) }
            if !new { Button("Delete meal") { asking = true }.buttonStyle(Outline(color: Ink.redText)).confirmationDialog("Delete this meal?", isPresented: $asking) { Button("Delete", role: .destructive) { if store.remove(meal) { MealPhoto.remove(meal.id); Task { await services.health.removeWritten(meal) }; dismiss() } } } }
        } bottom: { Button("Save meal") { save() }.buttonStyle(.main).disabled(meal.items.isEmpty) }
        .navigationDestination(isPresented: $adding) { FoodSearch { f in
            let g = FoodTable.startingGrams(f)
            if let i = try? LoggedFood(food: f, amount: .mass(g, .gram), portionIsEstimated: true) { meal.items.append(i) }
        } }
    }
    private func change(_ i: LoggedFood, _ up: Bool) {
        guard let n = meal.items.firstIndex(where: { $0.id == i.id }) else { return }
        let step = i.grams < 20 || (!up && i.grams <= 20) ? 1.0 : i.grams < 100 ? 5 : 10
        if let x = try? LoggedFood(id: i.id, food: i.food, amount: .mass(max(1, i.grams + (up ? step : -step)), .gram), portionIsEstimated: false) { meal.items[n] = x }
    }
    private func save() {
        if meal.title.allSatisfy(\.isWhitespace) { meal.title = meal.items.map(\.food.name).joined(separator: ", ") }
        do {
            let ok = try FoodValidator.validated(meal, now: .now)
            guard store.save(ok) else { return }
            if let photo { MealPhoto.save(photo, ok.id) }
            Task { await services.health.write(ok) }
            if new { nav.sheet = nil } else { dismiss() }
        } catch FoodValidationError.inTheFuture { message = "A meal can't be in the future." }
        catch { message = "This meal couldn't be saved. Check the amounts." }
    }
}
