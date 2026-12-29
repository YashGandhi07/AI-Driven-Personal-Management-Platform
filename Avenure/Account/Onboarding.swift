import AvenureKit
import PhotosUI
import SwiftUI

struct Welcome: View {
    @Environment(Nav.self) private var nav
    @Environment(Services.self) private var services
    @State private var setup = false
    var body: some View {
        @Bindable var nav = nav
        Group {
            if setup || services.account.signedIn { Onboarding { setup = false } }
            else {
                ScrollView {
                    VStack(spacing: 16) {
                        HStack { Brand(); Spacer() }.padding(.bottom, 330)
                        Text("Welcome").font(.system(.largeTitle, weight: .bold)).accessibilityAddTraits(.isHeader)
                        Button("Create account") { nav.sheet = .account(.create) }.buttonStyle(.main)
                        Button("Sign in") { nav.sheet = .account(.signIn) }.buttonStyle(.outline)
                        Button { setup = true } label: { Text("Continue on this device").font(.row).frame(minHeight: 44).contentShape(.rect) }.buttonStyle(.quiet)
                        Text("Sign in to sync your plans.").font(.subheadline).foregroundStyle(Ink.quiet)
                    }
                    .padding(.horizontal, 24).padding(.bottom, 24).frame(maxWidth: 620).frame(maxWidth: .infinity)
                    .background(alignment: .top) { Hero(name: "hero-night").frame(height: 510).padding(.top, -70) }
                }
                .scrollIndicators(.hidden).background(Ink.ground).foregroundStyle(Ink.text)
            }
        }
        .sheet(item: $nav.sheet) { SheetView(sheet: $0) }
    }
}

/// Six short steps. Everything can be skipped and changed later in Settings.
struct Onboarding: View {
    let leave: () -> Void
    @Environment(Store.self) private var store
    @State private var step = 0
    @State private var p = Profile()
    @State private var plan: [PlanItem] = []
    @State private var editing: PlanItem?

