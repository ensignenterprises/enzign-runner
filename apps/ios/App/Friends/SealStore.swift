import CryptoKit
import Foundation
import RunnerCore
import Security

/// This phone's key for signing what it sends to friends. It stays in the
/// Keychain, and never syncs or moves to another device.
struct SealStore: Sendable {
    /// Such as for a made-up friend in UI tests.
    private let key: P256.Signing.PrivateKey

    init() { key = P256.Signing.PrivateKey() }
    private init(key: P256.Signing.PrivateKey) { self.key = key }

    /// Who the key belongs to.
    var person: UUID { Self.person(key.publicKey.x963Representation) }

    func seal(_ text: Data) throws -> SharedOuting.Seal {
        SharedOuting.Seal(key: key.publicKey.x963Representation, signature: try key.signature(for: text).derRepresentation)
    }

    /// The person a seal belongs to. Nil when it wasn't made for this text.
    static func owner(_ text: Data, _ seal: SharedOuting.Seal) -> UUID? {
        guard let key = try? P256.Signing.PublicKey(x963Representation: seal.key),
              let signature = try? P256.Signing.ECDSASignature(derRepresentation: seal.signature),
              key.isValidSignature(signature, for: text) else { return nil }
        return person(key.x963Representation)
    }

    /// The first half of the key's SHA-256. Nobody can find another key with the
    /// same one.
    private static func person(_ key: Data) -> UUID {
        let hash = Array(SHA256.hash(data: key).prefix(16))
        return hash.withUnsafeBytes { UUID(uuid: $0.loadUnaligned(as: uuid_t.self)) }
    }

    // MARK: Keychain

    private static var query: [CFString: Any] {
        [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: "com.ensignenterprises.runner.friend-key",
            kSecAttrAccount: "signing",
        ]
    }

    /// Nil when the Keychain can't be read. Nothing can be sent then: with a new
    /// key each time, friends would see another person each time.
    static func load() -> SealStore? {
        var found: CFTypeRef?
        var search = query
        search[kSecReturnData] = true
        let status = SecItemCopyMatching(search as CFDictionary, &found)
        if status == errSecSuccess {
            return (found as? Data).flatMap { try? P256.Signing.PrivateKey(rawRepresentation: $0) }.map(SealStore.init(key:))
        }
        guard status == errSecItemNotFound else { return nil }

        let new = SealStore()
        var item = query
        item[kSecValueData] = new.key.rawRepresentation
        item[kSecAttrAccessible] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        return SecItemAdd(item as CFDictionary, nil) == errSecSuccess ? new : nil
    }
}
