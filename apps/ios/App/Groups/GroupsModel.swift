import Foundation
import Observation
import OSLog
import RunnerCore
import RunnerSeal

/// The groups this phone is in. It keeps a copy of each for the screens.
@MainActor @Observable
final class GroupsModel {
    private struct Open {
        let keeper: GroupKeeper
        let client: GroupClient
        /// What an old one still says after its group was left doesn't count.
        let number: UUID
    }

    private(set) var groups: [GroupState] = []
    /// Who waits for the host, by group.
    private(set) var waiting: [UUID: [GroupClient.Waiting]] = [:]
    /// What went wrong the last time, by group.
    private(set) var problems: [UUID: GroupProblem] = [:]
    private(set) var working: Set<UUID> = []

    private var open: [UUID: Open] = [:]
    /// Groups to look at again after what runs now.
    private var again: Set<UUID> = []
    private var leaving: Set<UUID> = []
    /// What is still known about groups that were left.
    private var past: [UUID: GroupState] = [:]
    /// Groups that were left while their server was off. It hears it later. Each
    /// time someone leaves has its own number: they can come back and leave again
    /// meanwhile.
    private var goodbyes: [UUID: UUID] = [:]
    /// Groups whose file was damaged.
    private var damaged: Set<UUID> = []
    private var keys: PhoneKeys?
    private var isLoaded = false
    private let folder: URL
    private let door: any GroupDoor
    /// Stays on the phone, and never includes a person or a run.
    private let log = Logger(subsystem: "com.ensignenterprises.runner", category: "groups")

    init(folder: URL, door: any GroupDoor) {
        (self.folder, self.door) = (folder, door)
        load()
    }

    static func onThisPhone() -> GroupsModel { GroupsModel(folder: .privateFolder("Groups"), door: TunnelDoor()) }

    /// Again when the phone was locked the first time.
    func load() {
        guard !isLoaded else { return }
        guard let signing = SigningKey.onThisPhone(), let locking = LockingKey.onThisPhone(), let saved = try? GroupKeeper.all(in: folder) else {
            return log.error("Groups can't be read")
        }
        (keys, isLoaded, damaged) = (PhoneKeys(signing: signing, locking: locking), true, saved.damaged)
        for state in saved.groups {
            if state.leftOn != nil {
                past[state.id] = state
                if case .value = KeychainStore.read("group-tunnel", state.id.uuidString) { goodbyes[state.id] = UUID() }
            } else if !start(state) {
                log.error("A group has no key anymore")
            }
        }
    }

    func group(_ id: UUID) -> GroupState? { groups.first { $0.id == id } }

    /// What members sent, each once.
    var outings: [SharedOuting] {
        var seen: Set<SharedOuting.Key> = []
        return groups.flatMap(\.outings).filter { seen.insert($0.key).inserted }
    }

    func outing(_ key: SharedOuting.Key) -> SharedOuting? { groups.lazy.compactMap { $0.outings.first { $0.key == key } }.first }

    // MARK: Opening

    /// Shows a saved group, and opens the way to it when its key is there.
    private func start(_ state: GroupState) -> Bool {
        show(state)
        guard let client = savedClient(state) else { return false }
        open[state.id] = opened(state, client)
        return true
    }

    private func savedClient(_ state: GroupState) -> GroupClient? {
        guard case .value(let secret) = KeychainStore.read("group-tunnel", state.id.uuidString) else { return nil }
        return client(to: state.address, with: String(decoding: secret, as: UTF8.self))
    }

    private func client(to address: String, with secret: String) -> GroupClient? {
        guard let keys, let link = try? door.link(to: address, with: secret) else { return nil }
        return GroupClient(link, keys: keys)
    }

    private func opened(_ state: GroupState, _ client: GroupClient) -> Open {
        let id = state.id, number = UUID()
        let keeper = GroupKeeper(state, in: folder) { [weak self] new in
            Task { @MainActor [weak self] in if let self, open[id]?.number == number { show(new) } }
        }
        return Open(keeper: keeper, client: client, number: number)
    }

    private func show(_ state: GroupState) {
        if let index = groups.firstIndex(where: { $0.id == state.id }) { groups[index] = state } else { groups.append(state) }
    }

