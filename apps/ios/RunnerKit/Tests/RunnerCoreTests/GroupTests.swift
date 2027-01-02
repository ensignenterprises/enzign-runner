import Foundation
import Testing
@testable import RunnerCore

/// Stands in for real signatures: the key begins with the person's id.
private func seal(as person: UUID) -> (Data) -> SharedOuting.Seal {
    { text in SharedOuting.Seal(key: Data(person.uuidString.utf8), signature: Data("\(person) \(text.count)".utf8)) }
}

private func owner(_ text: Data, _ seal: SharedOuting.Seal) -> UUID? {
    guard let person = UUID(uuidString: String(decoding: seal.key, as: UTF8.self)), seal.signature == Data("\(person) \(text.count)".utf8) else { return nil }
    return person
}

private let me = UUID(), maya = UUID(), theo = UUID()
private func box(_ number: UInt8) -> Data { Data([4] + [UInt8](repeating: number, count: 64)) }

private func outing(by person: UUID, id: UUID = UUID(), daysAfter: Double = 0, course: SyntheticCourse = .loop, choice: ShareChoice = ShareChoice(flyover: true, heartRate: true)) throws -> SharedOuting {
    let recording = CourseRun(course: course, startedAt: Date(timeIntervalSince1970: 1_800_000_000 + daysAfter * 86_400)).recording()
    return try #require(SharedOuting.make(recording, RunAnalysis(recording), choice: choice, by: .init(id: person, name: "X"), id: id, key: PrivacyKey(value: 7)))
}

private func group(_ others: [UUID] = [maya, theo]) -> GroupState {
    var state = GroupState(id: UUID(), name: "Sunday crew", address: "tc", me: me, since: "2027-01-01")
    state.update(name: "Sunday crew", isIn: true, members: cards([me] + others), today: "2027-01-01")
    return state
}

private func cards(_ people: [UUID], key: UInt8 = 1, back: [UUID] = []) -> [(card: GroupCard, isHost: Bool, since: String)] {
    people.map { (GroupCard(id: $0, name: $0 == maya ? "Maya" : "Theo", box: box(key)), $0 == me, back.contains($0) ? "later" : "first") }
}

@Test func groupNameInSettings() {
    var first = group(), second = group()
    first.call(me: "Rae")
    second.call(me: "Rae")
    #expect(GroupState.commonName(in: [], fallback: "Alex") == "Alex")
    #expect(GroupState.commonName(in: [first, second], fallback: "Alex") == "Rae")
    second.call(me: "Lee")
    #expect(GroupState.commonName(in: [first, second], fallback: "Alex") == nil)
}

@Suite struct GroupFormatTests {
    private struct Example: Decodable {
        struct Join: Decodable { let code: String, tunnel: String, text: String }
        let group: UUID, outing: UUID, member: UUID, revision: UInt64
        let senderCard: Card
        let memberBoxPublicKey: Data, letter: String, envelope: String, authenticated: Data, box: Data
        let join: Join
        struct Card: Codable { let version: Int, card: String, key: Data, signature: Data }
    }

