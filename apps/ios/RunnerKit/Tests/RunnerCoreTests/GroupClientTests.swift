import Foundation
import Testing
@testable import RunnerCore

/// Made-up keys that only show who used them. A lock is the member's key in front
/// of the text.
private struct FakeKeys: GroupKeys {
    let me: UUID
    var box: Data { Data([4] + Array(me.uuidString.utf8) + [UInt8](repeating: 0, count: 28)) }

    func seal(_ text: Data) -> SharedOuting.Seal { .init(key: Data(me.uuidString.utf8), signature: Data("\(me) \(text.count)".utf8)) }
    @Sendable func owner(_ text: Data, _ seal: SharedOuting.Seal) -> UUID? {
        guard let person = UUID(uuidString: String(decoding: seal.key, as: UTF8.self)), seal.signature == Data("\(person) \(text.count)".utf8) else { return nil }
        return person
    }
    func lock(_ plain: Data, for member: Data, with authenticated: Data) -> Data { member + authenticated + plain }
    func unlock(_ data: Data, with authenticated: Data) -> Data? {
        let front = box + authenticated
        return data.starts(with: front) ? Data(data.dropFirst(front.count)) : nil
    }
}

/// A server as docs/groups.md describes it.
private actor FakeServer {
    struct Box { let number: UInt64, from: UUID, to: UUID, outing: UUID, revision: UInt64, body: Data }

    let id = UUID()
    var name = "Sunday crew"
    var cards: [UUID: [String: Any]] = [:]
    var host: UUID?
    var isIn: Set<UUID> = []
    var boxes: [Box] = []
    var count: UInt64 = 0
    /// Requests that arrive, whose answer is lost.
    var lostAnswers = 0
    var isOff = false
    /// As when its disk fails.
    var refusesCards = false
    var partSize = 100
    var log: [String] = []
    /// Members whose boxes don't exist, whatever the list says.
    var broken: Set<UUID> = []
    var since: [UUID: String] = [:]
    /// Runs right after someone asked for the group.
    var afterGroup: (@Sendable (isolated FakeServer) -> Void)?

    func set(_ edit: @Sendable (isolated FakeServer) -> Void) { edit(self) }

    func answer(_ caller: UUID, _ method: String, _ path: String, _ body: Data) throws -> (status: Int, body: Data) {
        guard !isOff else { throw URLError(.timedOut) }
        log.append("\(method) \(path.split(separator: "?")[0].split(separator: "/").prefix(2).joined(separator: "/"))")
        let answer = try handle(caller, method, path, body)
        if method == "PUT", lostAnswers > 0 {
            lostAnswers -= 1
            throw URLError(.networkConnectionLost)
        }
        return answer
    }

    private func json(_ value: Any) throws -> (status: Int, body: Data) { (200, try JSONSerialization.data(withJSONObject: value)) }

    private func handle(_ caller: UUID, _ method: String, _ path: String, _ body: Data) throws -> (status: Int, body: Data) {
        let parts = path.split(separator: "?"), way = parts[0].split(separator: "/").map(String.init)
        let query = parts.count > 1 ? parts[1].split(separator: "=").last.flatMap { UInt64($0) } ?? 0 : 0
        if way == ["v1", "join"] {
            let request = try JSONSerialization.jsonObject(with: body) as? [String: Any]
            guard request?["code"] as? String == "CODE", request?["proof"] != nil else { return (403, Data()) }
            cards[caller] = request?["card"] as? [String: Any]
            if host == nil { (host, isIn) = (caller, [caller]) }
            return try json(["group": id.uuidString, "address": "address", "isIn": isIn.contains(caller)])
        }
        guard cards[caller] != nil else { return (401, Data()) }
        if method == "GET", way == ["v1", "group"] {
            defer { afterGroup?(self); afterGroup = nil }
            var group: [String: Any] = ["id": id.uuidString.lowercased(), "name": name, "isIn": isIn.contains(caller)]
            if isIn.contains(caller) { group["members"] = isIn.map { ["card": cards[$0] ?? [:], "host": $0 == host, "since": since[$0] ?? "2026-12-29T12:00:00Z"] as [String: Any] } }
            if caller == host { group["waiting"] = cards.keys.filter { !isIn.contains($0) }.map { ["card": cards[$0] ?? [:], "since": ""] as [String: Any] } }
            return try json(group)
        }
        guard isIn.contains(caller) else { return (403, Data()) }
        switch (method, way.count > 1 ? way[1] : "") {
        case ("GET", "boxes"):
            let mine = boxes.filter { $0.to == caller && $0.number > query }.sorted { $0.number < $1.number }
            return try json([
                "boxes": mine.prefix(partSize).map { ["number": $0.number, "from": $0.from.uuidString.lowercased(), "outing": $0.outing.uuidString.lowercased(), "revision": $0.revision, "box": $0.body.base64EncodedString()] },
                "more": mine.count > partSize,
            ] as [String: Any])
        case ("PUT", "boxes"):
            guard let to = UUID(uuidString: way[2]), let outing = UUID(uuidString: way[3]), isIn.contains(to), !broken.contains(to) else { return (404, Data()) }
            if let old = boxes.first(where: { $0.from == caller && $0.to == to && $0.outing == outing }) {
                guard query > old.revision else { return (409, Data("{\"latest\":\(old.revision)}".utf8)) }
                boxes.removeAll { $0.number == old.number }
            }
            count += 1
            boxes.append(Box(number: count, from: caller, to: to, outing: outing, revision: query, body: body))
            return (204, Data())
        case ("POST", "members"):
            guard caller == host, let id = UUID(uuidString: way[2]) else { return (403, Data()) }
            isIn.insert(id)
            return (204, Data())
        case ("DELETE", "members"):
            guard let id = UUID(uuidString: way[2]), caller == host || caller == id else { return (403, Data()) }
            leave(id)
            return (204, Data())
        case ("POST", "invites"): return try json(["link": "enzign-runner://join?addr=a&code=CODE", "expires": ""])
        case ("PUT", "card"):
            guard !refusesCards else { return (500, Data()) }
            cards[caller] = try JSONSerialization.jsonObject(with: body) as? [String: Any]
            return (204, Data())
        default: return (400, Data())
        }
    }

    func leave(_ id: UUID) {
        isIn.remove(id)
        cards[id] = nil
        boxes.removeAll { $0.from == id || $0.to == id }
    }
}

