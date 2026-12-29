import CryptoKit
import Foundation
import Testing
@testable import AvenureKit

@Suite struct StoreTests {
    @Test func savesReadsChangesAndDeletes() throws {
        let db = try freshDatabase()
        var t = TaskItem(title: "Email", createdAt: at("2027-01-01 09:00"))
        try db.put(t)
        t.title = "Email Sam"; try db.put(t)
        #expect(try db.all(TaskItem.self) == [t])
        try db.delete(TaskItem.self, t.id)
        #expect(try db.all(TaskItem.self).isEmpty)
        #expect(try db.get(TaskItem.self, t.id) == nil)
    }

    @Test func survivesReopeningAndIsUnreadableWithoutTheKey() throws {
        let path = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString).path
        defer { try? FileManager.default.removeItem(atPath: path) }
        let e = Expense(title: "Private pharmacy", cents: 4218, category: .health, date: at("2027-01-01 09:00"))
        try { try freshDatabase(path).put(e) }()
        #expect(try freshDatabase(path).all(Expense.self) == [e])
        #expect(try freshDatabase(path).pendingCount() == 1)
        let bytes = try Data(contentsOf: URL(filePath: path))
        #expect(bytes.range(of: Data("pharmacy".utf8)) == nil)
        #expect(throws: (any Error).self) { try Database(path: path, key: SymmetricKey(size: .bits256)).all(Expense.self) }
    }

    @Test func aFailedTransactionChangesNothing() throws {
        let db = try freshDatabase()
        try? db.transaction {
            try db.put(TaskItem(title: "A"))
            throw Offline()
        }
        #expect(try db.all(TaskItem.self).isEmpty)
        #expect(try db.pendingCount() == 0)
    }

    @Test func savingTheSameThingTwiceQueuesNothingNew() throws {
        let db = try freshDatabase(), t = TaskItem(title: "A")
        try db.put(t); let first = try db.pending()
        try db.put(t)
        #expect(try db.pending() == first)
    }

    @Test func deletingWhatNeverExistedIsHarmless() throws {
        let db = try freshDatabase()
        try db.delete(TaskItem.self, UUID())
        #expect(try db.pendingCount() == 0)
    }

    @Test func exportHoldsLiveRecordsOnly() throws {
        let db = try freshDatabase(), gone = TaskItem(title: "Gone")
        try db.put(gone); try db.put(TaskItem(title: "Kept")); try db.delete(TaskItem.self, gone.id)
        let text = String(decoding: try db.export(), as: UTF8.self)
        #expect(text.contains("Kept") && !text.contains("Gone"))
    }

    @Test func eraseLeavesNothingBehind() throws {
        let db = try freshDatabase()
        try db.put(TaskItem(title: "A")); try db.setMeta("cursor", "9"); try db.eraseEverything()
        #expect(try db.all(TaskItem.self).isEmpty && db.pendingCount() == 0 && db.meta("cursor") == nil)
    }

    @Test func stableIDsAgreeAndDiffer() {
        #expect(UUID(stable: "a|2027-01-01") == UUID(stable: "a|2027-01-01"))
        #expect(UUID(stable: "a") != UUID(stable: "b"))
    }
}

