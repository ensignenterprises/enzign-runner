import Foundation

/// One group, as this phone knows it: who is in it, what each member should have
/// of the owner's outings, and what the others sent.
public struct GroupState: Codable, Equatable, Identifiable, Sendable {
    public struct Member: Codable, Equatable, Identifiable, Sendable {
        public let id: UUID
        public var name: String
        /// The key that was seen first. Letters are locked with it.
        public var box: Data
        /// When they came in, as the server writes it. It changes when someone
        /// leaves and comes back.
        public var since: String
        public var isHost: Bool
        /// The owner hasn't seen yet that this one came, came back, or has
        /// another key now.
        public var isNew: Bool
    }

    /// What someone is sent of runs and of hikes. The time comes with everything
    /// that is sent at all.
    public struct Choice: Codable, Equatable, Sendable {
        /// Nil sends nothing.
        public var run: ShareChoice?
        public var hike: ShareChoice?

        public init(run: ShareChoice? = .usual(.run), hike: ShareChoice? = .usual(.hike)) { (self.run, self.hike) = (run, hike) }

        public subscript(activity: Activity) -> ShareChoice? {
            get { activity == .hike ? hike : run }
            set { if activity == .hike { hike = newValue } else { run = newValue } }
        }
    }

    /// What the owner did, as far as the phone knows right now.
    public struct Mine: Equatable, Sendable, ExpressibleByArrayLiteral {
        /// As they were first sent, by id.
        fileprivate let originals: [UUID: SharedOuting]
        /// The distances of an outing whose time isn't right.
        fileprivate let wrong: [UUID: Set<Double>]
        /// Nil when the originals are all there is, so what is missing was
        /// deleted. Otherwise what anybody ever got: a missing one may only be out
        /// of sight. Then it stays with those who have it, but as the owner
        /// chooses now, and nobody new gets it.
        fileprivate let kept: [UUID: SharedOuting]?
        /// When each really began. The day in an outing depends on where the phone
        /// was, so it can't say what is from before a group.
        fileprivate let starts: [UUID: Date]

        public init(_ originals: [SharedOuting], wrong: [UUID: Set<Double>] = [:], kept: [SharedOuting]? = nil, starts: [UUID: Date] = [:]) {
            func byID(_ outings: [SharedOuting]) -> [UUID: SharedOuting] { Dictionary(outings.map { ($0.id, $0) }) { first, _ in first } }
            (self.originals, self.wrong, self.kept, self.starts) = (byID(originals), wrong, kept.map(byID), starts)
        }

        public init(arrayLiteral: SharedOuting...) { self.init(arrayLiteral) }
    }

    /// How far a member is with one outing.
    private struct Sent: Codable, Equatable, Sendable {
        var revision: UInt64
        /// What they have. Nil when nobody knows, such as when no answer came.
        var has: String?
        /// The distances that were left out, for when the run is out of sight.
        var wrong: Set<Double> = []
        /// From before the owner was away. The server forgot it, and what the
        /// others kept of it stays theirs.
        var isPast = false
        /// What isn't known while `has` is nil. Missing in files from before it was
        /// kept.
        var doubt: Doubt?
    }

    private enum Doubt: String, Codable {
        /// They have one, and maybe not the last version of it.
        case which
        /// They may have one or not.
        case whether
        /// The server forgot what they had.
        case forgotten
    }

    public let id: UUID
    public var name: String
    public let address: String
    /// This phone's owner.
    public let me: UUID
    /// The first day whose outings are sent. Everything before stays here. It
    /// starts over when the owner was away, because what they did meanwhile is
    /// none of the group's business.
    public private(set) var since: String
    /// The time zone that `since` is a day in. In another one, a run from the
    /// evening before could look like one from that day. Missing in files from
    /// before it was kept: nobody knows it then.
    private var zone: String?
    /// The day the owner left. Only what a server could use against them if they
    /// come back is still here then.
    public private(set) var leftOn: String?
    /// What the owner called themselves last. When the group says something else, it is
    /// told again: a change can get lost, or arrive after a newer one. Nil when they
    /// never changed it.
    public private(set) var called: String?
    /// The server didn't know this phone anymore.
    private var wasRemoved = false
    public private(set) var isIn = false
    public private(set) var isHost = false
    public private(set) var members: [Member] = []
    /// For everybody without a choice of their own.
    public var choice = Choice()
    public private(set) var ownChoices: [UUID: Choice] = [:]

