import AvenureKit
import SwiftUI

struct CookPart: View {
    @Environment(Store.self) private var store
    @Environment(Nav.self) private var nav
    @State private var filter: String?
    var body: some View {
        let food = store.profile.food, first = Recipe.cuisines.first { food.cuisines.contains($0) } ?? "Indian", on = filter ?? first
        let list = Recipe.suggested(food).filter { on == "High protein" ? $0.isHighProtein : on == "Veg" ? $0.isVegetarian : on == "Quick" ? $0.isQuick : on == "Saved" ? store.profile.savedRecipes.contains($0.id) : $0.cuisine == on }
        Text("What's cooking?").font(.title2.weight(.bold))
        ScrollView(.horizontal) { HStack { ForEach([first, "High protein", "Veg", "Quick", "Saved"] + Recipe.cuisines.filter { $0 != first }, id: \.self) { f in Chip(label: f, on: on == f) { filter = f } } } }.scrollIndicators(.hidden)
        if let top = list.first {
            Button { nav.go(.recipe(top.id)) } label: {
                VStack(alignment: .leading, spacing: 0) {
                    Photo(name: "recipe-" + top.id, symbol: "fork.knife").frame(height: 210)
                    VStack(alignment: .leading, spacing: 3) { Text(top.name).font(.title2.weight(.semibold)); Text(top.summary).foregroundStyle(Ink.quiet) }.padding(14)
                }
                .frame(maxWidth: .infinity, alignment: .leading).background(Ink.card).clipShape(.rect(cornerRadius: 14)).overlay { RoundedRectangle(cornerRadius: 14).strokeBorder(Ink.line) }.contentShape(.rect)
            }
            .buttonStyle(.quiet).overlay(alignment: .bottomTrailing) { Bookmark(id: top.id).padding(8) }
        } else {
            Text(on == "Saved" ? "Recipes you bookmark appear here." : "No recipe here fits your food preferences. Change them in Settings, Profile.").foregroundStyle(Ink.quiet)
        }
        RecipeGrid(recipes: Array(list.dropFirst().prefix(4)))
        if Recipe.cuisines.contains(on), list.count > 1 { LinkButton("All \(on) recipes") { nav.go(.collection(on)) }.frame(maxWidth: .infinity) }
    }
}

extension Recipe { var summary: String { "\(minutes) min  •  " + (fits(diet: .vegan, avoiding: []) ? "Vegan" : isVegetarian ? "Vegetarian" : contains.contains(.fish) ? "Fish" : "Meat") } }

struct Bookmark: View {
    let id: String
    @Environment(Store.self) private var store
    var body: some View {
        let on = store.profile.savedRecipes.contains(id)
        Button { store.update { if on { $0.savedRecipes.remove(id) } else { $0.savedRecipes.insert(id) } } } label: { Image(systemName: on ? "bookmark.fill" : "bookmark").font(.title2).foregroundStyle(on ? Ink.limeText : Ink.text).frame(width: 48, height: 48).contentShape(.rect) }
            .buttonStyle(.quiet).accessibilityLabel(on ? "Remove from saved" : "Save recipe")
    }
}

struct RecipeGrid: View {
    let recipes: [Recipe]
    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 12)], spacing: 14) {
            ForEach(recipes) { r in
                NavigationLink(value: Route.recipe(r.id)) {
                    VStack(alignment: .leading, spacing: 8) { Photo(name: "recipe-" + r.id, symbol: "fork.knife").frame(height: 140).clipShape(.rect(cornerRadius: 12)); Text(r.name).font(.headline).multilineTextAlignment(.leading).padding(.horizontal, 6) }.contentShape(.rect)
                }
                .buttonStyle(.quiet).accessibilityElement(children: .combine)
            }
        }
    }
}

struct CollectionScreen: View {
    let name: String
    @Environment(Store.self) private var store
    var body: some View {
        // Everything of this kind that is safe for the person; only the time limit is lifted.
        let f = store.profile.food
        Screen("\(name) favourites") { RecipeGrid(recipes: Recipe.all.filter { $0.cuisine == name && $0.fits(diet: f.diet, avoiding: f.avoid) }) }
    }
}