    /// Uses an invite, and returns the group's id.
    func join(_ invite: GroupInvite, as name: String) async throws(GroupProblem) -> UUID {
        load()
        guard let keys else { throw .storage }
        let secret: String, joined: GroupState, zone = TimeZone.current
        do {
            let key = try door.newKey(), link = try door.link(to: invite.address, with: key.secret)
            secret = key.secret
            joined = try await GroupClient.join(invite, as: name, zone: zone, tunnel: key.open, over: link, keys: keys)
        } catch let problem as GroupProblem { throw problem } catch { throw .broken }
        let id = joined.id, today = joined.since
        guard let client = client(to: joined.address, with: secret) else { throw .broken }
        // Someone with a new key is another person, and starts from nothing.
        let before = group(id) ?? past[id].flatMap { $0.me == joined.me ? $0 : nil }
        if let before {
            // Someone came back. But anyone can make an invite that claims to be
            // for this group, to get what the owner shares there, or to make the
            // phone lose its way. So it has to be the same server, which has to
            // know the new key before that takes the old one's place.
            guard !leaving.contains(id), before.me == joined.me, before.address == joined.address, try await client.isKnown(in: id) else { throw .refused }
        }
        guard !leaving.contains(id) else { throw .refused }
        // The same keeper, because two would overwrite each other's file. And what
        // is there now, because the owner can have left in the meantime.
        var state = before == nil ? joined : group(id) ?? past[id] ?? joined
        // Nobody knows what the owner had switched off here, so they choose again.
        if before == nil, damaged.contains(id) { state.choice = .init(run: nil, hike: nil) }
        let new = open[id].map { Open(keeper: $0.keeper, client: client, number: $0.number) } ?? opened(state, client)
        guard KeychainStore.replace(Data(secret.utf8), "group-tunnel", id.uuidString) else { throw .storage }
        // From here on the key is for the group, and not for saying goodbye.
        goodbyes[id] = nil
        do {
            if before == nil { try await new.keeper.save() } else { try await new.keeper.change { 
                $0.comeBack(today: today, zone: zone)
                $0.call(me: name)
            } }
        } catch {
            if group(id) == nil { KeychainStore.remove("group-tunnel", id.uuidString) }
            throw .storage
        }
        guard !leaving.contains(id) else { throw .refused }
        (open[id], past[id], problems[id]) = (new, nil, nil)
        damaged.remove(id)
        show(await new.keeper.state)
        return id
    }

    // MARK: Keeping up

    /// What the owner did, for one group. Nil while the phone doesn't know it.
    typealias Mine = @MainActor (GroupState) async -> GroupState.Mine?

    /// Whether there is anything to do when the app opens.
    var hasWork: Bool { !groups.isEmpty || !goodbyes.isEmpty }

    /// All at the same time, because one that doesn't answer takes a while.
    func syncAll(_ mine: @escaping Mine) async {
        load()
        for id in goodbyes.keys { Task { await sayGoodbye(id) } }
        for work in groups.map({ group in Task { await sync(group.id, mine) } }) { await work.value }
    }

    /// Asks who is there, takes out what came, and sends what is missing.
    func sync(_ id: UUID, _ mine: @escaping Mine) async {
        // On its own, because a page that closes must not stop it halfway.
        await Task { await run(id, mine) }.value
    }

    private func run(_ id: UUID, _ mine: @escaping Mine) async {
        guard open[id] != nil else { return }
        guard working.insert(id).inserted else { again.insert(id); return }
        defer { working.remove(id) }
        repeat {
            again.remove(id)
            guard let group = open[id] else { return }
            var problem: GroupProblem?
            do throws(GroupProblem) {
                list(try await group.client.look(group.keeper), of: group, id)
                if await group.keeper.state.isIn {
                    try await group.client.receive(group.keeper)
                    if let mine = await mine(await group.keeper.state) { try await group.client.send(mine, from: group.keeper) }
                }
            } catch {
                log.error("A group couldn't be reached: \(String(describing: error), privacy: .public)")
                problem = error
            }
            // It may have been left while this ran.
            guard open[id]?.number == group.number else { return }
            problems[id] = problem
            if problem != nil { return }
        } while again.contains(id)
    }

    private func list(_ new: [GroupClient.Waiting], of group: Open, _ id: UUID) {
        if open[id]?.number == group.number { waiting[id] = new }
    }

