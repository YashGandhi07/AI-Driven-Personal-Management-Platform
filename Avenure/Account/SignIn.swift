import AuthenticationServices
import AvenureKit
import SwiftUI

/// Creating an account, signing in and getting back in. One sheet with its own short path of screens.
struct AccountFlow: View {
    enum Step: Hashable { case contact(phone: Bool), code(String), second(String), recover, resetAddress, resetCode(String), newPassword(String, String), sync }
    let start: AccountStart
    @Environment(Services.self) private var services
    @Environment(\.dismiss) private var dismiss
    @Environment(\.authorizationController) private var controller
    @Environment(\.webAuthenticationSession) private var web
    @State private var path: [Step] = []
    @State private var creating = false
    @State private var act = Act()
    private var account: Account { services.account }

    var body: some View {
        NavigationStack(path: $path) {
            Group { if creating { create } else { signIn } }
                .navigationDestination(for: Step.self) { step in
                    switch step {
                    case .contact(let phone): Contact(phone: phone, path: $path)
                    case .code(let a): EnterCode(address: a, path: $path, entered: entered)
                    case .second(let t): SecondCode(ticket: t) { path = [.sync] }
                    case .recover: Recover(path: $path, passkey: passkey)
                    case .resetAddress: ResetAddress(path: $path)
                    case .resetCode(let a): EnterCode(address: a, path: $path, reset: true, entered: entered)
                    case .newPassword(let a, let c): NewPassword(address: a, code: c, path: $path) { creating = false; path = [] }
                    case .sync: SyncChoice { services.nav?.sheet = nil }
                    }
                }
        }
        .onAppear { creating = start == .create }
        .task { await account.loadStatus() }
        .interactiveDismissDisabled(path.last == .sync)
    }

    private func entered(_ r: ServerClient.SignIn) async throws {
        switch r {
        case .needsSecondCode(let ticket): path.append(.second(ticket))
        case .done: try await account.entered(); path = [.sync]
        }
    }
    private func outside() throws -> Outside { Outside(controller: controller, web: web, client: try account.service()) }
    private func ready(_ name: String, _ value: String?) async throws -> String {
        _ = try account.service()
        if account.status == nil { await account.loadStatus() }
        guard let s = account.status else { throw URLError(.notConnectedToInternet) }
        let v = switch name { case "Apple": s.apple; case "Google": s.google; default: s.passkey }
        if v.isEmpty { throw ServerError(status: 0, message: name == "Passkeys" ? "Passkeys aren't available yet. Use your email instead." : "Continuing with \(name) isn't available yet. Use your email instead.") }
        return v
    }
    private func passkey() { act { _ = try await ready("Passkeys", nil); try await outside().passkey(); try await entered(.done) } }

    private var close: some View { IconButton(symbol: "xmark", label: "Close") { dismiss() } }

    private var create: some View {
        Screen(top: .brand, hero: "hero-triangle") {
            VStack(spacing: 14) {
                Text("Create your account").font(.screen).multilineTextAlignment(.center).accessibilityAddTraits(.isHeader).padding(.top, 28).padding(.bottom, 8)
                Button { act { _ = try await ready("Apple", nil); try await entered(outside().apple()) } } label: { HStack(spacing: 14) { Image(systemName: "apple.logo").font(.title2); Text("Continue with Apple") } }.buttonStyle(.main)
                Button { act { let id = try await ready("Google", nil); try await entered(outside().google(id)) } } label: { HStack(spacing: 14) { GoogleMark().frame(width: 24, height: 24); Text("Continue with Google") } }.buttonStyle(.main)
                HStack(spacing: 16) { Rectangle().fill(Ink.strongLine).frame(height: 1); Text("or"); Rectangle().fill(Ink.strongLine).frame(height: 1) }.padding(.vertical, 6).accessibilityHidden(true)
                HStack(spacing: 14) {
                    Button { path.append(.contact(phone: false)) } label: { Label("Email", systemImage: "envelope") }.buttonStyle(Outline(filled: true))
                    Button { path.append(.contact(phone: true)) } label: { Label("Phone", systemImage: "phone") }.buttonStyle(Outline(filled: true))
                }
                Problem(act.problem)
                HStack(spacing: 8) { Text("Already a member?"); LinkButton("Sign in") { creating = false; act.problem = nil } }.padding(.top, 10)
                VStack(spacing: 0) {
                    Text("By continuing, you agree to our")
                    HStack(spacing: 6) { LegalLink("Terms of Service"); Text("and"); LegalLink("Privacy Policy") }
                }
                .font(.subheadline)
            }
            .frame(maxWidth: .infinity).disabled(act.busy)
        } trailing: { close }
    }