    private let titles = ["About you", "Your goals", "Your routine", "Your training", "Your food", "Your first day"]
    var body: some View {
        ScrollViewReader { scroll in
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    HStack(spacing: 12) {
                        BackButton { if step == 0 { leave() } else { step -= 1 } }
                        Brand(); Spacer()
                        if step < 5 { Button { next() } label: { Text("Skip").frame(minWidth: 44, minHeight: 44).contentShape(.rect) }.buttonStyle(.quiet) }
                    }
                    .padding(.bottom, 92).id("top")
                    Text(titles[step]).font(.screen).accessibilityAddTraits(.isHeader)
                    switch step {
                    case 0: AboutStep(p: $p)
                    case 1: GoalsStep(p: $p)
                    case 2: RoutineStep(p: $p)
                    case 3: TrainingStep(p: $p)
                    case 4: FoodStep(p: $p)
                    default: firstDay
                    }
                }
                .padding(.horizontal, 20).padding(.bottom, 24).frame(maxWidth: 620).frame(maxWidth: .infinity)
                .background(alignment: .top) { Hero(name: "hero-triangle").frame(height: 320).padding(.top, -70) }
            }
            .scrollIndicators(.hidden).scrollDismissesKeyboard(.interactively)
            .onChange(of: step) { scroll.scrollTo("top", anchor: .top) }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            VStack(spacing: 10) {
                if step < 5 { Button("Continue") { next() }.buttonStyle(.main) }
                else {
                    if !plan.isEmpty { Button("Use this plan") { finish(plan) }.buttonStyle(.main) }
                    Button("Start with an empty day") { finish([]) }.buttonStyle(.outline)
                }
            }
            .padding(.horizontal, 20).padding(.vertical, 10).frame(maxWidth: 620).frame(maxWidth: .infinity).background(Ink.ground)
        }
        .background(Ink.ground).foregroundStyle(Ink.text)
        .onAppear { p = store.profile }
        .sheet(item: $editing) { i in
            EventEditor(item: i, occurrence: nil, draft: { changed in
                plan = plan.compactMap { $0.id == i.id ? changed : $0 }.sorted { $0.start < $1.start }
            }).presentationBackground(Ink.ground)
        }
    }
    private func next() {
        step = min(step + 1, 5)
        if step == 5 { plan = FirstDay.plan(p, day: firstDate) }
    }
    /// After the morning is over, a plan for today would already be missed, so it is for tomorrow.
    private var firstDate: Date { Calendar.current.component(.hour, from: .now) < 11 ? .now : Calendar.current.date(byAdding: .day, value: 1, to: .now)! }

    private func finish(_ items: [PlanItem]) {
        p.onboarded = true
        if (items.isEmpty || store.save(items)) { store.save(p) }
    }
    @ViewBuilder private var firstDay: some View {
        HStack {
            Text("Suggested plan").font(.section); Spacer()
            if !plan.isEmpty {
                Menu { ForEach(plan) { i in Button("Edit \(i.title)") { editing = i }; Button("Remove \(i.title)", role: .destructive) { plan.removeAll { $0.id == i.id } } } }
                    label: { HStack { Text("Edit"); Image(systemName: "chevron.right") }.frame(minHeight: 44).contentShape(.rect) }.menuStyle(.button).buttonStyle(.quiet)
            }
        }
        if plan.isEmpty { Text("Nothing to suggest from your answers. Go back to choose goals, or start with an empty day.").foregroundStyle(Ink.quiet) }
        ForEach(plan) { i in
            Button { editing = i } label: {
                HStack(spacing: 16) {
                    Photo(name: Self.photo(i), symbol: i.category.symbol).frame(width: 150, height: 92)
                    VStack(alignment: .leading, spacing: 6) {
                        Text(i.title).font(.headline)
                        Text(i.start.formatted(date: Calendar.current.isDateInToday(i.start) ? .omitted : .abbreviated, time: .shortened)).foregroundStyle(Ink.quiet)
                    }
                    .multilineTextAlignment(.leading)
                    Spacer(minLength: 0)
                }
                .frame(minHeight: 92).background(Ink.card).clipShape(.rect(cornerRadius: 14)).overlay { RoundedRectangle(cornerRadius: 14).strokeBorder(Ink.line) }.contentShape(.rect)
            }
            .buttonStyle(.quiet)
        }
    }
    static func photo(_ i: PlanItem) -> String {
        if let l = i.link, l.hasPrefix("recipe:") { return "recipe-" + l.dropFirst(7) }
        return switch i.category { case .workout: "goal-strength"; case .sleep: "goal-sleep"; case .meal: "goal-nutrition"; default: "goal-focus" }
    }
}

// MARK: - Steps, also used by Settings

struct AboutStep: View {
    @Binding var p: Profile
    @State private var pick: PhotosPickerItem?
    @State private var photo = ProfilePhoto.load()
    var body: some View {
        PhotosPicker(selection: $pick, matching: .images) { [photo] in
            Portrait(photo: photo, size: 128)
        }
        .buttonStyle(.quiet).frame(maxWidth: .infinity).padding(.vertical, 8).accessibilityLabel(photo == nil ? "Add a photo" : "Change photo")
        .onChange(of: pick) { Task { if let d = try? await pick?.loadTransferable(type: Data.self) { ProfilePhoto.save(d); photo = ProfilePhoto.load() } } }
        Rows {
            HStack {
                Text("Name").font(.row); Spacer()
                TextField("Your name", text: $p.name).multilineTextAlignment(.trailing).textFieldStyle(.plain)
                    .onChange(of: p.name) { if p.name.count > 60 { p.name = String(p.name.prefix(60)) } }
                    .accessibilityLabel("Name")
            }
            .padding(.horizontal, 14).frame(minHeight: 54)
        }
        Picked("Country", Self.countries, $p.country).onChange(of: p.country) {
            if let c = Locale(identifier: "en_" + p.country).currency?.identifier { p.currency = c }
        }
        // Only languages the app is actually written in.
        Picked("Language", [("en", "English")], $p.language)
        Picked("Time zone", Self.zones(including: p.timeZone), $p.timeZone)
        Picked("Units", [(true, "Metric"), (false, "Imperial")], $p.metric).onChange(of: p.metric) { p.training.kilograms = p.metric }
    }
    static let countries: [(String, String)] = Locale.Region.isoRegions.filter { $0.identifier.count == 2 }.compactMap { r in Locale.current.localizedString(forRegionCode: r.identifier).map { (r.identifier, $0) } }.sorted { $0.1 < $1.1 }
    static func zones(including z: String) -> [(String, String)] {
        let common = ["America/St_Johns", "America/Halifax", "America/Toronto", "America/Winnipeg", "America/Edmonton", "America/Vancouver", "America/New_York", "America/Chicago", "America/Denver", "America/Los_Angeles",
                      "Europe/London", "Europe/Paris", "Asia/Dubai", "Asia/Kolkata", "Asia/Singapore", "Asia/Tokyo", "Australia/Sydney"]
        return ((common.contains(z) ? [] : [z]) + common).map { id in (id, "\(id.split(separator: "/").last!.replacing("_", with: " ")) (\(TimeZone(identifier: id)?.abbreviation() ?? ""))") }
    }
}