struct RecipeView: View {
    let id: String
    @Environment(Store.self) private var store
    @Environment(Nav.self) private var nav
    @Environment(\.dismiss) private var dismiss
    @State private var servings = 1
    @State private var planning = false
    var body: some View {
        if let r = Recipe.named(id) {
            let blocked = r.contains.intersection(store.profile.food.avoid)
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    HStack { BackButton { dismiss() }; Spacer(); Bookmark(id: id) }.foregroundStyle(.white).padding(.bottom, 210)
                    Text(r.name).font(.screen).accessibilityAddTraits(.isHeader)
                    Text(r.summary).foregroundStyle(Ink.quiet)
                    if !blocked.isEmpty { Label("Contains \(blocked.map(\.label).sorted().joined(separator: ", ").lowercased()), which you avoid.", systemImage: "exclamationmark.triangle.fill").foregroundStyle(Ink.redText) }
                    Rows { HStack { Text("Servings").font(.row); Spacer()
                        Button { servings -= 1 } label: { Image(systemName: "minus").frame(width: 44, height: 44).background(Ink.raised, in: .circle) }.disabled(servings == 1).accessibilityLabel("Fewer servings")
                        Text("\(servings)").font(.title3.weight(.semibold)).frame(width: 34)
                        Button { servings += 1 } label: { Image(systemName: "plus").frame(width: 44, height: 44).background(Ink.raised, in: .circle) }.disabled(servings == 12).accessibilityLabel("More servings") }.buttonStyle(.quiet).padding(.horizontal, 14).padding(.vertical, 6) }
                    Text("Ingredients").font(.section)
                    Rows { ForEach(r.ingredients, id: \.name) { i in Row(i.name, value: i.amount(servings: servings), chevron: false) } }
                    Text("Per serving").font(.section)
                    Rows { ForEach([Nutrient.energy, .protein, .carbohydrate, .fat]) { n in Row(n.label, value: r.nutrition.amounts[n].map { "about \(Int($0.rounded())) \(n.unit)" } ?? "Unknown", chevron: false) } }
                    Text("Estimated from public nutrient data. Contains: \(r.contains.isEmpty ? "none of the listed allergens" : r.contains.map(\.label).sorted().joined(separator: ", ").lowercased()). Always check packaging if you have an allergy.").font(.footnote).foregroundStyle(Ink.quiet)
                    Button("Start cooking") { nav.sheet = .cook(r, servings) }.buttonStyle(.main)
                    HStack {
                        NavigationLink { ReviewMeal(meal: r.logged(.suggested(for: .now)), new: true) } label: { Text("Log meal").font(.row).frame(maxWidth: .infinity, minHeight: 44).contentShape(.rect) }
                        Button { planning = true } label: { Text("Add to planner").font(.row).frame(maxWidth: .infinity, minHeight: 44).contentShape(.rect) }
                    }
                    .buttonStyle(.quiet)
                }
                .padding(.horizontal, 20).padding(.bottom, 24).frame(maxWidth: 620).frame(maxWidth: .infinity)
                .background(alignment: .top) { Photo(name: "recipe-" + id, symbol: "fork.knife").overlay { LinearGradient(stops: [.init(color: .black.opacity(0.35), location: 0), .init(color: .clear, location: 0.35), .init(color: Ink.ground, location: 1)], startPoint: .top, endPoint: .bottom) }.frame(height: 400).padding(.top, -70) }
            }
            .scrollIndicators(.hidden).background(Ink.ground).foregroundStyle(Ink.text).toolbar(.hidden)
            #if os(iOS)
            .navigationBarBackButtonHidden()
            #endif
            .confirmationDialog("Plan \(r.name) for", isPresented: $planning, titleVisibility: .visible) {
                ForEach(0..<5) { d in let day = Calendar.current.date(byAdding: .day, value: d, to: .now)!
                    Button(d == 0 ? "Today" : d == 1 ? "Tomorrow" : day.formatted(.dateTime.weekday(.wide))) { store.save(PlannedMeal(day: Calendar.current.dayKey(day), type: r.meal.contains(.dinner) ? .dinner : r.meal.contains(.lunch) ? .lunch : .breakfast, recipe: r.id, servings: servings)) } }
            }
        } else { Screen { Status(symbol: "fork.knife", title: "Recipe not found", text: "It may come from a newer version of Avenure.") } }
    }
}

