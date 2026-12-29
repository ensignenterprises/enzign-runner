import Foundation

/// What friends sent, and who the owner is to them. It stays on the phone.
public struct FriendBook: Codable, Equatable, Sendable {
    /// Someone's best time, over a distance or a trail.
    public struct Time: Equatable, Identifiable, Sendable {
        public var person: SharedOuting.Person
        public var seconds: Double
        public var isRace: Bool
        /// The outing it is from.
        public var outing: UUID
        public var id: UUID { person.id }
    }

    /// The owner, as friends see them. The name is empty until they choose one.
    public private(set) var me: SharedOuting.Person
    /// The newest day first.
    public private(set) var outings: [SharedOuting] = []
    /// What each run is called when it is sent, by its id here. Health's own id
    /// stays on the phone.
    private var names: [UUID: UUID] = [:]
    /// What somebody has, by the name it was sent under, with everything it could
    /// show. Everybody else gets a part of the same, and never one that was
    /// worked out again: a better map of a trail would give other numbers.
    private var sent: [UUID: SharedOuting] = [:]
    /// What was sent of each activity the last time.
    private var choices: [String: ShareChoice] = [:]

    public init() { me = SharedOuting.Person(id: UUID(), name: "") }

    /// The id that belongs to this phone's key.
    public mutating func be(_ id: UUID) { me = SharedOuting.Person(id: id, name: me.name) }

    public mutating func call(me name: String) {
        me.name = HikeFile.cleaned(name.replacingOccurrences(of: "\n", with: " "), longest: SharedOuting.longestName) ?? ""
    }

    /// The same one each time for the same run. Takes every copy of it, and
    /// knows it by any id it has or had: a run recorded here gets another one
    /// once Health has it.
    public mutating func sentID(of copies: [HealthRun]) -> UUID {
        let ids = copies.everyID, new = ids.compactMap { names[$0] }.min { $0.uuidString < $1.uuidString } ?? UUID()
        for id in ids { names[id] = new }
        return new
    }

    /// Nil before anybody has the run. Once someone does, it keeps its numbers:
    /// the whole run without a map, or only the part on the map. Two versions
    /// would tell how much is hidden.
    public func original(of copies: [HealthRun]) -> SharedOuting? {
        // With two out there already, the one without a map says the most.
        let known = Set(copies.everyID.compactMap { names[$0] }).compactMap { sent[$0] }
        return known.first { !$0.hasMap } ?? known.first
    }

    /// A promise that a run goes out as `original`. Made before it leaves the
    /// phone, because afterwards may be too late.
    public struct Promise: Equatable, Sendable {
        fileprivate let id: UUID
        fileprivate let original: SharedOuting
        /// Somebody may already have had it.
        fileprivate let isFirst: Bool
    }

    /// Nil when somebody has another version by now, and this one must stay here.
    public mutating func promise(_ copies: [HealthRun], as original: SharedOuting) -> Promise? {
        let id = sentID(of: copies)
        if let known = self.original(of: copies) { return known == original ? Promise(id: id, original: original, isFirst: false) : nil }
        sent[id] = original
        return Promise(id: id, original: original, isFirst: true)
    }

    /// Nobody got it after all. What others had before stays.
    public mutating func takeBack(_ promise: Promise) {
        if promise.isFirst, sent[promise.id] == promise.original { sent[promise.id] = nil }
    }

    public func choice(_ activity: Activity) -> ShareChoice { choices[activity.rawValue] ?? .usual(activity) }
    public mutating func choose(_ choice: ShareChoice, for activity: Activity) { choices[activity.rawValue] = choice }

    // MARK: Friends

    /// Everyone who sent something, by name.
    public var people: [SharedOuting.Person] {
        var seen: Set<UUID> = []
        return outings.map(\.by).filter { seen.insert($0.id).inserted }
            .sorted { ($0.name.lowercased(), $0.id.uuidString) < ($1.name.lowercased(), $1.id.uuidString) }
    }

    public func outing(_ id: UUID) -> SharedOuting? { outings.first { $0.id == id } }

    /// Adds one, or puts it in the place of an older copy. False for the
    /// owner's own, which the app already has, and for one that claims to be
    /// another person's.
    public mutating func add(_ outing: SharedOuting) -> Bool {
        guard outing.by.id != me.id, self.outing(outing.id).map({ $0.by.id == outing.by.id }) ?? true else { return false }
        outings.removeAll { $0.id == outing.id }
        // Someone who changed their name has the new one everywhere.
        for index in outings.indices where outings[index].by.id == outing.by.id { outings[index].by.name = outing.by.name }
        outings.insert(outing, at: outings.firstIndex { $0.day <= outing.day } ?? outings.endIndex)
        return true
    }

    public mutating func remove(_ outing: UUID) { outings.removeAll { $0.id == outing } }
    public mutating func remove(person: UUID) { outings.removeAll { $0.by.id == person } }

    // MARK: Best times

    /// Everything of the owner's that somebody has.
    public var sentOutings: [SharedOuting] { Array(sent.values) }

    /// The best of each friend over a distance, fastest first. `more` is what came
    /// from groups.
    public func times(over meters: Double, _ activity: Activity, and more: [SharedOuting] = []) -> [Time] {
        best((outings + more).compactMap { outing in
            guard outing.activity == activity, let best = outing.bests.first(where: { $0.meters == meters }) else { return nil }
            return Time(person: outing.by, seconds: best.seconds, isRace: best.isRace, outing: outing.id)
        })
    }

    /// The best of each friend over a whole trail, fastest first.
    public func times(on trail: String, and more: [SharedOuting] = []) -> [Time] {
        best((outings + more).compactMap { outing in
            guard outing.trail?.id == trail, let seconds = outing.trailTime else { return nil }
            return Time(person: outing.by, seconds: seconds, isRace: false, outing: outing.id)
        })
    }

    private func best(_ times: [Time]) -> [Time] {
        Dictionary(grouping: times, by: \.person.id).values.compactMap { $0.min { ($0.seconds, $0.outing.uuidString) < ($1.seconds, $1.outing.uuidString) } }
            .sorted { ($0.seconds, $0.person.id.uuidString) < ($1.seconds, $1.person.id.uuidString) }
    }
}

/// Where it is kept. What friends sent can't be worked out again.
public struct FriendBookFile: Sendable {
    public let url: URL

    public init(url: URL) { self.url = url }

    /// Throws when the file is there but can't be read right now. Don't save
    /// then, because that would replace what nobody has seen.
    public func load() throws -> FriendBook { try SavedFile(url: url).load(orNew: FriendBook()) }
    public func save(_ book: FriendBook) throws { try SavedFile(url: url).write(book) }
}