    @State private var email = ""
    @State private var password = ""
    private var signIn: some View {
        Screen(top: .brand, hero: "hero-triangle") {
            VStack(alignment: .leading, spacing: 16) {
                Text("Welcome back").font(.screen).accessibilityAddTraits(.isHeader).padding(.top, 28).padding(.bottom, 8)
                Field("Email", text: $email).textContentType(.username).autocorrectionDisabled().modifier(EmailKeyboard())
                Field("Password", text: $password, secret: true).textContentType(.password)
                HStack { Spacer(); LinkButton("Forgot password?") { path.append(.recover) } }
                Button("Sign in") { act { do { try await entered(account.service().login(email.trimmingCharacters(in: .whitespaces), password: password)); password = "" } catch { throw error } } }
                    .buttonStyle(.main).disabled(email.isEmpty || password.isEmpty)
                Button { passkey() } label: { Label("Use a passkey", systemImage: "key") }.buttonStyle(Outline(filled: true))
                Problem(act.problem)
                LinkButton("Other sign-in options") { creating = true; act.problem = nil }.frame(maxWidth: .infinity)
            }
            .disabled(act.busy)
        } trailing: { close }
    }
}

struct EmailKeyboard: ViewModifier {
    func body(content: Content) -> some View {
        #if os(iOS)
        content.keyboardType(.emailAddress).textInputAutocapitalization(.never)
        #else
        content
        #endif
    }
}

/// Google asks for its own four-colour letter on this button.
struct GoogleMark: View {
    var body: some View {
        Canvas { c, s in
            let w = s.width * 0.2, r = (s.width - w) / 2, m = CGPoint(x: s.width / 2, y: s.height / 2)
            for (from, to, color) in [(-45.0, -165.0, Color(red: 0.92, green: 0.26, blue: 0.21)), (-165, -215, Color(red: 0.98, green: 0.74, blue: 0.02)), (-215, -315, Color(red: 0.2, green: 0.66, blue: 0.33)), (-315, -360, Color(red: 0.26, green: 0.52, blue: 0.96))] {
                c.stroke(Path { $0.addArc(center: m, radius: r, startAngle: .degrees(from), endAngle: .degrees(to), clockwise: true) }, with: .color(color), lineWidth: w)
            }
            c.fill(Path(CGRect(x: m.x, y: m.y - w / 2, width: r + w / 2, height: w)), with: .color(Color(red: 0.26, green: 0.52, blue: 0.96)))
        }
        .accessibilityHidden(true)
    }
}

struct LegalLink: View {
    let name: String
    init(_ n: String) { name = n }
    @State private var shown = false
    var body: some View { LinkButton(name) { shown = true }.sheet(isPresented: $shown) { LegalView(name: name).presentationBackground(Ink.ground) } }
}

