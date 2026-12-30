import Foundation

/// A tunnel to one address.
public protocol GroupLink: Sendable {
    func send(_ method: String, _ path: String, _ body: Data, seconds: Int) async throws -> (status: Int, body: Data)
}

/// This phone's keys, and what they can do.
public protocol GroupKeys: Sendable {
    var me: UUID { get }
    /// The public key that others lock with.
    var box: Data { get }
    func seal(_ text: Data) throws -> SharedOuting.Seal
    @Sendable func owner(_ text: Data, _ seal: SharedOuting.Seal) -> UUID?
    /// Makes a whole box for someone.
    func lock(_ plain: Data, for member: Data, with authenticated: Data) throws -> Data
    /// Nil when it isn't for this phone, or was changed on the way.
    func unlock(_ box: Data, with authenticated: Data) -> Data?
}

/// Where the state of a group is kept. Every change is on disk before it returns.
public protocol GroupStore: Sendable {
    func change<Answer: Sendable>(_ edit: @Sendable (inout GroupState) -> Answer) async throws -> Answer
}

public enum GroupProblem: Error, Equatable, Sendable {
    /// Nobody answers. The host's computer may be off.
    case unreachable
    /// The host removed this phone, or the group is gone.
    case removed
    case refused
    /// The invite was used already, or is too old.
    case usedInvite
    case full
    /// The answer makes no sense.
    case broken
    /// The phone's storage is full.
    case storage
}

/// Talks to a group's server as `docs/groups.md` says.
public struct GroupClient: Sendable {
    private let link: any GroupLink
    private let keys: any GroupKeys

    public init(_ link: any GroupLink, keys: any GroupKeys) { (self.link, self.keys) = (link, keys) }

    private func ask(_ method: String, _ path: String, _ body: Data = Data(), seconds: Int = 30) async throws(GroupProblem) -> Data {
        let answer: (status: Int, body: Data)
        do { answer = try await link.send(method, path, body, seconds: seconds) } catch { throw .unreachable }
        switch answer.status {
        case 200, 204: return answer.body
        case 401: throw .removed
        case 403, 404: throw .refused
        case 409: throw .refused
        case 413, 507: throw .full
        default: throw .broken
        }
    }

    private static func read<Value: Decodable>(_ type: Value.Type, _ data: Data) throws(GroupProblem) -> Value {
        do { return try JSONDecoder().decode(type, from: data) } catch { throw .broken }
    }

    // MARK: Joining

    /// Uses an invite. `link` goes to the invite's address, and `tunnel` is the
    /// public key it uses, which stays the same for the group.
    public static func join(
        _ invite: GroupInvite, as name: String, now: Date = .now, zone: TimeZone = .current, tunnel: String, over link: any GroupLink, keys: any GroupKeys
    ) async throws(GroupProblem) -> GroupState {
        let today = SharedOuting.day(of: now, in: zone)
        struct Request: Encodable { let code: String, card: Card, proof: Data }
        struct Card: Codable { let version: Int, card: String, key: Data, signature: Data }
        struct Joined: Decodable { let group: UUID, address: String, isIn: Bool }
        let body: Data
        do {
            let card = try GroupCard(id: keys.me, name: name, box: keys.box).signed(keys.seal)
            body = try JSONEncoder().encode(Request(
                code: invite.code, card: Card(version: 1, card: card.text, key: card.seal.key, signature: card.seal.signature),
                proof: try keys.seal(GroupFormat.proof(code: invite.code, tunnel: tunnel)).signature
            ))
        } catch { throw .broken }
        let answer: (status: Int, body: Data)
        do { answer = try await link.send("POST", "/v1/join", body, seconds: 40) } catch { throw .unreachable }
        switch answer.status {
        case 200: break
        case 403: throw .usedInvite
        case 507: throw .full
        default: throw .broken
        }
        let joined = try read(Joined.self, answer.body)
        return GroupState(id: joined.group, name: "", address: joined.address, me: keys.me, since: today, zone: zone)
    }

    // MARK: Members

    /// Someone who waits for the host.
    public struct Waiting: Equatable, Identifiable, Sendable {
        public let id: UUID
        public let name: String
    }

    private struct Group: Decodable {
        struct Entry: Decodable { let card: Card, host: Bool?, since: String? }
        struct Card: Codable { let version: Int, card: String, key: Data, signature: Data }
        let id: UUID, name: String, isIn: Bool, members: [Entry]?, waiting: [Entry]?
    }

    private func card(_ entry: Group.Entry) -> GroupCard? {
        guard let data = try? JSONEncoder().encode(entry.card), let signed = try? SignedText(data, .card) else { return nil }
        return GroupCard(signed, owner: keys.owner)
    }

