#if canImport(CryptoKit)
import Foundation
import RunnerCore
import Testing
@testable import RunnerSeal

/// These run only on a Mac, because Linux has no CryptoKit.
@Suite struct PhoneKeysTests {
    private struct Example: Decodable {
        struct Card: Codable { let version: Int, card: String, key: Data, signature: Data }
        struct Join: Decodable { let text: String, proof: Data }
        let group: UUID, outing: UUID, member: UUID, revision: UInt64
        let senderSigningKey: Data, senderCard: Card
        let memberBoxKey: Data, memberBoxPublicKey: Data
        let letter: String, envelope: String, onceKey: Data, authenticated: Data, box: Data
        let join: Join
    }

    private func example() throws -> Example {
        let root = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "../../../../..").standardizedFileURL
        return try JSONDecoder().decode(Example.self, from: Data(contentsOf: root.appending(path: "testdata/group-letter.json")))
    }

    /// The server's tests made it, in another language.
    @Test func opensTheExample() throws {
        let example = try example(), member = try #require(LockingKey(example.memberBoxKey)), sender = try #require(SigningKey(example.senderSigningKey))
        #expect(member.publicKey == example.memberBoxPublicKey)
        let plain = try #require(member.unlock(example.box, with: example.authenticated))
        #expect(plain == Data(example.envelope.utf8))
        let signed = try SignedText(plain, .letter)
        #expect(signed.text == example.letter)
        let letter = try #require(GroupLetter(signed, from: sender.person, owner: SigningKey.owner))
        #expect(letter.group == example.group && letter.to == example.member && letter.outing == example.outing && letter.revision == example.revision && letter.file == nil)
        let card = try #require(GroupCard(SignedText(JSONEncoder().encode(example.senderCard), .card), owner: SigningKey.owner))
        #expect(card.id == sender.person && card.name == "Theo")
        #expect(SigningKey.owner(Data(example.join.text.utf8), .init(key: example.senderCard.key, signature: example.join.proof)) == sender.person)
    }

    /// With the same key for one box, every byte is the same.
    @Test func locksLikeTheExample() throws {
        let example = try example(), once = try #require(LockingKey(example.onceKey))
        #expect(try LockingKey.lock(Data(example.envelope.utf8), for: example.memberBoxPublicKey, with: example.authenticated, once: once) == example.box)
    }

    @Test func onlyTheMemberOpensABox() throws {
        let maya = LockingKey(), theo = LockingKey(), plain = Data("hello".utf8), with = Data([1, 2, 3])
        let box = try LockingKey.lock(plain, for: maya.publicKey, with: with)
        #expect(maya.unlock(box, with: with) == plain && theo.unlock(box, with: with) == nil && maya.unlock(box, with: Data([1, 2])) == nil)
        #expect(try LockingKey.lock(plain, for: maya.publicKey, with: with) != box)
        for at in [0, 3, 70, box.count - 1] {
            var bad = box
            bad[at] ^= 1
            #expect(maya.unlock(bad, with: with) == nil, "\(at)")
        }
        #expect(maya.unlock(Data(), with: with) == nil && LockingKey(Data([1])) == nil)
        #expect(LockingKey(maya.saved)?.unlock(box, with: with) == plain)
    }

    @Test func signaturesBelongToOnePerson() throws {
        let key = SigningKey(), text = Data("hello".utf8), seal = try key.seal(text)
        #expect(SigningKey.owner(text, seal) == key.person && SigningKey.owner(Data("hullo".utf8), seal) == nil)
        #expect(SigningKey.owner(text, .init(key: try SigningKey().seal(text).key, signature: seal.signature)) == nil)
        #expect(SigningKey(key.saved)?.person == key.person && SigningKey(Data()) == nil)
    }
}
#endif