struct CookingView: View {
    let recipe: Recipe; let servings: Int
    @State private var step = 0
    @State private var ends: [Int: Date] = [:]
    @Environment(Services.self) private var services
    @Environment(Nav.self) private var nav
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        NavigationStack {
            let s = recipe.steps[step], last = step == recipe.steps.count - 1
            VStack(alignment: .leading, spacing: 16) {
                ZStack { HStack { BackButton { if step == 0 { dismiss() } else { step -= 1 } }; Spacer(); Button("Close") { dismiss() }.buttonStyle(.quiet).frame(minHeight: 44) }; Text("Step \(step + 1) of \(recipe.steps.count)").font(.headline) }
                Dashes(count: recipe.steps.count, on: step + 1)
                Photo(name: "recipe-" + recipe.id, symbol: "frying.pan").frame(minHeight: 120, maxHeight: 360).clipShape(.rect(cornerRadius: 14))
                Text(s.title).font(.title.weight(.bold)).accessibilityAddTraits(.isHeader)
                Text(s.text).font(.title3).foregroundStyle(Ink.quiet)
                Spacer(minLength: 0)
                if let seconds = s.seconds { countdown(seconds) }
                // Timers of earlier steps keep running and stay visible.
                TimelineView(.periodic(from: .now, by: 1)) { t in ForEach(ends.filter { $0.key != step && $0.value > t.date }.sorted { $0.key < $1.key }, id: \.key) { k, end in Text("\(recipe.steps[k].title): \(clock(end.timeIntervalSince(t.date)))").font(.subheadline).monospacedDigit().foregroundStyle(Ink.limeText) } }
                if last { NavigationLink { ReviewMeal(meal: recipe.logged(.suggested(for: .now)), new: true) } label: { Text("Finish and log meal") }.buttonStyle(.main) }
                else { Button("Next step") { step += 1 }.buttonStyle(.main) }
            }
            .padding(20).frame(maxWidth: 620).frame(maxWidth: .infinity).background(Ink.ground).foregroundStyle(Ink.text).toolbar(.hidden)
        }
        #if os(iOS)
        .onAppear { UIApplication.shared.isIdleTimerDisabled = true }          // hands are busy: keep the screen on
        .onDisappear { UIApplication.shared.isIdleTimerDisabled = false }
        #endif
    }
    private func clock(_ t: TimeInterval) -> String { let s = max(0, Int(t.rounded(.up))); return "\(s / 60):\(String(format: "%02d", s % 60))" }
    private func countdown(_ seconds: Int) -> some View {
        TimelineView(.periodic(from: .now, by: 1)) { t in
            let end = ends[step], left = end.map { $0.timeIntervalSince(t.date) }
            Button {
                if let left, left > 0 { ends[step] = nil; services.alerts.cancel("cook|\(step)") }
                else { let at = Date.now.addingTimeInterval(Double(seconds)); ends[step] = at; let title = recipe.steps[step].title, n = step; Task { await services.alerts.add("cook|\(n)", "Timer finished", title, at: at, open: "health") } }
            } label: {
                Label { Text(left.map { $0 > 0 ? "\(clock($0))  Stop" : "Done · Start again" } ?? "Start timer  \(clock(Double(seconds)))").monospacedDigit() } icon: { Image(systemName: "stopwatch").foregroundStyle(Ink.limeText) }
            }
            .buttonStyle(.outline)
        }
    }
}

