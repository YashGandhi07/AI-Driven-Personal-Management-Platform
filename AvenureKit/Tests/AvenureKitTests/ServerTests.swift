import Foundation
import Synchronization
import Testing
@testable import AvenureKit

final class MemoryVault: Sendable {
    let held = Mutex<Data?>(nil)
    var vault: ServerClient.Vault { .init(read: { self.held.withLock { $0 } }, write: { d in self.held.withLock { $0 = d }; return true }, delete: { self.held.withLock { $0 = nil } }) }
    func put(_ refresh: String) { held.withLock { $0 = Data(#"{"refresh":"\#(refresh)"}"#.utf8) } }
}

/// Plays the token part of the server and can lose an answer after acting on it.
actor TokenServer {
    var refresh = "first", previous: String?, access = "", served = 0, refreshes = 0, loseAnswers = 0
    func lose(_ n: Int) { loseAnswers = n }
    func expire() { access = "gone" }
    func revoke() { refresh = "revoked"; previous = nil; access = "gone" }
    func handle(_ r: URLRequest) throws -> (Data, URLResponse) {
        func reply(_ status: Int, _ body: String) -> (Data, URLResponse) { (Data(body.utf8), HTTPURLResponse(url: r.url!, statusCode: status, httpVersion: nil, headerFields: nil)!) }
        if r.url!.path == "/v1/auth/refresh" {
            let b = try JSONDecoder().decode([String: String].self, from: r.httpBody!), old = b["refresh_token"], next = b["next_token"]!
            guard next.count >= 43 else { return reply(422, "{}") }
            if old == refresh { previous = refresh; refresh = next } else if !(old == previous && next == refresh) { return reply(401, #"{"detail":"ended"}"#) }
            refreshes += 1; access = "a\(refreshes)"
            if loseAnswers > 0 { loseAnswers -= 1; throw Offline() }
            return reply(200, #"{"access_token":"\#(access)"}"#)
        }
        guard r.value(forHTTPHeaderField: "Authorization") == "Bearer " + access else { return reply(401, #"{"detail":"ended"}"#) }
        served += 1
        return reply(200, "[]")
    }
}

@Suite struct ServerClientTests {
    let server = TokenServer(), memory = MemoryVault()
    var client: ServerClient { ServerClient(base: URL(string: "https://example.test")!, device: ("iPhone", "ios"), vault: memory.vault, send: { try await self.server.handle($0) }) }

    @Test func manyRequestsShareOneRefresh() async throws {
        memory.put("first"); let c = client
        try await withThrowingTaskGroup(of: Void.self) { g in for _ in 0..<20 { g.addTask { _ = try await c.devices() } }; try await g.waitForAll() }
        let counts = await [server.refreshes, server.served]
        #expect(counts == [1, 20])
    }
    @Test func aLostRefreshAnswerDoesNotSignOut() async throws {
        memory.put("first"); await server.lose(2)
        for _ in 0..<2 { await #expect(throws: Offline.self) { _ = try await client.devices() } }       // the app was even restarted in between
        #expect(try await client.devices().isEmpty && client.signedIn)
    }
    @Test func anExpiredTokenIsReplacedQuietly() async throws {
        memory.put("first"); let c = client
        _ = try await c.devices(); await server.expire()
        #expect(try await c.devices().isEmpty)
    }
    @Test func aRevokedSessionEndsCleanly() async throws {
        memory.put("first"); let c = client
        _ = try await c.devices(); await server.revoke()
        await #expect(throws: SessionEnded.self) { _ = try await c.devices() }
        #expect(!c.signedIn)
    }
    @Test func offlineKeepsTheSession() async throws {
        memory.put("first")
        let c = ServerClient(base: URL(string: "https://example.test")!, device: ("a", "b"), vault: memory.vault, send: { _ in throw URLError(.notConnectedToInternet) })
        await #expect(throws: URLError.self) { _ = try await c.me() }
        #expect(c.signedIn)
    }
    @Test(arguments: [(422, #"{"detail":[{"msg":"Value error, Enter an email address."}]}"#, "Enter an email address."), (429, #"{"detail":"Too many attempts."}"#, "Too many attempts."),
                      (502, "<html>", "The server answered with an error (502). Please try again."), (200, "{}", "The server's answer wasn't understood.")])
    func problemsAreExplained(status: Int, body: String, text: String) async {
        let c = ServerClient(base: URL(string: "https://example.test")!, device: ("a", "b"), vault: memory.vault,
                             send: { (Data(body.utf8), HTTPURLResponse(url: $0.url!, statusCode: status, httpVersion: nil, headerFields: nil)!) })
        await #expect { _ = try await c.status() } throws: { $0.localizedDescription == text }
    }
}

@Suite struct SyncStepTests {
    @Test func aRecordTooLargeForTheServerDoesNotBlockTheRest() async throws {
        let server = FakeServer(), db = try freshDatabase()
        try db.put(TaskItem(title: String(repeating: "x", count: 70_000))); try db.put(TaskItem(title: "Small"))
        let r = try await SyncEngine(db: db, transport: FlakyLink(server)).run()
        #expect(try r.pushed == 1 && r.tooLarge == 1 && db.pendingCount() == 1)
    }
    @Test func aRefusedStepChangesNothingAndIsRepeatedLater() async throws {
        let server = FakeServer(), a = try freshDatabase(), b = try freshDatabase()
        try a.put(TaskItem(title: "From A")); _ = try await SyncEngine(db: a, transport: FlakyLink(server)).run()
        await #expect(throws: Offline.self) { _ = try await SyncEngine(db: b, transport: FlakyLink(server), commit: { _ in throw Offline() }).run() }
        #expect(try b.all(TaskItem.self).isEmpty)
        _ = try await SyncEngine(db: b, transport: FlakyLink(server)).run()
        #expect(try b.all(TaskItem.self).map(\.title) == ["From A"])
    }
    @Test func aRestartedCopyIsFilledAgainWithoutDuplicatesOrLosses() async throws {
        actor Restarted: SyncTransport {
            let s = FakeServer(); var known = false
            func check() throws { if !known { known = true; throw SyncReset(epoch: "new") } }
            func push(_ c: [Push]) async throws -> [PushResult] { try check(); return await s.push(c) }
            func pull(since c: Int) async throws -> PullPage { try check(); return await s.pull(c) }
        }
        let old = FakeServer(), a = try freshDatabase(), b = try freshDatabase()
        var shared = TaskItem(title: "Shared"); try a.put(shared)
        for db in [a, b] { _ = try await SyncEngine(db: db, transport: FlakyLink(old)).run() }
        shared.title = "Edited on B"; try b.put(shared); try a.put(TaskItem(title: "New on A"))
        let new = Restarted()
        _ = try await SyncEngine(db: a, transport: new).run()
        for db in [b, a] { _ = try await SyncEngine(db: db, transport: FirstReset(new.s)).run() }
        #expect(try Set(a.all(TaskItem.self).map(\.title)) == ["Edited on B", "New on A"] && Set(b.all(TaskItem.self).map(\.title)) == ["Edited on B", "New on A"])
        #expect(try a.meta("epoch") == "new")
    }
    actor FirstReset: SyncTransport {
        let s: FakeServer; var known = false
        init(_ s: FakeServer) { self.s = s }
        func push(_ c: [Push]) async throws -> [PushResult] { if !known { known = true; throw SyncReset(epoch: "new") }; return await s.push(c) }
        func pull(since c: Int) async throws -> PullPage { if !known { known = true; throw SyncReset(epoch: "new") }; return await s.pull(c) }
    }
}
