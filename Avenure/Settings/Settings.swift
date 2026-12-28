import AVFoundation
import AvenureKit
import CoreTransferable
import StoreKit
import SwiftUI

struct SettingsView: View {
    @Environment(Store.self) private var store
    @Environment(Services.self) private var services
    @Environment(Nav.self) private var nav
    @AppStorage(Prefs.appearance) private var appearance = "dark"
    @State private var query = ""
    @State private var asking = false
    var body: some View {
        let account = services.account
        let preferences: [(String, String, String?, Route, String)] = [
            ("Appearance", "moon", appearance.capitalized, .appearance, "dark light theme"), ("Notifications", "bell", nil, .reminderSettings, "reminders quiet hours calls check-in"),
            ("Accessibility", "accessibility", nil, .accessibility, "text size contrast motion captions"), ("Language", "globe", "English", .language, "region")]
        let more: [(String, String, String?, Route, String)] = [
            ("Security & privacy", "lock", nil, .security, "face id password two-factor devices export delete lock"), ("AI & privacy", "cpu", nil, .privacyAI, "sharing external data barcode"), ("App permissions", "square.grid.2x2", nil, .permissions, "camera microphone calendar health location weather"),
            ("Subscription", "square.3.layers.3d", "Free", .subscription, "plan purchases"), ("Help & support", "questionmark.circle", nil, .support, "contact privacy terms")]
        Screen("Settings", top: .brand) {
            Button { nav.go(.profile) } label: {
                Card { HStack(spacing: 16) { Portrait(photo: ProfilePhoto.load(), size: 64); VStack(alignment: .leading, spacing: 3) { Text(store.profile.name.isEmpty ? "Your profile" : store.profile.name).font(.title3.weight(.semibold)); Text("View profile").foregroundStyle(Ink.quiet) }; Spacer(); Image(systemName: "chevron.right").accessibilityHidden(true) } }.contentShape(.rect)
            }
            .buttonStyle(.quiet).accessibilityElement(children: .combine)
            HStack { Image(systemName: "magnifyingglass").accessibilityHidden(true); TextField("Search settings", text: $query).textFieldStyle(.plain) }.padding(.horizontal, 14).frame(minHeight: 46).background(Ink.raised, in: .rect(cornerRadius: 12))
            section("Preferences", preferences); section("Account", more)
            if account.signedIn {
                Button { asking = true } label: { Text("Sign out").font(.row).foregroundStyle(Ink.redText).frame(minHeight: 44).contentShape(.rect) }.buttonStyle(.quiet)
                    .confirmationDialog("Sign out of Avenure?", isPresented: $asking, titleVisibility: .visible) { Button("Sign out") { Task { await account.signOut() } } } message: { Text("Your plans stay on this device. Changes stop syncing until you sign in again.") }
            } else { Button("Sign in to sync") { nav.sheet = .account(.signIn) }.buttonStyle(.outline) }
        } trailing: { Button { nav.paths[nav.tab] = [] } label: { Image(systemName: "xmark").frame(width: 40, height: 40).background(Ink.raised, in: .circle) }.buttonStyle(.quiet).accessibilityLabel("Close settings") }
    }
    @ViewBuilder private func section(_ title: String, _ rows: [(String, String, String?, Route, String)]) -> some View {
        let hits = rows.filter { query.isEmpty || ($0.0 + " " + $0.4).localizedCaseInsensitiveContains(query) }
        if !hits.isEmpty { Text(title).font(.headline); Rows { ForEach(hits, id: \.0) { r in NavigationLink(value: r.3) { Row(r.0, icon: r.1, value: r.2) }.buttonStyle(.quiet) } } }
    }
}

