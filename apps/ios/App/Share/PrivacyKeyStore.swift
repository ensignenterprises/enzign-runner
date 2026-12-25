import Foundation
import RunnerCore
import Security

/// Keeps this phone's privacy key in the Keychain. It never syncs or moves to
/// another device.
enum PrivacyKeyStore {
    private static var query: [CFString: Any] {
        [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: "com.ensignenterprises.runner.privacy-key",
            kSecAttrAccount: "route",
        ]
    }

    /// Nil when the Keychain can't be read. The route must then stay out of
    /// shared cards: a new key each time would give the hidden place away.
    static func load() -> PrivacyKey? {
        var found: CFTypeRef?
        var search = query
        search[kSecReturnData] = true
        let status = SecItemCopyMatching(search as CFDictionary, &found)
        if status == errSecSuccess {
            return (found as? Data).flatMap { try? JSONDecoder().decode(PrivacyKey.self, from: $0) }
        }
        guard status == errSecItemNotFound else { return nil }

        let key = PrivacyKey()
        guard let data = try? JSONEncoder().encode(key) else { return nil }
        var item = query
        item[kSecValueData] = data
        item[kSecAttrAccessible] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        return SecItemAdd(item as CFDictionary, nil) == errSecSuccess ? key : nil
    }
}
