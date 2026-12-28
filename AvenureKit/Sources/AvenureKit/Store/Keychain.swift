import CryptoKit
import Foundation
import Security

/// Small secrets on this device only: the database key and the account's refresh token.
public enum Keychain {
    private static func query(_ account: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: "app.avenure", kSecAttrAccount as String: account]
    }
    public static func read(_ account: String) -> Data? {
        var q = query(account); q[kSecReturnData as String] = true
        var out: CFTypeRef?
        return SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess ? out as? Data : nil
    }
    @discardableResult public static func write(_ account: String, _ data: Data) -> Bool {
        let change = [kSecValueData as String: data] as CFDictionary
        if SecItemUpdate(query(account) as CFDictionary, change) == errSecSuccess { return true }
        var q = query(account)
        q[kSecValueData as String] = data
        q[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        return SecItemAdd(q as CFDictionary, nil) == errSecSuccess
    }
    public static func delete(_ account: String) { SecItemDelete(query(account) as CFDictionary) }

    public static func databaseKey() throws -> SymmetricKey {
        // Only "not found" may create a key. Any other failure (a locked device) must not replace the one the data needs.
        var q = query("database-key"); q[kSecReturnData as String] = true
        var out: CFTypeRef?
        let status = SecItemCopyMatching(q as CFDictionary, &out)
        if status == errSecSuccess, let d = out as? Data { return SymmetricKey(data: d) }
        guard status == errSecItemNotFound else { throw DatabaseError(message: "Your data is locked. Unlock this device and try again.") }
        let key = SymmetricKey(size: .bits256)
        guard write("database-key", key.withUnsafeBytes { Data($0) }) else { throw DatabaseError(message: "The Keychain isn't available.") }
        return key
    }
}
