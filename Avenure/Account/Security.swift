import AuthenticationServices
import AvenureKit
import CoreImage.CIFilterBuiltins
import SwiftUI

struct SecuritySettings: View {
    @Environment(Services.self) private var services
    @Environment(Store.self) private var store
    @Environment(Nav.self) private var nav
    @AppStorage(Prefs.lock) private var lock = false
    @AppStorage(Prefs.foodLookup) private var lookup = false
    @AppStorage(Prefs.weather) private var weather = false
    @State private var devices: Int?
    @State private var act = Act()
    @State private var file: DataFile?
    var body: some View {
        let account = services.account
        Screen("Security & privacy") {
            Text("Sign-in").font(.headline)
            Rows {
                if Identity.available {
                    // Turning the lock off needs the same check as opening it.
                    SwitchRow(Identity.name, icon: "faceid", on: Binding(get: { lock }, set: { on in Task { if await Identity.confirm(on ? "Lock Avenure" : "Turn off the lock") { lock = on } } }))
                } else { Row("App lock", icon: "lock.slash", detail: "Set a passcode on this device to use it.", chevron: false) }
                needsAccount(.twoFactor) { Row("Two-factor authentication", icon: "shield", value: account.me.map { $0.two_factor ? "On" : "Off" }) }
                needsAccount(.password) { Row("Password", icon: "ellipsis.rectangle", value: account.me.map { $0.has_password ? "Set" : "Not set" }) }
                needsAccount(.passkeys) { Row("Passkeys", icon: "key") }
                needsAccount(.devices) { Row("Devices", icon: "iphone", value: devices.map(String.init)) }
            }
            if !account.signedIn { Text("Two-factor authentication, passkeys and devices belong to an account. Avenure works without one.").font(.footnote).foregroundStyle(Ink.quiet) }
            Text("Your data").font(.headline)
            Rows {
                NavigationLink(value: Route.sync) { Row("Sync", icon: "arrow.triangle.2.circlepath", value: account.summary) }.buttonStyle(.quiet)
                NavigationLink(value: Route.permissions) { Row("App permissions", icon: "square.grid.2x2") }.buttonStyle(.quiet)
                NavigationLink(value: Route.privacyAI) { Row("Data sharing", icon: "cylinder.split.1x2", value: lookup || weather ? "On" : "Off") }.buttonStyle(.quiet)
                Button { act { file = try await store.export(services.account) } } label: { Row("Export my data", icon: "square.and.arrow.up") }.buttonStyle(.quiet)
                NavigationLink(value: Route.legal("Privacy Policy")) { Row("Privacy policy", icon: "doc") }.buttonStyle(.quiet)
                NavigationLink(value: Route.legal("Terms of Service")) { Row("Terms of Service", icon: "doc.text") }.buttonStyle(.quiet)
                NavigationLink(value: Route.support) { Row("Contact support", icon: "questionmark.circle") }.buttonStyle(.quiet)
            }
            Problem(act.problem)
            Text("Account").font(.headline)
            Rows { NavigationLink(value: Route.deleteAccount) { Row(account.signedIn ? "Delete account" : "Delete my data", icon: "trash", tint: Ink.redText) }.buttonStyle(.quiet) }
        }
        .exporting($file)
        .task(id: account.signedIn) { if account.signedIn { try? await account.refreshMe(); devices = try? await account.client?.devices().count } }
    }
    @ViewBuilder private func needsAccount(_ r: Route, @ViewBuilder label: () -> some View) -> some View {
        let l = label()
        Button { if services.account.signedIn { nav.go(r) } else { nav.sheet = .account(.signIn) } } label: { l }.buttonStyle(.quiet)
    }
}

extension View {
    func exporting(_ file: Binding<DataFile?>) -> some View {
        fileExporter(isPresented: Binding(get: { file.wrappedValue != nil }, set: { if !$0 { file.wrappedValue = nil } }), item: file.wrappedValue, contentTypes: [.json], defaultFilename: "Avenure data") { _ in file.wrappedValue = nil } onCancellation: { file.wrappedValue = nil }
    }
}
extension Store {
    /// What is on this device and, when signed in, what the server keeps about the account.
    func export(_ account: Account) async throws -> DataFile {
        let here = try export()
        guard account.signedIn, let there = try? await account.client?.export(), var all = try JSONSerialization.jsonObject(with: here.data) as? [String: Any],
              var server = try JSONSerialization.jsonObject(with: there) as? [String: Any] else { return here }
        server["records"] = nil                                     // the same entries again
        all["server"] = server
        return DataFile(data: try JSONSerialization.data(withJSONObject: all, options: [.prettyPrinted, .sortedKeys]))
    }
}