private struct FakeLink: GroupLink {
    let server: FakeServer, me: UUID
    func send(_ method: String, _ path: String, _ body: Data, seconds: Int) async throws -> (status: Int, body: Data) { try await server.answer(me, method, path, body) }
}

private actor Store: GroupStore {
    var state: GroupState
    var isFull = false
    init(_ state: GroupState) { self.state = state }

    func change<Answer: Sendable>(_ edit: @Sendable (inout GroupState) -> Answer) throws -> Answer {
        var new = state
        let answer = edit(&new)
        if new != state, isFull { throw CocoaError(.fileWriteOutOfSpace) }
        state = new
        return answer
    }
    func fill(_ isFull: Bool) { self.isFull = isFull }
}

private struct Phone {
    let keys: FakeKeys, client: GroupClient, store: Store

    init(_ name: String, _ server: FakeServer) async throws {
        keys = FakeKeys(me: UUID())
        let link = FakeLink(server: server, me: keys.me), invite = try #require(GroupInvite("enzign-runner://join?addr=a&code=CODE"))
        client = GroupClient(link, keys: keys)
        store = Store(try await GroupClient.join(invite, as: name, now: Date(timeIntervalSince1970: 1_798_800_000), tunnel: "nodekey:x", over: link, keys: keys))
    }

    var outings: [SharedOuting] { get async { await store.state.outings } }

