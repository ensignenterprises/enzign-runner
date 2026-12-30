#if DEBUG
import Foundation
import RunnerCore
import RunnerSeal

extension GroupsModel {
    /// Not in any group. A made-up one answers every invite.
    static func forSamples() -> GroupsModel { GroupsModel(folder: .emptyForSamples("SampleGroups"), door: SampleDoor()) }
}

/// A group on the phone itself, for UI tests. Whoever uses the invite "HOST" is
/// its host, and with any other one they wait a moment until they are let in.
struct SampleDoor: GroupDoor {
    private let server = SampleGroupServer()

    func newKey() -> (secret: String, open: String) { ("secret", "nodekey:sample") }
    func link(to address: String, with secret: String) -> any GroupLink { SampleLink(server: server) }
}

private struct SampleLink: GroupLink {
    let server: SampleGroupServer
    func send(_ method: String, _ path: String, _ body: Data, seconds: Int) async throws -> (status: Int, body: Data) {
        // Long enough to see it.
        try await Task.sleep(for: .milliseconds(150))
        return try await server.answer(method, path, body)
    }
}

private actor SampleGroupServer {
    private struct Person {
        let keys: PhoneKeys, card: SignedText, pace: Double
    }

    private let id = UUID()
    private var name = "Sunday crew"
    private var people: [Person] = []
    private var newcomer: Person?
    private var me: (id: UUID, box: Data, card: [String: Any])?
    private var isHost = false
    /// The host takes a while to say yes.
    private var letInAt = Date.distantPast
    private var boxes: [[String: Any]] = []
    /// It never starts over.
    private var last = 0

    private func person(_ name: String, _ pace: Double) throws -> Person {
        let keys = PhoneKeys(signing: SigningKey(), locking: LockingKey())
        return Person(keys: keys, card: try GroupCard(id: keys.me, name: name, box: keys.box).signed(keys.seal), pace: pace)
    }

    private func json(_ value: Any) throws -> (status: Int, body: Data) { (200, try JSONSerialization.data(withJSONObject: value)) }
    private func entry(_ card: SignedText, isHost: Bool = false) throws -> [String: Any] {
        ["card": try JSONSerialization.jsonObject(with: card.data()), "host": isHost, "since": ""]
    }

    func answer(_ method: String, _ path: String, _ body: Data) throws -> (status: Int, body: Data) {
        switch (method, path.split(separator: "?")[0].split(separator: "/").dropFirst().first ?? "") {
        case ("POST", "join"):
            guard let request = try JSONSerialization.jsonObject(with: body) as? [String: Any], let card = request["card"] as? [String: Any],
                  let text = card["card"] as? String, let mine = try JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any],
                  let id = (mine["id"] as? String).flatMap(UUID.init), let box = (mine["box"] as? String).flatMap({ Data(base64Encoded: $0) }) else { return (400, Data()) }
            isHost = request["code"] as? String == "HOST"
            letInAt = .now + 12
            me = (id, box, card)
            people = [try person("Theo", 0.94), try person("Maya", 1.05)]
            newcomer = try person("Sam", 1)
            try fill()
            return try json(["group": self.id.uuidString, "address": "sample", "isIn": isHost])
        case ("GET", "group"):
            guard let me else { return (401, Data()) }
            guard isHost || .now > letInAt else { return try json(["id": id.uuidString, "name": name, "isIn": false]) }
            var members = try people.enumerated().map { try entry($0.element.card, isHost: !isHost && $0.offset == 0) }
            members.append(["card": me.card, "host": isHost, "since": ""])
            return try json(["id": id.uuidString, "name": name, "isIn": true, "members": members, "waiting": isHost ? try newcomer.map { [try entry($0.card)] } ?? [] : []])
        case ("PUT", "group"):
            name = (try JSONSerialization.jsonObject(with: body) as? [String: String])?["name"] ?? name
            return (204, Data())
        case ("PUT", "card"):
            if let card = try JSONSerialization.jsonObject(with: body) as? [String: Any] { me?.card = card }
            return (204, Data())
        case ("GET", "boxes"):
            let after = path.split(separator: "=").last.flatMap { Int($0) } ?? 0
            return try json(["boxes": boxes.filter { $0["number"] as? Int ?? 0 > after }, "more": false])
        case ("POST", "invites"):
            return try json(["link": "enzign-runner://join?addr=tcSample\(String(repeating: "x", count: 180))&code=ABCDEFGHIJKLMNOPQRSTUVWXYZ", "expires": ""])
        case ("POST", "members"):
            if let newcomer { people.append(newcomer) }
            newcomer = nil
            return (204, Data())
        case ("DELETE", "members"):
            let who = path.split(separator: "/").last.map(String.init) ?? ""
            people.removeAll { $0.keys.me.uuidString == who }
            if newcomer?.keys.me.uuidString == who { newcomer = nil }
            if me?.id.uuidString == who { me = nil }
            return (204, Data())
        default: return (204, Data())
        }
    }

    /// What the others did, signed and locked as real phones do it.
    private func fill() throws {
        guard let me else { return }
        boxes = []
        let trails = Array(SampleTrailSource.hiked().prefix(1))
        for person in people {
            for recording in SampleRunSource(hikesAlong: trails, pace: person.pace).everything() {
                let run = RunAnalysis(recording), outing = UUID()
                guard let shared = SharedOuting.make(
                    recording, run, choice: run.activity == .hike ? .usual(.hike) : ShareChoice(map: person.pace < 1),
                    by: .init(id: person.keys.me, name: person.pace < 1 ? "Theo" : "Maya"), id: outing, trail: run.activity == .hike ? trails.first : nil, key: PrivacyKeyStore.load()
                ) else { continue }
                let letter = GroupLetter(group: id, to: me.id, outing: outing, revision: 1, file: String(decoding: try shared.file(person.keys.seal), as: UTF8.self))
                let box = try person.keys.lock(
                    letter.signed(person.keys.seal).data(), for: me.box, with: GroupFormat.authenticated(group: id, from: person.keys.me, to: me.id, outing: outing)
                )
                last += 1
                boxes.append([
                    "number": last, "from": person.keys.me.uuidString, "outing": outing.uuidString, "revision": 1, "box": box.base64EncodedString(),
                ])
            }
        }
    }
}
#endif