@Suite struct MergeTests {
    func json(_ s: String?) -> Data? { s.map { Data($0.utf8) } }
    func merge(_ b: String?, _ m: String?, _ t: String?, newer: Bool = true) -> (String?, Bool) {
        let r = Merge.merge(base: json(b), mine: json(m), theirs: json(t), mineIsNewer: newer)
        return (r.merged.map { String(decoding: $0, as: UTF8.self) }, r.lostEdit)
    }
    @Test func editsToDifferentFieldsBothSurvive() {
        #expect(merge(#"{"a":1,"b":1}"#, #"{"a":2,"b":1}"#, #"{"a":1,"b":3}"#) == (#"{"a":2,"b":3}"#, false))
    }
    @Test(arguments: [(true, #"{"a":2}"#), (false, #"{"a":3}"#)]) func theNewerEditWinsTheSameField(newer: Bool, expected: String) {
        #expect(merge(#"{"a":1}"#, #"{"a":2}"#, #"{"a":3}"#, newer: newer) == (expected, true))
    }
    @Test func theSameEditOnBothSidesIsNotAConflict() { #expect(merge(#"{"a":1}"#, #"{"a":2}"#, #"{"a":2}"#) == (#"{"a":2}"#, false)) }
    @Test func anEditBeatsADelete() {
        #expect(merge(#"{"a":1}"#, nil, #"{"a":2}"#) == (#"{"a":2}"#, false))
        #expect(merge(#"{"a":1}"#, #"{"a":2}"#, nil) == (#"{"a":2}"#, false))
    }
    @Test func aDeleteOfAnUntouchedRecordStands() {
        #expect(merge(#"{"a":1}"#, nil, #"{"a":1}"#) == (nil, false))
    }
    @Test func aRemovedFieldStaysRemoved() { #expect(merge(#"{"a":1,"b":1}"#, #"{"a":1}"#, #"{"a":5,"b":1}"#) == (#"{"a":5}"#, false)) }
}

@Suite struct SyncTests {
    @Test func twoDevicesEndUpTheSame() async throws {
        let server = FakeServer(), a = try freshDatabase(), b = try freshDatabase()
        let ea = SyncEngine(db: a, transport: FlakyLink(server)), eb = SyncEngine(db: b, transport: FlakyLink(server))
        for i in 0..<20 { try a.put(TaskItem(title: "A\(i)")) }
        try b.put(TaskItem(title: "B"))
        _ = try await ea.run(); _ = try await eb.run(); _ = try await ea.run()
        #expect(try Set(a.all(TaskItem.self).map(\.id)) == Set(b.all(TaskItem.self).map(\.id)))
        #expect(try a.all(TaskItem.self).count == 21 && a.pendingCount() == 0 && b.pendingCount() == 0)
    }

    @Test func aLostAnswerDoesNotApplyTheChangeTwice() async throws {
        final class LosesFirstAnswer: SyncTransport, @unchecked Sendable {
            let s: FakeServer; var first = true
            init(_ s: FakeServer) { self.s = s }
            func push(_ c: [Push]) async throws -> [PushResult] { let r = await s.push(c); if first { first = false; throw Offline() }; return r }
            func pull(since c: Int) async throws -> PullPage { await s.pull(c) }
        }
        let server = FakeServer(), db = try freshDatabase()
        let e = SyncEngine(db: db, transport: LosesFirstAnswer(server))
        try db.put(TaskItem(title: "Once"))
        await #expect(throws: Offline.self) { try await e.run() }
        #expect(try db.pendingCount() == 1)
        _ = try await e.run()
        #expect(await server.applied == 1)
        #expect(try db.pendingCount() == 0)
    }

    @Test func anEditMadeWhileSendingStaysQueued() async throws {
        final class EditsDuringPush: SyncTransport, @unchecked Sendable {
            let s: FakeServer, db: Database; var t: TaskItem; var once = true
            init(_ s: FakeServer, _ db: Database, _ t: TaskItem) { self.s = s; self.db = db; self.t = t }
            func push(_ c: [Push]) async throws -> [PushResult] {
                let r = await s.push(c)
                if once { once = false; t.title = "Second"; try db.put(t) }
                return r
            }
            func pull(since c: Int) async throws -> PullPage { await s.pull(c) }
        }
        let server = FakeServer(), db = try freshDatabase(), t = TaskItem(title: "First")
        try db.put(t)
        _ = try await SyncEngine(db: db, transport: EditsDuringPush(server, db, t)).run()
        #expect(try db.all(TaskItem.self).first?.title == "Second" && db.pendingCount() == 0)
        #expect(await server.pull(0).records.first?.payload?.contains("Second") == true)
    }

    @Test func aSameFieldConflictKeepsACopyOfTheLoser() async throws {
        let server = FakeServer(), a = try freshDatabase(), b = try freshDatabase()
        let ea = SyncEngine(db: a, transport: FlakyLink(server)), eb = SyncEngine(db: b, transport: FlakyLink(server))
        var t = TaskItem(title: "Start"); try a.put(t); _ = try await ea.run(); _ = try await eb.run()
        t.title = "From A"; try a.put(t, now: Date(timeIntervalSince1970: 1_900_000_000))
        t.title = "From B"; try b.put(t, now: Date(timeIntervalSince1970: 1_900_000_100))
        _ = try await ea.run(); _ = try await eb.run(); _ = try await ea.run()
        #expect(try a.all(TaskItem.self) == b.all(TaskItem.self))
        #expect(try b.conflictCount() == 1)
        // Going back to the other version is an ordinary edit: it reaches the other device too.
        let c = try #require(try b.conflicts().first)
        #expect(c.fields == ["title"])
        try b.settle(c, useOther: true)
        _ = try await eb.run(); _ = try await ea.run()
        #expect(try a.all(TaskItem.self).map(\.title) == ["From A"] && b.all(TaskItem.self).map(\.title) == ["From A"] && b.conflictCount() == 0)
    }
    @Test func keepingAConflictChangesNothing() throws {
        let db = try freshDatabase(), t = TaskItem(title: "Now"); try db.put(t)
        var o = t; o.title = "Other"
        try db.recordConflict(kind: TaskItem.kind, id: t.id, kept: nil, other: Wire.encoder.encode(o))
        try db.settle(db.conflicts()[0], useOther: false)
        #expect(try db.all(TaskItem.self).map(\.title) == ["Now"] && db.conflicts().isEmpty)
    }
    @Test func aConflictWithADeletedEntryCanBringItBack() throws {
        let db = try freshDatabase(), t = TaskItem(title: "Gone")
        try db.recordConflict(kind: TaskItem.kind, id: t.id, kept: nil, other: Wire.encoder.encode(t))
        #expect(try db.conflicts()[0].now == nil)
        try db.settle(db.conflicts()[0], useOther: true)
        #expect(try db.all(TaskItem.self).map(\.title) == ["Gone"])
    }

    @Test func aDeleteReachesTheOtherDevice() async throws {
        let server = FakeServer(), a = try freshDatabase(), b = try freshDatabase(), t = TaskItem(title: "X")
        let ea = SyncEngine(db: a, transport: FlakyLink(server)), eb = SyncEngine(db: b, transport: FlakyLink(server))
        try a.put(t); _ = try await ea.run(); _ = try await eb.run()
        try b.delete(TaskItem.self, t.id); _ = try await eb.run(); _ = try await ea.run()
        #expect(try a.all(TaskItem.self).isEmpty)
    }

    @Test func switchingAccountSendsLocalDataAsNew() async throws {
        let one = FakeServer(), two = FakeServer(), db = try freshDatabase()
        try db.put(TaskItem(title: "Mine")); _ = try await SyncEngine(db: db, transport: FlakyLink(one)).run()
        try db.forgetServer()
        _ = try await SyncEngine(db: db, transport: FlakyLink(two)).run()
        #expect(await two.pull(0).records.count == 1)
    }

    @Test func aShortAnswerIsRefusedAndNothingIsLost() async throws {
        struct Short: SyncTransport { func push(_ c: [Push]) async throws -> [PushResult] { [] }; func pull(since c: Int) async throws -> PullPage { PullPage(records: [], cursor: 0, more: false) } }
        let db = try freshDatabase(); try db.put(TaskItem(title: "A"))
        await #expect(throws: DatabaseError.self) { try await SyncEngine(db: db, transport: Short()).run() }
        #expect(try db.pendingCount() == 1)
    }

    @Test func backoffGrowsAndIsBounded() {
        #expect(Backoff.delay(attempt: 0, jitter: 1) == 2 && Backoff.delay(attempt: 3, jitter: 1) == 16)
        #expect(Backoff.delay(attempt: 99, jitter: 1) == 300 && Backoff.delay(attempt: -5, jitter: 1) == 2)
    }

    /// 600 randomized histories: two or three devices, random edits and deletes, a connection that drops up to 40 % of
    /// requests before or after the server acts. Afterwards every device agrees and every acknowledged add survives.
    @Test func randomizedHistoriesConverge() async throws {
        try await withThrowingTaskGroup(of: Void.self) { group in
            for seed in 0..<600 { group.addTask { try await Self.history(seed) } }
            try await group.waitForAll()
        }
    }

    static func history(_ seed: Int) async throws {
        var rng = Seeded(seed + 1)
        let server = FakeServer()
        let n = Int.random(in: 2...3, using: &rng)
        let dbs = try (0..<n).map { _ in try freshDatabase() }
        let links = (0..<n).map { FlakyLink(server, seed: seed * 10 + $0, failure: Double.random(in: 0...0.4, using: &rng)) }
        let engines = zip(dbs, links).map { SyncEngine(db: $0, transport: $1) }
        var added = Set<UUID>(), deleted = Set<UUID>()
        var clock = 1_800_000_000.0
        for _ in 0..<Int.random(in: 10...40, using: &rng) {
            let d = Int.random(in: 0..<n, using: &rng); clock += 1
            let have = try dbs[d].all(TaskItem.self)
            switch Int.random(in: 0..<10, using: &rng) {
            case 0..<4:
                let t = TaskItem(title: "t\(clock)", createdAt: Date(timeIntervalSince1970: clock)); added.insert(t.id)
                try dbs[d].put(t, now: Date(timeIntervalSince1970: clock))
            case 4..<6 where !have.isEmpty:
                var t = have.randomElement(using: &rng)!; t.notes = "n\(clock)"; try dbs[d].put(t, now: Date(timeIntervalSince1970: clock))
            case 6 where !have.isEmpty:
                let t = have.randomElement(using: &rng)!; deleted.insert(t.id); try dbs[d].delete(TaskItem.self, t.id, now: Date(timeIntervalSince1970: clock))
            default: _ = try? await engines[d].run()
            }
        }
        for l in links { l.failure = 0 }
        for _ in 0..<3 { for e in engines { _ = try await e.run() } }
        let final = try dbs.map { try $0.all(TaskItem.self).sorted { $0.id.uuidString < $1.id.uuidString } }
        for f in final { #expect(f == final[0], "seed \(seed): devices disagree") }
        #expect(added.subtracting(deleted).isSubset(of: Set(final[0].map(\.id))), "seed \(seed): an added record was lost")
        for d in dbs { #expect(try d.pendingCount() == 0, "seed \(seed): still pending") }
    }
}

@Suite struct LocalValueTests {
    @Test func localValuesAreEncryptedAndNeverQueued() throws {
        let db = try freshDatabase()
        try db.setLocal("chat", [ChatMessage(.person, "a private line")])
        #expect(try db.local("chat", as: [ChatMessage].self)?.first?.text == "a private line")
        #expect(try db.meta("local.chat").map { Data(base64Encoded: $0)!.range(of: Data("private".utf8)) == nil } == true)
        #expect(try db.pendingCount() == 0)
        try db.setLocal("chat", nil as [ChatMessage]?); #expect(try db.local("chat", as: [ChatMessage].self) == nil)
    }
}