struct Portrait: View {
    let photo: Image?; let size: CGFloat
    var body: some View {
        ZStack {
            Circle().fill(Ink.card)
            if let photo { photo.resizable().scaledToFill() } else { Image(systemName: "plus").font(.system(size: size * 0.27, weight: .light)) }
        }
        .frame(width: size, height: size).clipShape(.circle).overlay { Circle().strokeBorder(Ink.strongLine, lineWidth: 1.5) }
    }
}

/// Kept on this device only.
enum ProfilePhoto {
    private static var url: URL { URL.applicationSupportDirectory.appending(path: "Avenure/me.jpg") }
    static func save(_ data: Data) {
        guard let small = Pictures.jpeg(data, longest: 512) else { return }
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? small.write(to: url, options: .atomic)
    }
    static func load() -> Image? { (try? Data(contentsOf: url)).flatMap(Pictures.image) }
    static func remove() { try? FileManager.default.removeItem(at: url) }
}

import ImageIO
import UniformTypeIdentifiers
enum Pictures {
    static func cg(_ data: Data, longest: Int) -> CGImage? {
        guard let s = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        return CGImageSourceCreateThumbnailAtIndex(s, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceThumbnailMaxPixelSize: longest] as CFDictionary)
    }
    /// Redrawn small, which also drops the location and camera details stored in the original.
    static func jpeg(_ data: Data, longest: Int) -> Data? {
        guard let i = cg(data, longest: longest) else { return nil }
        let out = NSMutableData()
        guard let d = CGImageDestinationCreateWithData(out, UTType.jpeg.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(d, i, [kCGImageDestinationLossyCompressionQuality: 0.82] as CFDictionary)
        return CGImageDestinationFinalize(d) ? out as Data : nil
    }
    static func image(_ data: Data) -> Image? { cg(data, longest: 1600).map { Image(decorative: $0, scale: 1) } }
}

struct PhotoTile: View {
    let title: String; let photo: String; let symbol: String; let on: Bool; let action: () -> Void
    var body: some View {
        Button(action: action) {
            Photo(name: photo, symbol: symbol).frame(height: 132)
                .overlay { LinearGradient(colors: [.clear, .black.opacity(0.85)], startPoint: .center, endPoint: .bottom) }
                .overlay(alignment: .bottomLeading) { Text(title).font(.headline).foregroundStyle(.white).padding(12) }
                .overlay(alignment: .topTrailing) { if on { Image(systemName: "checkmark").font(.subheadline.bold()).foregroundStyle(.black).frame(width: 30, height: 30).background(Ink.lime, in: .circle).padding(8) } }
                .clipShape(.rect(cornerRadius: 14)).overlay { RoundedRectangle(cornerRadius: 14).strokeBorder(on ? Ink.limeText : Ink.line, lineWidth: on ? 2.5 : 1) }.contentShape(.rect)
        }
        .buttonStyle(.quiet).accessibilityLabel(title).accessibilityAddTraits(on ? .isSelected : [])
    }
}
private let pair = [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)]