    /// The server's tests made it. The app's tests on a Mac open the lock, too.
    @Test func readsTheExample() throws {
        let root = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "../../../../..").standardizedFileURL
        let example = try JSONDecoder().decode(Example.self, from: Data(contentsOf: root.appending(path: "testdata/group-letter.json")))
        /// Any signature will do here, because this can't check them.
        let sender = try #require(UUID(uuidString: String(decoding: Data(example.senderCard.card.utf8), as: UTF8.self).firstMatch(of: /"id":"([^"]+)"/).map { String($0.1) } ?? ""))
        let card = try #require(GroupCard(SignedText(JSONEncoder().encode(example.senderCard), .card)) { _, _ in sender })
        #expect(card.name == "Theo" && card.id == sender)
        let box = try GroupBox(example.box)
        #expect(box.data == example.box && box.once.count == 65 && box.tag.count == 16 && box.locked.count == example.envelope.utf8.count)
        #expect(GroupBox.salt(once: box.once, member: example.memberBoxPublicKey).count == 130)
        #expect(GroupFormat.authenticated(group: example.group, from: sender, to: example.member, outing: example.outing) == example.authenticated)
        #expect(GroupFormat.proof(code: example.join.code, tunnel: example.join.tunnel) == Data(example.join.text.utf8))
        let signed = try SignedText(Data(example.envelope.utf8), .letter)
        #expect(signed.text == example.letter)
        let letter = try #require(GroupLetter(signed, from: sender) { _, _ in sender })
        #expect(letter == GroupLetter(group: example.group, to: example.member, outing: example.outing, revision: example.revision, file: nil))
        #expect(GroupLetter(signed, from: maya) { _, _ in sender } == nil)
    }

    @Test func readsInvites() {
        let invite = GroupInvite(" enzign-runner://join?addr=tc_A-b%2Bc&code=ABC\n")
        #expect(invite?.address == "tc_A-b+c" && invite?.code == "ABC")
        for link in ["", "https://join?addr=a&code=b", "enzign-runner://pair?addr=a&code=b", "enzign-runner://join?addr=a", "enzign-runner://join?code=b&addr=", String(repeating: "x", count: 9000)] {
            #expect(GroupInvite(link) == nil, "\(link.prefix(40))")
        }
    }

    @Test func cardsAndLettersComeBack() throws {
        let card = GroupCard(id: maya, name: "Maya", box: box(3)), signed = try card.signed(seal(as: maya))
        let copy = try SignedText(signed.data(), .card)
        #expect(copy == signed && GroupCard(copy, owner: owner) == card)
        #expect(throws: GroupFormat.Problem.self) { try SignedText(signed.data(), .letter) }
        // Signed by someone else, or with a name that breaks a line.
        #expect(GroupCard(try card.signed(seal(as: theo)), owner: owner) == nil)
        for name in ["", " Maya", "a\nb", String(repeating: "x", count: 41)] {
            #expect(GroupCard(try GroupCard(id: maya, name: name, box: box(3)).signed(seal(as: maya)), owner: owner) == nil, "\(name)")
        }
        #expect(GroupCard(try GroupCard(id: maya, name: "Maya", box: Data([4])).signed(seal(as: maya)), owner: owner) == nil)
        let letter = GroupLetter(group: UUID(), to: me, outing: UUID(), revision: 7, file: "{\"a\":\"b\"}")
        #expect(GroupLetter(try SignedText(letter.signed(seal(as: maya)).data(), .letter), from: maya, owner: owner) == letter)
        for size in [0, 81, GroupFormat.largestBox + 1] { #expect(throws: GroupFormat.Problem.self) { try GroupBox(Data(repeating: 1, count: size)) } }
    }
}

@Suite struct GroupStateTests {
    /// Sends everything there is to send, as a phone would.
    private func send(_ state: inout GroupState, _ originals: [SharedOuting]) -> [GroupState.Task] {
        let tasks = state.tasks(.init(originals))
        for task in tasks { state.finish(task, revision: state.begin(task)) }
        return tasks
    }

    @Test func everybodyGetsWhatWasChosen() throws {
        var state = group()
        let run = try outing(by: me)
        // Runs show only their time, unless someone is chosen to see more.
        #expect(!state.showsMap(.run) && state.showsMap(.hike))
        state.choose(.init(run: ShareChoice(map: true)), for: maya)
        #expect(state.showsMap(.run))
        let sent = send(&state, [run])
        #expect(sent.count == 2 && sent.first { $0.member == maya }?.content?.hasMap == true && sent.first { $0.member == theo }?.content?.hasMap == false)
        // The same numbers for both.
        #expect(Set(sent.map { $0.content?.meters }) == [run.meters])
        #expect(state.tasks([run]).isEmpty)
        // Less for one, and nothing for the other.
        state.choose(nil, for: maya)
        state.choose(.init(run: nil), for: theo)
        let changed = send(&state, [run])
        #expect(changed.count == 2 && changed[0].member == theo && changed[0].content == nil && changed[1].content?.hasMap == false)
        #expect(state.tasks([run]).isEmpty)
        // Deleted here, so gone there.
        #expect(send(&state, []).map(\.member) == [maya] && state.tasks([]).isEmpty)
    }