    private var sent: [UUID: [UUID: Sent]] = [:]
    /// The last revision that counted, by sender and outing. It outlives both.
    private var read: [UUID: [UUID: UInt64]] = [:]
    /// Also from people who aren't in the group right now. A host who leaves
    /// someone out for a moment can't erase what they sent.
    private var received: [SharedOuting] = []
    /// The last box this phone is done with.
    public private(set) var lastBox: UInt64 = 0

    public init(id: UUID, name: String, address: String, me: UUID, since: String, zone: TimeZone = .current) {
        (self.id, self.name, self.address, self.me, self.since) = (id, name, address, me, since)
        self.zone = zone.identifier
    }

    /// Whether something happened after the owner came in. The same wherever the
    /// phone is now.
    public func covers(_ date: Date) -> Bool {
        // Where a day begins last, so that nothing from before can look newer.
        guard let zone = zone.flatMap(TimeZone.init(identifier:)) ?? TimeZone(secondsFromGMT: -12 * 3600) else { return false }
        return SharedOuting.day(of: date, in: zone) >= since
    }

    private func covers(_ outing: SharedOuting, _ mine: Mine) -> Bool {
        if let start = mine.starts[outing.id] { return covers(start) }
        if mine.originals[outing.id] != nil { return outing.day >= since }
        // One that was sent before the start was kept. The same moment can be two days
        // later elsewhere: 23:30 in Samoa is 0:30 after the next day in Kiribati.
        guard let joined = SharedOuting.date(since) else { return false }
        return outing.day > SharedOuting.day(of: joined + 86_400)
    }

    // MARK: Members

    public func member(_ id: UUID) -> Member? { members.first { $0.id == id } }
    public var others: [Member] { members.filter { $0.id != me } }

    /// The owner's name here. A new one shows at once.
    public var myName: String { called ?? member(me)?.name ?? "" }
    /// Nil if the owner goes by different names. Before joining, suggest the name used for friends.
    public static func commonName(in groups: [GroupState], fallback: String) -> String? {
        let names = Set(groups.map(\.myName).filter { !$0.isEmpty })
        return names.count > 1 ? nil : (names.first ?? fallback)
    }

    /// Goes out with the next look at the group.
    public mutating func call(me name: String) { called = name }
    /// The name that the group doesn't know yet. Only members can say it.
    var unknownName: String? { isIn && called != member(me)?.name ? called : nil }

    /// What the members sent, the newest day first.
    public var outings: [SharedOuting] {
        let ids = Set(members.map(\.id))
        return received.filter { ids.contains($0.by.id) }
    }

    /// Takes the list from the server. Cards that aren't right are left out
    /// before.
    public mutating func update(name: String, isIn: Bool, members new: [(card: GroupCard, isHost: Bool, since: String)], today: String, zone: TimeZone = .current) {
        self.name = name
        // Before the first look, nobody is news.
        let isFirst = !self.isIn
        self.isIn = isIn
        guard isIn else { return }
        wasRemoved = false
        isHost = new.contains { $0.card.id == me && $0.isHost }
        // The server forgets everything from and for someone who leaves, also
        // when they are back before this phone looks again.
        let hasBeenAway = Set(new.filter { one in member(one.card.id).map { $0.since != one.since } ?? false }.map(\.card.id))
        if hasBeenAway.contains(me) { startOver(today, zone) }
        for id in sent.keys where hasBeenAway.contains(id) { forget(id) }
        members = new.map { card, isHost, since in
            let known = member(card.id), hasNewKey = known.map { $0.box != card.box } ?? false
            // Someone with another key has to get everything again, locked with it.
            if hasNewKey { forget(card.id) }
            return Member(
                id: card.id, name: card.name, box: card.box, since: since, isHost: isHost,
                isNew: card.id != me && (hasNewKey || hasBeenAway.contains(card.id) || (known?.isNew ?? !isFirst))
            )
        }
        let ids = Set(new.map(\.card.id))
        for id in sent.keys where !ids.contains(id) { forget(id) }
        for index in received.indices { if let name = member(received[index].by.id)?.name { received[index].by.name = name } }
    }

