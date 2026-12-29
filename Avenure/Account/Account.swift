import AuthenticationServices
import AvenureKit
import CryptoKit
import Network
import SwiftUI

/// Signing in and syncing. Avenure works without either; nothing is sent until the person turns sync on.
@Observable final class Account {
    enum Sync: Equatable { case idle, running, offline, failed(String) }
    private struct Editing: Error {}

    private(set) var signedIn = false
    private(set) var me: ServerClient.Me?
    private(set) var status: ServerClient.Status?
    private(set) var state = Sync.idle
    private(set) var syncOn = Prefs.on.bool(forKey: Prefs.sync)
    private(set) var tooLarge = 0
    /// True while a newly signed-in device fetches its first copy.
    private(set) var firstLoad = false
    let client: ServerClient?
    @ObservationIgnored var editing: () -> Bool = { false }
    @ObservationIgnored var received: () -> Void = {}
    @ObservationIgnored var erased: () -> Void = {}
    @ObservationIgnored private let store: Store
    @ObservationIgnored private var waiting: Task<Void, Never>?
    @ObservationIgnored private var attempt = 0
    @ObservationIgnored private let monitor = NWPathMonitor()

    init(store: Store) {
        self.store = store
        var address = Bundle.main.object(forInfoDictionaryKey: "AvenureServer") as? String ?? ""
        let vault = ServerClient.Vault.keychain
        #if DEBUG
        let a = ProcessInfo.processInfo.arguments
        if let i = a.firstIndex(of: "-server"), a.indices.contains(i + 1) { address = a[i + 1] }
        if a.contains("-uitest"), !a.contains("-keep") { vault.forget(); Prefs.on.set(false, forKey: Prefs.sync); syncOn = false }
        #endif
        // The Keychain outlives a deleted app, the app's settings don't: a new install starts signed out.
        if !Prefs.on.bool(forKey: "installed") { vault.forget(); Prefs.on.set(true, forKey: "installed") }
        #if os(iOS)
        let device = (name: UIDevice.current.model, platform: "ios")
        #else
        let device = (name: "Mac", platform: "macos")
        #endif
        client = URL(string: address).flatMap { $0.host() == nil ? nil : ServerClient(base: $0, device: device, epoch: try? store.db.meta("epoch"), vault: vault) }
        signedIn = client?.signedIn ?? false
        monitor.pathUpdateHandler = { [weak self] p in if p.status == .satisfied { Task { @MainActor in self?.attempt = 0; self?.syncSoon() } } }
        monitor.start(queue: .global(qos: .utility))
    }

    var lastSynced: Date? { _ = state; return (try? store.db.meta("synced_at")).flatMap { $0 }.flatMap(Double.init).map(Date.init(timeIntervalSince1970:)) }
    var unsent: Int { _ = state; return (try? store.db.pendingCount()) ?? 0 }
    var summary: String {
        guard signedIn else { return "Off" }
        guard syncOn else { return "Off" }
        return switch state { case .idle: "On"; case .running: "Syncing"; case .offline: "Offline"; case .failed: "Problem" }
    }

    // MARK: Signing in and out

