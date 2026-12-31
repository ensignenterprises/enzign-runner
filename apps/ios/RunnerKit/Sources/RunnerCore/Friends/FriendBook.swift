import Foundation

/// What friends sent, and who the owner is to them. It stays on the phone.
public struct FriendBook: Codable, Equatable, Sendable {
    /// Someone's best time, over a distance or a trail.
    public struct Time: Equatable, Identifiable, Sendable {
        public var person: SharedOuting.Person
        public var seconds: Double
        public var isRace: Bool
        /// The outing it is from.
        public var outing: SharedOuting.Key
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
    /// When what was sent began, by the name above. It never leaves the phone.
    /// Missing in files from before it was kept.
    private var starts: [UUID: Date]?
    /// The promises that can still be taken back, by the name above. Without an
    /// entry, somebody has it for good. Missing in files from before groups.
    private var open: [UUID: Set<UUID>]?
    /// When an older book was damaged. What was sent before isn't known anymore.
    fileprivate var lostAt: Date?
    /// Whether a group ever got a run that another app recorded, such as on a
    /// watch.
    private var gaveFromElsewhere: Bool?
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
        let ids = copies.everyID
        // What somebody has stays the one, also when a copy had another name.
        let id = known(copies) ?? ids.compactMap { names[$0] }.min { $0.uuidString < $1.uuidString } ?? UUID()
        for one in ids { names[one] = id }
        return id
    }

    /// The name of what somebody has of a run. With two out there already, the one
    /// without a map says the most. One that can be taken back comes last.
    private func known(_ copies: [HealthRun]) -> UUID? {
        func order(_ id: UUID) -> (Int, Int, String) { (open?[id] == nil ? 0 : 1, sent[id]?.hasMap == true ? 1 : 0, id.uuidString) }
        return Set(copies.everyID.compactMap { names[$0] }).filter { sent[$0] != nil }.min { order($0) < order($1) }
    }

    /// Nil before anybody has the run. Once someone does, it keeps its numbers:
    /// the whole run without a map, or only the part on the map. Two versions
    /// would tell how much is hidden.
    public func original(of copies: [HealthRun]) -> SharedOuting? { known(copies).flatMap { sent[$0] } }

    /// Whether somebody may have a run without this book knowing it. It has to
    /// stay here then, because it could have other numbers now.
    public func isForgotten(_ copies: [HealthRun]) -> Bool {
        guard let lostAt, original(of: copies) == nil else { return false }
        return copies.contains { $0.startedAt < lostAt }
    }

    /// Whether a list with these runs can be trusted to have every run. Health
    /// doesn't say when it may not show the runs of other apps anymore. It leaves
    /// them out, as if they were deleted.
    public func seemsWhole(_ list: [HealthRun]) -> Bool { gaveFromElsewhere != true || list.contains { $0.recordedID == nil } }

    /// A promise that a run goes out as `original`. Made before it leaves the
    /// phone, because afterwards may be too late.
    public struct Promise: Equatable, Sendable {
        fileprivate let number = UUID()
        fileprivate let id: UUID
    }

    /// Nil when somebody has another version by now, and this one must stay here.
    /// Call `keep` or `takeBack` once it is known whether it went out. Without
    /// either, it counts as sent.
    public mutating func promise(_ copies: [HealthRun], as original: SharedOuting) -> Promise? {
        let known = self.original(of: copies)
        guard known == nil || known == original else { return nil }
        let promise = Promise(id: sentID(of: copies))
        remember(copies, promise.id)
        if known == nil {
            sent[promise.id] = original
            open = open ?? [:]
            open?[promise.id] = [promise.number]
        } else if open?[promise.id] != nil {
            open?[promise.id]?.insert(promise.number)
        }
        return promise
    }

    /// It went out, so nothing else can take it back anymore.
    public mutating func keep(_ promise: Promise) { open?[promise.id] = nil }

    /// Nobody got it after all. What others have, or may still get, stays.
    public mutating func takeBack(_ promise: Promise) {
        guard open?[promise.id]?.remove(promise.number) != nil, open?[promise.id]?.isEmpty == true else { return }
        open?[promise.id] = nil
        sent[promise.id] = nil
        starts?[promise.id] = nil
    }

    /// Groups send a run by themselves, so this is for good. Returns what somebody
    /// has already, or else `original`.
    public mutating func give(_ copies: [HealthRun], as original: SharedOuting) -> SharedOuting {
        let id = sentID(of: copies), given = sent[id] ?? original
        sent[id] = given
        open?[id] = nil
        remember(copies, id)
        if copies.contains(where: { $0.recordedID == nil }) { gaveFromElsewhere = true }
        return given
    }

