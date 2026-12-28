import Foundation

/// Anything Avenure stores and may sync. One table holds every kind, so a new feature needs a type, not a migration.
public protocol Record: Codable, Equatable, Sendable, Identifiable where ID == UUID {
    static var kind: String { get }
}

public enum Wire {
    public static let encoder: JSONEncoder = {
        let e = JSONEncoder()
        e.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        e.dateEncodingStrategy = .custom { date, encoder in
            var c = encoder.singleValueContainer()
            try c.encode((date.timeIntervalSince1970 * 1000).rounded() / 1000)
        }
        return e
    }()
    public static let decoder: JSONDecoder = {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .secondsSince1970
        return d
    }()
}