    /// Asks who is in the group. The host also learns who waits.
    @discardableResult public func refresh(
        _ store: some GroupStore, zone: TimeZone = .current
    ) async throws(GroupProblem) -> [Waiting] {
        // Now, because the phone can be elsewhere when the answer comes.
        let answer: Data, today = SharedOuting.day(of: .now, in: zone)
        do { answer = try await ask("GET", "/v1/group") } catch {
            // For when they come back. Not worth another problem now.
            if error == .removed { try? await store.change { $0.markRemoved() } }
            throw error
        }
        let group = try Self.read(Group.self, answer)
        let members = (group.members ?? []).compactMap { entry in card(entry).map { (card: $0, isHost: entry.host == true, since: entry.since ?? "") } }
        let isRight = try await change(store) { state in
            guard state.id == group.id else { return false }
            state.update(name: HikeFile.cleaned(group.name.replacingOccurrences(of: "\n", with: " "), longest: SharedOuting.longestName) ?? "", isIn: group.isIn, members: members, today: today, zone: zone)
            return true
        }
        guard isRight else { throw .broken }
        return (group.waiting ?? []).compactMap(card).map { Waiting(id: $0.id, name: $0.name) }
    }

    private func change<Answer: Sendable>(_ store: some GroupStore, _ edit: @Sendable (inout GroupState) -> Answer) async throws(GroupProblem) -> Answer {
        do { return try await store.change(edit) } catch { throw error is GroupKeeper.Retired ? .removed : .storage }
    }

    /// Asks who is in the group, and first tells it what the owner is called now, if
    /// that is new. Someone who waits can only do that once they are in.
    @discardableResult public func look(_ store: some GroupStore) async throws(GroupProblem) -> [Waiting] {
        let waiting = try await refresh(store)
        let (isIn, name, old) = try await change(store) { ($0.isIn, $0.newName, $0.member($0.me)?.name) }
        guard isIn, let name else { return waiting }
        if name != old {
            do { try await setName(name) } catch {
                // The server will never take it, and asking again would hold up the rest.
                if error == .broken { try await change(store) { $0.knows(name) } }
                throw error
            }
        }
        try await change(store) { $0.knows(name) }
        return name == old ? waiting : try await refresh(store)
    }

    /// Whether this phone is in a certain group, or waits for it. An invite only
    /// says so, and the server at the group's own address knows.
    public func isKnown(in id: UUID) async throws(GroupProblem) -> Bool {
        do { return try Self.read(Group.self, try await ask("GET", "/v1/group")).id == id } catch .removed { return false }
    }

    /// For the host: a link for one more person.
    public func invite(minutes: Int) async throws(GroupProblem) -> String {
        struct Invite: Decodable { let link: String }
        let link = try Self.read(Invite.self, try await ask("POST", "/v1/invites", Data("{\"minutes\":\(minutes)}".utf8), seconds: 40)).link
        guard GroupInvite(link) != nil else { throw .broken }
        return link
    }

    public func approve(_ id: UUID) async throws(GroupProblem) { _ = try await ask("POST", "/v1/members/\(id.uuidString)/approve") }
    /// Someone else for the host, or oneself.
    public func remove(_ id: UUID) async throws(GroupProblem) { _ = try await ask("DELETE", "/v1/members/\(id.uuidString)") }

    public func rename(_ name: String) async throws(GroupProblem) {
        guard let body = try? JSONEncoder().encode(["name": name]) else { throw .broken }
        _ = try await ask("PUT", "/v1/group", body)
    }

    public func setName(_ name: String) async throws(GroupProblem) {
        guard let card = try? GroupCard(id: keys.me, name: name, box: keys.box).signed(keys.seal).data() else { throw .broken }
        _ = try await ask("PUT", "/v1/card", card)
    }

    // MARK: Reading

    private struct Boxes: Decodable {
        struct Box: Decodable, Sendable { let number: UInt64, from: UUID, outing: UUID, box: Data }
        let boxes: [Box], more: Bool
    }

    /// Takes out everything that came. Says whether something new counts.
    @discardableResult public func receive(_ store: some GroupStore) async throws(GroupProblem) -> Bool {
        var isNew = false, more = true
        while more {
            guard !Task.isCancelled else { return isNew }
            let (id, last) = try await change(store) { ($0.id, $0.lastBox) }
            let part = try Self.read(Boxes.self, try await ask("GET", "/v1/boxes?after=\(last)", seconds: 60))
            // A server that sends the same again would never end.
            guard part.boxes.allSatisfy({ $0.number > last }), !part.more || !part.boxes.isEmpty else { throw .broken }
            let boxes = part.boxes.sorted { $0.number < $1.number }.map { (box: $0, letter: open($0, in: id)) }, owner = keys.owner
            var at = 0, hasAsked = false
            while at < boxes.count {
                // All of them at once, up to one from someone unknown.
                let start = at, isLastTry = hasAsked
                let (next, hasNew) = try await change(store) { state -> (Int, Bool) in
                    var hasNew = false
                    for index in start..<boxes.count {
                        let (box, letter) = boxes[index]
                        switch state.read(box: box.number, from: box.from, outing: box.outing, letter: letter, isLastTry: isLastTry, file: { try SharedOuting.read($0, owner: owner) }) {
                        case .read: hasNew = true
                        case .ignored: break
                        case .unknownSender: return (index, hasNew)
                        }
                    }
                    return (boxes.count, hasNew)
                }
                (at, isNew) = (next, isNew || hasNew)
                if at < boxes.count {
                    try await refresh(store)
                    hasAsked = true
                }
            }
            more = part.more
        }
        return isNew
    }