    func service() throws -> ServerClient {
        guard let client else { throw ServerError(status: 0, message: "Accounts aren't set up in this version of Avenure. Everything works on this device without one.") }
        return client
    }
    func loadStatus() async { status = try? await client?.status() }
    func refreshMe() async throws { me = try await service().me() }
    func entered() async throws { signedIn = true; try await refreshMe() }
    /// Data from another account is on this device.
    var holdsAnothersData: Bool {
        guard let me, let before = (try? store.db.meta("account")).flatMap({ $0 }) else { return false }
        return before != me.id.uuidString
    }
    /// Every record and every picture. The database file itself stays, empty.
    func clearDevice() throws {
        try store.db.eraseEverything(); try store.load(); erased()
        let folder = URL.applicationSupportDirectory.appending(path: "Avenure")
        for f in (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? [] where !f.lastPathComponent.hasPrefix("avenure.sqlite") { try? FileManager.default.removeItem(at: f) }
    }

    /// `ready` runs once the server agreed and before the first sync: a sheet has to close by then, because sync waits while one is open.
    func setSync(_ on: Bool, ready: () -> Void = {}) async throws {
        if on {
            try await service().switchSync(on: true)
            ready()
            Prefs.on.set(true, forKey: Prefs.sync); syncOn = true
            firstLoad = !store.profile.onboarded
            await sync()
            firstLoad = false
        } else { Prefs.on.set(false, forKey: Prefs.sync); syncOn = false; state = .idle }
    }
    func removeServerCopy() async throws { try await service().switchSync(on: false); try await setSync(false) }
    func signOut() async { await client?.signOut(); ended() }
    private func ended() { signedIn = false; me = nil; state = .idle; Prefs.on.set(false, forKey: Prefs.sync); syncOn = false }
    func deleteEverything() async throws {
        if signedIn { try await service().deleteAccount(); ended() }
        try clearDevice()
        Prefs.on.removePersistentDomain(forName: Bundle.main.bundleIdentifier!); Prefs.on.set(true, forKey: "installed")
    }

    // MARK: Sync

    func syncSoon(after seconds: Double = 2) {
        guard signedIn, syncOn else { return }
        waiting?.cancel()
        waiting = Task { try? await Task.sleep(for: .seconds(seconds)); if !Task.isCancelled { await sync() } }
    }

    func sync() async {
        guard let client, signedIn, syncOn, state != .running else { return }
        waiting?.cancel(); state = .running
        do {
            // Each step runs on the main actor together with the reload, so no edit can land between the two.
            let engine = SyncEngine(db: store.db, transport: client, commit: { [weak self] step in
                try await MainActor.run {
                    guard let self, !self.editing() else { throw Editing() }
                    let n = try step(); if n > 0 { try self.store.load() }
                    return n
                }
            })
            if me == nil { try await refreshMe() }
            let r = try await engine.run()
            try store.db.setMeta("account", me?.id.uuidString)
            tooLarge = r.tooLarge; attempt = 0; state = .idle
            if r.pulled + r.merged > 0 { received() }
            if unsent > r.tooLarge { syncSoon() }
        } catch is Editing { state = .idle; syncSoon(after: 5) }
        catch is SessionEnded { ended(); state = .failed(SessionEnded().localizedDescription) }
        catch let e as ServerError where e.syncIsOff { try? await setSync(false) }
        catch {
            state = error is URLError ? .offline : .failed(error.localizedDescription)
            syncSoon(after: Backoff.delay(attempt: attempt)); attempt += 1
        }
    }
}

extension ServerClient.Vault { fileprivate func forget() { Keychain.delete("session") } }

/// Runs one request for a screen: busy state, a readable problem, and asking for a password or code when the server wants
/// the person to confirm it's them.
@Observable final class Act {
    var busy = false
    var problem: String?
    var confirming = false
    @ObservationIgnored private var again: (() async throws -> Void)?
    func callAsFunction(_ work: @escaping () async throws -> Void) {
        guard !busy else { return }
        busy = true; problem = nil
        Task {
            defer { busy = false }
            do { try await work() }
            catch let e as ServerError where e.needsConfirmation { again = work; confirming = true }
            catch { problem = Self.text(error) }
        }
    }
    func confirmed() { confirming = false; if let w = again { again = nil; self(w) } }
    static func text(_ e: any Error) -> String? {
        if let a = e as? ASAuthorizationError, a.code == .canceled { return nil }
        if let a = e as? ASWebAuthenticationSessionError, a.code == .canceledLogin { return nil }
        if e is URLError { return "Avenure can't be reached. Check your connection and try again." }
        if e is ASAuthorizationError { return "This device couldn't complete that sign-in. Try another way." }
        return e.localizedDescription
    }
}

struct ConfirmIdentity: View {
    let done: () -> Void
    @Environment(Services.self) private var services
    @State private var act = Act()
    @State private var password = ""
    @State private var code = ""
    @State private var sent = false
    var body: some View {
        let account = services.account, byPassword = account.me?.has_password == true
        Screen("Confirm it's you", top: .backBrand) {
            if byPassword {
                Text("Enter your password to continue.").foregroundStyle(Ink.quiet)
                Field("Password", text: $password, secret: true).textContentType(.password)
            } else if sent {
                Text("Enter the 6-digit code sent to \(Address.masked(account.me?.address ?? "")).").foregroundStyle(Ink.quiet)
                CodeBoxes(code: $code)
            } else { Text("We'll send a code to \(Address.masked(account.me?.address ?? "your address")).").foregroundStyle(Ink.quiet) }
            Problem(act.problem)
        } bottom: {
            Button(byPassword || sent ? "Continue" : "Send code") {
                act {
                    let c = try account.service()
                    if byPassword { try await c.confirm(password: password); done() }
                    else if sent { do { try await c.confirm(code: code); done() } catch { code = ""; throw error } }
                    else { try await c.sendConfirmationCode(); sent = true }
                }
            }
            .buttonStyle(.main).disabled(act.busy || (byPassword ? password.isEmpty : sent && code.count < 6))
        }
    }
}
extension View {
    func confirmSheet(_ act: Act) -> some View {
        sheet(isPresented: Binding(get: { act.confirming }, set: { act.confirming = $0 })) {
            ConfirmIdentity { act.confirmed() }.presentationBackground(Ink.ground)
            #if os(macOS)
                .frame(width: 440, height: 520)
            #endif
        }
    }
}

struct Problem: View {
    let text: String?
    init(_ t: String?) { text = t }
    var body: some View { if let text { Label(text, systemImage: "exclamationmark.triangle").foregroundStyle(Ink.amber).font(.subheadline).accessibilityIdentifier("problem") } }
}

enum Address {
    static func masked(_ a: String) -> String { a.hasPrefix("+") ? "••• ••• " + a.suffix(4) : a }
    static func looksRight(_ a: String) -> Bool { a.wholeMatch(of: /[^@\s]+@[^@\s]+\.[^@\s.]{2,}/) != nil }
}

/// Six boxes over one real text field, so pasting, one-time-code suggestions and VoiceOver work.
struct CodeBoxes: View {
    @Binding var code: String
    var enabled = true
    @FocusState private var typing: Bool
    var body: some View {
        ZStack {
            TextField("6-digit code", text: Binding(get: { code }, set: { code = String($0.filter { $0.isASCII && $0.isNumber }.prefix(6)) }))
                .textFieldStyle(.plain).textContentType(.oneTimeCode).focused($typing).foregroundStyle(.clear).tint(.clear).frame(maxWidth: .infinity, minHeight: 62)
                #if os(iOS)
                .keyboardType(.numberPad)
                #endif
                .accessibilityIdentifier("code")
            HStack(spacing: 10) {
                ForEach(0..<6, id: \.self) { i in
                    Text(i < code.count ? String(Array(code)[i]) : " ").font(.title.weight(.medium)).frame(maxWidth: .infinity, minHeight: 62).background(Ink.card, in: .rect(cornerRadius: 12))
                        .overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(enabled && typing && i == code.count ? Ink.limeText : Ink.strongLine, lineWidth: enabled && typing && i == code.count ? 2 : 1.2) }
                }
            }
            .allowsHitTesting(false).accessibilityHidden(true)
        }
        .dynamicTypeSize(...DynamicTypeSize.accessibility1).disabled(!enabled).onAppear { typing = enabled }
    }
}

