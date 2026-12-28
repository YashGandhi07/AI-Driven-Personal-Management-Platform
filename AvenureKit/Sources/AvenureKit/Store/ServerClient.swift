import Foundation

public struct ServerError: LocalizedError, Equatable {
    public var status: Int, message: String
    public init(status: Int, message: String) { self.status = status; self.message = message }
    public var errorDescription: String? { message }
    /// The change needs a recent password or code.
    public var needsConfirmation: Bool { status == 403 && message == "confirm_identity" }
    public var syncIsOff: Bool { status == 403 && message == "sync_off" }
}
public struct SessionEnded: LocalizedError { public init() {}; public var errorDescription: String? { "Your session has ended. Please sign in again." } }

/// The account server. The refresh token lives in the Keychain, the access token (15 minutes) only in memory.
public actor ServerClient: SyncTransport {
    public struct Status: Decodable, Equatable, Sendable { public var registration, email, phone: Bool; public var apple, google, passkey: String }
    public struct Me: Decodable, Equatable, Sendable {
        public var id: UUID, address: String?, has_password, apple, google, two_factor, confirmed_recently: Bool
    }
    public struct Device: Decodable, Equatable, Identifiable, Sendable { public var id: UUID, name, platform: String, last_seen_at: Date, current: Bool }
    public struct Event: Decodable, Equatable, Sendable { public var kind: String, at: Date }
    public struct SavedPasskey: Decodable, Equatable, Identifiable, Sendable { public var id, name: String, created_at: Date }
    public struct Setup: Decodable, Sendable { public var secret, uri: String }
    public enum SignIn: Equatable, Sendable { case done, needsSecondCode(ticket: String) }
    /// Where the refresh token is kept.
    public struct Vault: Sendable {
        let read: @Sendable () -> Data?, write: @Sendable (Data) -> Bool, delete: @Sendable () -> Void
        public init(read: @escaping @Sendable () -> Data?, write: @escaping @Sendable (Data) -> Bool, delete: @escaping @Sendable () -> Void) { self.read = read; self.write = write; self.delete = delete }
        public static let keychain = Vault(read: { Keychain.read("session") }, write: { Keychain.write("session", $0) }, delete: { Keychain.delete("session") })
    }
    public typealias Send = @Sendable (URLRequest) async throws -> (Data, URLResponse)
    private struct Tokens: Codable { var refresh: String; var next: String? }

    private let base: URL, device: [String: String], vault: Vault, send: Send
    private var access: String?
    private var refreshing: Task<Void, any Error>?
    private var epoch: String?

    public init(base: URL, device: (name: String, platform: String), epoch: String? = nil, vault: Vault = .keychain, send: Send? = nil) {
        self.base = base; self.device = ["name": device.name, "platform": device.platform]; self.epoch = epoch; self.vault = vault
        let c = URLSessionConfiguration.ephemeral
        c.timeoutIntervalForRequest = 20; c.httpCookieStorage = nil; c.urlCache = nil
        let session = URLSession(configuration: c)
        self.send = send ?? { try await session.data(for: $0) }
    }

    public nonisolated var signedIn: Bool { vault.read() != nil }

    // MARK: Signing in

    public func status() async throws -> Status { try await open("GET", "/v1/status") }
    public func start(_ address: String) async throws { try await plain("/v1/auth/start", ["address": address]) }
    public func forgot(_ address: String) async throws { try await plain("/v1/auth/forgot", ["address": address]) }
    public func reset(_ address: String, code: String, password: String) async throws { try await plain("/v1/auth/reset-password", ["address": address, "code": code, "new_password": password]) }
    public func verify(_ address: String, code: String) async throws -> SignIn { try await enter("/v1/auth/verify", ["address": address, "code": code]) }
    public func login(_ address: String, password: String) async throws -> SignIn { try await enter("/v1/auth/login", ["address": address, "password": password]) }
    public func secondCode(_ ticket: String, code: String) async throws { _ = try await enter("/v1/auth/mfa", ["mfa_token": ticket, "code": code]) }
    public func provider(_ name: String, token: String, nonce: String) async throws -> SignIn { try await enter("/v1/auth/" + name, ["identity_token": token, "nonce": nonce]) }
    /// The options are WebAuthn's own JSON, handed to the system as they are.
    public func passkeyOptions(new: Bool) async throws -> Data { try await request("POST", new ? "/v1/me/passkeys/options" : "/v1/auth/passkey/options", signed: new) }
    public func passkey(_ challenge: String, credential: Data) async throws { _ = try await enter("/v1/auth/passkey", passkeyBody(challenge, credential)) }
    public func addPasskey(_ challenge: String, credential: Data) async throws { _ = try await request("POST", "/v1/me/passkeys", passkeyBody(challenge, credential).merging(["device": device]) { a, _ in a }) }

    // MARK: Account

    public func me() async throws -> Me { try await get("/v1/me") }
    public func devices() async throws -> [Device] { try await get("/v1/me/devices") }
    public func events() async throws -> [Event] { try await get("/v1/me/events") }
    public func passkeys() async throws -> [SavedPasskey] { try await get("/v1/me/passkeys") }
    public func removePasskey(_ id: String) async throws { _ = try await request("DELETE", "/v1/me/passkeys/" + id) }
    public func signOut(_ id: UUID) async throws { _ = try await request("DELETE", "/v1/me/devices/" + id.uuidString) }
    public func signOutOthers() async throws { _ = try await request("POST", "/v1/me/devices/sign-out-others") }
    public func sendConfirmationCode() async throws { _ = try await request("POST", "/v1/me/confirm/code") }
    public func confirm(password: String) async throws { _ = try await request("POST", "/v1/me/confirm", ["confirm": "", "password": password]) }
    public func confirm(code: String) async throws { _ = try await request("POST", "/v1/me/confirm", ["confirm": code]) }
    public func changePassword(from old: String?, to new: String) async throws {
        _ = try await request("POST", "/v1/me/password", old.map { ["current_password": $0, "new_password": new] } ?? ["new_password": new])
    }
    public func startTwoFactor() async throws -> Setup { try decode(try await request("POST", "/v1/me/two-factor/setup")) }
    public func confirmTwoFactor(_ code: String) async throws -> [String] { try await codes("confirm", code) }
    public func newRecoveryCodes(_ code: String) async throws -> [String] { try await codes("recovery-codes", code) }
    public func stopTwoFactor(_ code: String) async throws { _ = try await request("POST", "/v1/me/two-factor/disable", ["code": code]) }
    public func deleteAccount() async throws { _ = try await request("DELETE", "/v1/me", ["confirm": "DELETE"]); forget() }
    public func export() async throws -> Data { try await request("GET", "/v1/me/export") }
    /// Signs out here at once. The server is told if it can be reached.
    public func signOut() async { _ = try? await request("POST", "/v1/auth/logout"); forget() }
    private func forget() { access = nil; epoch = nil; vault.delete() }

    private func codes(_ path: String, _ code: String) async throws -> [String] {
        struct A: Decodable { var recovery_codes: [String] }
        return try (decode(try await request("POST", "/v1/me/two-factor/" + path, ["code": code])) as A).recovery_codes
    }

    // MARK: Sync

    public func switchSync(on: Bool) async throws { _ = try await request("PUT", "/v1/sync", ["on": on]) }
    public func push(_ changes: [Push]) async throws -> [PushResult] {
        struct Body: Encodable { var epoch: String?, changes: [Push] }
        struct A: Decodable { var results: [PushResult] }
        return try (decode(try await request("POST", "/v1/sync/push", data: JSONEncoder().encode(Body(epoch: epoch, changes: changes)))) as A).results
    }
    public func pull(since cursor: Int) async throws -> PullPage { try await get("/v1/sync/pull?since=\(cursor)" + (epoch.map { "&epoch=" + $0 } ?? "")) }

    // MARK: Requests

    private func plain(_ path: String, _ body: [String: any Sendable]) async throws { _ = try await request("POST", path, body, signed: false) }
    private func open<T: Decodable>(_ method: String, _ path: String) async throws -> T { try decode(try await request(method, path, signed: false)) }
    private func get<T: Decodable>(_ path: String) async throws -> T { try decode(try await request("GET", path)) }
    private func passkeyBody(_ challenge: String, _ credential: Data) throws -> [String: any Sendable] {
        ["challenge_id": challenge, "credential": try JSONSerialization.jsonObject(with: credential) as? [String: any Sendable] ?? [:]]
    }

    private func enter(_ path: String, _ body: [String: any Sendable]) async throws -> SignIn {
        struct A: Decodable { var access_token, refresh_token, mfa_token: String? }
        let a: A = try decode(try await request("POST", path, body.merging(["device": device]) { x, _ in x }, signed: false))
        if let ticket = a.mfa_token { return .needsSecondCode(ticket: ticket) }
        guard let t = a.access_token, let r = a.refresh_token else { throw ServerError(status: 0, message: "The server's answer wasn't understood.") }
        guard vault.write(try JSONEncoder().encode(Tokens(refresh: r))) else { throw ServerError(status: 0, message: "This device couldn't store your sign-in securely.") }
        access = t
        return .done
    }

    private func request(_ method: String, _ path: String, _ body: [String: any Sendable]? = nil, data: Data? = nil, signed: Bool = true) async throws -> Data {
        var r = URLRequest(url: URL(string: path, relativeTo: base)!)
        r.httpMethod = method
        r.httpBody = try data ?? body.map { try JSONSerialization.data(withJSONObject: $0) }
        if r.httpBody != nil { r.setValue("application/json", forHTTPHeaderField: "Content-Type") }
        guard signed else { return try await answer(r) }
        if access == nil { try await refresh() }
        r.setValue("Bearer " + (access ?? ""), forHTTPHeaderField: "Authorization")
        do { return try await answer(r) }
        catch let e as ServerError where e.status == 401 {
            // Expired: once with a new token. Another request may already have fetched it.
            if r.value(forHTTPHeaderField: "Authorization") == "Bearer " + (access ?? "") { access = nil; try await refresh() }
            r.setValue("Bearer " + (access ?? ""), forHTTPHeaderField: "Authorization")
            do { return try await answer(r) } catch let e as ServerError where e.status == 401 { forget(); throw SessionEnded() }
        }
    }

    private func answer(_ r: URLRequest) async throws -> Data {
        let (data, response) = try await send(r)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        if (200..<300).contains(status) { return data }
        let detail = ((try? JSONSerialization.jsonObject(with: data)) as? [String: Any])?["detail"]
        if let d = detail as? [String: String], d["reason"] == "sync_reset", let e = d["epoch"] { epoch = e; throw SyncReset(epoch: e) }
        // A list means a field was refused; its text is written for people.
        let field = ((detail as? [[String: Any]])?.first?["msg"] as? String)?.replacingOccurrences(of: "Value error, ", with: "")
        throw ServerError(status: status, message: detail as? String ?? field ?? "The server answered with an error (\(status)). Please try again.")
    }

    /// The next token is chosen and saved before asking. If the answer is lost, the same request can be repeated safely.
    private func refresh() async throws {
        if let refreshing { return try await refreshing.value }
        let t = Task { try await fetchToken() }
        refreshing = t; defer { refreshing = nil }
        try await t.value
    }
    private func fetchToken() async throws {
        guard let d = vault.read(), var saved = try? JSONDecoder().decode(Tokens.self, from: d) else { throw SessionEnded() }
        if saved.next == nil {
            var g = SystemRandomNumberGenerator()
            saved.next = Data((0..<32).map { _ in UInt8.random(in: 0...255, using: &g) }).base64URL
            guard vault.write(try JSONEncoder().encode(saved)) else { throw ServerError(status: 0, message: "The Keychain isn't available.") }
        }
        var r = URLRequest(url: URL(string: "/v1/auth/refresh", relativeTo: base)!)
        r.httpMethod = "POST"; r.setValue("application/json", forHTTPHeaderField: "Content-Type")
        r.httpBody = try JSONEncoder().encode(["refresh_token": saved.refresh, "next_token": saved.next!])
        struct A: Decodable { var access_token: String }
        do {
            let a: A = try decode(try await answer(r))
            // If this write fails the old pair stays, and repeating it is answered the same way.
            _ = vault.write(try JSONEncoder().encode(Tokens(refresh: saved.next!)))
            access = a.access_token
        } catch let e as ServerError where e.status == 401 { forget(); throw SessionEnded() }
    }

    private func decode<T: Decodable>(_ d: Data) throws -> T {
        let j = JSONDecoder()
        j.dateDecodingStrategy = .custom { d in
            // Whole seconds are enough, and Foundation doesn't read every number of fraction digits.
            let s = try d.singleValueContainer().decode(String.self).replacing(/\.\d+/, with: "").replacingOccurrences(of: "+00:00", with: "Z")
            guard let date = try? Date(s, strategy: .iso8601) else { throw ServerError(status: 0, message: "The server's answer wasn't understood.") }
            return date
        }
        do { return try j.decode(T.self, from: d) } catch { throw ServerError(status: 0, message: "The server's answer wasn't understood.") }
    }
}

extension Data {
    public var base64URL: String { base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "") }
    public init?(base64URL s: String) {
        let t = s.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        self.init(base64Encoded: t + String(repeating: "=", count: (4 - t.count % 4) % 4))
    }
}