private struct Contact: View {
    @State var phone: Bool
    @Binding var path: [AccountFlow.Step]
    @Environment(Services.self) private var services
    @State private var email = ""
    @State private var number = ""
    @State private var country = Country.here
    @State private var act = Act()
    private var address: String { phone ? "+" + country.code + number.filter(\.isNumber) : email.trimmingCharacters(in: .whitespaces).lowercased() }
    private var ready: Bool { phone ? number.filter(\.isNumber).count >= 6 : Address.looksRight(address) }
    var body: some View {
        Screen("Email or phone", top: .backBrand, hero: "hero-triangle") {
            Segments(options: [(false, "Email"), (true, "Phone")], choice: $phone, lime: false)
            Text(phone ? "Phone number" : "Email address").font(.row)
            if phone {
                HStack(spacing: 12) {
                    Menu { Picker("Country", selection: $country) { ForEach(Country.all) { Text("\($0.flag) \($0.name) +\($0.code)").tag($0) } } } label: { HStack(spacing: 6) { Text(country.flag); Text("+" + country.code); Image(systemName: "chevron.down").font(.footnote) }.frame(minHeight: 44).contentShape(.rect) }
                        .menuStyle(.button).buttonStyle(.quiet).accessibilityLabel("Country code, \(country.name)").fixedSize()
                    Rectangle().fill(Ink.strongLine).frame(width: 1, height: 30)
                    TextField("Phone number", text: $number).textFieldStyle(.plain).textContentType(.telephoneNumber)
                        #if os(iOS)
                        .keyboardType(.phonePad)
                        #endif
                }
                .padding(.horizontal, 16).frame(minHeight: 54).background(Ink.card, in: .rect(cornerRadius: 14)).overlay { RoundedRectangle(cornerRadius: 14).strokeBorder(Ink.strongLine) }
            } else { Field("Email", text: $email).textContentType(.emailAddress).autocorrectionDisabled().modifier(EmailKeyboard()) }
            Text(phone ? "We'll text you a verification code." : "We'll email you a verification code.")
            Button("Send code") {
                act {
                    let c = try services.account.service()
                    if phone, services.account.status?.phone == false { throw ServerError(status: 0, message: "Text messages aren't available yet. Use your email instead.") }
                    try await c.start(address); path.append(.code(address))
                }
            }
            .buttonStyle(.main).disabled(!ready || act.busy)
            Problem(act.problem)
            Button { path.removeLast() } label: { Text("Use another method").frame(maxWidth: .infinity, minHeight: 44).contentShape(.rect) }.buttonStyle(.quiet)
        }
    }
}

struct Country: Identifiable, Hashable {
    let region: String, code: String
    var id: String { region }
    var name: String { Locale.current.localizedString(forRegionCode: region) ?? region }
    var flag: String { String(String.UnicodeScalarView(region.unicodeScalars.compactMap { UnicodeScalar($0.value + 127_397) })) }
    // shortcut: 40 countries; add more when someone needs one. Email works everywhere.
    static let all: [Country] = ["CA:1", "US:1", "GB:44", "AU:61", "NZ:64", "IE:353", "IN:91", "PK:92", "BD:880", "LK:94", "AE:971", "SA:966", "IL:972", "TR:90", "ZA:27", "NG:234", "KE:254", "GH:233", "EG:20", "FR:33", "DE:49", "ES:34", "IT:39", "PT:351", "NL:31",
        "BE:32", "CH:41", "AT:43", "SE:46", "NO:47", "DK:45", "FI:358", "PL:48", "MX:52", "BR:55", "AR:54", "JP:81", "KR:82", "SG:65", "PH:63"].map { let p = $0.split(separator: ":"); return Country(region: String(p[0]), code: String(p[1])) }.sorted { $0.name < $1.name }
    static var here: Country { let r = Locale.current.region?.identifier; return all.first { $0.region == r } ?? all.first { $0.region == "CA" }! }
}