    /// Nobody knows what they have. The revisions stay.
    private mutating func forget(_ id: UUID) {
        for outing in (sent[id] ?? [:]).keys {
            sent[id]?[outing]?.has = nil
            sent[id]?[outing]?.doubt = .forgotten
        }
    }

    private mutating func startOver(_ today: String, _ zone: TimeZone) {
        (since, self.zone) = (today, zone.identifier)
        for id in sent.keys {
            forget(id)
            for outing in (sent[id] ?? [:]).keys { sent[id]?[outing]?.isPast = true }
        }
    }

    // MARK: Leaving

    /// Forgets the group, except which revisions were there. Without them the
    /// host could show an old result again, once the owner is back. What the owner
    /// chose to share stays too, so that coming back never shares more.
    public mutating func leave(today: String) {
        (name, isIn, isHost, members, received, leftOn, called) = ("", false, false, [], [], today, nil)
    }

    public mutating func markRemoved() { wasRemoved = true }

    /// Uses another invite of the same group. Unless the owner was in it all the
    /// time, sharing starts today. They may have been turned away before.
    public mutating func comeBack(today: String, zone: TimeZone = .current) {
        if leftOn != nil || wasRemoved || members.isEmpty { startOver(today, zone) }
        (leftOn, wasRemoved) = (nil, false)
    }

    /// The owner saw who is new.
    public mutating func markSeen() { for index in members.indices { members[index].isNew = false } }

    // MARK: Choices

    public func choice(for member: UUID) -> Choice { ownChoices[member] ?? choice }
    /// Nil takes the group's again.
    public mutating func choose(_ choice: Choice?, for member: UUID) { ownChoices[member] = choice }

    /// Whether anybody gets a map of this activity. All get the numbers of that
    /// map then, because two versions would tell what is hidden.
    public func showsMap(_ activity: Activity) -> Bool { others.contains { choice(for: $0.id)[activity]?.map == true } }

    // MARK: Sending

    /// One thing to send, to make what a member has the same as what they should.
    public struct Task: Equatable, Sendable {
        public let member: UUID
        public let outing: UUID
        /// Nil takes it back.
        public let content: SharedOuting?
        fileprivate let mark: String
        fileprivate let wrong: Set<Double>
    }

    /// Nobody has it.
    private static let nothing = "-"

    /// Everything that isn't as it should be.
    public func tasks(_ mine: Mine) -> [Task] {
        guard isIn else { return [] }
        return others.flatMap { member -> [Task] in
            let had = (sent[member.id] ?? [:]).keys.filter { mine.kept == nil || mine.kept?[$0] != nil }
            return Set(mine.originals.keys).union(had).compactMap { task(for: member.id, $0, mine) }
        }
        // The newest first, and everything that is taken back before that.
        .sorted { ($0.content == nil ? 0 : 1, $1.content?.day ?? "", $0.outing.uuidString, $0.member.uuidString) < ($1.content == nil ? 0 : 1, $0.content?.day ?? "", $1.outing.uuidString, $1.member.uuidString) }
    }