struct AppearanceSettings: View {
    @AppStorage(Prefs.appearance) private var appearance = "dark"
    var body: some View { Screen("Appearance") { Choices(options: [("dark", "Dark"), ("light", "Light"), ("system", "Follow device")], choice: $appearance) } }
}
struct LanguageSettings: View {
    var body: some View { Screen("Language") {
        Rows { HStack { Text("English").font(.row); Spacer(); Image(systemName: "checkmark").foregroundStyle(Ink.limeText) }.padding(.horizontal, 14).frame(minHeight: 54).accessibilityElement(children: .combine).accessibilityAddTraits(.isSelected) }
        Text("Avenure is available in English. Dates, times and numbers follow this device's region.").foregroundStyle(Ink.quiet)
    } }
}
struct Choices: View {
    let options: [(String, String)]; @Binding var choice: String
    var body: some View { Rows { ForEach(options, id: \.0) { o in Button { choice = o.0 } label: { HStack { Text(o.1).font(.row); Spacer(); if choice == o.0 { Image(systemName: "checkmark").foregroundStyle(Ink.limeText) } }.padding(.horizontal, 14).frame(minHeight: 54).contentShape(.rect) }.buttonStyle(.quiet).accessibilityAddTraits(choice == o.0 ? .isSelected : []) } } }
}

struct ReminderSettings: View {
    @Environment(Services.self) private var services
    @AppStorage(Prefs.checkIns) private var calls = "off"
    @AppStorage(Prefs.reminders) private var on = false
    @State private var rules = Prefs.reminderRules
    var body: some View {
        Screen(top: .backBrand, hero: "hero-triangle") {
            Status(symbol: "bell.and.waves.left.and.right", title: "Notifications", text: "Choose what updates you want to receive.").padding(.vertical, -14)
            if services.alerts.allowed == false { Button { SystemSettings.open() } label: { Rows { Row("Notifications are off", icon: "bell.slash", detail: "Allow them in this device's settings.") } }.buttonStyle(.quiet) }
            else if !on || services.alerts.allowed != true { Button("Turn on notifications") { Task { await services.alerts.ask() } }.buttonStyle(.main) }
            Text("Reminders").font(.headline)
            Rows {
                SwitchRow("Daily plan", icon: "calendar", on: $rules.dailyPlan); SwitchRow("Focus sessions", icon: "target", on: $rules.focus); SwitchRow("Study reminders", icon: "graduationcap", on: $rules.study)
                SwitchRow("Workouts", icon: "dumbbell", on: $rules.workouts); SwitchRow("Meal reminders", icon: "fork.knife", on: $rules.meals)
            }
            Text("Voice check-ins").font(.headline)
            Rows {
                SwitchRow("Incoming check-ins", icon: "phone", detail: "A notification that opens Talk. It isn't a phone call.", on: Binding(get: { calls != "off" }, set: { calls = $0 ? "daily" : "off" }))
                if calls != "off" { Menu { Picker("Frequency", selection: $calls) { Text("Once a day").tag("daily"); Text("Weekdays").tag("weekdays"); Text("Once a week").tag("weekly") } } label: { Row("Check-in frequency", icon: "clock.arrow.circlepath", value: ["daily": "Once a day", "weekdays": "Weekdays", "weekly": "Once a week"][calls]) }.menuStyle(.button).buttonStyle(.quiet) }
            }
            Text("Quiet hours").font(.headline)
            Rows { SwitchRow("Enabled", icon: "moon", on: $rules.quiet) }
            if rules.quiet { TimeRow("From", $rules.quietFrom); TimeRow("Until", $rules.quietUntil) }
            Text("Reminders and check-ins pause during quiet hours. Timers you start yourself still ring.").font(.footnote).foregroundStyle(Ink.quiet)
        }
        .onChange(of: rules) { Prefs.reminderRules = rules; services.alerts.planSoon() }.onChange(of: calls) { services.alerts.planSoon() }
    }
}

struct AccessibilitySettings: View {
    @AppStorage(Prefs.deviceText) private var device = true
    @AppStorage(Prefs.textScale) private var scale = 3.0
    @AppStorage(Prefs.contrast) private var contrast = false
    @AppStorage(Prefs.still) private var still = false
    @AppStorage(Prefs.solid) private var solid = false
    @AppStorage(Prefs.captions) private var captions = true
    var body: some View {
        Screen(top: .backBrand, hero: "hero-triangle") {
            Status(symbol: "accessibility", title: "Accessibility", text: "Make Avenure easier to see, read, and use.").padding(.vertical, -14)
            Text("Preview").font(.headline); Rows { Row("Interview prep", icon: "calendar", value: "10:00 AM", chevron: false) }
            Text("Text size").font(.headline)
            Rows {
                SwitchRow("Use device settings", on: $device)
                if !device { HStack { Text("A").font(.footnote).accessibilityHidden(true); Slider(value: $scale, in: 0...6, step: 1) { Text("Text size") }.tint(Ink.limeText); Text("A").font(.title2).accessibilityHidden(true) }.padding(.horizontal, 14).frame(minHeight: 54) }
            }
            Text("Display").font(.headline)
            Rows { SwitchRow("Increase contrast", icon: "circle.lefthalf.filled", on: $contrast); SwitchRow("Reduce motion", icon: "circle.dotted.and.circle", on: $still); SwitchRow("Reduce transparency", icon: "square.dashed", on: $solid) }
            Text("Audio").font(.headline)
            Rows { SwitchRow("Captions", icon: "captions.bubble", detail: "Show the words while Avenure speaks.", on: $captions) }
        }
    }
}