// MARK: - Apple, Google, passkeys

/// The three ways in that belong to the system or a browser. Each returns what the server checks.
struct Outside {
    let controller: AuthorizationController, web: WebAuthenticationSession, client: ServerClient
    private static func random() -> String { SymmetricKey(size: .bits256).withUnsafeBytes { Data($0) }.base64URL }
    private static func hex(_ s: String) -> String { SHA256.hash(data: Data(s.utf8)).map { String(format: "%02x", $0) }.joined() }

    func apple() async throws -> ServerClient.SignIn {
        let nonce = Self.random(), r = ASAuthorizationAppleIDProvider().createRequest()
        r.requestedScopes = [.email]; r.nonce = Self.hex(nonce)
        guard case .appleID(let c) = try await controller.performRequest(r), let token = c.identityToken else { throw ASAuthorizationError(.failed) }
        return try await client.provider("apple", token: String(decoding: token, as: UTF8.self), nonce: nonce)
    }

    /// Google's own page in a browser sheet, with a code that only this request can exchange (PKCE). No Google code runs in the app.
    func google(_ id: String) async throws -> ServerClient.SignIn {
        let nonce = Self.random(), verifier = Self.random(), state = Self.random()
        let scheme = id.split(separator: ".").reversed().joined(separator: "."), redirect = scheme + ":/signin"
        func form(_ v: [String: String]) -> URLComponents { var c = URLComponents(string: "https://accounts.google.com/o/oauth2/v2/auth")!; c.queryItems = v.map { URLQueryItem(name: $0, value: $1) }; return c }
        let page = form(["client_id": id, "redirect_uri": redirect, "response_type": "code", "scope": "openid email", "nonce": Self.hex(nonce), "state": state,
                         "code_challenge": Data(SHA256.hash(data: Data(verifier.utf8))).base64URL, "code_challenge_method": "S256"]).url!
        let back = try await web.authenticate(using: page, callback: .customScheme(scheme), additionalHeaderFields: [:])
        let answer = URLComponents(url: back, resolvingAgainstBaseURL: false)?.queryItems ?? []
        guard answer.first(where: { $0.name == "state" })?.value == state, let code = answer.first(where: { $0.name == "code" })?.value else { throw ServerError(status: 0, message: "Google didn't complete the sign-in. Please try again.") }
        var r = URLRequest(url: URL(string: "https://oauth2.googleapis.com/token")!)
        r.httpMethod = "POST"; r.httpBody = Data(form(["client_id": id, "redirect_uri": redirect, "grant_type": "authorization_code", "code": code, "code_verifier": verifier]).percentEncodedQuery!.utf8)
        r.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        struct Token: Decodable { var id_token: String }
        guard let t = try? JSONDecoder().decode(Token.self, from: await URLSession.shared.data(for: r).0) else { throw ServerError(status: 0, message: "Google didn't complete the sign-in. Please try again.") }
        return try await client.provider("google", token: t.id_token, nonce: nonce)
    }