struct PlannerView: View {
    @Environment(Store.self) private var store
    @Environment(Nav.self) private var nav
    @State private var offset = 0
    @State private var choosing: MealType?
    private var days: [Date] {
        let c = Calendar.current, today = c.startOfDay(for: .now), monday = c.date(byAdding: .day, value: -((c.component(.weekday, from: today) + 5) % 7), to: today)!
        return (0..<7).map { c.date(byAdding: .day, value: $0 + offset * 7, to: monday)! }
    }
    @State private var chosen = Calendar.current.startOfDay(for: .now)
    var body: some View {
        let c = Calendar.current, key = c.dayKey(chosen)
        Screen("Meal planner") {
            HStack(spacing: 6) { ForEach(days, id: \.self) { d in let on = c.isDate(d, inSameDayAs: chosen)
                Button { chosen = d } label: { Text(d.formatted(.dateTime.weekday(.abbreviated))).font(.subheadline.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.6).frame(maxWidth: .infinity, minHeight: 44).foregroundStyle(on ? .black : Ink.text).background(on ? Ink.lime : Ink.card, in: .rect(cornerRadius: 10)).overlay { if !on { RoundedRectangle(cornerRadius: 10).strokeBorder(Ink.line) } }.contentShape(.rect) }
                    .buttonStyle(.quiet).accessibilityLabel(d.formatted(date: .complete, time: .omitted)).accessibilityAddTraits(on ? .isSelected : []) } }
            HStack { Text(chosen.short).foregroundStyle(Ink.quiet); Spacer()
                IconButton(symbol: "chevron.left", label: "Previous week") { shift(-1) }; IconButton(symbol: "chevron.right", label: "Next week") { shift(1) } }
            ForEach([MealType.breakfast, .lunch, .dinner]) { t in
                let p = store.planned.first { $0.day == key && $0.type == t }, r = p.flatMap { Recipe.named($0.recipe) }
                Button { choosing = t } label: { MealCard(photo: r.map { "recipe-" + $0.id } ?? "meal-empty", top: t.label, title: r?.name ?? "Add \(t.label.lowercased())", detail: p.flatMap { $0.servings > 1 ? "\($0.servings) servings" : nil }, symbol: r == nil ? "plus.circle" : "chevron.right") }.buttonStyle(.quiet)
            }
            Button("Fill this week for me") { fill() }.buttonStyle(.outline)
        } bottom: {
            Button {
                let keys = Set(days.map(c.dayKey)), fresh = GroceryItem.list(for: store.planned.filter { keys.contains($0.day) }, existing: store.groceries)
                let gone = store.groceries.filter { g in !fresh.contains { $0.id == g.id } }
                if (gone.isEmpty || store.remove(gone)) && (fresh.isEmpty || store.save(fresh)) { nav.go(.groceries) }
            } label: { Label("Make grocery list", systemImage: "cart") }.buttonStyle(.main)
        }
        .sheet(item: $choosing) { t in chooser(t, key) }
    }
    private func shift(_ n: Int) { offset += n; chosen = Calendar.current.date(byAdding: .day, value: 7 * n, to: chosen)! }
    /// Only empty slots from today on, from recipes that fit the person's diet, allergies and cooking time.
    private func fill() {
        let c = Calendar.current, today = c.startOfDay(for: .now)
        var made: [PlannedMeal] = []
        for (n, d) in days.enumerated() where d >= today {
            for (k, t) in [MealType.breakfast, .lunch, .dinner].enumerated() where !store.planned.contains(where: { $0.day == c.dayKey(d) && $0.type == t }) {
                let used = Set(made.filter { $0.day == c.dayKey(d) }.map(\.recipe)), list = Recipe.suggested(store.profile.food, meal: t).filter { !used.contains($0.id) }
                if !list.isEmpty { made.append(PlannedMeal(day: c.dayKey(d), type: t, recipe: list[(n * 2 + k) % list.count].id)) }
            }
        }
        if made.isEmpty { store.problem = "There is nothing to fill: the week is planned, or no recipe fits your preferences." } else { store.save(made) }
    }
    private func chooser(_ t: MealType, _ key: String) -> some View {
        Screen(t.label) {
            if let p = store.planned.first(where: { $0.day == key && $0.type == t }) {
                Rows { if let r = Recipe.named(p.recipe) { Button { choosing = nil; nav.go(.recipe(r.id)) } label: { Row("Open \(r.name)", icon: "book") }.buttonStyle(.quiet) }
                    Stepper(value: Binding(get: { p.servings }, set: { var x = p; x.servings = $0; store.save(x) }), in: 1...12) { HStack { Text("Servings").font(.row); Spacer(); Text("\(p.servings)").foregroundStyle(Ink.quiet) } }.padding(.horizontal, 14).frame(minHeight: 54) }
                Button("Remove from plan") { store.remove(p); choosing = nil }.buttonStyle(Outline(color: Ink.redText))
            }
            RowsOfRecipes(type: t) { r in store.save(PlannedMeal(day: key, type: t, recipe: r.id)); choosing = nil }
        }
        .presentationBackground(Ink.ground)
    }
}
private struct RowsOfRecipes: View {
    let type: MealType; let pick: (Recipe) -> Void
    @Environment(Store.self) private var store
    var body: some View { Rows { ForEach(Recipe.suggested(store.profile.food, meal: type)) { r in Button { pick(r) } label: { Row(r.name, detail: r.summary, chevron: false) }.buttonStyle(.quiet) } } }
}

struct GroceriesView: View {
    @Environment(Store.self) private var store
    var body: some View {
        let list = store.groceries.sorted { ($0.checked ? 1 : 0, $0.name) < ($1.checked ? 1 : 0, $1.name) }
        Screen("Grocery list") {
            if list.isEmpty { Status(symbol: "cart", title: "Nothing to buy", text: "Plan some meals, then make the list again.") }
            else {
                Rows { ForEach(list) { g in
                    Button { var x = g; x.checked.toggle(); store.save(x) } label: {
                        HStack(spacing: 12) { Image(systemName: g.checked ? "checkmark.circle.fill" : "circle").font(.title2).foregroundStyle(g.checked ? Ink.limeText : Ink.text); Text(g.name).font(.row).strikethrough(g.checked); Spacer(); Text(g.amount).foregroundStyle(Ink.quiet) }.padding(.horizontal, 14).frame(minHeight: 52).contentShape(.rect)
                    }
                    .buttonStyle(.quiet).accessibilityElement(children: .combine).accessibilityAddTraits(g.checked ? .isSelected : [])
                } }
                ShareLink(item: list.filter { !$0.checked }.map { "\($0.name), \($0.amount)" }.joined(separator: "\n")) { Label("Share list", systemImage: "square.and.arrow.up") }.buttonStyle(.outline)
            }
        }
    }
}