    @Test func nothingFromBeforeIsSent() throws {
        var state = GroupState(id: UUID(), name: "", address: "", me: me, since: "2027-01-16")
        let before = try outing(by: me), after = try outing(by: me, daysAfter: 1)
        #expect(state.tasks([after]).isEmpty, "Nobody let them in yet")
        state.update(name: "", isIn: true, members: cards([me, maya]), today: "2027-01-01")
        #expect(state.tasks([before, after]).map(\.outing) == [after.id])
    }

    /// No answer came, so nobody knows whether the first one arrived. By then the
    /// owner wants it back.
    @Test func aRetryCannotUndoAWithdrawal() throws {
        var state = group([maya])
        let run = try outing(by: me), first = try #require(state.tasks([run]).first)
        let old = state.begin(first)
        let back = try #require(state.tasks([]).first)
        #expect(back.content == nil)
        let new = state.begin(back)
        #expect(new > old)
        // The first answer comes late.
        state.finish(first, revision: old)
        #expect(state.tasks([]).count == 1)
        state.finish(back, revision: new)
        #expect(state.tasks([]).isEmpty)
    }

    @Test func revisionsOnlyGoUp() throws {
        var state = group([maya])
        let run = try outing(by: me), task = try #require(state.tasks([run]).first), now = Date(timeIntervalSince1970: 1_800_000_000)
        let first = state.begin(task, now: now)
        #expect(first == 1_800_000_000_000)
        // The clock was set back.
        #expect(state.begin(task, now: now - 1000) == first + 1)
        #expect(state.skip(task, to: first + 5000, now: now) && state.begin(task, now: now) == first + 5001)
        // A server that lies can't use the numbers up.
        #expect(!state.skip(task, to: UInt64(Int64.max), now: now) && state.begin(task, now: now) == first + 5002)
    }

    @Test func someoneWithAnotherKeyGetsEverythingAgain() throws {
        var state = group([maya])
        let run = try outing(by: me)
        #expect(send(&state, [run]).count == 1 && state.others.allSatisfy { !$0.isNew })
        state.update(name: "", isIn: true, members: cards([me, maya], key: 2), today: "2027-01-01")
        #expect(state.member(maya)?.isNew == true && state.tasks([run]).count == 1)
        // Someone new shows, and the first ones didn't.
        state.markSeen()
        state.update(name: "", isIn: true, members: cards([me, maya, theo], key: 2), today: "2027-01-01")
        #expect(state.members.filter(\.isNew).map(\.id) == [theo])
        // Someone who left and came back starts over, with higher revisions.
        _ = send(&state, [run])
        state.update(name: "", isIn: true, members: cards([me], key: 2), today: "2027-01-01")
        state.update(name: "", isIn: true, members: cards([me, maya], key: 2), today: "2027-01-01")
        #expect(state.tasks([run]).map(\.member) == [maya])
    }

    /// The server forgot everything from and for them, and this phone never saw
    /// them gone.
    @Test func someoneWhoWasAwayForAMomentGetsEverythingAgain() throws {
        var state = group()
        let run = try outing(by: me), first = send(&state, [run])
        #expect(first.count == 2 && state.shared([run]) == [run])
        state.update(name: "", isIn: true, members: cards([me, maya, theo], back: [maya]), today: "2027-01-01")
        #expect(state.members.filter(\.isNew).map(\.id) == [maya] && state.tasks([run]).map(\.member) == [maya])
        let again = send(&state, [run])
        #expect(again.count == 1 && state.tasks([run]).isEmpty)
    }