    private func open(_ box: Boxes.Box, in group: UUID) -> GroupLetter? {
        let authenticated = GroupFormat.authenticated(group: group, from: box.from, to: keys.me, outing: box.outing)
        guard let plain = keys.unlock(box.box, with: authenticated), let signed = try? SignedText(plain, .letter) else { return nil }
        return GroupLetter(signed, from: box.from, owner: keys.owner)
    }

    // MARK: Sending

    private struct Newer: Decodable { let latest: UInt64 }

    /// Sends what members should have and don't, and takes back the rest.
    public func send(_ mine: GroupState.Mine, from store: some GroupStore) async throws(GroupProblem) {
        var tooLarge: Set<UUID> = []
        // How often the server said no, for a member and for one of their boxes.
        var missing: [UUID: Int] = [:], refused: [UUID: [UUID: Int]] = [:]
        while true {
            let tasks = try await change(store) { $0.tasks(mine) }
                .filter { !tooLarge.contains($0.outing) && missing[$0.member] ?? 0 < 2 }
            if tasks.isEmpty { break }
            for (member, outing) in tasks.map({ ($0.member, $0.outing) }) where missing[member] ?? 0 < 2 {
                guard !Task.isCancelled else { return }
                // Looks again, because the owner can change their mind while
                // letters go out.
                let next = try await change(store) { state -> (task: GroupState.Task, group: UUID, box: Data, name: String, revision: UInt64)? in
                    guard let to = state.member(member), let task = state.task(for: member, outing, mine) else { return nil }
                    return (task, state.id, to.box, state.member(state.me)?.name ?? "", state.begin(task))
                }
                guard let next else { continue }
                guard let box = box(next.task, group: next.group, member: next.box, name: next.name, revision: next.revision) else {
                    tooLarge.insert(outing)
                    continue
                }
                let answer: (status: Int, body: Data)
                do {
                    answer = try await link.send("PUT", "/v1/boxes/\(member.uuidString)/\(outing.uuidString)?revision=\(next.revision)", box, seconds: 60)
                } catch { throw .unreachable }
                switch answer.status {
                case 204: try await change(store) { $0.finish(next.task, revision: next.revision) }
                case 401: throw .removed
                case 404:
                    // They left a moment ago, or are back already.
                    missing[member, default: 0] += 1
                    try await refresh(store)
                case 409:
                    let latest = try Self.read(Newer.self, answer.body).latest
                    refused[member, default: [:]][outing, default: 0] += 1
                    guard refused[member]?[outing] ?? 0 < 5, try await change(store, { $0.skip(next.task, to: latest) }) else { throw .broken }
                case 507: throw .full
                default: throw .broken
                }
            }
        }
        // The others got theirs.
        let gone = Set(missing.filter { $0.value > 1 }.keys)
        if try await change(store, { state in state.others.contains { gone.contains($0.id) } }) { throw .broken }
    }

    /// The whole outing if it fits, or else less of it. Nil when even that is too
    /// large.
    private func box(_ task: GroupState.Task, group: UUID, member: Data, name: String, revision: UInt64) -> Data? {
        let authenticated = GroupFormat.authenticated(group: group, from: keys.me, to: task.member, outing: task.outing)
        func box(_ outing: SharedOuting?) -> Data? {
            var file: String?
            if let outing {
                guard let data = try? outing.file(keys.seal) else { return nil }
                file = String(decoding: data, as: UTF8.self)
            }
            guard let letter = try? GroupLetter(group: group, to: task.member, outing: task.outing, revision: revision, file: file).signed(keys.seal).data(),
                  let box = try? keys.lock(letter, for: member, with: authenticated), box.count <= GroupFormat.largestBox else { return nil }
            return box
        }
        guard let content = task.content else { return box(nil) }
        let me = SharedOuting.Person(id: keys.me, name: name.isEmpty ? content.by.name : name), hasRate = content.heartRate != nil
        for choice in [ShareChoice(flyover: true, heartRate: hasRate), ShareChoice(map: true, heartRate: hasRate), ShareChoice(heartRate: hasRate)] {
            if let box = box(content.showing(choice, by: me)) { return box }
        }
        return nil
    }

    /// Everything: who is there, what came, and what is to go.
    @discardableResult public func sync(_ mine: GroupState.Mine, with store: some GroupStore) async throws(GroupProblem) -> [Waiting] {
        let waiting = try await look(store)
        guard try await change(store, { $0.isIn }) else { return waiting }
        try await receive(store)
        try await send(mine, from: store)
        return waiting
    }
}
