import AvenureKit
import SwiftUI

struct TalkView: View { var body: some View { Text("TalkView") } }
struct SecuritySettings: View { var body: some View { Text("SecuritySettings") } }
struct DevicesView: View { var body: some View { Text("DevicesView") } }
struct TwoFactorView: View { var body: some View { Text("TwoFactorView") } }
struct DeleteAccountView: View { var body: some View { Text("DeleteAccountView") } }
struct AccountFlow: View { let start: AccountStart; var body: some View { Text("a") } }
@Observable final class Account { init(store: Store) {}; func syncSoon() {}; func sync() async {}; var signedIn: Bool { false }; func signOut() async {} }