    /// Removed in January, and let in again later. What they did meanwhile stays
    /// theirs, and so does what the others kept.
    @Test func anOwnerWhoWasAwayStartsOver() throws {
        var state = group()
        let before = try outing(by: me), meanwhile = try outing(by: me, daysAfter: 5), after = try outing(by: me, daysAfter: 9), all = [before, meanwhile, after]
        _ = send(&state, [before])
        state.choose(.init(run: nil), for: theo)
        _ = send(&state, [before])
        // The server says that they came in again.
        state.update(name: "", isIn: true, members: cards([me, maya, theo], back: [me]), today: after.day)
        #expect(state.since == after.day && state.shared(all).isEmpty)
        // Their choice still counts.
        #expect(state.tasks(.init(all)).map(\.outing) == [after.id] && state.tasks(.init(all)).map(\.member) == [maya])
        #expect(state.tasks([]).isEmpty)
        _ = send(&state, all)
        #expect(state.shared(all) == [after] && state.tasks([before]).map(\.outing) == [after.id])
        // The same day again, and now they don't want it there anymore.
        state.update(name: "", isIn: true, members: cards([me, maya, theo]), today: after.day)
        state.choice = .init(run: nil)
        #expect(state.tasks(.init(all)).map(\.content) == [nil] && state.tasks(.init(all)).map(\.outing) == [after.id])
    }

    /// The host could keep an old box and hand it out again.
    @Test func comingBackDoesNotBringBackWhatWasTakenBack() throws {
        var state = group()
        let run = try outing(by: maya), mine = try outing(by: me)
        #expect(read(&state, 1, run, id: run.id, revision: 5) == .read && read(&state, 2, nil, id: run.id, revision: 6) == .read)
        state.choice = .init(run: ShareChoice(), hike: nil)
        let sent = try #require(state.tasks([mine]).first), revision = state.begin(sent)
        state.leave(today: "2027-01-20")
        #expect(state.leftOn == "2027-01-20" && state.members.isEmpty && state.outings.isEmpty && state.name.isEmpty && !state.isIn)
        state = try JSONDecoder().decode(GroupState.self, from: JSONEncoder().encode(state))
        state.comeBack(today: "2027-02-01")
        state.update(name: "", isIn: true, members: cards([me, maya, theo], back: [me]), today: "2027-02-01")
        #expect(state.leftOn == nil && state.since == "2027-02-01" && state.choice.hike == nil)
        #expect(read(&state, 3, run, id: run.id, revision: 5) == .ignored && state.outings.isEmpty)
        #expect(read(&state, 4, run, id: run.id, revision: 7) == .read && state.outings.count == 1)
        // The others count the revisions as well.
        #expect(state.tasks([mine]).isEmpty && state.begin(sent, now: Date(timeIntervalSince1970: 1)) > revision)
    }

    /// Someone asks in January and is turned away. In March they ask again.
    @Test func theTimeWithoutTheGroupIsNeverShared() throws {
        var asked = GroupState(id: UUID(), name: "", address: "", me: me, since: "2027-01-01")
        asked.comeBack(today: "2027-03-01")
        #expect(asked.since == "2027-03-01")
        // The host says that they were in it all along, but the server didn't
        // know them.
        var state = group()
        let run = try outing(by: me)
        _ = send(&state, [run])
        state.markRemoved()
        state.comeBack(today: "2027-03-01")
        state.update(name: "", isIn: true, members: cards([me, maya, theo]), today: "2027-03-02")
        #expect(state.since == "2027-03-01" && state.tasks([run]).isEmpty)
        // Only a new key for the way there changes nothing.
        state.comeBack(today: "2027-04-01")
        #expect(state.since == "2027-03-01")
    }

    /// A host can leave someone out of the list for a moment.
    @Test func beingLeftOutErasesNothing() throws {
        var state = group()
        let run = try outing(by: maya)
        #expect(read(&state, 1, run, id: run.id) == .read)
        state.update(name: "", isIn: true, members: cards([me, theo]), today: "2027-01-01")
        #expect(state.outings.isEmpty)
        state.update(name: "", isIn: true, members: cards([me, maya, theo]), today: "2027-01-01")
        #expect(state.outings.map(\.id) == [run.id])
    }