private struct EnterCode: View {
    let address: String
    @Binding var path: [AccountFlow.Step]
    var reset = false
    let entered: (ServerClient.SignIn) async throws -> Void
    @Environment(Services.self) private var services
    @State private var code = ""
    @State private var act = Act()
    @State private var sent = Date.now
    @State private var wrong = 0
    // The server's limits: a code lives ten minutes and five guesses.
    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { t in
            if t.date.timeIntervalSince(sent) > 600 || wrong >= 5 { expired } else { entry(t.date) }
        }
    }
    private func send() { act { let c = try services.account.service(); if reset { try await c.forgot(address) } else { try await c.start(address) }; sent = .now; wrong = 0; code = "" } }

    private func entry(_ now: Date) -> some View {
        Screen(address.contains("@") ? "Check your email" : "Check your messages", top: .backBrand, hero: "hero-triangle") {
            VStack(alignment: .leading, spacing: 2) { Text("Enter the 6-digit code sent to"); HStack(spacing: 12) { Text(Address.masked(address)).lineLimit(1).truncationMode(.middle); LinkButton("Edit") { path.removeLast() } } }
            CodeBoxes(code: $code)
            let left = Int((30 - now.timeIntervalSince(sent)).rounded(.up))
            if left > 0 { Text("Resend in 0:\(String(format: "%02d", left))").monospacedDigit().frame(minHeight: 44) } else { LinkButton("Resend code") { send() } }
            Button(reset ? "Continue" : "Verify") {
                act {
                    if reset { path.append(.newPassword(address, code)); return }
                    do { try await entered(services.account.service().verify(address, code: code)) }
                    catch let e as ServerError where e.status == 400 { wrong += 1; code = ""; throw e }
                }
            }
            .buttonStyle(.main).disabled(code.count < 6 || act.busy)
            Problem(act.problem)
        }
    }
    private var expired: some View {
        Screen(top: .backBrand, hero: "hero-triangle") {
            Status(symbol: "lock.badge.clock", title: "Code expired", text: "Request a new code for \(Address.masked(address)).")
            CodeBoxes(code: .constant(""), enabled: false)
            Problem(act.problem)
        } bottom: {
            Button("Send new code") { send() }.buttonStyle(.main).disabled(act.busy)
            Button(address.contains("@") ? "Change email" : "Change number") { path.removeLast() }.buttonStyle(.outline)
        }
    }
}

private struct SecondCode: View {
    let ticket: String
    let done: () -> Void
    @Environment(Services.self) private var services
    @State private var code = ""
    @State private var recovery = false
    @State private var act = Act()
    var body: some View {
        Screen(recovery ? "Recovery code" : "Two-factor code", top: .backBrand, hero: "hero-triangle") {
            Text(recovery ? "Enter one of the recovery codes you saved. Each works once." : "Enter the 6-digit code from your authenticator app.")
            if recovery { Field("Recovery code", text: $code).autocorrectionDisabled() } else { CodeBoxes(code: $code) }
            Button("Verify") { act { let c = try services.account.service(); do { try await c.secondCode(ticket, code: code) } catch { code = ""; throw error }; try await services.account.entered(); done() } }
                .buttonStyle(.main).disabled(code.count < 6 || act.busy)
            Problem(act.problem)
            LinkButton(recovery ? "Use the authenticator app" : "Use a recovery code") { recovery.toggle(); code = "" }
        }
    }
}

private struct Recover: View {
    @Binding var path: [AccountFlow.Step]
    let passkey: () -> Void
    @State private var explain = false
    @State private var support = false
    var body: some View {
        Screen(top: .backBrand, hero: "hero-triangle") {
            Status(symbol: "lock.shield", title: "Recover account", text: "Choose how to verify your identity.")
            VStack(spacing: 12) {
                Button { path.removeLast(); passkey() } label: { Rows { Row("Passkey", icon: "person") } }
                Button { path.append(.resetAddress) } label: { Rows { Row("Email code", icon: "envelope") } }
                Button { explain.toggle() } label: { Rows { Row("Recovery code", icon: "key") } }
            }
            .buttonStyle(.quiet)
            if explain {
                Text("Recovery codes replace your authenticator app, not your password. Sign in with your password or an email code, then choose \"Use a recovery code\".").foregroundStyle(Ink.quiet)
                Button("Sign in with an email code") { path.append(.contact(phone: false)) }.buttonStyle(.outline)
            }
            LinkButton("Contact support") { support = true }.frame(maxWidth: .infinity).padding(.top, 20)
        }
        .sheet(isPresented: $support) { SupportView(links: false).presentationBackground(Ink.ground) }
    }
}

private struct ResetAddress: View {
    @Binding var path: [AccountFlow.Step]
    @Environment(Services.self) private var services
    @State private var email = ""
    @State private var act = Act()
    var body: some View {
        Screen("Reset your password", top: .backBrand, hero: "hero-triangle") {
            Text("If the address has an account, we'll send it a code.").foregroundStyle(Ink.quiet)
            Field("Email", text: $email).textContentType(.username).autocorrectionDisabled().modifier(EmailKeyboard())
            Button("Send code") { act { let a = email.trimmingCharacters(in: .whitespaces).lowercased(); try await services.account.service().forgot(a); path.append(.resetCode(a)) } }
                .buttonStyle(.main).disabled(!Address.looksRight(email.trimmingCharacters(in: .whitespaces)) || act.busy)
            Problem(act.problem)
        }
    }
}

