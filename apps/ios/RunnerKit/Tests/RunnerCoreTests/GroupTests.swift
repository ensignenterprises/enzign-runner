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
        let tasks = state.tasks(originals)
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
        #expect(state.tasks(all).map(\.outing) == [after.id] && state.tasks(all).map(\.member) == [maya])
        #expect(state.tasks([]).isEmpty)
        _ = send(&state, all)
        #expect(state.shared(all) == [after] && state.tasks([before]).map(\.outing) == [after.id])
        // The same day again, and now they don't want it there anymore.
        state.update(name: "", isIn: true, members: cards([me, maya, theo]), today: after.day)
        state.choice = .init(run: nil)
        #expect(state.tasks(all).map(\.content) == [nil] && state.tasks(all).map(\.outing) == [after.id])
    }

    /// The host could keep an old box and hand it out again.
    @Test func comingBackDoesNotBringBackWhatWasTakenBack() throws {
        var state = group()
        let run = try outing(by: maya), mine = try outing(by: me)
        #expect(read(&state, 1, run, id: run.id, revision: 5) == .read && read(&state, 2, nil, id: run.id, revision: 6) == .read)
        state.choice = .init(run: ShareChoice(), hike: nil)
        let sent = try #require(state.tasks([mine]).first), revision = state.begin(sent)
        state.leave()
        #expect(state.hasLeft && state.members.isEmpty && state.outings.isEmpty && state.name.isEmpty && !state.isIn)
        state = try JSONDecoder().decode(GroupState.self, from: JSONEncoder().encode(state))
        state.comeBack(to: "new", today: "2027-02-01")
        state.update(name: "", isIn: true, members: cards([me, maya, theo], back: [me]), today: "2027-02-01")
        #expect(!state.hasLeft && state.address == "new" && state.since == "2027-02-01" && state.choice.hike == nil)
        #expect(read(&state, 3, run, id: run.id, revision: 5) == .ignored && state.outings.isEmpty)
        #expect(read(&state, 4, run, id: run.id, revision: 7) == .read && state.outings.count == 1)
        // The others count the revisions as well.
        #expect(state.tasks([mine]).isEmpty && state.begin(sent, now: Date(timeIntervalSince1970: 1)) > revision)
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

    /// Not everything is known right after an update, or without access to Health.
    @Test func whatIsOnlyUnknownIsNotTakenBack() throws {
        var state = group([maya])
        let run = try outing(by: me), other = try outing(by: me)
        _ = send(&state, [run, other])
        #expect(state.tasks([run], isAll: false).isEmpty && state.tasks([run]).map(\.outing) == [other.id])
        // The owner's own wish still counts.
        state.choice = .init(run: nil)
        #expect(state.tasks([run], isAll: false).map(\.outing) == [run.id] && state.tasks([run], isAll: false).first?.content == nil)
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