    /// Not everything is known while runs are read, or without access to Health.
    @Test func whatIsOnlyOutOfSightStays() throws {
        var state = group()
        let run = try outing(by: me), other = try outing(by: me), never = try outing(by: me)
        state.choice = .init(run: ShareChoice(map: true))
        for task in state.tasks(.init([run, other], wrong: [other.id: [1000]])) { state.finish(task, revision: state.begin(task)) }
        let unsure = GroupState.Mine([run], kept: [run, other, never])
        #expect(state.tasks(unsure).isEmpty && state.tasks([run]).map(\.outing) == [other.id, other.id])
        #expect(state.tasks(.init([], kept: [run, other, never])).isEmpty && state.tasks(.init([run], kept: [])).isEmpty)
        // What the owner chooses still counts, and a wrong time stays out.
        state.choose(.init(run: ShareChoice()), for: maya)
        let less = state.tasks(unsure)
        #expect(Set(less.map(\.outing)) == [run.id, other.id] && less.allSatisfy { $0.member == maya && $0.content?.hasMap == false })
        #expect(less.first { $0.outing == other.id }?.content?.bests.contains { $0.meters == 1000 } == false && other.bests.contains { $0.meters == 1000 })
        state.choose(.init(run: nil), for: maya)
        let none = state.tasks(unsure)
        #expect(Set(none.map(\.outing)) == [run.id, other.id] && none.allSatisfy { $0.member == maya && $0.content == nil })
        #expect(none.allSatisfy { state.task(for: maya, $0.outing, unsure) == $0 })
        // Nobody new gets it.
        let sam = UUID()
        state.choose(nil, for: maya)
        state.update(name: "", isIn: true, members: cards([me, maya, theo, sam]), today: "2027-01-01")
        #expect(state.tasks(unsure).map(\.member) == [sam] && state.tasks(unsure).map(\.outing) == [run.id])
    }

    /// It was deleted and taken back. Then the phone can't read its runs for a
    /// moment, and only knows that somebody had it once.
    @Test func aDeletedRunStaysDeletedWhileRunsAreOutOfSight() throws {
        var state = group([maya])
        let run = try outing(by: me)
        _ = send(&state, [run])
        let back = try #require(state.tasks([]).first), revision = state.begin(back)
        // No answer yet, and then one.
        #expect(state.tasks(.init([], kept: [run])).map(\.content) == [nil])
        state.finish(back, revision: revision)
        #expect(state.tasks(.init([], kept: [run])).isEmpty)
        #expect(state.tasks([run]).count == 1, "It is there after all")
    }