// MARK: - Sync

/// Entries two devices changed in the same field. The newer edit is in use; the other can be put back.
struct ConflictsView: View {
    @Environment(Store.self) private var store
    @State private var list: [Database.Conflict] = []
    var body: some View {
        Screen("Changed in two places", note: "Two devices changed the same thing. The newer edit is in use. You can keep it or go back to the other one.") {
            if let p = store.problem { Problem(p) }
            if list.isEmpty { Text("Nothing left to decide.").foregroundStyle(Ink.quiet) }
            ForEach(list) { c in
                let now = Database.Conflict.object(c.now), other = Database.Conflict.object(c.other)
                VStack(alignment: .leading, spacing: 10) {
                    Text((now["title"] ?? other["title"] ?? now["name"] ?? other["name"]) as? String ?? c.kind.replacingOccurrences(of: "_", with: " ").capitalized).font(.headline)
                    Text(c.at.relative).font(.footnote).foregroundStyle(Ink.quiet)
                    if c.now == nil || c.other == nil { Text(c.now == nil ? "Now deleted" : "The other version was deleted").foregroundStyle(Ink.quiet) }
                    else { ForEach(c.fields, id: \.self) { f in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(Self.label(f)).font(.footnote).foregroundStyle(Ink.quiet)
                            Text("Now: \(Self.show(now[f], f))"); Text("Other: \(Self.show(other[f], f))")
                        }
                        .accessibilityElement(children: .combine)
                    } }
                    HStack(spacing: 12) {
                        Button("Keep") { settle(c, false) }.buttonStyle(.main)
                        Button("Use other") { settle(c, true) }.buttonStyle(.outline)
                    }
                }
                .padding(14).frame(maxWidth: .infinity, alignment: .leading).background(Ink.card, in: .rect(cornerRadius: 14)).overlay { RoundedRectangle(cornerRadius: 14).strokeBorder(Ink.line) }
            }
        }
        .onAppear(perform: load)
    }
    private func load() { list = (try? store.db.conflicts()) ?? [] }
    private func settle(_ c: Database.Conflict, _ other: Bool) { store.settle(c, useOther: other); load() }
    /// "completedAt" is shown as "Completed at".
    static func label(_ key: String) -> String { let t = key.replacing(/([a-z])([A-Z])/) { "\($0.1) \($0.2.lowercased())" }; return t.prefix(1).uppercased() + t.dropFirst() }
    static func show(_ v: Any?, _ key: String) -> String {
        switch v {
        case nil, is NSNull: "Empty"
        case let s as String: s.isEmpty ? "Empty" : s
        case let n as NSNumber where CFGetTypeID(n) == CFBooleanGetTypeID(): n.boolValue ? "Yes" : "No"
        case let n as NSNumber where key.lowercased().contains("cents"): (n.doubleValue / 100).formatted(.number.precision(.fractionLength(2)))
        case let n as NSNumber where n.doubleValue > 1_000_000_000: Date(timeIntervalSince1970: n.doubleValue).formatted(date: .abbreviated, time: .shortened)
        case let n as NSNumber: n.doubleValue.formatted()
        case let a as [Any]: a.count == 1 ? "1 entry" : "\(a.count) entries"
        default: "Changed"
        }
    }
}