struct GoalsStep: View {
    @Binding var p: Profile
    @State private var more = false
    private let symbols: [Profile.Goal: String] = [.focus: "laptopcomputer", .career: "building.2", .strength: "dumbbell", .nutrition: "fork.knife", .sleep: "bed.double", .spending: "creditcard", .reading: "book", .mindfulness: "leaf", .family: "figure.2.and.child.holdinghands"]
    var body: some View {
        LazyVGrid(columns: pair, spacing: 12) {
            ForEach(more ? Profile.Goal.allCases : Profile.Goal.main) { g in
                PhotoTile(title: g.label, photo: "goal-" + g.rawValue, symbol: symbols[g]!, on: p.goals.contains(g)) { if p.goals.remove(g) == nil { p.goals.insert(g) } }
            }
        }
        if !more { LinkButton("More goals") { more = true }.frame(maxWidth: .infinity) }
    }
}

struct TimeRow: View {
    let title: String; @Binding var minutes: Int
    init(_ title: String, _ minutes: Binding<Int>) { self.title = title; _minutes = minutes }
    var body: some View {
        Rows {
            DatePicker(selection: Binding(get: { Calendar.current.date(bySettingHour: minutes / 60 % 24, minute: minutes % 60, second: 0, of: .now)! },
                                          set: { let c = Calendar.current.dateComponents([.hour, .minute], from: $0); minutes = c.hour! * 60 + c.minute! }), displayedComponents: .hourAndMinute) { Text(title).font(.row) }
                .padding(.horizontal, 14).frame(minHeight: 54)
        }
    }
}

struct WeekdayPicker: View {
    let title: String; @Binding var days: Set<Int>
    var body: some View {
        Rows {
            DisclosureGroup {
                HStack(spacing: 6) {
                    ForEach(1...7, id: \.self) { d in
                        Button { if days.remove(d) == nil { days.insert(d) } } label: {
                            Text(Calendar.current.veryShortStandaloneWeekdaySymbols[d - 1]).font(.subheadline.weight(.semibold)).frame(maxWidth: .infinity, minHeight: 44)
                                .foregroundStyle(days.contains(d) ? .black : Ink.text).background(days.contains(d) ? Ink.lime : Ink.raised, in: .rect(cornerRadius: 10)).contentShape(.rect)
                        }
                        .buttonStyle(.quiet).accessibilityLabel(Calendar.current.standaloneWeekdaySymbols[d - 1]).accessibilityAddTraits(days.contains(d) ? .isSelected : [])
                    }
                }
                .padding(.vertical, 8)
            } label: { HStack { Text(title).font(.row); Spacer(); Text(Self.label(days)).foregroundStyle(Ink.quiet) }.frame(minHeight: 50) }
            .padding(.horizontal, 14).tint(Ink.text)
        }
    }
    static func label(_ d: Set<Int>) -> String {
        d.isEmpty ? "None" : d.count == 7 ? "Every day" : d.count == 1 ? Calendar.current.standaloneWeekdaySymbols[d.first! - 1] : d.sorted { ($0 + 5) % 7 < ($1 + 5) % 7 }.map { Calendar.current.shortStandaloneWeekdaySymbols[$0 - 1] }.joined(separator: " ")
    }
}

