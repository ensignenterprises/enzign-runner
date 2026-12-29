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
        (keys, isLoaded) = (PhoneKeys(signing: signing, locking: locking), true)
        for state in saved { if !start(state) { log.error("A group has no key anymore") } }
    }

    func group(_ id: UUID) -> GroupState? { groups.first { $0.id == id } }

    /// What members sent, each once.
    var outings: [SharedOuting] {
        var seen: Set<UUID> = []
        return groups.flatMap(\.outings).filter { seen.insert($0.id).inserted }
    }

    func outing(_ id: UUID) -> SharedOuting? { groups.lazy.compactMap { $0.outings.first { $0.id == id } }.first }

    // MARK: Opening

    /// Shows a group, and opens the way to it when its key is there.
    private func start(_ state: GroupState) -> Bool {
        show(state)
        guard let keys, case .value(let secret) = KeychainStore.read("group-tunnel", state.id.uuidString),
              let link = try? door.link(to: state.address, with: String(decoding: secret, as: UTF8.self)) else { return false }
        let keeper = GroupKeeper(state, in: folder) { [weak self] new in Task { @MainActor in self?.show(new) } }
        open[state.id] = Open(keeper: keeper, client: GroupClient(link, keys: keys))
        return true
    }

    private func show(_ state: GroupState) {
        if let index = groups.firstIndex(where: { $0.id == state.id }) { groups[index] = state } else { groups.append(state) }
    }

    /// Uses an invite, and returns the group's id.
    func join(_ invite: GroupInvite, as name: String) async throws(GroupProblem) -> UUID {
        load()
        guard let keys else { throw .storage }
        let secret: String, joined: GroupState
        do {
            let key = try door.newKey(), link = try door.link(to: invite.address, with: key.secret)
            secret = key.secret
            joined = try await GroupClient.join(invite, as: name, today: SharedOuting.day(of: .now), tunnel: key.open, over: link, keys: keys)
        } catch let problem as GroupProblem { throw problem } catch { throw .broken }
        // Someone who comes back keeps what the phone knows about the group.
        let state = group(joined.id) ?? joined
        KeychainStore.remove("group-tunnel", state.id.uuidString)
        guard KeychainStore.add(Data(secret.utf8), "group-tunnel", state.id.uuidString), start(state), let open = open[state.id] else { throw .storage }
        do { try await open.keeper.save() } catch { throw .storage }
        problems[state.id] = nil
        return state.id
    }

    // MARK: Keeping up

    /// What the owner did, for one group. Nil while the phone doesn't know all of
    /// it. Then nothing goes out, because what is missing would be taken back.
    typealias Mine = @MainActor (GroupState) async -> (originals: [SharedOuting], wrong: [UUID: Set<Double>])?

    func syncAll(_ mine: @escaping Mine) async {
        load()
        for group in groups { await sync(group.id, mine) }
    }

    /// Asks who is there, takes out what came, and sends what is missing.
    func sync(_ id: UUID, _ mine: @escaping Mine) async {
        // On its own, because a page that closes must not stop it halfway.
        await Task { await run(id, mine) }.value
    }

    private func run(_ id: UUID, _ mine: @escaping Mine) async {
        guard let open = open[id] else { return }
        guard working.insert(id).inserted else { again.insert(id); return }
        defer { working.remove(id) }
        repeat {
            again.remove(id)
            do throws(GroupProblem) {
                waiting[id] = try await open.client.refresh(open.keeper)
                if await open.keeper.state.isIn {
                    try await open.client.receive(open.keeper)
                    if let mine = await mine(await open.keeper.state) { try await open.client.send(mine.originals, wrong: mine.wrong, from: open.keeper) }
                }
                problems[id] = nil
            } catch {
                problems[id] = error
                log.error("A group couldn't be reached: \(String(describing: error), privacy: .public)")
                return
            }
        } while again.contains(id)
    }

    /// Does something for the host or a member, and looks at the group again.
    private func act(_ id: UUID, _ action: (GroupClient) async throws(GroupProblem) -> Void) async -> Bool {
        guard let open = open[id] else { return false }
        do throws(GroupProblem) {
            try await action(open.client)
            waiting[id] = try await open.client.refresh(open.keeper)
            problems[id] = nil
            return true
        } catch {
            problems[id] = error
            return false
        }
    }

    func approve(_ person: UUID, in id: UUID) async { _ = await act(id) { client async throws(GroupProblem) in try await client.approve(person) } }
    func remove(_ person: UUID, from id: UUID) async { _ = await act(id) { client async throws(GroupProblem) in try await client.remove(person) } }
    func rename(_ id: UUID, to name: String) async { _ = await act(id) { client async throws(GroupProblem) in try await client.rename(name) } }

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

    /// Leaves a group, and forgets it here. A group that can't be reached can only
    /// be forgotten.
    func leave(_ id: UUID) async {
        if let open = open[id] {
            if let me = group(id)?.me { try? await open.client.remove(me) }
            await open.keeper.remove()
        }
        KeychainStore.remove("group-tunnel", id.uuidString)
        open[id] = nil
        groups.removeAll { $0.id == id }
        (waiting[id], problems[id]) = (nil, nil)
    }

    /// The owner chose something. It counts from the next time things go out.
    func change(_ id: UUID, _ edit: @escaping @Sendable (inout GroupState) -> Void) async {
        do { try await open[id]?.keeper.change(edit) } catch { problems[id] = .storage }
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
