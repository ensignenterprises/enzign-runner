import Foundation
import RunnerSeal
import Security

/// This phone's own secrets. They stay in the Keychain, and never sync or move
/// to another device.
enum KeychainStore {
    private static func query(_ service: String, _ account: String) -> [CFString: Any] {
        [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: "com.ensignenterprises.runner.\(service)",
            kSecAttrAccount: account,
        ]
    }

    enum Found {
        case missing, unreadable
        case value(Data)
    }

    static func read(_ service: String, _ account: String) -> Found {
        var found: CFTypeRef?
        var search = query(service, account)
        search[kSecReturnData] = true
        switch SecItemCopyMatching(search as CFDictionary, &found) {
        case errSecSuccess: return (found as? Data).map(Found.value) ?? .unreadable
        case errSecItemNotFound: return .missing
        default: return .unreadable
        }
    }

    /// False when it couldn't be saved, also when there is one already.
    static func add(_ data: Data, _ service: String, _ account: String) -> Bool {
        var item = query(service, account)
        item[kSecValueData] = data
        item[kSecAttrAccessible] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        return SecItemAdd(item as CFDictionary, nil) == errSecSuccess
    }

    /// In one step, so a phone never loses the old one without having the new one.
    static func replace(_ data: Data, _ service: String, _ account: String) -> Bool {
        switch SecItemUpdate(query(service, account) as CFDictionary, [kSecValueData: data] as CFDictionary) {
        case errSecSuccess: true
        case errSecItemNotFound: add(data, service, account)
        default: false
        }
    }

    static func remove(_ service: String, _ account: String) { SecItemDelete(query(service, account) as CFDictionary) }

    /// The saved one, or a new one the first time. Nil when the Keychain can't be
    /// read: a new one each time would make this phone someone else each time.
    static func load<Value>(_ service: String, _ account: String, from read: (Data) -> Value?, or make: () -> (Value, Data)) -> Value? {
        switch self.read(service, account) {
        case .value(let data): return read(data)
        case .unreadable: return nil
        case .missing:
            let (new, data) = make()
            return add(data, service, account) ? new : nil
        }
    }
}

extension SigningKey {
    /// This phone's, which says who its owner is to friends.
    static func onThisPhone() -> SigningKey? {
        KeychainStore.load("friend-key", "signing", from: { SigningKey($0) }) {
            let new = SigningKey()
            return (new, new.saved)
        }
    }
}

extension LockingKey {
    /// This phone's, for what groups send it.
    static func onThisPhone() -> LockingKey? {
        KeychainStore.load("friend-key", "locking", from: { LockingKey($0) }) {
            let new = LockingKey()
            return (new, new.saved)
        }
    }
}
