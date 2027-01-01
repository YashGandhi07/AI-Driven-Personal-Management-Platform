import AvenureKit
import SwiftUI

@main struct AvenureApp: App {
    @State private var opening = Services.open()
    var body: some Scene {
        WindowGroup {
            switch opening {
            case .success(let services): Root(services: services)
            case .failure(let e):
                // The data is there but can't be read now (for example before the first unlock). Never start empty.
                Screen(top: .brand) { Status(symbol: "lock.trianglebadge.exclamationmark", title: "Avenure can't open your data", text: e.localizedDescription) } bottom: {
                    Button("Try again") { opening = Services.open() }.buttonStyle(.main)
                }
                .preferredColorScheme(.dark)
            }
        }
        #if os(macOS)
        .defaultSize(width: 460, height: 900).windowResizability(.contentMinSize)
        #endif
    }
}

enum Tab: String, CaseIterable, Hashable {
    case today, focus, talk, health, wallet
    var symbol: String { switch self { case .today: "house"; case .focus: "target"; case .talk: "bubble"; case .health: "heart"; case .wallet: "creditcard" } }
}

enum Route: Hashable {
    case schedule, notifications, weather, tasks, focusHistory
    case chat
    case progress, planner, groceries, collection(String), recipe(String), workout(UUID)
    case studio, cards, spending, budgets
    case settings, reminderSettings, accessibility, language, appearance, security, privacyAI, subscription, permissions, support, legal(String), profile
    case devices, twoFactor, deleteAccount, sync, conflicts, password, passkeys
}

enum Sheet: Identifiable {
    case event(PlanItem?, Occurrence?), task(TaskItem?), review([Change]), addMeal(MealType), scan(MealType), expense(Expense?), card(WalletCard?), account(AccountStart), cook(Recipe, Int)
    case exercise
    var id: String { String(String(describing: self).prefix(200)) }
}
enum AccountStart { case welcome, create, signIn }

@Observable final class Nav {
    var tab = Tab.today
    var paths: [Tab: [Route]] = [:]
    var sheet: Sheet?
    func go(_ r: Route) { paths[tab, default: []].append(r) }
    func open(_ t: Tab, _ r: Route...) { sheet = nil; tab = t; paths[t] = r }
}

struct Root: View {
    let services: Services
    private var store: Store { services.store }
    @State private var nav = Nav()
    @State private var locked = Prefs.on.bool(forKey: Prefs.lock)
    @State private var covered = false
    @AppStorage(Prefs.appearance) private var appearance = "dark"
    @AppStorage(Prefs.still) private var still = false
    @AppStorage(Prefs.contrast) private var contrast = false
    @AppStorage(Prefs.deviceText) private var deviceText = true
    @AppStorage(Prefs.textScale) private var textScale = 3.0
    @Environment(\.accessibilityReduceMotion) private var systemStill
    @Environment(\.scenePhase) private var phase
    @Environment(\.dynamicTypeSize) private var deviceSize

    var body: some View {
        ZStack {
            Ink.ground.ignoresSafeArea()
            if locked { LockScreen { locked = false } }
            else if services.account.firstLoad { LoadingDay() }
            else if !store.profile.onboarded { Welcome() }
            else { Tabs() }
            // The app switcher must not show the day, the wallet or a chat.
            if covered { Ink.ground.ignoresSafeArea().overlay { Mark().fill(Ink.red).frame(width: 92, height: 80) } }
        }
        .id(contrast)
        .environment(store).environment(nav).environment(services).environment(services.timer).environment(services.talk)
        .environment(\.still, still || systemStill)
        .dynamicTypeSize(deviceText ? deviceSize : DynamicTypeSize.allCases[min(max(Int(textScale), 0), 6)])
        .preferredColorScheme(appearance == "system" ? nil : appearance == "light" ? .light : .dark)
        .tint(Ink.limeText)
        .transaction { if still || systemStill { $0.disablesAnimations = true } }
        .alert("Not saved", isPresented: Binding(get: { store.problem != nil }, set: { if !$0 { store.problem = nil } })) { Button("OK") {} } message: { Text(store.problem ?? "") }
        .onAppear {
            services.nav = nav
            #if DEBUG
            nav.debugRoute(store)
            #endif
        }
        .task(id: phase) { if phase == .active { await services.becameActive() } }
        .onChange(of: phase) { old, now in
            covered = now != .active && (Prefs.on.bool(forKey: Prefs.lock) || now == .background)
            if now == .background, Prefs.on.bool(forKey: Prefs.lock) { locked = true }
        }
        .onOpenURL { services.open($0) }
        #if os(macOS)
        .frame(minWidth: 400, minHeight: 640)
        #endif
    }
}

