import AvenureKit
import SwiftUI

struct TalkView: View { var body: some View { Text("TalkView") } }
struct WalletView: View { var body: some View { Text("WalletView") } }
struct StudioView: View { var body: some View { Text("StudioView") } }
struct CardsView: View { var body: some View { Text("CardsView") } }
struct SpendingView: View { var body: some View { Text("SpendingView") } }
struct BudgetsView: View { var body: some View { Text("BudgetsView") } }
struct SettingsView: View { var body: some View { Text("SettingsView") } }
struct ReminderSettings: View { var body: some View { Text("ReminderSettings") } }
struct AccessibilitySettings: View { var body: some View { Text("AccessibilitySettings") } }
struct LanguageSettings: View { var body: some View { Text("LanguageSettings") } }
struct AppearanceSettings: View { var body: some View { Text("AppearanceSettings") } }
struct SecuritySettings: View { var body: some View { Text("SecuritySettings") } }
struct AIPrivacySettings: View { var body: some View { Text("AIPrivacySettings") } }
struct SubscriptionView: View { var body: some View { Text("SubscriptionView") } }
struct PermissionsView: View { var body: some View { Text("PermissionsView") } }
struct SupportView: View { var body: some View { Text("SupportView") } }
struct ProfileEditor: View { var body: some View { Text("ProfileEditor") } }
struct DevicesView: View { var body: some View { Text("DevicesView") } }
struct TwoFactorView: View { var body: some View { Text("TwoFactorView") } }
struct DeleteAccountView: View { var body: some View { Text("DeleteAccountView") } }
struct LegalView: View { let name: String; var body: some View { Text(name) } }
struct ExpenseEditor: View { let expense: Expense?; var body: some View { Text("e") } }
struct CardEditor: View { let card: WalletCard?; var body: some View { Text("c") } }
struct AccountFlow: View { let start: AccountStart; var body: some View { Text("a") } }
@Observable final class Account { init(store: Store) {}; func syncSoon() {}; func sync() async {} }
