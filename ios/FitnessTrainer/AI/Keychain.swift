import Foundation
import Security

/// The one place a secret is allowed to live.
///
/// Deliberately not SwiftData: the store is what the log export walks, and a key sitting
/// in a row would ride out of the app the first time a log was shared. The Keychain is
/// also the only store here that survives a reinstall of the sideloaded build, which
/// happens every seven days when the signature expires.
enum Keychain {

    /// `kSecAttrAccessibleAfterFirstUnlock` rather than `WhenUnlocked`: a notification
    /// action can launch the app in the background with the phone still locked, and a read
    /// that fails there would look like a missing key rather than a locked one.
    private static let accessibility = kSecAttrAccessibleAfterFirstUnlock

    static func read(_ account: String) -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
              let data = item as? Data,
              let value = String(data: data, encoding: .utf8),
              !value.isEmpty
        else { return nil }
        return value
    }

    @discardableResult
    static func write(_ value: String, to account: String) -> Bool {
        guard !value.isEmpty else { return delete(account) }
        let base: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        let data = Data(value.utf8)
        // Update first, add second: adding over an existing item fails with a duplicate
        // rather than replacing, which would leave the old key in place silently.
        let updated = SecItemUpdate(base as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        if updated == errSecSuccess { return true }
        var insert = base
        insert[kSecValueData as String] = data
        insert[kSecAttrAccessible as String] = accessibility
        return SecItemAdd(insert as CFDictionary, nil) == errSecSuccess
    }

    @discardableResult
    static func delete(_ account: String) -> Bool {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        let status = SecItemDelete(query as CFDictionary)
        return status == errSecSuccess || status == errSecItemNotFound
    }

    private static let service = "com.fitnesstrainer.secrets"
}