    func run(_ meters: Double = 4800, id: UUID = UUID()) throws -> SharedOuting {
        let recording = CourseRun(course: .loop).recording()
        return try #require(SharedOuting.make(recording, RunAnalysis(recording), choice: ShareChoice(flyover: true, heartRate: true), by: .init(id: keys.me, name: ""), id: id, key: PrivacyKey(value: 7)))
    }
}

@Suite struct GroupClientTests {
    /// A host and a member who was let in.
    private func two(_ server: FakeServer) async throws -> (host: Phone, maya: Phone) {
        let host = try await Phone("Rae", server), maya = try await Phone("Maya", server)
        #expect(try await maya.client.sync([maya.run()], with: maya.store).isEmpty)
        #expect(await !maya.store.state.isIn)
        #expect(await server.boxes.isEmpty)
        let waiting = try await host.client.refresh(host.store)
        #expect(waiting.map(\.name) == ["Maya"])
        try await host.client.approve(waiting[0].id)
        return (host, maya)
    }

    @Test func aRunGoesFromOnePhoneToAnother() async throws {
        let server = FakeServer(), (host, maya) = try await two(server), run = try maya.run()
        try await maya.client.sync([run], with: maya.store)
        #expect(await maya.store.state.name == "Sunday crew")
        #expect(await host.outings.isEmpty)
        try await host.client.sync([], with: host.store)
        let got = try #require(await host.outings.first)
        // Runs show only their time, and nothing more left the phone.
        #expect(got.id == run.id && got.by.name == "Maya" && got.meters == run.meters && !got.hasMap && got.heartRate == nil)
        // Nothing new, so nothing goes out.
        let before = await server.log.count
        try await maya.client.sync([run], with: maya.store)
        #expect(await server.log.dropFirst(before).allSatisfy { $0.hasPrefix("GET") })
        // Deleted here, and then there.
        try await maya.client.sync([], with: maya.store)
        try await host.client.sync([], with: host.store)
        #expect(await host.outings.isEmpty)
    }

    @Test func aLostAnswerDoesNoHarm() async throws {
        let server = FakeServer(), (host, maya) = try await two(server), run = try maya.run()
        await server.set { $0.lostAnswers = 1 }
        await #expect(throws: GroupProblem.unreachable) { try await maya.client.sync([run], with: maya.store) }
        // The server has it, but the owner wants it back by now.
        try await maya.client.sync([], with: maya.store)
        try await host.client.sync([], with: host.store)
        #expect(await host.outings.isEmpty)
        #expect(await server.boxes.count == 1)
        try await maya.client.sync([run], with: maya.store)
        try await host.client.sync([], with: host.store)
        #expect(await host.outings.map(\.id) == [run.id])
        await server.set { $0.isOff = true }
        await #expect(throws: GroupProblem.unreachable) { try await maya.client.sync([run], with: maya.store) }
    }

    /// Someone joins and sends right after this phone asked who is there.
    @Test func nothingIsLostWhenSomeoneJustJoined() async throws {
        let server = FakeServer(), (host, maya) = try await two(server)
        try await host.client.sync([], with: host.store)
        _ = try await host.store.change { $0.markSeen() }
        let theo = try await Phone("Theo", server), run = try theo.run(), mayas = try maya.run()
        try await maya.client.sync([mayas], with: maya.store)
        // Theo comes in between the two questions of the host's phone.
        let id = theo.keys.me, letter = try GroupLetter(group: server.id, to: host.keys.me, outing: run.id, revision: 5, file: String(decoding: run.showing(ShareChoice(), by: .init(id: id, name: "Theo")).file(theo.keys.seal), as: UTF8.self))
            .signed(theo.keys.seal).data()
        let box = theo.keys.lock(letter, for: host.keys.box, with: GroupFormat.authenticated(group: server.id, from: id, to: host.keys.me, outing: run.id))
        let to = host.keys.me, outing = run.id
        await server.set { server in
            server.afterGroup = { server in
                server.isIn.insert(id)
                server.count += 1
                server.boxes.append(.init(number: server.count, from: id, to: to, outing: outing, revision: 5, body: box))
            }
        }
        try await host.client.sync([], with: host.store)
        #expect(await Set(host.outings.map(\.id)) == [run.id, mayas.id])
        #expect(await host.store.state.members.filter(\.isNew).map(\.name) == ["Theo"])
    }