    private mutating func remember(_ copies: [HealthRun], _ id: UUID) {
        guard let start = copies.map(\.startedAt).min() else { return }
        var all = starts ?? [:]
        all[id] = min(start, all[id] ?? start)
        starts = all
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

    public func outing(_ key: SharedOuting.Key) -> SharedOuting? { outings.first { $0.key == key } }

    /// Adds one, or puts it in the place of an older copy. False for the
    /// owner's own, which the app already has, and for one that claims to be
    /// another person's.
    public mutating func add(_ outing: SharedOuting) -> Bool {
        guard outing.by.id != me.id, outings.allSatisfy({ $0.id != outing.id || $0.by.id == outing.by.id }) else { return false }
        outings.removeAll { $0.id == outing.id }
        // Someone who changed their name has the new one everywhere.
        for index in outings.indices where outings[index].by.id == outing.by.id { outings[index].by.name = outing.by.name }
        outings.insert(outing, at: outings.firstIndex { $0.day <= outing.day } ?? outings.endIndex)
        return true
    }

    public mutating func remove(_ outing: SharedOuting.Key) { outings.removeAll { $0.key == outing } }
    public mutating func remove(person: UUID) { outings.removeAll { $0.by.id == person } }

    // MARK: Best times

    /// Everything of the owner's that somebody has.
    public var sentOutings: [SharedOuting] { Array(sent.values) }
    /// When those began, as far as it is known.
    public var sentStarts: [UUID: Date] { starts ?? [:] }

    /// The best of each friend over a distance, fastest first. `more` is what came
    /// from groups.
    public func times(over meters: Double, _ activity: Activity, and more: [SharedOuting] = []) -> [Time] {
        best((outings + more).compactMap { outing in
            guard outing.activity == activity, let best = outing.bests.first(where: { $0.meters == meters }) else { return nil }
            return Time(person: outing.by, seconds: best.seconds, isRace: best.isRace, outing: outing.key)
        })
    }

    /// The best of each friend over a whole trail, fastest first.
    public func times(on trail: String, and more: [SharedOuting] = []) -> [Time] {
        times(on: trail, among: outings + more)
    }

    private func times(on trail: String, among outings: [SharedOuting]) -> [Time] {
        best(outings.compactMap { outing in
            guard outing.trail?.id == trail, let seconds = outing.trailTime else { return nil }
            return Time(person: outing.by, seconds: seconds, isRace: false, outing: outing.key)
        })
    }

    /// What to fly over a trail with: the best of each friend that has a flyover,
    /// fastest first.
    public func flyovers(on trail: String, and more: [SharedOuting] = []) -> [SharedOuting] {
        let shared = (outings + more).filter { $0.trail?.id == trail && $0.trailTime != nil && $0.hasFlyover }
        return times(on: trail, among: shared).compactMap { time in shared.first { $0.key == time.outing } }
    }

    private func best(_ times: [Time]) -> [Time] {
        Dictionary(grouping: times, by: \.person.id).values.compactMap { $0.min { ($0.seconds, $0.outing.outing.uuidString) < ($1.seconds, $1.outing.outing.uuidString) } }
            .sorted { ($0.seconds, $0.person.id.uuidString) < ($1.seconds, $1.person.id.uuidString) }
    }
}

/// Where it is kept. What friends sent can't be worked out again.
public struct FriendBookFile: Sendable {
    public let url: URL

    public init(url: URL) { self.url = url }

    /// Throws when the file is there but can't be read right now. Don't save
    /// then, because that would replace what nobody has seen.
    public func load(now: Date = .now) throws -> FriendBook {
        let file = SavedFile<FriendBook>(url: url)
        switch try file.read() {
        case .value(let book): return book
        case .missing: return FriendBook()
        case .damaged:
            // Kept, in case it can still be repaired by hand. The new one is saved
            // at once: without a file, nobody would know that something is lost.
            let aside = url.appendingPathExtension("damaged")
            try? FileManager.default.removeItem(at: aside)
            try FileManager.default.copyItem(at: url, to: aside)
            var new = FriendBook()
            new.lostAt = now
            try file.write(new)
            return new
        }
    }

    public func save(_ book: FriendBook) throws { try SavedFile(url: url).write(book) }
}