/// What left this device, kept here so the person can see it. Counts and dates only.
enum Shared {
    struct Entry: Codable { var count: Int; var last: Date }
    static var all: [String: Entry] { Prefs.on.data(forKey: "shared").flatMap { try? JSONDecoder().decode([String: Entry].self, from: $0) } ?? [:] }
    static func note(_ what: String) { var a = all; a[what] = Entry(count: (a[what]?.count ?? 0) + 1, last: .now); Prefs.on.set(try? JSONEncoder().encode(a), forKey: "shared") }
}

struct AIPrivacySettings: View {
    @AppStorage(Prefs.foodLookup) private var lookup = false
    @AppStorage(Prefs.ask) private var ask = true
    var body: some View {
        Screen(top: .backBrand, hero: "hero-triangle") {
            Status(symbol: "cpu", title: "AI & privacy", text: "Control how AI works and handles your data.").padding(.vertical, -14)
            Rows {
                HStack { Row("On this device", icon: "iphone", detail: "Talk, photo recognition and suggestions run here. Your words and photos aren't sent to an AI service.", chevron: false); Image(systemName: "checkmark").foregroundStyle(Ink.limeText).padding(.trailing, 14).accessibilityLabel("Always on") }
                SwitchRow("External lookup", icon: "cloud", detail: "Send a scanned barcode number to Open Food Facts to find the product.", on: $lookup)
            }
            Rows { SwitchRow("Ask before sharing", icon: "checkmark.shield", detail: "Confirm every barcode lookup.", on: $ask) }
            let shared = Shared.all.sorted { $0.value.last > $1.value.last }
            if shared.isEmpty { VStack(spacing: 10) { Image(systemName: "cylinder.split.1x2").font(.system(size: 42, weight: .light)).accessibilityHidden(true); Text("No data shared yet") }.frame(maxWidth: .infinity).padding(.vertical, 16) }
            else { Text("Shared from this device").font(.headline); Rows { ForEach(shared, id: \.key) { s in Row(s.key, detail: "\(s.value.count) time\(s.value.count == 1 ? "" : "s"), last \(s.value.last.relative)", chevron: false) } } }
            NavigationLink(value: Route.legal("Privacy Policy")) { Text("Privacy policy").underline().frame(maxWidth: .infinity, minHeight: 44).contentShape(.rect) }.buttonStyle(.quiet)
        }
    }
}

struct SubscriptionView: View {
    @Environment(\.openURL) private var openURL
    @State private var message: String?
    @State private var busy = false
    var body: some View {
        Screen(top: .backBrand, hero: "hero-triangle") {
            Status(symbol: "creditcard", title: "Subscription", text: "View and manage your Avenure plan.").padding(.vertical, -14)
            Card { VStack(alignment: .leading, spacing: 4) { Text("Current plan").foregroundStyle(Ink.quiet); Text("Free").font(.title2.weight(.bold)); Text("Everything in Avenure is included. Nothing is for sale.").font(.subheadline).foregroundStyle(Ink.quiet) } }
            VStack(spacing: 10) {
                Button { openURL(URL(string: "https://apps.apple.com/account/subscriptions")!) } label: { Rows { Row("Manage subscription", icon: "gearshape", detail: "Opens your Apple account.") } }
                Button { Task { busy = true; defer { busy = false }
                    do { try await AppStore.sync(); var n = 0; for await r in Transaction.currentEntitlements { if case .verified = r { n += 1 } }; message = n == 0 ? "No purchases were found for Avenure." : "\(n) purchase\(n == 1 ? " was" : "s were") restored." }
                    catch { message = "The App Store couldn't be reached. Try again later." }
                } } label: { Rows { Row("Restore purchases", icon: "arrow.counterclockwise") } }.disabled(busy)
                NavigationLink(value: Route.support) { Rows { Row("Purchase help", icon: "questionmark.circle") } }
                NavigationLink(value: Route.legal("Terms of Service")) { Rows { Row("Terms of use", icon: "doc.text") } }
                NavigationLink(value: Route.legal("Privacy Policy")) { Rows { Row("Privacy policy", icon: "checkmark.shield") } }
            }
            .buttonStyle(.quiet)
            if let message { Text(message).foregroundStyle(Ink.quiet) }
        }
    }
}