struct SyncView: View {
    @Environment(Services.self) private var services
    @Environment(Store.self) private var store
    @Environment(Nav.self) private var nav
    @State private var act = Act()
    @State private var asking = false
    var body: some View {
        let account = services.account
        if account.signedIn, account.syncOn, account.state == .offline { offline } else {
            Screen(top: .backBrand, hero: "hero-triangle") {
                Status(symbol: "arrow.triangle.2.circlepath", title: "Sync", text: text)
                if account.signedIn {
                    Rows {
                        SwitchRow("Sync this device", icon: "iphone", on: Binding(get: { account.syncOn }, set: { on in act { try await account.setSync(on) } }))
                        if account.syncOn {
                            Row("Last synced", icon: "clock", value: account.lastSynced?.relative ?? "Never", chevron: false)
                            Row("Waiting to send", icon: "tray.and.arrow.up", value: String(account.unsent), chevron: false)
                        }
                        if let n = try? store.db.conflictCount(), n > 0 { NavigationLink(value: Route.conflicts) { Row("Changed in two places", icon: "arrow.triangle.branch", detail: "See both versions", value: String(n)) }.buttonStyle(.quiet) }
                    }
                    .disabled(act.busy)
                    if account.tooLarge > 0 { Problem("\(account.tooLarge) item\(account.tooLarge == 1 ? " is" : "s are") too long to sync and only on this device. Shorten the notes.") }
                    if account.syncOn { Button("Sync now") { Task { await account.sync() } }.buttonStyle(.main).disabled(account.state == .running) }
                    Button("Remove the server's copy") { asking = true }.buttonStyle(Outline(color: Ink.redText)).disabled(act.busy)
                        .confirmationDialog("Remove the server's copy?", isPresented: $asking, titleVisibility: .visible) { Button("Remove", role: .destructive) { act { try await account.removeServerCopy() } } }
                            message: { Text("Every device keeps what it has and stops syncing. Changes that only the server has would be lost.") }
                } else { Button("Sign in to sync") { nav.sheet = .account(.signIn) }.buttonStyle(.main) }
                Problem(act.problem)
            }
        }
    }
    private var text: String {
        let a = services.account
        if case .failed(let why) = a.state { return why }
        if !a.signedIn { return "Your data is only on this device." }
        return !a.syncOn ? "Off on this device." : a.state == .running ? "Syncing…" : "Your devices are up to date."
    }
    private var offline: some View {
        let account = services.account
        let next = store.day(.now).filter { $0.end > .now }.prefix(2)
        return Screen(top: .backBrand, hero: "hero-triangle") {
            Status(symbol: "icloud.slash", title: "You're offline", text: "You can still use your saved plans.").padding(.bottom, -18)
            Text(account.lastSynced.map { "Last synced \(Calendar.current.isDateInToday($0) ? "at " + $0.time : $0.relative)" } ?? "Not synced yet").font(.subheadline).foregroundStyle(Ink.quiet).frame(maxWidth: .infinity)
            VStack(spacing: 12) { ForEach(next) { o in Button { nav.sheet = .event(store.item(o), o) } label: { Rows { Row(o.title, icon: o.category.symbol, value: o.start.time) } }.buttonStyle(.quiet) } }
        } bottom: {
            Button("Try again") { Task { await account.sync() } }.buttonStyle(.main)
            Button("View saved plans") { nav.open(.today, .schedule) }.buttonStyle(.outline)
        }
    }
}

// MARK: - Devices and activity

struct DevicesView: View {
    @Environment(Services.self) private var services
    @State private var devices: [ServerClient.Device] = []
    @State private var events: [ServerClient.Event] = []
    @State private var act = Act()
    @State private var leaving: ServerClient.Device?
    var body: some View {
        Screen("Devices", note: "Where your account is signed in.") {
            if act.busy, devices.isEmpty { ProgressView().frame(maxWidth: .infinity) }
            Rows { ForEach(devices) { d in
                Button { leaving = d } label: { Row(d.name, icon: d.platform == "macos" ? "laptopcomputer" : "iphone", detail: d.current ? "This device" : "Last used \(d.last_seen_at.relative)", value: d.current ? nil : "Sign out", chevron: false) }.buttonStyle(.quiet).disabled(d.current)
            } }
            if devices.count > 1 { Button("Sign out all other devices") { act { try await services.account.service().signOutOthers(); try await load() } }.buttonStyle(Outline(color: Ink.redText)) }
            Problem(act.problem)
            if !events.isEmpty {
                Text("Recent activity").font(.headline).padding(.top, 8)
                Rows { ForEach(Array(events.prefix(20).enumerated()), id: \.offset) { _, e in Row(Self.name(e.kind), value: e.at.relative, chevron: false) } }
                Text("If something here wasn't you, sign out the other devices and change your password.").font(.footnote).foregroundStyle(Ink.quiet)
            }
        }
        .task { act(load) }
        .confirmationDialog("Sign out \(leaving?.name ?? "")?", isPresented: Binding(get: { leaving != nil }, set: { if !$0 { leaving = nil } }), titleVisibility: .visible) {
            Button("Sign out", role: .destructive) { if let d = leaving { act { try await services.account.service().signOut(d.id); try await load() } } }
        } message: { Text("Data already on that device stays there until the app is deleted.") }
    }
    private func load() async throws { let c = try services.account.service(); devices = try await c.devices(); events = try await c.events() }
    static func name(_ kind: String) -> String {
        ["sign_in_code": "Signed in with a code", "sign_in_password": "Signed in with a password", "sign_in_two_factor": "Signed in with two-factor", "sign_in_recovery_code": "Signed in with a recovery code", "sign_in_apple": "Signed in with Apple",
         "sign_in_google": "Signed in with Google", "sign_in_passkey": "Signed in with a passkey", "sign_in_failed": "Failed sign-in", "two_factor_failed": "Wrong two-factor code", "refresh_reuse_revoked": "Copied session ended",
         "two_factor_on": "Two-factor turned on", "two_factor_off": "Two-factor turned off", "password_reset": "Password reset"][kind] ?? kind.replacingOccurrences(of: "_", with: " ").localizedCapitalized
    }
}