private struct NewPassword: View {
    let address: String; let code: String
    @Binding var path: [AccountFlow.Step]
    let done: () -> Void
    @Environment(Services.self) private var services
    @State private var password = ""
    @State private var act = Act()
    var body: some View {
        Screen("New password", top: .backBrand, hero: "hero-triangle") {
            Text("At least 10 characters. You'll be signed out on every device.").foregroundStyle(Ink.quiet)
            Field("New password", text: $password, secret: true).textContentType(.newPassword)
            Button("Change password") { act { try await services.account.service().reset(address, code: code, password: password); done() } }.buttonStyle(.main).disabled(password.count < 10 || act.busy)
            Problem(act.problem)
        }
    }
}

/// Asked after every sign-in: signing in alone sends nothing.
private struct SyncChoice: View {
    let done: () -> Void
    @Environment(Services.self) private var services
    @State private var act = Act()
    @State private var asking = false
    var body: some View {
        let account = services.account
        Screen(top: .brand, hero: "hero-triangle") {
            Status(symbol: "arrow.triangle.2.circlepath", title: "Sync your plans?", text: "Keep your plans, tasks, workouts, meals, spending and profile the same on your devices. A copy is stored encrypted on the Avenure server, which holds the key.")
            Text("Chats, photos, Apple Health and Apple Calendar data are never sent.").foregroundStyle(Ink.quiet).multilineTextAlignment(.center).frame(maxWidth: .infinity)
            if account.holdsAnothersData { Text("This device holds plans from another account. Choose whether to add them to this one.").foregroundStyle(Ink.amber) }
            Problem(act.problem)
        } bottom: {
            Group {
                if account.holdsAnothersData {
                    Button("Add them to this account") { act { try await account.setSync(true, ready: done) } }.buttonStyle(.main)
                    Button("Remove them from this device") { asking = true }.buttonStyle(Outline(color: Ink.redText))
                        .confirmationDialog("Remove the other account's data?", isPresented: $asking, titleVisibility: .visible) {
                            Button("Remove and sync", role: .destructive) { act { try account.clearDevice(); try await account.setSync(true, ready: done) } }
                        } message: { Text(account.unsent > 0 ? "\(account.unsent) changes were never sent to that account and will be lost." : "It stays in the other account.") }
                } else { Button("Turn on sync") { act { try await account.setSync(true, ready: done) } }.buttonStyle(.main) }
                Button("Not now") { done() }.buttonStyle(.outline)
            }
            .disabled(act.busy)
        }
        .navigationBarBackButtonHidden()
    }
}

struct LoadingDay: View {
    @State private var dim = false
    @Environment(\.still) private var still
    var body: some View {
        Screen(top: .brand) {
            VStack(spacing: 14) { ProgressView().controlSize(.extraLarge).tint(Ink.text).frame(height: 110); Text("Your day").font(.screen); Text("Loading your plan…").foregroundStyle(Ink.quiet) }.frame(maxWidth: .infinity).padding(.vertical, 24)
                .accessibilityElement(children: .combine)
            ForEach(0..<3, id: \.self) { _ in
                HStack(spacing: 16) {
                    RoundedRectangle(cornerRadius: 9).fill(Ink.raised).frame(width: 54, height: 54)
                    VStack(alignment: .leading, spacing: 12) { Capsule().fill(Ink.raised).frame(maxWidth: 250).frame(height: 16); Capsule().fill(Ink.raised).frame(maxWidth: 160).frame(height: 12) }
                    Spacer(minLength: 0)
                }
                .padding(18).background(Ink.card, in: .rect(cornerRadius: 14)).overlay { RoundedRectangle(cornerRadius: 14).strokeBorder(Ink.line) }
            }
            .opacity(dim ? 0.55 : 1).accessibilityHidden(true)
        }
        .onAppear { if !still { withAnimation(.easeInOut(duration: 0.9).repeatForever()) { dim = true } } }
    }
}