struct Tabs: View {
    @Environment(Nav.self) private var nav
    var body: some View {
        @Bindable var nav = nav
        GeometryReader { g in
            let wide = g.size.width > 820
            HStack(spacing: 0) {
                if wide { TabBar(vertical: true) }
                VStack(spacing: 0) {
                    NavigationStack(path: Binding(get: { nav.paths[nav.tab] ?? [] }, set: { nav.paths[nav.tab] = $0 })) {
                        first.navigationDestination(for: Route.self) { destination($0) }
                    }
                    .id(nav.tab)
                    if !wide { TabBar(vertical: false) }
                }
            }
        }
        .ignoresSafeArea(.keyboard, edges: .bottom)
        .sheet(item: $nav.sheet) { SheetView(sheet: $0) }
    }
    @ViewBuilder private var first: some View {
        switch nav.tab {
        case .today: TodayView()
        case .focus: FocusView()
        case .talk: TalkView()
        case .health: HealthView()
        case .wallet: WalletView()
        }
    }
    @ViewBuilder private func destination(_ r: Route) -> some View {
        switch r {
        case .schedule: ScheduleView()
        case .notifications: NoticesView()
        case .weather: WeatherView()
        case .tasks: TasksView()
        case .focusHistory: FocusHistoryView()
        case .chat: ChatHistory()
        case .progress: ProgressScreen()
        case .planner: PlannerView()
        case .groceries: GroceriesView()
        case .collection(let c): CollectionScreen(name: c)
        case .recipe(let id): RecipeView(id: id)
        case .workout(let id): WorkoutPlanView(id: id)
        case .studio: StudioView()
        case .cards: CardsView()
        case .spending: SpendingView()
        case .budgets: BudgetsView()
        case .settings: SettingsView()
        case .reminderSettings: ReminderSettings()
        case .accessibility: AccessibilitySettings()
        case .language: LanguageSettings()
        case .appearance: AppearanceSettings()
        case .security: SecuritySettings()
        case .privacyAI: AIPrivacySettings()
        case .subscription: SubscriptionView()
        case .permissions: PermissionsView()
        case .support: SupportView()
        case .legal(let name): LegalView(name: name)
        case .profile: ProfileEditor()
        case .devices: DevicesView()
        case .twoFactor: TwoFactorView()
        case .deleteAccount: DeleteAccountView()
        case .sync: SyncView()
        case .conflicts: ConflictsView()
        case .password: PasswordView()
        case .passkeys: PasskeysView()
        }
    }
}

struct TabBar: View {
    let vertical: Bool
    @Environment(Nav.self) private var nav
    var body: some View {
        let layout = vertical ? AnyLayout(VStackLayout(spacing: 12)) : AnyLayout(HStackLayout(spacing: 0))
        layout {
            if vertical { Mark().fill(Ink.red).frame(width: 34, height: 30).padding(.vertical, 24) }
            ForEach(Array(Tab.allCases.enumerated()), id: \.element) { i, t in
                Button { if nav.tab == t { nav.paths[t] = [] }; nav.tab = t } label: {
                    VStack(spacing: 5) {
                        Image(systemName: t.symbol).symbolVariant(nav.tab == t && t != .focus ? .fill : .none).font(.system(size: 21)).frame(height: 24)
                        Text(t.rawValue.capitalized).font(.caption2.weight(.semibold))
                    }
                    .foregroundStyle(nav.tab == t ? Ink.limeText : Ink.text)
                    .frame(maxWidth: vertical ? 84 : .infinity, minHeight: 54).contentShape(.rect)
                }
                .buttonStyle(.quiet).accessibilityAddTraits(nav.tab == t ? .isSelected : []).accessibilityIdentifier("tab-" + t.rawValue)
                .keyboardShortcut(KeyEquivalent(Character(String(i + 1))), modifiers: .command)
            }
            if vertical { Spacer() }
        }
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
        .padding(vertical ? .horizontal : .top, 6).background(Ink.ground)
        .overlay(alignment: vertical ? .trailing : .top) { Rectangle().fill(Ink.line).frame(width: vertical ? 1 : nil, height: vertical ? nil : 1) }
    }
}

struct SheetView: View {
    let sheet: Sheet
    @AppStorage(Prefs.appearance) private var appearance = "dark"
    var body: some View {
        Group {
            switch sheet {
            case .event(let i, let o): EventEditor(item: i, occurrence: o)
            case .task(let t): TaskEditor(task: t)
            case .review(let c): ReviewChanges(changes: c)
            case .addMeal(let t): AddMealView(type: t)
            case .scan(let t): ScanView(type: t)
            case .expense(let e): ExpenseEditor(expense: e)
            case .card(let c): CardEditor(card: c)
            case .account(let a): AccountFlow(start: a)
            case .cook(let r, let n): CookingView(recipe: r, servings: n)
            case .exercise: ExerciseView()
            }
        }
        .preferredColorScheme(appearance == "system" ? nil : appearance == "light" ? .light : .dark)
        .presentationBackground(Ink.ground)
        #if os(macOS)
        .frame(width: 460, height: 760)
        #endif
    }
}

#if os(iOS)
/// The design has its own back button; swiping back from the edge still has to work.
extension UINavigationController: @retroactive UIGestureRecognizerDelegate {
    override open func viewDidLoad() { super.viewDidLoad(); interactivePopGestureRecognizer?.delegate = self }
    public func gestureRecognizerShouldBegin(_ g: UIGestureRecognizer) -> Bool { viewControllers.count > 1 }
}
#endif