// MARK: - Password, passkeys, two-factor

struct PasswordView: View {
    @Environment(Services.self) private var services
    @Environment(\.dismiss) private var dismiss
    @State private var old = ""
    @State private var new = ""
    @State private var act = Act()
    var body: some View {
        let account = services.account, has = account.me?.has_password == true
        Screen(has ? "Change password" : "Add a password", note: "At least 10 characters. Your other devices will be signed out.") {
            if has { Field("Current password", text: $old, secret: true).textContentType(.password) }
            Field("New password", text: $new, secret: true).textContentType(.newPassword)
            Problem(act.problem)
        } bottom: {
            Button("Save password") { act { try await account.service().changePassword(from: has ? old : nil, to: new); try? await account.refreshMe(); dismiss() } }.buttonStyle(.main).disabled(new.count < 10 || (has && old.isEmpty) || act.busy)
        }
        .confirmSheet(act)
    }
}

struct PasskeysView: View {
    @Environment(Services.self) private var services
    @Environment(\.authorizationController) private var controller
    @Environment(\.webAuthenticationSession) private var web
    @State private var keys: [ServerClient.SavedPasskey] = []
    @State private var act = Act()
    @State private var removing: ServerClient.SavedPasskey?
    var body: some View {
        Screen("Passkeys", note: "Sign in with \(Identity.name) instead of a password. A passkey can't be guessed or typed into a fake site.") {
            if keys.isEmpty { Text("No passkeys yet.").foregroundStyle(Ink.quiet) }
            Rows { ForEach(keys) { k in Button { removing = k } label: { Row(k.name, icon: "key", detail: "Added \(k.created_at.short)", value: "Remove", chevron: false) }.buttonStyle(.quiet) } }
            Problem(act.problem)
        } bottom: {
            Button("Add a passkey") { act {
                let c = try services.account.service()
                if services.account.status == nil { await services.account.loadStatus() }
                if services.account.status?.passkey.isEmpty != false { throw ServerError(status: 0, message: "Passkeys aren't available yet.") }
                try await Outside(controller: controller, web: web, client: c).addPasskey(); try await load()
            } }.buttonStyle(.main).disabled(act.busy)
        }
        .task { act(load) }.confirmSheet(act)
        .confirmationDialog("Remove this passkey?", isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }), titleVisibility: .visible) { Button("Remove", role: .destructive) { if let k = removing { act { try await services.account.service().removePasskey(k.id); try await load() } } } }
    }
    private func load() async throws { keys = try await services.account.service().passkeys() }
}

