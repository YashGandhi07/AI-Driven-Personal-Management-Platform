import Foundation

/// One change on its way to the server.
public struct Push: Codable, Equatable, Sendable {
    public var kind: String
    public var id: UUID
    public var mutation: String        // the same id on every retry, so the server applies it once
    public var baseVersion: Int
    public var payload: String?        // nil: delete
}

/// A record as the server holds it.
public struct Remote: Codable, Equatable, Sendable {
    public var kind: String
    public var id: UUID
    public var version: Int
    public var payload: String?
    public var updatedAt: Double
    public init(kind: String, id: UUID, version: Int, payload: String?, updatedAt: Double) {
        self.kind = kind; self.id = id; self.version = version; self.payload = payload; self.updatedAt = updatedAt
    }
}

public struct PushResult: Codable, Equatable, Sendable {
    public var status: String          // "applied" or "conflict"
    public var record: Remote
    public init(status: String, record: Remote) { self.status = status; self.record = record }
}

public struct PullPage: Codable, Equatable, Sendable {
    public var records: [Remote]
    public var cursor: Int
    public var more: Bool
    public init(records: [Remote], cursor: Int, more: Bool) { self.records = records; self.cursor = cursor; self.more = more }
}

public protocol SyncTransport: Sendable {
    func push(_ changes: [Push]) async throws -> [PushResult]
    func pull(since cursor: Int) async throws -> PullPage
}

/// Three-way merge of two edits of one record, field by field.
public enum Merge {
    public struct Result: Equatable { public var merged: Data?; public var lostEdit: Bool }

    /// `mineIsNewer` decides only a field both sides changed to different values. An edit always beats a delete.
    public static func merge(base: Data?, mine: Data?, theirs: Data?, mineIsNewer: Bool) -> Result {
        if mine == theirs { return Result(merged: mine, lostEdit: false) }
        guard let mine else { return Result(merged: theirs == base ? nil : theirs, lostEdit: false) }
        guard let theirs else { return Result(merged: base == mine ? nil : mine, lostEdit: false) }
        guard let m = object(mine), let t = object(theirs) else { return Result(merged: mineIsNewer ? mine : theirs, lostEdit: true) }
        let b = base.flatMap(object) ?? [:]
        var out: [String: Any] = [:], lost = false
        for k in Set(m.keys).union(t.keys) {
            let (x, y, z) = (m[k] as? NSObject, t[k] as? NSObject, b[k] as? NSObject)
            let pick: NSObject?
            if x == y || y == z { pick = x } else if x == z { pick = y } else { pick = mineIsNewer ? x : y; lost = true }
            if let pick { out[k] = pick }
        }
        return Result(merged: try? JSONSerialization.data(withJSONObject: out, options: [.sortedKeys, .withoutEscapingSlashes]), lostEdit: lost)
    }

    private static func object(_ d: Data) -> [String: Any]? { (try? JSONSerialization.jsonObject(with: d)) as? [String: Any] }
}

public actor SyncEngine {
    public struct Report: Equatable, Sendable { public var pushed = 0, pulled = 0, merged = 0 }
    let db: Database
    let transport: any SyncTransport
    public init(db: Database, transport: any SyncTransport) { self.db = db; self.transport = transport }

    /// Sends everything waiting, then fetches everything new. Safe to stop at any point and run again.
    public func run() async throws -> Report {
        var report = Report()
        // Each round clears the rows it was given or rebases them once, so the bound is only reached by a server
        // that keeps changing the same records.
        for _ in 0..<200 {
            let rows = try db.pending()
            if rows.isEmpty { break }
            let results = try await transport.push(rows.map {
                Push(kind: $0.kind, id: $0.id, mutation: $0.mutation!, baseVersion: $0.version, payload: $0.payload.map { String(decoding: $0, as: UTF8.self) })
            })
            guard results.count == rows.count else { throw DatabaseError(message: "The server's answer was incomplete.") }
            for (sent, result) in zip(rows, results) {
                guard result.record.id == sent.id, result.record.kind == sent.kind else { throw DatabaseError(message: "The server's answer didn't match.") }
                try db.transaction {
                    if result.status == "applied" { try acknowledge(sent, version: result.record.version); report.pushed += 1 }
                    else { try rebase(onto: result.record); report.merged += 1 }
                }
            }
        }
        while true {
            let page = try await transport.pull(since: Int(try db.meta("cursor") ?? "") ?? 0)
            // The page and the cursor commit together: an interruption repeats the page instead of skipping it.
            try db.transaction {
                for r in page.records where try apply(r) { report.pulled += 1 }
                try db.setMeta("cursor", String(page.cursor))
            }
            if !page.more { break }
        }
        try db.setMeta("synced_at", String(Date.now.timeIntervalSince1970))
        return report
    }

    private func acknowledge(_ sent: Database.Row, version: Int) throws {
        guard var now = try db.row(kind: sent.kind, id: sent.id) else { return }
        now.version = version; now.base = sent.payload
        if now.mutation == sent.mutation { now.mutation = nil }       // edited again while sending: stays queued
        try db.write(now)
    }

    private func rebase(onto remote: Remote) throws {
        guard var row = try db.row(kind: remote.kind, id: remote.id) else { return }
        let theirs = remote.payload.map { Data($0.utf8) }
        let r = Merge.merge(base: row.base, mine: row.payload, theirs: theirs, mineIsNewer: row.updatedAt.timeIntervalSince1970 >= remote.updatedAt)
        if r.lostEdit {
            let mineKept = row.updatedAt.timeIntervalSince1970 >= remote.updatedAt
            try db.recordConflict(kind: row.kind, id: row.id, kept: r.merged, other: mineKept ? theirs : row.payload)
        }
        row.payload = r.merged; row.base = theirs; row.version = remote.version
        row.mutation = r.merged == theirs ? nil : UUID().uuidString
        try db.write(row)
    }

    private func apply(_ remote: Remote) throws -> Bool {
        guard let row = try db.row(kind: remote.kind, id: remote.id) else {
            guard let p = remote.payload else { return false }
            try db.write(.init(kind: remote.kind, id: remote.id, payload: Data(p.utf8), base: Data(p.utf8), version: remote.version,
                               mutation: nil, updatedAt: Date(timeIntervalSince1970: remote.updatedAt)))
            return true
        }
        guard remote.version > row.version else { return false }
        if row.mutation != nil { try rebase(onto: remote); return true }
        let theirs = remote.payload.map { Data($0.utf8) }
        try db.write(.init(kind: row.kind, id: row.id, payload: theirs, base: theirs, version: remote.version, mutation: nil,
                           updatedAt: Date(timeIntervalSince1970: remote.updatedAt)))
        return true
    }
}

/// Waits between attempts: 2 s doubling to 5 minutes, with jitter so devices don't retry together.
public enum Backoff {
    public static func delay(attempt: Int, jitter: Double = .random(in: 0.5...1)) -> Double {
        min(300, 2 * pow(2, Double(max(0, min(attempt, 20))))) * jitter
    }
}