enum SystemSettings {
    static func open() {
        #if os(iOS)
        UIApplication.shared.open(URL(string: UIApplication.openSettingsURLString)!)
        #else
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy")!)
        #endif
    }
}

struct PermissionsView: View {
    @Environment(Services.self) private var services
    @State private var version = 0
    var body: some View {
        Screen("App permissions", note: "Avenure asks only when a feature needs it, and works without any of these.") {
            Rows {
                SwitchRow("Notifications", icon: "bell", detail: "Reminders planned on this device", on: Binding(get: { services.alerts.allowed == true && Prefs.on.bool(forKey: Prefs.reminders) }, set: { on in
                    if on { Task { if await !services.alerts.ask() { SystemSettings.open() }; version += 1 } } else { Prefs.on.set(false, forKey: Prefs.reminders); services.alerts.planSoon(); version += 1 } }))
                SwitchRow("Calendar and Reminders", icon: "calendar", detail: "Shown in your day, never copied or synced", on: Binding(get: { services.calendar.connected }, set: { on in
                    if on { Task { if await !services.calendar.connect() { SystemSettings.open() }; version += 1 } } else { services.calendar.disconnect(); version += 1 } }))
                SwitchRow("Weather", icon: "cloud.sun", detail: "Sends your rounded location to Open-Meteo", on: Binding(get: { Prefs.on.bool(forKey: Prefs.weather) }, set: { services.weather.setEnabled($0); version += 1 }))
                if services.health.state != .unavailable { SwitchRow("Apple Health", icon: "heart", detail: "Stays on this device", on: Binding(get: { services.health.state == .on }, set: { on in if on { Task { await services.health.connect() } } else { services.health.disconnect() } })) }
            }
            .id(version)
            Button { SystemSettings.open() } label: { Rows { Row("Camera", icon: "camera", value: name(AVCaptureDevice.authorizationStatus(for: .video))); Row("Microphone", icon: "mic", value: name(AVCaptureDevice.authorizationStatus(for: .audio))) } }.buttonStyle(.quiet)
            Text("Turning something off here stops Avenure from using it. To withdraw the permission itself, use this device's settings.").font(.footnote).foregroundStyle(Ink.quiet)
        }
    }
    private func name(_ s: AVAuthorizationStatus) -> String { switch s { case .authorized: "Allowed"; case .notDetermined: "Not asked"; default: "Off" } }
}