    /// Does something for the host or a member, and looks at the group again.
    private func act(_ id: UUID, _ action: (GroupClient) async throws(GroupProblem) -> Void) async {
        guard let group = open[id] else { return }
        var problem: GroupProblem?
        do throws(GroupProblem) {
            try await action(group.client)
            list(try await group.client.look(group.keeper), of: group, id)
        } catch { problem = error }
        if open[id]?.number == group.number { problems[id] = problem }
    }

    func approve(_ person: UUID, in id: UUID) async { await act(id) { client async throws(GroupProblem) in try await client.approve(person) } }
    func remove(_ person: UUID, from id: UUID) async { await act(id) { client async throws(GroupProblem) in try await client.remove(person) } }
    func rename(_ id: UUID, to name: String) async { await act(id) { client async throws(GroupProblem) in try await client.rename(name) } }

    /// Only who is there and who waits, for a page that shows that.
    func look(_ id: UUID) async { await act(id) { _ async throws(GroupProblem) in } }

    /// The owner has another name now, in every group. One that doesn't answer hears
    /// it later.
    func call(me name: String) async {
        let ids = Array(open.keys)
        var saved: [UUID] = []
        // One that couldn't be saved says so, and another look would hide that.
        for id in ids where await change(id, { $0.call(me: name) }) { saved.append(id) }
        for work in saved.map({ id in Task { await look(id) } }) { await work.value }
    }

    /// A link for one more person, or nil when it didn't work.
    func invite(to id: UUID) async -> String? {
        guard let open = open[id] else { return nil }
        do throws(GroupProblem) {
            let link = try await open.client.invite(minutes: 60)
            problems[id] = nil
            return link
        } catch {
            // Three can be open at a time.
            problems[id] = error
            return nil
        }
    }

    /// Leaves a group. It is over on this phone at once, and the server hears it as
    /// soon as it answers. False when the phone couldn't save that.
    func leave(_ id: UUID) async -> Bool {
        guard let shown = group(id) else { return true }
        guard leaving.insert(id).inserted else { return false }
        defer { leaving.remove(id) }
        // First, so that what still runs can't send more or bring the group back.
        let left = open.removeValue(forKey: id)
        await left?.keeper.retire()
        let last = await left?.keeper.state ?? shown
        var state = last
        state.leave(today: SharedOuting.day(of: .now))
        do { try GroupKeeper.save(state, in: folder) } catch {
            // It stays when there is no room, and the owner can try again.
            if let left { open[id] = opened(last, left.client) }
            problems[id] = .storage
            return false
        }
        past[id] = state
        groups.removeAll { $0.id == id }
        (waiting[id], problems[id]) = (nil, nil)
        goodbyes[id] = UUID()
        Task { await sayGoodbye(id) }
        return true
    }

    /// Asks the server of a group that was left to forget this phone. It tries for a
    /// week, each time the app opens.
    private func sayGoodbye(_ id: UUID) async {
        guard let number = goodbyes[id], let state = past[id] else { return }
        var isDone = true
        if let client = savedClient(state) {
            do throws(GroupProblem) { try await client.remove(state.me) } catch {
                isDone = error != .unreachable || state.leftOn ?? "" < SharedOuting.day(of: Date.now - 7 * 86_400)
            }
        }
        // The owner may be back by now with another key, or have left once more.
        guard isDone, goodbyes[id] == number else { return }
        goodbyes[id] = nil
        KeychainStore.remove("group-tunnel", id.uuidString)
    }

    /// The owner chose something. It counts from the next time things go out. False
    /// when it couldn't be saved.
    @discardableResult func change(_ id: UUID, _ edit: @escaping @Sendable (inout GroupState) -> Void) async -> Bool {
        do {
            try await open[id]?.keeper.change(edit)
            return true
        } catch {
            problems[id] = .storage
            return false
        }
    }
}

extension GroupProblem {
    var text: String {
        switch self {
        case .unreachable: "Can't reach the group"
        case .removed: "Not in the group anymore"
        case .refused: "Not possible right now"
        case .usedInvite: "This invite was used or is too old"
        case .full: "The group is full"
        case .broken: "Something is wrong with the group"
        case .storage: "Storage full"
        }
    }
}