    /// Someone has the map, and the owner turns it off while the phone can't read
    /// its runs.
    @Test func lessGoesOutAlsoWithoutAnAnswer() throws {
        var state = group([maya])
        let run = try outing(by: me), other = try outing(by: me), unsure = GroupState.Mine([], kept: [run, other])
        state.choice = .init(run: ShareChoice(map: true))
        _ = send(&state, [run])
        // Nobody knows whether the other one arrived.
        _ = state.begin(try #require(state.tasks([run, other]).first))
        #expect(state.tasks(unsure).map(\.content) == [nil], "It could be there with a map")
        state.choice = .init(run: ShareChoice())
        for _ in 0..<2 {
            let less = try #require(state.tasks(unsure).first { $0.outing == run.id })
            #expect(less.content?.hasMap == false)
            // No answer comes.
            _ = state.begin(less)
            state = try JSONDecoder().decode(GroupState.self, from: JSONEncoder().encode(state))
        }
        // The server forgot everything of someone who left, so nothing is sent
        // before the phone knows that the run is still there.
        state.update(name: "", isIn: true, members: cards([me, maya], back: [maya]), today: "2027-01-01")
        #expect(state.tasks(unsure).isEmpty && state.tasks([run, other]).count == 2)
    }

    /// From before the app kept what is in doubt, or when a run began.
    @Test func whatAnOlderAppLeftOpenIsTakenBack() throws {
        var state = group([maya])
        let run = try outing(by: me)
        _ = state.begin(try #require(state.tasks([run]).first))
        let file = String(decoding: try JSONEncoder().encode(state), as: UTF8.self), old = file.replacingOccurrences(of: #","doubt":"whether""#, with: "")
            .replacingOccurrences(of: #""doubt":"whether","#, with: "")
        #expect(old != file)
        state = try JSONDecoder().decode(GroupState.self, from: Data(old.utf8))
        #expect(state.tasks(.init([], kept: [run])).map(\.content) == [nil])
        // Its day may only look like the one they joined on.
        var joined = GroupState(id: UUID(), name: "", address: "", me: me, since: run.day)
        joined.update(name: "", isIn: true, members: cards([me, maya]), today: run.day)
        for task in joined.tasks([run]) { joined.finish(task, revision: joined.begin(task)) }
        joined.choice = .init(run: ShareChoice(map: true))
        #expect(joined.tasks(.init([], kept: [run])).allSatisfy { $0.content == nil })
    }

    /// The evening before joining in Samoa is two days later in Kiribati.
    @Test func aDayCanBeTwoAhead() throws {
        let samoa = try #require(TimeZone(identifier: "Pacific/Pago_Pago")), kiribati = try #require(TimeZone(identifier: "Pacific/Kiritimati"))
        // 23:30 on January 14.
        let start = Date(timeIntervalSince1970: 1_800_009_000), before = SharedOuting.day(of: start, in: samoa), label = SharedOuting.day(of: start, in: kiribati)
        var recording = CourseRun(course: .loop, startedAt: start).recording()
        func run(_ day: Double) throws -> SharedOuting {
            var there = Calendar(identifier: .gregorian)
            (there.timeZone, recording.startedAt) = (kiribati, start + day * 86_400)
            return try #require(SharedOuting.make(recording, RunAnalysis(recording), choice: ShareChoice(map: true), by: .init(id: me, name: "X"), id: UUID(), key: PrivacyKey(value: 7), calendar: there))
        }
        let since = SharedOuting.day(of: start + 3600, in: samoa)
        #expect(before < since && SharedOuting.day(of: start + 86_400, in: samoa) == since && label > since)
        var state = GroupState(id: UUID(), name: "", address: "", me: me, since: since, zone: samoa)
        state.update(name: "", isIn: true, members: cards([me, maya]), today: since)
        state.choice = .init(run: ShareChoice(map: true))
        let old = try run(0), later = try run(1)
        for task in state.tasks([old, later]) { state.finish(task, revision: state.begin(task)) }
        // The owner shows less, and the phone can't read its runs.
        state.choice = .init(run: ShareChoice())
        let less = state.tasks(.init([], kept: [old, later]))
        #expect(less.first { $0.outing == old.id }?.content == nil && less.first { $0.outing == later.id }?.content?.hasMap == false && less.count == 2)
    }

    /// Groups from before the time zone was kept.
    @Test func anOldGroupTakesTheLatestBeginningOfTheDay() throws {
        var file = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(GroupState(id: UUID(), name: "", address: "", me: me, since: "2027-01-15"))) as? [String: Any])
        file["zone"] = nil
        var old = try JSONDecoder().decode(GroupState.self, from: JSONSerialization.data(withJSONObject: file))
        old.update(name: "", isIn: true, members: cards([me]), today: "2027-01-20")
        let noon = Date(timeIntervalSince1970: 1_800_014_400)
        #expect(!old.covers(noon - 1) && old.covers(noon))
    }

    /// Someone joins at home, and flies east. The evening before is the same day as
    /// joining there.
    @Test func travellingSharesNothingFromBefore() throws {
        func calendar(_ zone: String) throws -> Calendar {
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = try #require(TimeZone(identifier: zone))
            return calendar
        }
        let home = try calendar("America/Chicago"), joined = Date(timeIntervalSince1970: 1_800_000_000)
        var state = GroupState(id: UUID(), name: "", address: "", me: me, since: SharedOuting.day(of: joined, calendar: home), zone: home.timeZone)
        state.update(name: "", isIn: true, members: cards([me, maya]), today: state.since)
        state = try JSONDecoder().decode(GroupState.self, from: JSONEncoder().encode(state))
        // 17:00 the day before in Chicago, and 8:00 on the day itself in Tokyo.
        let start = joined - 9 * 3600, recording = CourseRun(course: .loop, startedAt: start).recording()
        let run = try #require(SharedOuting.make(
            recording, RunAnalysis(recording), choice: ShareChoice(), by: .init(id: me, name: "X"), id: UUID(), key: PrivacyKey(value: 7), calendar: try calendar("Asia/Tokyo")
        ))
        #expect(run.day == state.since && !state.covers(start) && state.covers(joined))
        #expect(state.tasks(.init([run], starts: [run.id: start])).isEmpty && state.tasks(.init([run], starts: [run.id: joined])).count == 1)
    }