    private struct Options: Decodable {
        struct O: Decodable { struct U: Decodable { var id, name: String }; struct R: Decodable { var id: String }; var challenge: String, rpId: String?, rp: R?, user: U? }
        var challenge_id: String, options: O
    }
    private func provider(_ o: Options.O) -> ASAuthorizationPlatformPublicKeyCredentialProvider { .init(relyingPartyIdentifier: o.rpId ?? o.rp?.id ?? "") }
    private func json(_ id: Data, _ response: [String: Data?]) throws -> Data {
        try JSONSerialization.data(withJSONObject: ["id": id.base64URL, "rawId": id.base64URL, "type": "public-key", "response": response.compactMapValues { $0?.base64URL }] as [String: Any])
    }
    func passkey() async throws {
        let o = try JSONDecoder().decode(Options.self, from: await client.passkeyOptions(new: false))
        let r = provider(o.options).createCredentialAssertionRequest(challenge: Data(base64URL: o.options.challenge) ?? Data())
        r.userVerificationPreference = .required
        guard case .passkeyAssertion(let c) = try await controller.performRequest(r) else { throw ASAuthorizationError(.failed) }
        try await client.passkey(o.challenge_id, credential: json(c.credentialID, ["clientDataJSON": c.rawClientDataJSON, "authenticatorData": c.rawAuthenticatorData, "signature": c.signature, "userHandle": c.userID]))
    }
    func addPasskey() async throws {
        let o = try JSONDecoder().decode(Options.self, from: await client.passkeyOptions(new: true))
        guard let user = o.options.user else { throw ASAuthorizationError(.failed) }
        let r = provider(o.options).createCredentialRegistrationRequest(challenge: Data(base64URL: o.options.challenge) ?? Data(), name: user.name, userID: Data(base64URL: user.id) ?? Data())
        r.userVerificationPreference = .required
        guard case .passkeyRegistration(let c) = try await controller.performRequest(r) else { throw ASAuthorizationError(.failed) }
        try await client.addPasskey(o.challenge_id, credential: json(c.credentialID, ["clientDataJSON": c.rawClientDataJSON, "attestationObject": c.rawAttestationObject]))
    }
}
