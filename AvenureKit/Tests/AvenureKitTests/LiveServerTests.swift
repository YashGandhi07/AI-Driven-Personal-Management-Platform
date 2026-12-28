import Foundation
import Testing
@testable import AvenureKit

/// The app's own client against the real server and PostgreSQL. scripts/test-live.sh starts them and sets the variables.
@Suite(.serialized, .enabled(if: ProcessInfo.processInfo.environment["AVENURE_LIVE"] != nil)) struct LiveServerTests {
    let base = URL(string: ProcessInfo.processInfo.environment["AVENURE_LIVE"] ?? "http://127.0.0.1")!
    let log = ProcessInfo.processInfo.environment["AVENURE_LOG"] ?? ""

    func client(_ name: String = "iPhone") -> ServerClient { ServerClient(base: base, device: (name, "ios"), vault: MemoryVault().vault) }
    /// The development server writes codes to its log instead of sending them.
    func code() async throws -> String {
        try await Task.sleep(for: .milliseconds(150))
        return String(try #require(try String(contentsOfFile: log, encoding: .utf8).matches(of: /code (\d{6})/).last).1)
    }
    func signedIn(_ address: String, _ name: String = "iPhone") async throws -> ServerClient {
        let c = client(name); try await c.start(address)
        #expect(try await c.verify(address, code: code()) == .done)
        return c
    }
    func address() -> String { "t\(UUID().uuidString.prefix(12).lowercased())@example.com" }

    @Test func everyKindOfRecordTravelsBetweenTwoDevices() async throws {
        let who = address(), a = try await signedIn(who), b = try await signedIn(who, "Mac"), one = try freshDatabase(), two = try freshDatabase()
        try await a.switchSync(on: true)
        var p = Profile(); p.name = "Zoë"; try one.put(p)
        let start = at("2027-01-04 10:00")
        try one.put(PlanItem(title: "Interview prep", category: .study, start: start, minutes: 60)); try one.put(TaskItem(title: "Email Sam"))
        try one.put(Expense(title: "Lunch", cents: 1250, category: .food, date: start)); try one.put(WorkoutPlan.starter(p.training))
        for kind in ["notice", "meal_plan", "grocery", "workout", "focus", "meal", "card", "recurring", "budget"] {
            try one.transaction { try one.write(.init(kind: kind, id: UUID(), payload: Data(#"{"x":1}"#.utf8), base: nil, version: 0, mutation: UUID().uuidString, updatedAt: .now)) }
        }
        let sent = try one.pendingCount()
        #expect(try await SyncEngine(db: one, transport: a).run().pushed == sent)
        #expect(try await SyncEngine(db: two, transport: b).run().pulled == sent)
        #expect(try two.get(Profile.self, Profile.fixedID)?.name == "Zoë" && two.all(PlanItem.self) == one.all(PlanItem.self) && two.all(Expense.self).first?.cents == 1250)
    }

    @Test func editsOnBothDevicesOfDifferentFieldsBothSurvive() async throws {
        let who = address(), a = try await signedIn(who), b = try await signedIn(who), one = try freshDatabase(), two = try freshDatabase()
        try await a.switchSync(on: true)
        var t = TaskItem(title: "Draft"); try one.put(t)
        for (d, c) in [(one, a), (two, b)] { _ = try await SyncEngine(db: d, transport: c).run() }
        var u = try #require(try two.all(TaskItem.self).first)
        t.title = "Final"; try one.put(t); u.due = at("2027-02-01 09:00"); try two.put(u)
        for (d, c) in [(one, a), (two, b), (one, a)] { _ = try await SyncEngine(db: d, transport: c).run() }
        for d in [one, two] { let x = try #require(try d.all(TaskItem.self).first); #expect(x.title == "Final" && x.due == u.due) }
    }

    @Test func turningSyncOffIsRespectedByOtherDevices() async throws {
        let who = address(), a = try await signedIn(who), b = try await signedIn(who), one = try freshDatabase(), two = try freshDatabase()
        try await a.switchSync(on: true)
        try one.put(TaskItem(title: "Kept")); _ = try await SyncEngine(db: one, transport: a).run(); _ = try await SyncEngine(db: two, transport: b).run()
        try await a.switchSync(on: false)
        await #expect { _ = try await SyncEngine(db: two, transport: b).run() } throws: { ($0 as? ServerError)?.syncIsOff == true }
        #expect(try two.all(TaskItem.self).map(\.title) == ["Kept"])
        try await b.switchSync(on: true); _ = try await SyncEngine(db: two, transport: b).run(); _ = try await SyncEngine(db: one, transport: a).run()
        #expect(try one.all(TaskItem.self).count == 1 && one.pendingCount() == 0)
    }

    @Test func accountLifecycle() async throws {
        let who = address(), c = try await signedIn(who), other = try await signedIn(who, "Mac")
        let me = try await c.me(), status = try await c.status()
        #expect(me.address == who && status.email)
        #expect(try await Set(c.devices().map(\.name)) == ["iPhone", "Mac"])
        try await c.changePassword(from: nil, to: "a long enough phrase")
        await #expect(throws: SessionEnded.self) { _ = try await other.me() }                     // signed out by the change
        #expect(try await client().login(who, password: "a long enough phrase") == .done)
        await #expect { _ = try await client().login(who, password: "not the right one") } throws: { ($0 as? ServerError)?.status == 401 }
        let secret = try await c.startTwoFactor().secret, events = try await c.events(), copy = try await c.export()
        #expect(!secret.isEmpty && !events.isEmpty && !copy.isEmpty)
        try await c.deleteAccount()
        #expect(!c.signedIn)
        await #expect(throws: ServerError.self) { _ = try await client().login(who, password: "a long enough phrase") }
    }
}