    /// What is to be done for one member and outing now. Nil when it's as it
    /// should be.
    public func task(for member: UUID, _ outing: UUID, _ mine: Mine) -> Task? {
        guard isIn, member != me, self.member(member) != nil else { return nil }
        let known = sent[member]?[outing], isThere = mine.originals[outing] != nil
        // Out of sight, and not theirs.
        if !isThere, mine.kept != nil, known == nil || mine.kept?[outing] == nil { return nil }
        let original = mine.originals[outing] ?? mine.kept?[outing], wrong = (isThere ? mine.wrong[outing] : known?.wrong) ?? []
        let isCovered = original.map { covers($0, mine) } ?? false
        var content = original.flatMap { original in
            isCovered ? choice(for: member)[original.activity].map { original.showing($0, wrong: wrong) } : nil
        }
        // Out of sight, it only stays with those who have it. It may have been
        // deleted, and must not go out again.
        if content != nil, !isThere, known?.has ?? Self.nothing == Self.nothing {
            switch known?.doubt {
            case .which: break
            case .forgotten: return nil
            // They may have more of it than they should now.
            case .whether, nil:
                guard let known, known.has == nil else { return nil }
                content = nil
            }
        }
        let mark = content.map(Self.mark) ?? Self.nothing
        if known?.has == mark { return nil }
        if content == nil {
            // From before the owner was away, unless they changed their mind now.
            guard let known, !known.isPast || isCovered else { return nil }
        }
        return Task(member: member, outing: outing, content: content, mark: mark, wrong: wrong)
    }

    /// The revision to send something with. Save the state before sending.
    public mutating func begin(_ task: Task, now: Date = .now) -> UInt64 {
        let last = sent[task.member]?[task.outing]?.revision ?? 0
        let revision = max(UInt64(max(1, now.timeIntervalSince1970 * 1000)), last + 1)
        wait(task, revision)
        return revision
    }

    /// No answer came yet.
    private mutating func wait(_ task: Task, _ revision: UInt64) {
        let old = sent[task.member]?[task.outing], hadOne = old?.has.map { $0 != Self.nothing } ?? (old?.doubt == .which)
        sent[task.member, default: [:]][task.outing] = Sent(revision: revision, has: nil, wrong: task.wrong, doubt: task.content != nil && hadOne ? .which : .whether)
    }

    /// The server took it.
    public mutating func finish(_ task: Task, revision: UInt64) {
        guard sent[task.member]?[task.outing]?.revision == revision else { return }
        sent[task.member]?[task.outing]?.has = task.mark
    }

    /// The server has one that is as new. False when what it says can't be true,
    /// and the phone has to stop there.
    public mutating func skip(_ task: Task, to latest: UInt64, now: Date = .now) -> Bool {
        guard latest <= UInt64(max(1, (now.timeIntervalSince1970 + 86_400) * 1000)) else { return false }
        let last = sent[task.member]?[task.outing]?.revision ?? 0
        wait(task, max(last, latest))
        return true
    }

    /// Those of the owner's outings that somebody here has. The others can't see
    /// the rest, so it doesn't count in this group.
    public func shared(_ originals: [SharedOuting]) -> [SharedOuting] {
        let ids = Set(others.flatMap { member in (sent[member.id] ?? [:]).filter { $0.value.has ?? Self.nothing != Self.nothing }.keys })
        return originals.filter { ids.contains($0.id) }
    }

