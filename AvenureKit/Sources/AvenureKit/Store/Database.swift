import CryptoKit
import Foundation
import SQLite3

public struct DatabaseError: Error, LocalizedError, Equatable {
    public let message: String
    public init(message: String) { self.message = message }
    public var errorDescription: String? { message }
}

/// The local store. Every payload is encrypted with a key that stays in this device's Keychain, every write is one
/// SQLite transaction, and an unsent change is the row itself (`mutation` is not null), so a crash or a lost
/// connection can't separate the data from its place in the queue.
public final class Database: @unchecked Sendable {
    // The connection is only used while `lock` is held.
    private let lock = NSRecursiveLock()
    private var db: OpaquePointer?
    private let key: SymmetricKey

    public struct Row: Equatable, Sendable {
        public var kind: String
        public var id: UUID
        public var payload: Data?          // nil: deleted
        public var base: Data?             // what the server last acknowledged
        public var version: Int            // the server's version; 0 = the server has never seen it
        public var mutation: String?       // set while a change is waiting to be sent
        public var updatedAt: Date
    }

    public init(path: String, key: SymmetricKey) throws {
        self.key = key
        guard sqlite3_open_v2(path, &db, SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX, nil) == SQLITE_OK else {
            throw DatabaseError(message: "The local database couldn't be opened.")
        }
        sqlite3_busy_timeout(db, 3000)
        try exec("pragma journal_mode = wal; pragma synchronous = full;")
        try exec("""
        create table if not exists records(
          kind text not null, id text not null, payload blob, base blob, version integer not null default 0,
          mutation text, updated real not null, primary key(kind, id));
        create index if not exists records_pending on records(mutation) where mutation is not null;
        create table if not exists meta(key text primary key, value text not null);
        create table if not exists conflicts(id integer primary key, kind text not null, record text not null,
          kept blob, other blob, at real not null);
        """)
    }

    deinit { sqlite3_close_v2(db) }

    // MARK: Records

    public func all<T: Record>(_ type: T.Type) throws -> [T] {
        try lock.withLock {
            var out: [T] = []
            try query("select payload from records where kind = ? and payload is not null", [.text(T.kind)]) { s in
                out.append(try Wire.decoder.decode(T.self, from: try self.open(Self.blob(s, 0)!)))
            }
            return out
        }
    }

    public func get<T: Record>(_ type: T.Type, _ id: UUID) throws -> T? {
        try row(kind: T.kind, id: id)?.payload.map { try Wire.decoder.decode(T.self, from: $0) }
    }

    public func put<T: Record>(_ record: T, now: Date = .now) throws { try put([record], now: now) }

    /// All of them or none of them.
    public func put<T: Record>(_ records: [T], now: Date = .now) throws {
        try transaction {
            for r in records { try change(kind: T.kind, id: r.id, payload: Wire.encoder.encode(r), now: now) }
        }
    }

    public func delete<T: Record>(_ type: T.Type, _ id: UUID, now: Date = .now) throws {
        try transaction { try change(kind: T.kind, id: id, payload: nil, now: now) }
    }

    private func change(kind: String, id: UUID, payload: Data?, now: Date) throws {
        guard var r = try row(kind: kind, id: id) else {
            guard let payload else { return }
            return try write(Row(kind: kind, id: id, payload: payload, base: nil, version: 0, mutation: UUID().uuidString, updatedAt: now))
        }
        guard r.payload != payload else { return }
        r.payload = payload; r.mutation = UUID().uuidString; r.updatedAt = now
        try write(r)
    }

    public func row(kind: String, id: UUID) throws -> Row? {
        try lock.withLock {
            var out: Row?
            try query("select kind, id, payload, base, version, mutation, updated from records where kind = ? and id = ?",
                      [.text(kind), .text(id.uuidString)]) { out = try self.read($0) }
            return out
        }
    }

    /// Changes not yet acknowledged by the server, oldest first.
    public func pending(limit: Int = 100) throws -> [Row] {
        try lock.withLock {
            var out: [Row] = []
            try query("select kind, id, payload, base, version, mutation, updated from records where mutation is not null order by updated, id limit ?",
                      [.int(limit)]) { out.append(try self.read($0)) }
            return out
        }
    }