struct TwoFactorView: View {
    private enum Ask { case off, codes }
    @Environment(Services.self) private var services
    @Environment(\.openURL) private var openURL
    @State private var setup: ServerClient.Setup?
    @State private var codes: [String] = []
    @State private var code = ""
    @State private var ask: Ask?
    @State private var act = Act()
    var body: some View {
        let account = services.account
        Screen("Two-factor authentication") {
            if !codes.isEmpty {
                Text("Save your recovery codes").font(.section)
                Text("Each code works once if you lose your authenticator app. They won't be shown again.").foregroundStyle(Ink.quiet)
                Card { VStack(alignment: .leading, spacing: 8) { ForEach(codes, id: \.self) { Text($0).font(.body.monospaced()) } }.frame(maxWidth: .infinity, alignment: .leading).textSelection(.enabled) }
                ShareLink(item: codes.joined(separator: "\n")) { Text("Save or share") }.buttonStyle(.outline)
                Button("I saved them") { codes = [] }.buttonStyle(.main)
            } else if let setup {
                Text("Scan this with an authenticator app, or open it on this device.").foregroundStyle(Ink.quiet)
                if let qr = Self.qr(setup.uri) { Image(decorative: qr, scale: 1).interpolation(.none).resizable().scaledToFit().frame(maxWidth: 210).padding(14).background(.white, in: .rect(cornerRadius: 14)).frame(maxWidth: .infinity).accessibilityElement().accessibilityLabel("Setup code picture") }
                Button("Open in an authenticator") { if let u = URL(string: setup.uri) { openURL(u) } }.buttonStyle(.outline)
                Text("Or type this key").font(.headline); Text(setup.secret).font(.body.monospaced()).textSelection(.enabled)
                enter("Turn on") { codes = try await account.service().confirmTwoFactor($0); self.setup = nil }
            } else if account.me?.two_factor == true {
                Rows { Row("Two-factor authentication", icon: "checkmark.shield", value: "On", chevron: false) }
                if let ask {
                    Text("Enter a code from your authenticator app.").foregroundStyle(Ink.quiet)
                    enter(ask == .off ? "Turn off" : "Make new codes") { c in let s = try account.service(); if ask == .off { try await s.stopTwoFactor(c) } else { codes = try await s.newRecoveryCodes(c) }; self.ask = nil }
                } else {
                    Button("New recovery codes") { ask = .codes }.buttonStyle(.outline)
                    Button("Turn off") { ask = .off }.buttonStyle(Outline(color: Ink.redText))
                }
            } else {
                Text("Signing in asks for a second code from an authenticator app, so a stolen password isn't enough.").foregroundStyle(Ink.quiet)
                Button("Set up") { act { setup = try await account.service().startTwoFactor() } }.buttonStyle(.main).disabled(act.busy)
            }
            Problem(act.problem)
        }
        .confirmSheet(act)
    }
    @ViewBuilder private func enter(_ title: String, _ work: @escaping (String) async throws -> Void) -> some View {
        CodeBoxes(code: $code)
        Button(title) { act { let c = code; code = ""; try await work(c); try? await services.account.refreshMe() } }.buttonStyle(.main).disabled(code.count < 6 || act.busy)
    }
    static func qr(_ s: String) -> CGImage? {
        let f = CIFilter.qrCodeGenerator(); f.message = Data(s.utf8)
        return f.outputImage.flatMap { CIContext().createCGImage($0, from: $0.extent) }
    }
}

// MARK: - Deleting

struct DeleteAccountView: View {
    @Environment(Services.self) private var services
    @Environment(Store.self) private var store
    @Environment(Nav.self) private var nav
    @Environment(\.dismiss) private var dismiss
    @State private var act = Act()
    @State private var file: DataFile?
    var body: some View {
        let account = services.account
        Screen(account.signedIn ? "Delete account?" : "Delete my data?", top: .backBrand, hero: "hero-triangle") {
            Text(account.signedIn ? "Your profile, plans and saved preferences will be permanently deleted." : "Your profile, plans and saved preferences will be permanently deleted from this device.").foregroundStyle(Ink.quiet)
            Button { act { file = try await store.export(account) } } label: { Rows { Row("Download my data", icon: "arrow.down.to.line") } }.buttonStyle(.quiet)
            NavigationLink(value: Route.subscription) { Rows { Row("Manage subscriptions", icon: "creditcard") } }.buttonStyle(.quiet)
            if account.signedIn { Text("Avenure on your other devices is signed out but keeps its copy until you delete the app there.").font(.footnote).foregroundStyle(Ink.quiet) }
            Problem(act.problem)
        } bottom: {
            Text("Confirm your identity to continue.").frame(maxWidth: .infinity, alignment: .leading)
            Button(account.signedIn ? "Keep my account" : "Keep my data") { dismiss() }.buttonStyle(.main)
            Button("Verify and delete") { act {
                if Identity.available, !(await Identity.confirm("Delete your Avenure data")) { throw ServerError(status: 0, message: "Nothing was deleted. Your identity wasn't confirmed.") }
                try await account.deleteEverything()
                nav.paths = [:]; nav.tab = .today; services.alerts.planSoon()
            } }.buttonStyle(Outline(color: Ink.redText)).disabled(act.busy)
        }
        .exporting($file).confirmSheet(act)
    }
}
