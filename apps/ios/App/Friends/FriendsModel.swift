import Foundation
import Observation
import OSLog
import RunnerCore
import RunnerSeal

/// What friends sent, and what the owner sends them.
@MainActor @Observable
final class FriendsModel {
    /// Why a file didn't open.
    enum Problem: Error {
        case unreadable, newer, own, full, locked, changed, forgotten

        var text: String {
            switch self {
            case .unreadable: "This isn't a run or hike"
            case .newer: "Update the app to open this"
            case .own: "This one is yours"
            case .full: "Storage full"
            case .locked: "Unlock the phone first"
            case .changed: "Try again"
            case .forgotten: "The app lost what it sent of this before"
            }
        }
    }

    private(set) var book = FriendBook()
    private let file: FriendBookFile
    private var seal: SigningKey?
    private var isLoaded = false
    /// Stays on the phone, and never includes a person or a run.
    private let log = Logger(subsystem: "com.ensignenterprises.runner", category: "friends")

    init(folder: URL) {
        file = FriendBookFile(url: folder.appending(path: "friends.json"))
        load()
    }

    static func onThisPhone() -> FriendsModel { FriendsModel(folder: .privateFolder("Friends")) }

    /// Again when the phone was locked the first time.
    func load() {
        guard !isLoaded else { return }
        do {
            guard let seal = SigningKey.onThisPhone() else { return log.error("The key for friends can't be read") }
            var read = try file.load()
            // A phone that lost its key is another person to friends.
            if read.me.id != seal.person { read.be(seal.person) }
            (book, self.seal, isLoaded) = (read, seal, true)
        } catch {
            log.error("Loading friends failed: \((error as NSError).code)")
        }
    }

    /// False while the file can't be read. What it knows is missing then.
    var isReady: Bool {
        load()
        return isLoaded
    }

    /// Changes something and saves it. Nothing changes when it can't be saved.
    @discardableResult private func change(_ edit: (inout FriendBook) -> Void) -> Bool {
        load()
        guard isLoaded else { return false }
        var changed = book
        edit(&changed)
        guard changed != book else { return true }
        do {
            try file.save(changed)
            book = changed
            return true
        } catch {
            log.error("Saving friends failed: \((error as NSError).code)")
            return false
        }
    }

    /// Adds what a friend sent, and says which one it is.
    func open(_ data: Data) throws(Problem) -> SharedOuting.Key {
        let outing: SharedOuting
        do { outing = try SharedOuting.read(data, owner: SigningKey.owner) } catch SharedOuting.Problem.newer { throw .newer } catch { throw .unreadable }
        var isAdded = false
        load()
        guard isLoaded else { throw .locked }
        guard change({ isAdded = $0.add(outing) }) else { throw .full }
        guard isAdded else { throw outing.by.id == book.me.id ? .own : .unreadable }
        return outing.key
    }

    func remove(_ outing: SharedOuting.Key) { change { $0.remove(outing) } }
    func remove(person: UUID) { change { $0.remove(person: person) } }
    /// False when it can't be saved.
    @discardableResult func call(me name: String) -> Bool { change { $0.call(me: name) } }

    // MARK: Sending

    /// What to send, and which numbers to leave out of it.
    struct Wish: Equatable, Sendable {
        var choice: ShareChoice
        var name: String
        var trail: Trail?
        /// The distances that were a race, and the ones with a wrong time.
        var races: Set<Double> = []
        var wrong: Set<Double> = []
        /// Whether somebody has the run already, and then whether with a map.
        var hadMap: Bool?
    }

    /// What somebody already has of a run. Takes every copy of it.
    func known(_ copies: [HealthRun]) -> SharedOuting? { book.original(of: copies) }

    /// What everybody gets a part of: what the first one got, or else something
    /// new. Nil when nothing can be said about the run. Worked out off the main
    /// thread, because a long hike has thousands of places.
    func original(
        of copies: [HealthRun], _ loaded: RunModel.Loaded, withMap: Bool, trail: Trail?, races: Set<Double>
    ) async throws(Problem) -> SharedOuting? {
        load()
        guard isLoaded else { throw .locked }
        if let known = known(copies) { return known }
        if book.isForgotten(copies) { throw .forgotten }
        var id: UUID?
        guard change({ id = $0.sentID(of: copies) }), let id else { throw .full }
        return await Self.make(loaded, withMap: withMap, by: book.me, id: id, trail: trail, races: races)
    }

    /// What a friend gets of a run, the file with it, and what it is a part of.
    func outing(
        of copies: [HealthRun], _ loaded: RunModel.Loaded, as wish: Wish
    ) async throws(Problem) -> (original: SharedOuting, outing: SharedOuting, file: Data)? {
        load()
        guard isLoaded, let seal else { throw .locked }
        guard change({
            $0.call(me: wish.name)
            $0.choose(wish.choice, for: loaded.analysis.activity)
        }) else { throw .full }
        guard let original = try await original(of: copies, loaded, withMap: wish.choice.map, trail: wish.trail, races: wish.races) else { return nil }
        let outing = original.showing(wish.choice, by: book.me, wrong: wish.wrong)
        guard let file = try? outing.file(seal.seal) else { throw .unreadable }
        return (original, outing, file)
    }

    /// Remembers what goes out, before it does.
    func promise(_ copies: [HealthRun], as original: SharedOuting) throws(Problem) -> FriendBook.Promise {
        load()
        guard isLoaded else { throw .locked }
        var promise: FriendBook.Promise?
        guard change({ promise = $0.promise(copies, as: original) }) else { throw .full }
        guard let promise else { throw .changed }
        return promise
    }

    /// Whether it went out, once that is known.
    func end(_ promise: FriendBook.Promise, isSent: Bool) { change { if isSent { $0.keep(promise) } else { $0.takeBack(promise) } } }

    /// Remembers what goes to groups, for good and under every id a run has.
    /// Returns what each of them is known as.
    func give(_ outings: [(copies: [HealthRun], original: SharedOuting)]) throws(Problem) -> [SharedOuting] {
        var given: [SharedOuting] = []
        guard isReady else { throw .locked }
        guard change({ book in given = outings.map { book.give($0.copies, as: $0.original) } }) else { throw .full }
        return given
    }

    private nonisolated static func make(
        _ loaded: RunModel.Loaded, withMap: Bool, by person: SharedOuting.Person, id: UUID, trail: Trail?, races: Set<Double>
    ) async -> SharedOuting? {
        SharedOuting.make(
            loaded.recording, loaded.analysis, choice: ShareChoice(flyover: withMap, heartRate: true), by: person, id: id, trail: trail, races: races,
            key: withMap ? PrivacyKeyStore.load() : nil
        )
    }
}