    public func pendingCount() throws -> Int { try count("select count(*) from records where mutation is not null") }
    public func conflictCount() throws -> Int { try count("select count(*) from conflicts") }

    func write(_ r: Row) throws {
        try query("""
        insert into records(kind, id, payload, base, version, mutation, updated) values (?, ?, ?, ?, ?, ?, ?)
        on conflict(kind, id) do update set payload = excluded.payload, base = excluded.base, version = excluded.version,
          mutation = excluded.mutation, updated = excluded.updated
        """, [.text(r.kind), .text(r.id.uuidString), .blob(try r.payload.map(seal)), .blob(try r.base.map(seal)), .int(r.version),
              r.mutation.map(Value.text) ?? .null, .real(r.updatedAt.timeIntervalSince1970)])
    }

    /// A copy of the version that lost a same-field conflict, so nothing is overwritten silently.
    public func recordConflict(kind: String, id: UUID, kept: Data?, other: Data?) throws {
        try query("insert into conflicts(kind, record, kept, other, at) values (?, ?, ?, ?, ?)",
                  [.text(kind), .text(id.uuidString), .blob(try kept.map(seal)), .blob(try other.map(seal)), .real(Date.now.timeIntervalSince1970)])
    }

    /// An entry changed in two places: what it is now, and the version that lost. A nil payload means deleted.
    public struct Conflict: Identifiable, Sendable, Equatable {
        public var id: Int, kind: String, record: UUID, now: Data?, other: Data?, at: Date
        /// The fields that differ, in alphabetical order.
        public var fields: [String] {
            let (a, b) = (Self.object(now), Self.object(other))
            return Set(a.keys).union(b.keys).filter { !((a[$0] as? NSObject) == (b[$0] as? NSObject)) }.sorted()
        }
        public static func object(_ d: Data?) -> [String: Any] { d.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] } ?? [:] }
    }
    public func conflicts() throws -> [Conflict] {
        try lock.withLock {
            var out: [Conflict] = []
            try query("""
            select c.id, c.kind, c.record, r.payload, c.other, c.at from conflicts c
            left join records r on r.kind = c.kind and r.id = c.record order by c.at desc, c.id desc
            """, []) { s in
                out.append(Conflict(id: Int(sqlite3_column_int64(s, 0)), kind: String(cString: sqlite3_column_text(s, 1)), record: UUID(uuidString: String(cString: sqlite3_column_text(s, 2)))!,
                                    now: try Self.blob(s, 3).map(self.open), other: try Self.blob(s, 4).map(self.open), at: Date(timeIntervalSince1970: sqlite3_column_double(s, 5))))
            }
            return out
        }
    }
    /// Ends a conflict: the entry stays as it is, or becomes the other version, which then syncs like any edit.
    public func settle(_ c: Conflict, useOther: Bool, now: Date = .now) throws {
        try transaction {
            if useOther { try change(kind: c.kind, id: c.record, payload: c.other, now: now) }
            try query("delete from conflicts where id = ?", [.int(c.id)])
        }
    }

    // MARK: Meta, export, erase

    public func meta(_ key: String) throws -> String? {
        try lock.withLock {
            var v: String?
            try query("select value from meta where key = ?", [.text(key)]) { v = String(cString: sqlite3_column_text($0, 0)) }
            return v
        }
    }

    public func setMeta(_ key: String, _ value: String?) throws {
        try lock.withLock {
            if let value {
                try query("insert into meta(key, value) values (?, ?) on conflict(key) do update set value = excluded.value", [.text(key), .text(value)])
            } else { try query("delete from meta where key = ?", [.text(key)]) }
        }
    }

    /// Values that stay on this device and are encrypted like records: the running focus session and the chat.
    public func local<T: Codable>(_ key: String, as type: T.Type) throws -> T? {
        guard let v = try meta("local." + key), let d = Data(base64Encoded: v) else { return nil }
        return try Wire.decoder.decode(T.self, from: open(d))
    }
    public func setLocal<T: Codable>(_ key: String, _ value: T?) throws {
        try setMeta("local." + key, try value.map { try seal(Wire.encoder.encode($0)).base64EncodedString() })
    }

    /// Everything stored, readable, grouped by kind.
    public func export() throws -> Data {
        try lock.withLock {
            var groups: [String: [Any]] = [:]
            try query("select kind, payload from records where payload is not null order by kind, id", []) { s in
                let data = try self.open(Self.blob(s, 1)!)
                groups[String(cString: sqlite3_column_text(s, 0)), default: []].append(try JSONSerialization.jsonObject(with: data))
            }
            return try JSONSerialization.data(withJSONObject: ["exported_at": Date.now.ISO8601Format(), "records": groups],
                                              options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
        }
    }

    public func eraseEverything() throws {
        try transaction { try exec("delete from records; delete from conflicts; delete from meta;") }
        try lock.withLock { try exec("vacuum;") }
    }

    /// After signing out, switching account or a restarted server copy: everything is sent again as new. The last agreed
    /// version stays as the base, so an edit made since then still wins over the unchanged copy of another device.
    public func forgetServer() throws {
        try transaction {
            try exec("delete from records where payload is null; update records set version = 0, mutation = lower(hex(randomblob(16))); delete from meta where key in ('cursor', 'synced_at');")
        }
    }

    public func transaction<R>(_ body: () throws -> R) throws -> R {
        try lock.withLock {
            guard sqlite3_get_autocommit(db) != 0 else { return try body() }      // already inside one
            try exec("begin immediate")
            do {
                let r = try body()
                try exec("commit")
                return r
            } catch {
                try? exec("rollback")
                throw error
            }
        }
    }

    // MARK: SQLite

    enum Value { case text(String), blob(Data?), int(Int), real(Double), null }
    private static let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

    private func seal(_ d: Data) throws -> Data { try AES.GCM.seal(d, using: key).combined! }
    private func open(_ d: Data) throws -> Data { try AES.GCM.open(AES.GCM.SealedBox(combined: d), using: key) }

    private static func blob(_ s: OpaquePointer, _ i: Int32) -> Data? {
        guard sqlite3_column_type(s, i) != SQLITE_NULL, let p = sqlite3_column_blob(s, i) else { return nil }
        return Data(bytes: p, count: Int(sqlite3_column_bytes(s, i)))
    }

    private func read(_ s: OpaquePointer) throws -> Row {
        Row(kind: String(cString: sqlite3_column_text(s, 0)), id: UUID(uuidString: String(cString: sqlite3_column_text(s, 1)))!,
            payload: try Self.blob(s, 2).map(open), base: try Self.blob(s, 3).map(open), version: Int(sqlite3_column_int64(s, 4)),
            mutation: sqlite3_column_text(s, 5).map { String(cString: $0) }, updatedAt: Date(timeIntervalSince1970: sqlite3_column_double(s, 6)))
    }

    private func count(_ sql: String) throws -> Int {
        try lock.withLock {
            var n = 0
            try query(sql, []) { n = Int(sqlite3_column_int64($0, 0)) }
            return n
        }
    }

    private func exec(_ sql: String) throws {
        guard sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK else { throw failure() }
    }

    private func query(_ sql: String, _ values: [Value], _ each: (OpaquePointer) throws -> Void = { _ in }) throws {
        var s: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &s, nil) == SQLITE_OK, let s else { throw failure() }
        defer { sqlite3_finalize(s) }
        for (i, v) in values.enumerated() {
            let n = Int32(i + 1)
            switch v {
            case .text(let t): sqlite3_bind_text(s, n, t, -1, Self.transient)
            case .blob(let d?): _ = d.withUnsafeBytes { sqlite3_bind_blob(s, n, $0.baseAddress, Int32(d.count), Self.transient) }
            case .int(let x): sqlite3_bind_int64(s, n, Int64(x))
            case .real(let x): sqlite3_bind_double(s, n, x)
            case .null, .blob(nil): sqlite3_bind_null(s, n)
            }
        }
        while true {
            switch sqlite3_step(s) {
            case SQLITE_ROW: try each(s)
            case SQLITE_DONE: return
            default: throw failure()
            }
        }
    }

    private func failure() -> DatabaseError { DatabaseError(message: "Local storage: " + String(cString: sqlite3_errmsg(db))) }
}
