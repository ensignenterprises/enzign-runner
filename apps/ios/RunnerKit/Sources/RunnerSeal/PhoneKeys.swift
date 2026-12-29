#if canImport(CryptoKit)
import CryptoKit
import Foundation
import RunnerCore

/// A person's key for signing what they send. `docs/shared-outings.md` has the
/// format.
public struct SigningKey: Sendable {
    private let key: P256.Signing.PrivateKey

    public init() { key = P256.Signing.PrivateKey() }
    /// Nil when the bytes are no key.
    public init?(_ saved: Data) {
        guard let key = try? P256.Signing.PrivateKey(rawRepresentation: saved) else { return nil }
        self.key = key
    }

    /// Secret. Only for the Keychain.
    public var saved: Data { key.rawRepresentation }
    /// Who the key belongs to.
    public var person: UUID { Self.person(key.publicKey.x963Representation) }

    public func seal(_ text: Data) throws -> SharedOuting.Seal {
        SharedOuting.Seal(key: key.publicKey.x963Representation, signature: try key.signature(for: text).derRepresentation)
    }

    /// The person a seal belongs to. Nil when it wasn't made for this text.
    public static func owner(_ text: Data, _ seal: SharedOuting.Seal) -> UUID? {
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
}

/// A person's key for what is locked for them in a group. `docs/groups.md` has
/// the format.
public struct LockingKey: Sendable {
    private let key: P256.KeyAgreement.PrivateKey

    public init() { key = P256.KeyAgreement.PrivateKey() }
    public init?(_ saved: Data) {
        guard let key = try? P256.KeyAgreement.PrivateKey(rawRepresentation: saved) else { return nil }
        self.key = key
    }

    /// Secret. Only for the Keychain.
    public var saved: Data { key.rawRepresentation }
    public var publicKey: Data { key.publicKey.x963Representation }

    /// Twelve zeros are fine, because every box has a key of its own.
    private static let nonce = Data(count: 12)

    private static func secret(_ agreed: SharedSecret, once: Data, member: Data) -> SymmetricKey {
        agreed.hkdfDerivedSymmetricKey(
            using: SHA256.self, salt: GroupBox.salt(once: once, member: member), sharedInfo: GroupFormat.info, outputByteCount: 32
        )
    }

    /// Makes a box that only the member can open.
    public static func lock(_ plain: Data, for member: Data, with authenticated: Data) throws -> Data {
        try lock(plain, for: member, with: authenticated, once: LockingKey())
    }

    static func lock(_ plain: Data, for member: Data, with authenticated: Data, once: LockingKey) throws -> Data {
        let agreed = try once.key.sharedSecretFromKeyAgreement(with: P256.KeyAgreement.PublicKey(x963Representation: member))
        let locked = try AES.GCM.seal(
            plain, using: secret(agreed, once: once.publicKey, member: member), nonce: AES.GCM.Nonce(data: nonce), authenticating: authenticated
        )
        return GroupBox(once: once.publicKey, locked: locked.ciphertext, tag: locked.tag).data
    }

    /// Nil when it isn't for this key, or was changed on the way.
    public func unlock(_ data: Data, with authenticated: Data) -> Data? {
        guard let box = try? GroupBox(data), let once = try? P256.KeyAgreement.PublicKey(x963Representation: box.once),
              let agreed = try? key.sharedSecretFromKeyAgreement(with: once),
              let sealed = try? AES.GCM.SealedBox(nonce: AES.GCM.Nonce(data: Self.nonce), ciphertext: box.locked, tag: box.tag) else { return nil }
        return try? AES.GCM.open(sealed, using: Self.secret(agreed, once: box.once, member: publicKey), authenticating: authenticated)
    }
}

/// Both keys of this phone's owner.
public struct PhoneKeys: GroupKeys {
    private let signing: SigningKey
    private let locking: LockingKey

    public init(signing: SigningKey, locking: LockingKey) { (self.signing, self.locking) = (signing, locking) }

    public var me: UUID { signing.person }
    public var box: Data { locking.publicKey }
    public func seal(_ text: Data) throws -> SharedOuting.Seal { try signing.seal(text) }
    @Sendable public func owner(_ text: Data, _ seal: SharedOuting.Seal) -> UUID? { SigningKey.owner(text, seal) }
    public func lock(_ plain: Data, for member: Data, with authenticated: Data) throws -> Data { try LockingKey.lock(plain, for: member, with: authenticated) }
    public func unlock(_ box: Data, with authenticated: Data) -> Data? { locking.unlock(box, with: authenticated) }
}
#endif