    @Test func manyComeInPartsAndDamagedOnesAreSkipped() async throws {
        let server = FakeServer(), (host, maya) = try await two(server)
        await server.set { $0.partSize = 2 }
        let runs = try (0..<5).map { _ in try maya.run() }
        try await maya.client.sync(.init(runs), with: maya.store)
        await server.set { server in
            let bad = server.boxes[1]
            server.boxes[1] = .init(number: bad.number, from: bad.from, to: bad.to, outing: bad.outing, revision: bad.revision, body: Data("x".utf8))
        }
        try await host.client.sync([], with: host.store)
        #expect(await host.outings.count == 4)
        #expect(await host.store.state.lastBox == 5)
    }

    @Test func aFullPhoneLosesNothing() async throws {
        let server = FakeServer(), (host, maya) = try await two(server), run = try maya.run()
        try await maya.client.sync([run], with: maya.store)
        try await host.client.refresh(host.store)
        await host.store.fill(true)
        await #expect(throws: GroupProblem.storage) { try await host.client.receive(host.store) }
        await #expect(throws: GroupProblem.storage) { try await host.client.send([host.run()], from: host.store) }
        #expect(await server.boxes.count == 1, "Nothing goes out that the phone can't remember")
        await host.store.fill(false)
        #expect(try await host.client.receive(host.store))
        #expect(await host.outings.map(\.id) == [run.id])
    }

    /// Someone leaves and is back before the other phone looks again.
    @Test func someoneWhoWasAwayGetsEverythingAgain() async throws {
        let server = FakeServer(), (host, maya) = try await two(server), run = try host.run()
        try await host.client.sync([run], with: host.store)
        try await maya.client.sync([], with: maya.store)
        #expect(await maya.outings.map(\.id) == [run.id])
        let id = maya.keys.me
        await server.set { server in
            let card = server.cards[id]
            server.leave(id)
            (server.cards[id], server.since[id]) = (card, "2026-12-30T12:00:00Z")
            server.isIn.insert(id)
        }
        // A phone that knows nothing anymore.
        let new = Store(GroupState(id: server.id, name: "", address: "", me: id, since: "2027-01-01"))
        try await maya.client.sync([], with: new)
        #expect(await new.state.outings.isEmpty)
        try await host.client.sync([run], with: host.store)
        try await maya.client.sync([], with: new)
        #expect(await new.state.outings.map(\.id) == [run.id])
    }

    /// A server that lists someone and doesn't know them can't keep the phone busy,
    /// and the others still get theirs.
    @Test func aMemberWhoIsNotThereHoldsUpNobody() async throws {
        let server = FakeServer(), (host, maya) = try await two(server), theo = try await Phone("Theo", server)
        try await host.client.approve(theo.keys.me)
        let runs = try (0..<3).map { _ in try host.run() }, id = maya.keys.me
        await server.set { $0.broken = [id] }
        await #expect(throws: GroupProblem.broken) { try await host.client.sync(.init(runs), with: host.store) }
        #expect(await server.log.count { $0 == "PUT v1/boxes" } == 5)
        try await theo.client.sync([], with: theo.store)
        #expect(await theo.outings.count == 3)
        await server.set { $0.broken = [] }
        try await host.client.sync(.init(runs), with: host.store)
        try await maya.client.sync([], with: maya.store)
        #expect(await maya.outings.count == 3)
    }