    /// The same for the same content. The name isn't in it: everybody gets that
    /// with the card.
    private static func mark(_ outing: SharedOuting) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        var plain = outing
        plain.by.name = ""
        let bytes = (try? encoder.encode(plain)) ?? Data()
        let hash = bytes.reduce(into: (UInt64(14_695_981_039_346_656_037), UInt64(1_099_511_628_211))) { hash, byte in
            hash.0 = (hash.0 ^ UInt64(byte)) &* 1_099_511_628_211
            hash.1 = (hash.1 &+ UInt64(byte)) &* 6_364_136_223_846_793_005 &+ 1
        }
        return "\(String(hash.0, radix: 36)).\(String(hash.1, radix: 36))"
    }

    // MARK: Reading

    public enum Reading: Equatable, Sendable {
        /// It counts now.
        case read
        /// Damaged, old or not for this phone. Later ones don't wait for it.
        case ignored
        /// Someone this phone doesn't know. Ask for the group again, and then
        /// read the box again.
        case unknownSender
    }

    /// Takes what came in a box. `letter` is nil when it couldn't be opened, and
    /// `file` reads the signed file in it. Save the state afterwards.
    public mutating func read(
        box number: UInt64, from sender: UUID, outing: UUID, letter: GroupLetter?, isLastTry: Bool = false, file: (Data) throws -> SharedOuting
    ) -> Reading {
        guard member(sender) != nil, sender != me else {
            guard isLastTry || sender == me else { return .unknownSender }
            lastBox = max(lastBox, number)
            return .ignored
        }
        defer { lastBox = max(lastBox, number) }
        guard let letter, letter.group == id, letter.to == me, letter.outing == outing, letter.revision > read[sender]?[outing] ?? 0 else { return .ignored }
        var new: SharedOuting?
        if let text = letter.file {
            guard let outing = try? file(Data(text.utf8)), outing.id == letter.outing, outing.by.id == sender else { return .ignored }
            new = outing
        }
        read[sender, default: [:]][outing] = letter.revision
        received.removeAll { $0.id == outing && $0.by.id == sender }
        if var new {
            new.by.name = member(sender)?.name ?? new.by.name
            received.insert(new, at: received.firstIndex { $0.day <= new.day } ?? received.endIndex)
        }
        return .read
    }
}

/// Keeps one group in its file. Saving happens away from the screen, because
/// hundreds of outings can come at once.
public actor GroupKeeper: GroupStore {
    /// The owner left. Whatever still runs has to stop.
    public struct Retired: Error {}

    public private(set) var state: GroupState
    private var isRetired = false
    private let file: SavedFile<GroupState>
    private let onChange: @Sendable (GroupState) -> Void

    /// A new group, or one from `all`.
    public init(_ state: GroupState, in folder: URL, onChange: @escaping @Sendable (GroupState) -> Void) {
        (self.state, self.onChange) = (state, onChange)
        file = SavedFile(url: Self.url(state.id, in: folder))
    }

    /// Saves a new one, before anything else happens with it.
    public func save() throws {
        guard !isRetired else { throw Retired() }
        try file.write(state)
    }

    public func change<Answer: Sendable>(_ edit: @Sendable (inout GroupState) -> Answer) throws -> Answer {
        guard !isRetired else { throw Retired() }
        var new = state
        let answer = edit(&new)
        guard new != state else { return answer }
        try file.write(new)
        state = new
        onChange(new)
        return answer
    }

    /// Before leaving it. Nothing changes from here on, so what still runs can't
    /// send more, or bring the file back.
    public func retire() { isRetired = true }

    /// Saves one that nobody keeps, such as after leaving it.
    public static func save(_ state: GroupState, in folder: URL) throws { try SavedFile(url: url(state.id, in: folder)).write(state) }

    private static func url(_ id: UUID, in folder: URL) -> URL { folder.appending(path: "group-\(id.uuidString).json") }

    public struct Found: Sendable {
        public var groups: [GroupState] = []
        /// What was in these is lost, such as what the owner chose not to share.
        public var damaged: Set<UUID> = []
    }

    /// Every group the owner is in or was in. Throws when they can't be read right
    /// now, such as before the first unlock.
    public static func all(in folder: URL) throws -> Found {
        var found = Found()
        guard FileManager.default.fileExists(atPath: folder.path) else { return found }
        for url in try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
        where url.lastPathComponent.hasPrefix("group-") && url.pathExtension == "json" {
            switch try SavedFile<GroupState>(url: url).read() {
            case .value(let state): found.groups.append(state)
            case .damaged: if let id = UUID(uuidString: String(url.deletingPathExtension().lastPathComponent.dropFirst(6))) { found.damaged.insert(id) }
            case .missing: break
            }
        }
        found.groups.sort { ($0.name, $0.id.uuidString) < ($1.name, $1.id.uuidString) }
        return found
    }
}