struct RoutineStep: View {
    @Binding var p: Profile
    var body: some View {
        HStack(spacing: 10) { ForEach(Profile.Role.allCases) { r in
            Button { if p.roles.remove(r) == nil { p.roles.insert(r) } } label: {
                Text(r.label).font(.headline).lineLimit(1).minimumScaleFactor(0.7).frame(maxWidth: .infinity, minHeight: 48).foregroundStyle(p.roles.contains(r) ? .black : Ink.text)
                    .background(p.roles.contains(r) ? Ink.lime : Ink.card, in: .rect(cornerRadius: 12)).overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(Ink.line) }.contentShape(.rect)
            }
            .buttonStyle(.quiet).accessibilityAddTraits(p.roles.contains(r) ? .isSelected : [])
        } }
        TimeRow("Wake time", $p.wake)
        TimeRow("Bedtime", $p.bed)
        Picked("Work hours", [(false, "Varies"), (true, "Fixed")], Binding(get: { p.workFrom != nil }, set: { p.workFrom = $0 ? 540 : nil; p.workUntil = $0 ? 1020 : nil }))
        if p.workFrom != nil {
            TimeRow("Work starts", Binding(get: { p.workFrom ?? 540 }, set: { p.workFrom = $0 }))
            TimeRow("Work ends", Binding(get: { p.workUntil ?? 1020 }, set: { p.workUntil = $0 }))
        }
        Picked("Study time", Profile.DayPart.allCases.map { ($0, $0.label) }, $p.study)
        WeekdayPicker(title: "Keep free", days: $p.keepFree)
    }
}

struct ManyPicker: View {
    let title: String; let options: [(String, String)]; @Binding var chosen: Set<String>
    var body: some View {
        Rows {
            DisclosureGroup {
                ForEach(options, id: \.0) { id, label in
                    Button { if chosen.remove(id) == nil { chosen.insert(id) } } label: {
                        HStack { Text(label).multilineTextAlignment(.leading); Spacer(); Image(systemName: chosen.contains(id) ? "checkmark.circle.fill" : "circle").foregroundStyle(chosen.contains(id) ? Ink.limeText : Ink.quiet) }.frame(minHeight: 44).contentShape(.rect)
                    }
                    .buttonStyle(.quiet).accessibilityAddTraits(chosen.contains(id) ? .isSelected : [])
                }
            } label: { HStack { Text(title).font(.row); Spacer(); Text(chosen.isEmpty ? "None" : "\(chosen.count)").foregroundStyle(Ink.quiet) }.frame(minHeight: 50) }
            .padding(.horizontal, 14).tint(Ink.text)
        }
    }
}

struct TrainingStep: View {
    @Binding var p: Profile
    var body: some View {
        Photo(name: "training-barbell", symbol: "dumbbell").frame(height: 112).clipShape(.rect(cornerRadius: 14))
        Picked("Level", Training.Level.allCases.map { ($0, $0.rawValue.capitalized) }, $p.training.level)
        Picked("Location", Training.Location.allCases.map { ($0, $0.rawValue.capitalized) }, $p.training.location)
        Picked("Equipment", Training.Kit.allCases.map { ($0, $0.label) }, $p.training.equipment)
        WeekdayPicker(title: "Days", days: $p.training.days)
        Picked("Duration", [20, 30, 45, 60, 75, 90].map { ($0, "\($0) min") }, $p.training.minutes)
        Picked("Units", [(true, "kg"), (false, "lb")], $p.training.kilograms)
        ManyPicker(title: "Movements to avoid", options: Exercise.avoidable.map { ($0, $0.prefix(1).uppercased() + $0.dropFirst()) }, chosen: $p.training.avoid)
        Text("If you have an injury or a health condition, check with a professional before you train.").font(.footnote).foregroundStyle(Ink.quiet)
    }
}

struct FoodStep: View {
    @Binding var p: Profile
    var body: some View {
        LazyVGrid(columns: pair, spacing: 12) {
            ForEach(Recipe.cuisines, id: \.self) { c in
                PhotoTile(title: c, photo: "cuisine-" + c.lowercased(), symbol: "fork.knife", on: p.food.cuisines.contains(c)) { if p.food.cuisines.remove(c) == nil { p.food.cuisines.insert(c) } }
            }
        }
        Picked("Dietary preferences", Diet.allCases.map { ($0, $0.label) }, $p.food.diet)
        ManyPicker(title: "Allergies & exclusions", options: Allergen.allCases.map { ($0.rawValue, $0.label) },
                   chosen: Binding(get: { Set(p.food.avoid.map(\.rawValue)) }, set: { p.food.avoid = Set($0.compactMap(Allergen.init)) }))
        Picked("Cooking time", [15, 20, 30, 45, 60].map { ($0, "Up to \($0) min") }, $p.food.maxMinutes)
    }
}