    /// The phone's clock is far behind, so the server has something newer of each.
    @Test func aWrongClockIsFine() async throws {
        let server = FakeServer(), (host, maya) = try await two(server), runs = try (0..<25).map { _ in try host.run() }
        try await host.client.sync([], with: host.store)
        let latest = UInt64(Date.now.timeIntervalSince1970 * 1000) + 3_600_000, from = host.keys.me, to = maya.keys.me
        await server.set { server in
            for run in runs { server.boxes.append(.init(number: 1, from: from, to: to, outing: run.id, revision: latest, body: Data())) }
        }
        try await host.client.sync(.init(runs), with: host.store)
        #expect(await host.store.state.tasks(.init(runs)).isEmpty)
    }

    @Test func onlyTheRealServerKnowsAPhone() async throws {
        let server = FakeServer(), (host, maya) = try await two(server), id = server.id
        #expect(try await maya.client.isKnown(in: id))
        #expect(try await !maya.client.isKnown(in: UUID()))
        try await host.client.remove(maya.keys.me)
        #expect(try await !maya.client.isKnown(in: id))
        await server.set { $0.isOff = true }
        await #expect(throws: GroupProblem.unreachable) { try await maya.client.isKnown(in: UUID()) }
    }

    @Test func leavingAndBeingRemoved() async throws {
        let server = FakeServer(), (host, maya) = try await two(server), run = try maya.run()
        try await maya.client.sync([run], with: maya.store)
        try await host.client.sync([], with: host.store)
        try await host.client.remove(maya.keys.me)
        await #expect(throws: GroupProblem.removed) { try await maya.client.sync([run], with: maya.store) }
        // The phone remembers it, whatever the server says once they are back.
        _ = try await maya.store.change { $0.comeBack(today: "2027-03-01") }
        #expect(await maya.store.state.since == "2027-03-01")
        try await host.client.sync([], with: host.store)
        #expect(await host.outings.isEmpty)
        #expect(await host.store.state.others.isEmpty)
        let bad = try #require(GroupInvite("enzign-runner://join?addr=a&code=OLD"))
        await #expect(throws: GroupProblem.usedInvite) {
            try await GroupClient.join(bad, as: "Maya", tunnel: "", over: FakeLink(server: server, me: maya.keys.me), keys: maya.keys)
        }
    }

    /// Everything that a server could make up.
    @Test func aServerThatLiesGetsNowhere() async throws {
        let server = FakeServer(), (host, maya) = try await two(server), run = try maya.run()
        try await maya.client.sync([run], with: maya.store)
        // The box of one outing as another one, or as from someone else.
        await server.set { server in
            let box = server.boxes[0]
            server.boxes = [
                .init(number: 1, from: box.from, to: box.to, outing: UUID(), revision: 9, body: box.body),
                .init(number: 2, from: box.to, to: box.to, outing: box.outing, revision: 9, body: box.body),
                .init(number: 3, from: UUID(), to: box.to, outing: box.outing, revision: 9, body: box.body),
            ]
            server.count = 3
        }
        try await host.client.sync([], with: host.store)
        #expect(await host.outings.isEmpty)
        #expect(await host.store.state.lastBox == 3)
        // A card that someone else signed.
        let stranger = UUID(), card = try GroupCard(id: stranger, name: "Fake", box: host.keys.box).signed(maya.keys.seal)
        let entry = ["version": 1, "card": card.text, "key": card.seal.key.base64EncodedString(), "signature": card.seal.signature.base64EncodedString()] as [String: any Sendable]
        await server.set { $0.cards[stranger] = entry; $0.isIn.insert(stranger) }
        try await host.client.refresh(host.store)
        #expect(await host.store.state.member(stranger) == nil)
        #expect(await host.store.state.members.count == 2)
    }

    /// They mistyped it. Results they sent before have the new name, too.
    @Test func someoneTakesAnotherName() async throws {
        let server = FakeServer(), (rae, maya) = try await two(server)
        let mine = GroupState.Mine([try maya.run()])
        try await maya.client.sync(mine, with: maya.store)
        try await rae.client.sync([], with: rae.store)
        _ = try await rae.store.change { $0.markSeen() }
        // The group is off. The new name shows on this phone already.
        await server.set { $0.isOff = true }
        _ = try await maya.store.change { $0.call(me: "Mia") }
        await #expect(throws: GroupProblem.unreachable) { try await maya.client.look(maya.store) }
        #expect(await maya.store.state.myName == "Mia")
        await server.set { $0.isOff = false }
        try await maya.client.look(maya.store)
        let known = await maya.store.state
        #expect(known.member(maya.keys.me)?.name == "Mia")
        try await rae.client.sync([], with: rae.store)
        let seen = await rae.store.state
        #expect(seen.outings.map(\.by.name) == ["Mia"] && seen.others.allSatisfy { !$0.isNew })
        // Only once.
        await server.set { $0.log = [] }
        try await maya.client.sync(mine, with: maya.store)
        #expect(await server.log.allSatisfy { !$0.hasPrefix("PUT") })
        // The server has a problem of its own. Results don't wait, and it is tried again.
        await server.set { $0.refusesCards = true }
        _ = try await maya.store.change { $0.call(me: "Maya") }
        let second = try maya.run()
        try await maya.client.sync([second], with: maya.store)
        #expect(await server.boxes.contains { $0.outing == second.id })
        await server.set { $0.refusesCards = false }
        // An older name arrives after the newer one.
        try await maya.client.look(maya.store)
        try await maya.client.setName("Mia")
        try await maya.client.look(maya.store)
        #expect(await maya.store.state.member(maya.keys.me)?.name == "Maya")
    }

    /// Someone who waits isn't allowed to, so it goes out once they are in.
    @Test func aNewNameWaitsForTheHost() async throws {
        let server = FakeServer(), rae = try await Phone("Rae", server), maya = try await Phone("Mya", server)
        try await rae.client.refresh(rae.store)
        _ = try await maya.store.change { $0.call(me: "Maya") }
        try await maya.client.look(maya.store)
        let asked = await maya.store.state
        #expect(asked.myName == "Maya" && !asked.isIn)
        try await rae.client.approve(maya.keys.me)
        try await maya.client.look(maya.store)
        try await rae.client.refresh(rae.store)
        #expect(await rae.store.state.others.map(\.name) == ["Maya"])
    }

    @Test func aGroupStaysInItsFile() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        #expect(try GroupKeeper.all(in: folder).groups.isEmpty)
        let state = GroupState(id: UUID(), name: "Sunday crew", address: "a", me: UUID(), since: "2027-01-01")
        let keeper = GroupKeeper(state, in: folder) { _ in }
        try await keeper.save()
        try await keeper.change { $0.choose(.init(run: nil), for: state.me) }
        let saved = try GroupKeeper.all(in: folder).groups
        #expect(saved.count == 1)
        #expect(saved.first?.choice(for: state.me).run == nil)
        // The owner leaves while something still runs, which must not bring it back.
        await keeper.retire()
        await #expect(throws: GroupKeeper.Retired.self) { try await keeper.change { $0.choice = .init(run: nil) } }
        var left = try #require(saved.first)
        left.leave(today: "2027-01-02")
        try GroupKeeper.save(left, in: folder)
        await #expect(throws: GroupKeeper.Retired.self) { try await keeper.save() }
        #expect(try GroupKeeper.all(in: folder).groups == [left])
        // What was chosen there is lost, and the app has to know.
        let broken = UUID()
        try Data("{".utf8).write(to: folder.appending(path: "group-\(broken.uuidString).json"))
        let found = try GroupKeeper.all(in: folder)
        #expect(found.groups == [left] && found.damaged == [broken])
        let server = FakeServer(), phone = try await Phone("Rae", server)
        await #expect(throws: GroupProblem.removed) { try await phone.client.refresh(keeper) }
    }
}