struct SupportView: View {
    var links = true                                       // false where there is nothing to navigate in
    @Environment(\.openURL) private var openURL
    private let questions = [
        ("Where is my data?", "Encrypted on this device. If you sign in and turn on sync, an encrypted copy is kept on the Avenure server so your other devices can fetch it. Chats, photos, Apple Health and Apple Calendar data are never synced."),
        ("Why didn't a reminder ring?", "Check that notifications are allowed, that the reminder type is on in Settings, Notifications, and that it wasn't inside your quiet hours."),
        ("How accurate are the calories?", "They come from public nutrient data and the amounts you confirm. A photo can suggest which foods are there but can't measure how much, so check the portions."),
        ("Can Avenure pay or see my bank?", "No. Cards are pictures with four digits, and spending is what you type in."),
        ("What can Talk do?", "Add, move, finish and cancel plans, tasks, focus sessions and expenses, and answer questions about your day. It always shows a change before making it.")]
    var body: some View {
        Screen("Help & support") {
            Rows { ForEach(questions, id: \.0) { q in DisclosureGroup { Text(q.1).foregroundStyle(Ink.quiet).frame(maxWidth: .infinity, alignment: .leading).padding(.bottom, 12) } label: { Text(q.0).font(.row).multilineTextAlignment(.leading).frame(minHeight: 52) }.padding(.horizontal, 14).tint(Ink.text) } }
            // shortcut: no support address is set yet; put it in AVENURE_SUPPORT before release.
            if let a = Bundle.main.object(forInfoDictionaryKey: "AvenureSupport") as? String, !a.isEmpty { Button("Contact support") { openURL(URL(string: "mailto:" + a)!) }.buttonStyle(.main) }
            else { Text("Contacting support isn't set up in this version.").foregroundStyle(Ink.quiet) }
            if links { VStack(spacing: 10) { NavigationLink(value: Route.legal("Terms of Service")) { Rows { Row("Terms of Service", icon: "doc.text") } }; NavigationLink(value: Route.legal("Privacy Policy")) { Rows { Row("Privacy Policy", icon: "checkmark.shield") } }; NavigationLink(value: Route.legal("Credits")) { Rows { Row("Credits", icon: "info.circle") } } }.buttonStyle(.quiet) }
            Text("Version \(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "")").font(.footnote).foregroundStyle(Ink.quiet)
        }
    }
}

struct LegalView: View {
    let name: String
    var body: some View {
        let text = Bundle.main.url(forResource: name, withExtension: "md").flatMap { try? String(contentsOf: $0, encoding: .utf8) } ?? "This page is missing from the app."
        Screen(name) { ForEach(Array(text.components(separatedBy: "\n\n").enumerated()), id: \.offset) { _, p in
            if p.hasPrefix("## ") { Text(p.dropFirst(3)).font(.section).padding(.top, 6).accessibilityAddTraits(.isHeader) }
            else { Text((try? AttributedString(markdown: p, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(p)).foregroundStyle(Ink.quiet).textSelection(.enabled) }
        } }
    }
}

struct ProfileEditor: View {
    @Environment(Store.self) private var store
    @State private var p = Profile()
    @State private var part = "About"
    var body: some View {
        Screen("Profile") {
            ScrollView(.horizontal) { HStack { ForEach(["About", "Goals", "Routine", "Training", "Food"], id: \.self) { s in Chip(label: s, on: part == s) { part = s } } } }.scrollIndicators(.hidden)
            switch part { case "About": AboutStep(p: $p); case "Goals": GoalsStep(p: $p); case "Routine": RoutineStep(p: $p); case "Training": TrainingStep(p: $p); default: FoodStep(p: $p) }
        } bottom: { Button("Save changes") { store.save(p) }.buttonStyle(.main).disabled(p == store.profile) }
        .onAppear { p = store.profile }
    }
}

// MARK: - Export

/// Everything Avenure keeps about the person, readable in any text editor.
struct DataFile: Transferable {
    let data: Data
    static var transferRepresentation: some TransferRepresentation { DataRepresentation(exportedContentType: .json) { $0.data }.suggestedFileName("Avenure data.json") }
}
extension Store {
    func export() throws -> DataFile {
        struct Everything: Encodable {
            let exportedAt = Date.now, format = 1, profile: Profile, events: [PlanItem], tasks: [TaskItem], focus: [FocusSession], notices: [Notice], meals: [Meal], plannedMeals: [PlannedMeal], groceries: [GroceryItem]
            let workoutPlans: [WorkoutPlan], workouts: [WorkoutSession], cards: [WalletCard], expenses: [Expense], repeating: [RecurringExpense], budgets: [Budget], chat: [ChatMessage]
        }
        let e = JSONEncoder(); e.outputFormatting = [.prettyPrinted, .sortedKeys]; e.dateEncodingStrategy = .iso8601
        return DataFile(data: try e.encode(Everything(profile: profile, events: items, tasks: tasks, focus: focus, notices: notices, meals: meals, plannedMeals: planned, groceries: groceries, workoutPlans: plans, workouts: workouts,
                                                      cards: cards, expenses: expenses, repeating: recurring, budgets: budgets, chat: db.local("chat", as: [ChatMessage].self) ?? [])))
    }
}
