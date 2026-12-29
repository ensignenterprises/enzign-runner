import Foundation

/// How phones in a group write to each other. `docs/groups.md` describes every
/// byte. This has everything but the cryptography, which the app adds, so it can
/// be tested on Linux.
public enum GroupFormat {
    public enum Problem: Error { case damaged }

    /// For HKDF.
    public static let info = Data("enzign-runner group 1".utf8)
    public static let largestBox = 512 << 10

    /// What a phone signs to join.
    public static func proof(code: String, tunnel: String) -> Data { Data("enzign-runner join 1\n\(code)\n\(tunnel)".utf8) }

    /// What a box can only be opened with, besides the key.
    public static func authenticated(group: UUID, from sender: UUID, to member: UUID, outing: UUID) -> Data {
        [group, sender, member, outing].reduce(into: Data()) { all, id in withUnsafeBytes(of: id.uuid) { all.append(contentsOf: $0) } }
    }
}

/// An invite link, such as from a QR code.
public struct GroupInvite: Equatable, Sendable {
    public let address: String
    public let code: String

    /// Nil when the link is something else.
    public init?(_ link: String) {
        guard link.utf8.count <= 8192, let parts = URLComponents(string: link.trimmingCharacters(in: .whitespacesAndNewlines)),
              parts.scheme?.lowercased() == "enzign-runner", parts.host == "join",
              let address = parts.queryItems?.first(where: { $0.name == "addr" })?.value, !address.isEmpty,
              let code = parts.queryItems?.first(where: { $0.name == "code" })?.value, !code.isEmpty else { return nil }
        (self.address, self.code) = (address, code)
    }
}

/// Text with a signature. It is kept as text, because the signature is about its
/// exact bytes.
public struct SignedText: Equatable, Sendable {
    public enum Kind: String, Sendable { case card, letter }

    private struct Key: CodingKey {
        let stringValue: String
        var intValue: Int? { nil }
        init(_ name: String) { stringValue = name }
        init?(stringValue: String) { self.stringValue = stringValue }
        init?(intValue: Int) { nil }
    }

    private struct File: Codable {
        var kind: Kind
        var text: String
        var seal: SharedOuting.Seal

        init(kind: Kind, text: String, seal: SharedOuting.Seal) { (self.kind, self.text, self.seal) = (kind, text, seal) }

        init(from decoder: any Decoder) throws {
            let values = try decoder.container(keyedBy: Key.self)
            guard try values.decode(Int.self, forKey: Key("version")) == 1, let kind = [Kind.card, .letter].first(where: { values.contains(Key($0.rawValue)) }) else {
                throw GroupFormat.Problem.damaged
            }
            self.kind = kind
            text = try values.decode(String.self, forKey: Key(kind.rawValue))
            seal = SharedOuting.Seal(key: try values.decode(Data.self, forKey: Key("key")), signature: try values.decode(Data.self, forKey: Key("signature")))
        }

        func encode(to encoder: any Encoder) throws {
            var values = encoder.container(keyedBy: Key.self)
            try values.encode(1, forKey: Key("version"))
            try values.encode(text, forKey: Key(kind.rawValue))
            try values.encode(seal.key, forKey: Key("key"))
            try values.encode(seal.signature, forKey: Key("signature"))
        }
    }

    public let kind: Kind
    public let text: String
    public let seal: SharedOuting.Seal

    public init(_ data: Data, _ kind: Kind) throws {
        guard let file = try? JSONDecoder().decode(File.self, from: data), file.kind == kind else { throw GroupFormat.Problem.damaged }
        (self.kind, text, seal) = (kind, file.text, file.seal)
    }

    init(_ value: some Encodable, _ kind: Kind, sealing seal: (Data) throws -> SharedOuting.Seal) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        let data = try encoder.encode(value)
        (self.kind, text, self.seal) = (kind, String(decoding: data, as: UTF8.self), try seal(data))
    }

    public func data() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return try encoder.encode(File(kind: kind, text: text, seal: seal))
    }

    /// Who signed it. Nil when the signature is wrong.
    func signer(_ owner: (Data, SharedOuting.Seal) -> UUID?) -> UUID? { owner(Data(text.utf8), seal) }
}

/// Who a member is, as they signed it.
public struct GroupCard: Equatable, Sendable {
    public let id: UUID
    public let name: String
    /// Their public key for locking.
    public let box: Data

    private struct Text: Codable {
        var version = 1
        var id: UUID
        var name: String
        var box: Data
    }

    public init(id: UUID, name: String, box: Data) { (self.id, self.name, self.box) = (id, name, box) }

    public func signed(_ seal: (Data) throws -> SharedOuting.Seal) throws -> SignedText {
        try SignedText(Text(id: id, name: name, box: box), .card, sealing: seal)
    }

    /// Nil unless everything in it is right.
    public init?(_ signed: SignedText, owner: (Data, SharedOuting.Seal) -> UUID?) {
        guard signed.kind == .card, let signer = signed.signer(owner), let text = try? JSONDecoder().decode(Text.self, from: Data(signed.text.utf8)),
              text.version == 1, text.id == signer, text.box.count == 65, text.box.first == 4,
              !text.name.contains("\n"), HikeFile.cleaned(text.name, longest: SharedOuting.longestName) == text.name else { return nil }
        self.init(id: text.id, name: text.name, box: text.box)
    }
}

/// One outing for one member, or that they shouldn't have it anymore.
public struct GroupLetter: Equatable, Sendable {
    public let group: UUID
    public let to: UUID
    public let outing: UUID
    public let revision: UInt64
    /// The signed file. Nil when it was taken back.
    public let file: String?

    private struct Text: Codable {
        var version = 1
        var group: UUID
        var to: UUID
        var outing: UUID
        var revision: UInt64
        var file: String?
    }

    public init(group: UUID, to: UUID, outing: UUID, revision: UInt64, file: String?) {
        (self.group, self.to, self.outing, self.revision, self.file) = (group, to, outing, revision, file)
    }

    public func signed(_ seal: (Data) throws -> SharedOuting.Seal) throws -> SignedText {
        try SignedText(Text(group: group, to: to, outing: outing, revision: revision, file: file), .letter, sealing: seal)
    }

    /// Nil unless it is signed by the sender.
    public init?(_ signed: SignedText, from sender: UUID, owner: (Data, SharedOuting.Seal) -> UUID?) {
        guard signed.kind == .letter, signed.signer(owner) == sender, let text = try? JSONDecoder().decode(Text.self, from: Data(signed.text.utf8)),
              text.version == 1, text.revision >= 1, text.revision <= UInt64(Int64.max) else { return nil }
        self.init(group: text.group, to: text.to, outing: text.outing, revision: text.revision, file: text.file)
    }
}

/// The parts of a box, before and after the cryptography.
public struct GroupBox: Equatable, Sendable {
    /// The public key that was made for it.
    public let once: Data
    /// What AES-GCM encrypted, without the nonce and the tag.
    public let locked: Data
    public let tag: Data

    public init(once: Data, locked: Data, tag: Data) { (self.once, self.locked, self.tag) = (once, locked, tag) }

    public init(_ data: Data) throws {
        let data = Data(data)
        guard data.count >= 82, data.count <= GroupFormat.largestBox, data[0] == 1, data[1] == 4 else { throw GroupFormat.Problem.damaged }
        self.init(once: data[1..<66], locked: data[66..<(data.count - 16)], tag: data[(data.count - 16)...])
    }

    public var data: Data { [1] + once + locked + tag }

    /// For HKDF.
    public static func salt(once: Data, member: Data) -> Data { once + member }
}
