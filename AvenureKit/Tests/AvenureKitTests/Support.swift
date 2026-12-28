import CryptoKit
import Foundation
import Testing
@testable import AvenureKit

func freshDatabase(_ path: String = ":memory:") throws -> Database { try Database(path: path, key: SymmetricKey(data: Data(repeating: 7, count: 32))) }
func at(_ s: String, _ zone: String = "America/Toronto") -> Date {
    let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyy-MM-dd HH:mm"; f.timeZone = TimeZone(identifier: zone)
    return f.date(from: s)!
}
func clock(_ d: Date, _ zone: String = "America/Toronto") -> String {
    let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyy-MM-dd HH:mm"; f.timeZone = TimeZone(identifier: zone)
    return f.string(from: d)
}
let toronto = Calendar.gregorian("America/Toronto")
func item(_ title: String, _ start: String, _ minutes: Int = 60, _ c: AvenureKit.Category = .work, _ p: Priority = .normal, repeats: Recurrence? = nil, zone: String = "America/Toronto") -> PlanItem {
    PlanItem(title: title, category: c, start: at(start, zone), minutes: minutes, timeZone: zone, recurrence: repeats, priority: p)
}
func day(_ s: String) -> DateInterval { toronto.dateInterval(of: .day, for: at(s + " 12:00"))! }

/// Repeatable randomness: a failure prints its seed.
struct Seeded: RandomNumberGenerator {
    var state: UInt64
    init(_ seed: Int) { state = UInt64(bitPattern: Int64(seed)) &* 0x9E3779B97F4A7C15 | 1 }
    mutating func next() -> UInt64 { state ^= state << 13; state ^= state >> 7; state ^= state << 17; return state &* 0x2545F4914F6CDD1D }
}

/// The server's rules (backend/app/routers/sync.py) in memory, with a connection that can fail before or after the
/// server has done the work. The second kind is the dangerous one: the change is applied but nobody hears about it.
actor FakeServer {
    struct Held { var remote: Remote; var seq: Int; var mutation: String }
    var records: [String: Held] = [:]
    var seq = 0
    var clock = 1_800_000_000.0
    private(set) var applied = 0
    func push(_ changes: [Push]) -> [PushResult] {
        changes.map { c in
            let k = c.kind + c.id.uuidString
            if let h = records[k] {
                if h.mutation == c.mutation { return PushResult(status: "applied", record: h.remote) }
                if h.remote.version != c.baseVersion { return PushResult(status: "conflict", record: h.remote) }
            } else if c.baseVersion != 0 {
                return PushResult(status: "conflict", record: Remote(kind: c.kind, id: c.id, version: 0, payload: nil, updatedAt: clock))
            }
            seq += 1; clock += 1; applied += 1
            let r = Remote(kind: c.kind, id: c.id, version: c.baseVersion + 1, payload: c.payload, updatedAt: clock)
            records[k] = Held(remote: r, seq: seq, mutation: c.mutation)
            return PushResult(status: "applied", record: r)
        }
    }
    func pull(_ cursor: Int, limit: Int = 7) -> PullPage {
        let new = records.values.filter { $0.seq > cursor }.sorted { $0.seq < $1.seq }
        let page = new.prefix(limit)
        return PullPage(records: page.map(\.remote), cursor: page.last?.seq ?? cursor, more: new.count > limit)
    }
}

struct Offline: Error {}
final class FlakyLink: SyncTransport, @unchecked Sendable {
    let server: FakeServer
    private let lock = NSLock()
    private var rng: Seeded
    var failure: Double
    init(_ server: FakeServer, seed: Int = 1, failure: Double = 0) { self.server = server; rng = Seeded(seed); self.failure = failure }
    private func drops() -> Bool { lock.withLock { Double.random(in: 0..<1, using: &rng) < failure } }
    func push(_ changes: [Push]) async throws -> [PushResult] {
        if drops() { throw Offline() }
        let r = await server.push(changes)
        if drops() { throw Offline() }
        return r
    }
    func pull(since cursor: Int) async throws -> PullPage {
        if drops() { throw Offline() }
        return await server.pull(cursor)
    }
}