    @Test func memberHistoryUsesOnlyThisGroupsSharedActivity() throws {
        var state = group()
        let first = try outing(by: maya), last = try outing(by: maya, daysAfter: 3)
        let other = try outing(by: theo, id: first.id), mine = try outing(by: me)
        #expect(read(&state, 1, first, id: first.id) == .read)
        #expect(read(&state, 2, other, id: other.id, from: theo) == .read)
        #expect(read(&state, 3, last, id: last.id) == .read)
        let history = MemberHistory(state, member: maya, activity: .run, mine: [mine])
        #expect(history.outings.map(\.key) == [last.key, first.key])
        #expect(history.days == 2)
        #expect(history.seconds == first.seconds + last.seconds)
        #expect(history.longest == first.meters)
        #expect(MemberHistory(state, member: maya, activity: .hike, mine: []).outings.isEmpty)
        #expect(state.outings(by: me, mine: [mine]).isEmpty)
        _ = send(&state, [mine])
        #expect(state.outings(by: me, mine: [mine]) == [mine.showing(ShareChoice())])
    }

    @Test func onlySharedOutingsCountForTheOwner() throws {
        var state = group()
        let run = try outing(by: me), other = try outing(by: me)
        #expect(state.shared([run, other]).isEmpty)
        _ = send(&state, [run])
        #expect(state.shared([run, other]) == [run])
        // One of them is enough.
        state.choose(.init(run: nil), for: maya)
        _ = send(&state, [run])
        #expect(state.shared([run, other]) == [run])
        state.choose(.init(run: nil), for: theo)
        _ = send(&state, [run])
        #expect(state.shared([run, other]).isEmpty)
    }

    private func read(_ state: inout GroupState, _ number: UInt64, _ sent: SharedOuting?, id: UUID, revision: UInt64 = 1, from sender: UUID = maya, to: UUID = me, in other: UUID? = nil, isLastTry: Bool = false) -> GroupState.Reading {
        let letter = GroupLetter(group: other ?? state.id, to: to, outing: id, revision: revision, file: sent == nil ? nil : "file")
        return state.read(box: number, from: sender, outing: id, letter: letter, isLastTry: isLastTry) { _ in try #require(sent) }
    }

    @Test func readsWhatOthersSend() throws {
        var state = group()
        let run = try outing(by: maya), id = run.id
        #expect(read(&state, 1, run, id: id) == .read && state.outings.map(\.by.name) == ["Maya"] && state.lastBox == 1)
        // An old one again, for someone else, from another group, or as someone else.
        #expect(read(&state, 2, run, id: id) == .ignored && read(&state, 3, run, id: id, revision: 2, to: theo) == .ignored)
        #expect(read(&state, 4, run, id: id, revision: 2, in: UUID()) == .ignored && read(&state, 5, run, id: id, revision: 2, from: theo) == .ignored)
        #expect(read(&state, 6, run, id: UUID(), revision: 2) == .ignored && state.outings.count == 1 && state.lastBox == 6)
        // Taken back, and the old one can't come again.
        #expect(read(&state, 7, nil, id: id, revision: 3) == .read && state.outings.isEmpty)
        #expect(read(&state, 8, run, id: id, revision: 2) == .ignored && state.outings.isEmpty)
        #expect(state.read(box: 9, from: maya, outing: id, letter: nil) { _ in run } == .ignored && state.lastBox == 9)
        // Also not after they left and came back.
        state.update(name: "", isIn: true, members: cards([me]), today: "2027-01-01")
        state.update(name: "", isIn: true, members: cards([me, maya]), today: "2027-01-01")
        #expect(read(&state, 10, run, id: id, revision: 3) == .ignored && read(&state, 11, run, id: id, revision: 4) == .read)
    }

    /// The sender chooses the id, so two can have the same.
    @Test func twoCanSendTheSameID() throws {
        var state = group()
        let mayas = try outing(by: maya), theos = try outing(by: theo, id: mayas.id)
        #expect(read(&state, 1, mayas, id: mayas.id) == .read && read(&state, 2, theos, id: mayas.id, from: theo) == .read)
        #expect(state.outings.count == 2 && Set(state.outings.map(\.key)).count == 2)
        let board = Leaderboard(state.outings, of: [maya, theo], .run, by: .distance, in: .all)
        #expect(board.places.allSatisfy { $0.amount > 0 && $0.rank == 1 })
        // Only their own goes.
        #expect(read(&state, 3, nil, id: mayas.id, revision: 2, from: theo) == .read && state.outings.map(\.key) == [mayas.key])
    }

    /// Someone can join and send between the two questions.
    @Test func waitsForSomeoneWhoJustJoined() throws {
        var state = group([theo])
        let run = try outing(by: maya)
        #expect(read(&state, 5, run, id: run.id) == .unknownSender && state.lastBox == 0)
        state.update(name: "", isIn: true, members: cards([me, theo, maya]), today: "2027-01-01")
        #expect(read(&state, 5, run, id: run.id, isLastTry: true) == .read && state.lastBox == 5)
        // Someone who was removed doesn't hold up the others.
        #expect(read(&state, 6, run, id: run.id, revision: 9, from: UUID()) == .unknownSender)
        #expect(read(&state, 6, run, id: run.id, revision: 9, from: UUID(), isLastTry: true) == .ignored && state.lastBox == 6)
    }

    @Test func comesBackFromAFile() throws {
        var state = group()
        state.choose(.init(hike: nil), for: theo)
        _ = send(&state, [try outing(by: me)])
        let run = try outing(by: maya)
        #expect(read(&state, 1, run, id: run.id) == .read)
        #expect(try JSONDecoder().decode(GroupState.self, from: JSONEncoder().encode(state)) == state)
    }
}

@Suite struct LeaderboardTests {
    @Test func addsUpAMonth() throws {
        let runs = [
            try outing(by: maya), try outing(by: maya, daysAfter: 3), try outing(by: theo, daysAfter: 1),
            // In February, and by someone who left.
            try outing(by: theo, daysAfter: 30), try outing(by: UUID()),
        ]
        let january = Leaderboard(runs + runs, of: [me, maya, theo], .run, by: .distance, in: .month(2027, 1))
        #expect(january.places.map(\.id) == [maya, theo, me] && january.places.map(\.rank) == [1, 2, 3])
        #expect(january.places[0].amount == 2 * (runs[0].meters ?? 0) && january.places[0].share == 1 && january.places[2].amount == 0)
        let all = Leaderboard(runs, of: [me, maya, theo], .run, by: .distance, in: .all)
        #expect(all.places.prefix(2).map(\.rank) == [1, 1] && all.rank(of: me) == 3)
        #expect(Leaderboard(runs, of: [maya, theo], .run, by: .climb, in: .year(2027)).places[0].amount > 0)
        #expect(Leaderboard(runs, of: [maya], .hike, by: .distance, in: .all).places == [.init(id: maya, rank: 1, amount: 0, share: 0)])
        #expect(Leaderboard([], of: [], .run, by: .distance, in: .all).places.isEmpty)
    }
}
