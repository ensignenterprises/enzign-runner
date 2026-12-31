import Foundation
import Testing
@testable import RunnerCore

private let theo = SharedOuting.Person(id: UUID(), name: "Theo")
private let key = PrivacyKey(value: 7)

/// Stands in for real signatures, which this package can't make on Linux: the
/// key is the person's id, and the signature is a sum of everything.
private enum FakeSeal {
    static func sum(_ text: Data, _ key: Data) -> Data {
        let sum = (text + key).reduce(UInt64(14_695_981_039_346_656_037)) { ($0 ^ UInt64($1)) &* 1_099_511_628_211 }
        return Data(String(sum).utf8)
    }

    static func by(_ person: UUID) -> (Data) -> SharedOuting.Seal {
        { text in
            let key = Data(person.uuidString.utf8)
            return SharedOuting.Seal(key: key, signature: sum(text, key))
        }
    }

    static func owner(_ text: Data, _ seal: SharedOuting.Seal) -> UUID? {
        seal.signature == sum(text, seal.key) ? UUID(uuidString: String(decoding: seal.key, as: UTF8.self)) : nil
    }
}

extension SharedOuting {
    fileprivate func file() throws -> Data { try file(FakeSeal.by(by.id)) }
    fileprivate static func read(_ data: Data) throws -> SharedOuting { try read(data, owner: FakeSeal.owner) }
    /// What it says, without the seal around it.
    fileprivate func text() throws -> String {
        let envelope = try JSONSerialization.jsonObject(with: file()) as? [String: Any]
        return envelope?["outing"] as? String ?? ""
    }
    fileprivate func text(without fields: [String]) throws -> String {
        var outing = try JSONSerialization.jsonObject(with: Data(text().utf8)) as? [String: Any]
        for field in fields { outing?[field] = nil }
        return String(decoding: try JSONSerialization.data(withJSONObject: outing ?? [:], options: .sortedKeys), as: UTF8.self)
    }
}

private func outing(
    _ run: CourseRun, _ choice: ShareChoice, trail: Trail? = nil, by person: SharedOuting.Person = theo, id: UUID = UUID(),
    races: Set<Double> = [], wrong: Set<Double> = []
) -> SharedOuting? {
    let recording = run.recording()
    return SharedOuting.make(
        recording, RunAnalysis(recording), choice: choice, by: person, id: id, trail: trail, races: races, wrong: wrong, key: key
    )
}

/// A course as a trail on the map.
private func trail(_ course: SyntheticCourse, id: String = "us/x/ridge", isLoop: Bool = false, climb: Double = 300, descent: Double = 0) -> Trail {
    Trail(id: id, name: "Ridge", area: nil, isLoop: isLoop, climb: climb, descent: descent, level: .hard, line: course.corners.map {
        RouteTrack.Place(latitude: 30 + $0.north / 111_195, longitude: -40 + $0.east / (111_195 * cos(30 * Double.pi / 180)))
    })
}

private func length(_ outing: SharedOuting) -> Double {
    outing.route.reduce(0) { sum, line in sum + zip(line, line.dropFirst()).reduce(0) { $0 + $1.0.place.meters(toLatitude: $1.1.place.latitude, longitude: $1.1.place.longitude) } }
}

@Suite struct SharedRunTests {
    @Test func onlyTheTimeSaysNothingOfThePlace() throws {
        let sent = try #require(outing(CourseRun(course: .loop, error: .drifting(4)), .usual(.run)))
        #expect(sent.route.isEmpty && sent.trail == nil && sent.heartRate == nil)
        #expect(abs((sent.meters ?? 0) - SyntheticCourse.loop.length) < 60)
        let text = try sent.text()
        #expect(!text.contains("line") && !text.contains("latitude") && text.contains("2027-01-15"))
        // Not the time of day either.
        #expect(!text.contains("startedAt") && !text.contains("T0"))
    }

    /// Two runs along one street. One of them takes a detour first, close to the
    /// door, where nothing shows. What friends get is the same, to the byte.
    @Test func nothingTellsHowFarTheDoorIs() throws {
        let street: [SyntheticCourse.Corner] = [(0, 3000), (1500, 3000)], id = UUID()
        let straight = SyntheticCourse(corners: [(0, -60)] + street)
        let winding = SyntheticCourse(corners: [(0, -60), (0, 150), (60, 150), (60, 170), (-60, 170), (-60, 190), (0, 190)] + street)
        #expect(winding.length > straight.length + 200)
        for choice in [ShareChoice(map: true), ShareChoice(flyover: true, heartRate: true)] {
            let a = try #require(outing(CourseRun(course: straight), choice, id: id)), b = try #require(outing(CourseRun(course: winding), choice, id: id))
            #expect(!a.route.isEmpty && a.seconds < CourseRun(course: straight).time(from: 0, to: straight.length) - 200)
            #expect(try a.file() == b.file())
        }
    }

    /// The ground next to the line is hidden, too.
    @Test func hiddenHeightsAndHeartbeatsChangeNothing() throws {
        var flat = SyntheticRun(legs: [.init(meters: 6000, grade: 0, speed: 3)]).recording()
        let id = UUID()
        let shown = RouteShape.visible(flat, key: key).flatMap { $0 }, from = try #require(shown.first?.time), to = try #require(shown.last?.time)
        // The strap has nothing to say for a while, right where the line begins.
        flat.heartRate.removeAll { (from...from + 20).contains($0.time) }
        func sent(_ run: RunRecording) throws -> SharedOuting {
            try #require(SharedOuting.make(run, RunAnalysis(run), choice: ShareChoice(flyover: true, heartRate: true), by: theo, id: id, key: key))
        }
        var hill = flat, real = flat
        for (index, point) in flat.route.enumerated() {
            if point.time < from || point.time > to { hill.route[index].altitude += 25 }
            real.route[index].altitude += 0.05 * 3 * min(200, max(0, point.time - (from + to) / 2 + 200))
        }
        for index in flat.heartRate.indices where flat.heartRate[index].time < from || flat.heartRate[index].time > to { hill.heartRate[index].bpm = 3000 }
        let plain = try sent(flat)
        #expect(plain.hasMap && plain.heartRate == 150)
        #expect(try plain == sent(hill))
        // The phone counted more meters than GPS, and only where nothing shows. Best
        // times may be from there.
        hill.totalDistance = 6120
        var more = try sent(hill), less = plain
        (more.bests, less.bests) = ([], [])
        #expect(more == less)
        // A hill that shows still counts.
        #expect(abs((try sent(real).climb ?? 0) - 30) < 3)
    }

    /// Half of a rest is hidden, and the other half is too short to be one.
    @Test func aRestCountsOnlyAsFarAsItShows() throws {
        let hike = SyntheticRun(activity: .hike, legs: [.init(meters: 900, grade: 0, speed: 1.5), .init(meters: 900, grade: 0, speed: 1.5)], restAfterLeg: [0: 80]).recording()
        let tracks = RunAnalysis(hike).tracks
        func resting(from: Double) -> Double {
            let part = tracks.measure(hike, [.init(start: (tracks.distance.value(at: from), from), end: (1800, 1280))])[0].stretch
            return part.time - part.movingTime
        }
        #expect(abs(resting(from: 300) - 80) <= 3 && resting(from: 640) == 0)
    }

    /// A red light at every corner.
    @Test func aRunInManyPiecesStillOpens() throws {
        var run = SyntheticRun(legs: [.init(meters: 9000, grade: 0, speed: 3)]).recording()
        run.pauses = stride(from: 3.0, to: 2998, by: 4).map { Span(start: $0 + 0.2, end: $0 + 0.8) }
        let sent = try #require(SharedOuting.make(run, RunAnalysis(run), choice: ShareChoice(flyover: true), by: theo, id: UUID(), key: key))
        #expect(sent.route.count == 500)
        #expect(try SharedOuting.read(sent.file()) == sent)
    }

    /// Someone waits at home, pauses, and starts again far away. The distance is the
    /// same all along, but the wait is hidden.
    @Test func aStopWhereNothingShowsStaysOut() throws {
        var run = RunRecording(startedAt: Date(timeIntervalSince1970: 1_800_000_000), elapsed: 0)
        func add(_ north: Double, _ meters: Double) {
            run.route.append(RoutePoint(time: run.elapsed, latitude: 30 + north / 111_195, longitude: -40, altitude: 0, accuracy: 5, altitudeAccuracy: 3))
            run.distance.append(Measured(start: run.elapsed, end: run.elapsed + 1, amount: meters))
            run.elapsed += 1
        }
        for second in 0..<30 { add(Double(second) * 3, 3) }
        for _ in 0..<300 { add(90, 0) }
        run.pauses = [Span(start: run.elapsed, end: run.elapsed + 600)]
        run.elapsed += 600
        for second in 0..<1500 { add(3000 + Double(second) * 3, 3) }
        let sent = try #require(SharedOuting.make(run, RunAnalysis(run), choice: ShareChoice(flyover: true), by: theo, id: UUID(), key: key))
        // The last reading at home is at the same running time as the first one away.
        func moved(_ up: Double) -> SharedOuting? {
            var run = run
            let pause = run.pauses[0]
            for index in run.route.indices where run.route[index].time <= pause.start { run.route[index].altitude = up }
            run.route.append(RoutePoint(time: pause.start, latitude: 30 + 90 / 111_195, longitude: -40, altitude: up, accuracy: 5, altitudeAccuracy: 3))
            return SharedOuting.make(run, RunAnalysis(run), choice: ShareChoice(flyover: true), by: theo, id: sent.id, key: key)
        }
        #expect(moved(0) != nil && moved(0) == moved(400))
        let last = try #require(sent.route.last?.last?.time)
        #expect(sent.hasMap && abs(sent.seconds - last) <= 1 && abs(sent.movingSeconds - last) <= 1, "\(sent.seconds) s, and the line takes \(last) s")
    }

    @Test func theNumbersAreAboutTheMap() throws {
        for seed in UInt64(1)...6 {
            for run in [CourseRun(course: .loop, seed: seed), CourseRun(course: .loop.laps(3), seed: seed), CourseRun(course: .loop, pause: (2000, 300), seed: seed)] {
                let sent = try #require(outing(run, ShareChoice(flyover: true)))
                let meters = try #require(sent.meters)
                #expect(abs(length(sent) - meters) < 0.02 * meters, "\(length(sent)) m on the map, and \(meters) m said")
                #expect(meters < run.course.length - 300)
                #expect(sent.route.first?.first?.time == 0)
                #expect(abs((sent.route.last?.last?.time ?? 0) - sent.seconds) <= 2)
                // Farther than what shows would give the rest away.
                #expect(sent.bests.allSatisfy { $0.meters <= meters })
            }
        }
    }

    @Test func aMapNeedsAKeyAndARoute() throws {
        let recording = CourseRun(course: .loop).recording(), run = RunAnalysis(recording)
        let sent = try #require(SharedOuting.make(recording, run, choice: ShareChoice(flyover: true), by: theo, id: UUID(), key: nil))
        #expect(sent.route.isEmpty && abs((sent.meters ?? 0) - run.total.distance) < 1)
        var indoors = recording
        (indoors.route, indoors.isIndoor) = ([], true)
        #expect(SharedOuting.make(indoors, RunAnalysis(indoors), choice: ShareChoice(map: true), by: theo, id: UUID(), key: key)?.route.isEmpty == true)
    }

    @Test func aFileStaysTheSame() throws {
        let sent = try #require(outing(CourseRun(course: .loop.laps(3), error: .drifting(4)), ShareChoice(flyover: true, heartRate: true), races: [5000]))
        let data = try sent.file()
        #expect(try SharedOuting.read(data) == sent)
        #expect(sent.heartRate == 150 && sent.bests.first { $0.meters == 5000 }?.isRace == true && sent.bests.first { $0.meters == 3000 }?.isRace == false)
        // Small enough for any message.
        #expect(data.count < 6000, "\(data.count) bytes for \(sent.meters ?? 0) m")
    }

    @Test func refusesFilesThatMakeNoSense() throws {
        let sent = try #require(outing(CourseRun(course: .loop), ShareChoice(flyover: true)))
        let good = try #require(try JSONSerialization.jsonObject(with: Data(sent.text().utf8)) as? [String: Any])
        /// Signed by whoever made it, so only the checks are left to refuse it.
        func isRefused(_ key: String, _ value: Any?) throws -> Bool {
            var bad = good
            bad[key] = value
            let text = try JSONSerialization.data(withJSONObject: bad), seal = FakeSeal.by(theo.id)(text)
            let file: [String: Any] = [
                "version": 1, "outing": String(decoding: text, as: UTF8.self), "key": seal.key.base64EncodedString(), "signature": seal.signature.base64EncodedString(),
            ]
            return (try? SharedOuting.read(JSONSerialization.data(withJSONObject: file))) == nil
        }
        #expect(try !isRefused("meters", 4000) && !isRefused("somethingNew", "x"))
        for (key, value) in [
            ("version", 2), ("version", 0), ("meters", -1), ("meters", 1e9), ("seconds", 0), ("seconds", 1e9), ("moving", 1e8), ("climb", -5), ("heart", 900),
            ("day", "2026-13-01"), ("day", "2026-02-30"), ("day", "yesterday"), ("activity", "swim"), ("bests", [["meters": 5000, "seconds": 60, "isRace": false]]),
            ("bests", [["meters": 5001, "seconds": 2000, "isRace": false]]), ("bests", [["meters": 5000, "seconds": 1e30, "isRace": false]]), ("lines", [["line": "??", "times": "??"]]), ("lines", [["line": "\u{1}"]]),
            ("by", ["id": UUID().uuidString, "name": " \n "]), ("walks", [["meters": "??", "times": "??"]]), ("trailTime", 500), ("id", "x"),
            // A recording that says it is a hike.
            ("activity", "hike"),
        ] as [(String, Any)] { #expect(try isRefused(key, value), "\(key): \(value)") }
        #expect(throws: SharedOuting.Problem.self) { try SharedOuting.read(Data("{}".utf8)) }
        #expect(throws: SharedOuting.Problem.self) { try SharedOuting.read(Data(repeating: 32, count: SharedOuting.largest + 1)) }
    }

    /// Someone who has a file knows the ids in it, and can write another one.
    @Test func nobodyCanSendAsAnotherPerson() throws {
        let sent = try #require(outing(CourseRun(course: .loop), ShareChoice())), stranger = UUID()
        var file = try #require(try JSONSerialization.jsonObject(with: sent.file()) as? [String: Any])
        func read() throws -> SharedOuting { try SharedOuting.read(JSONSerialization.data(withJSONObject: file)) }
        #expect(try read() == sent)
        let faster = try sent.text().replacingOccurrences(of: "\"seconds\":\(Int(sent.seconds))", with: "\"seconds\":\(Int(sent.seconds) - 60)")
        #expect(try faster != sent.text())
        file["outing"] = faster
        #expect(throws: SharedOuting.Problem.self) { try read() }
        // Signed well, but by someone else.
        let seal = FakeSeal.by(stranger)(Data(faster.utf8))
        (file["key"], file["signature"]) = (seal.key.base64EncodedString(), seal.signature.base64EncodedString())
        #expect(throws: SharedOuting.Problem.self) { try read() }
    }

    /// A run keeps one set of numbers once somebody has it.
    @Test func everybodyGetsAPartOfTheSame() throws {
        let everything = ShareChoice(flyover: true, heartRate: true)
        let run = try #require(outing(CourseRun(course: .loop, error: .drifting(4)), everything))
        let ridge = SyntheticCourse(corners: [(0, 0), (300, 900), (100, 2000), (500, 3000)])
        let hike = try #require(outing(CourseRun(course: ridge, speed: 1.2, activity: .hike), everything, trail: trail(ridge)))
        for all in [run, hike] {
            #expect(all.hasMap && all.showing(everything) == all)
            let time = all.showing(ShareChoice()), map = all.showing(ShareChoice(map: true))
            #expect(!time.hasMap && time.heartRate == nil && time.trailTime == nil && time.steps.isEmpty && time.route.isEmpty)
            #expect(map.hasMap && map.steps.isEmpty && map.route.allSatisfy { $0.allSatisfy { $0.time == nil } } && map.trailTime == all.trailTime)
            for less in [time, map] {
                #expect(less.meters == all.meters && less.seconds == all.seconds && less.climb == all.climb && less.bests == all.bests && less.id == all.id)
                #expect(try SharedOuting.read(less.file()) == less)
            }
            #expect(!all.showing(everything, wrong: [1000]).bests.contains { $0.meters == 1000 })
        }
    }

    /// Also not after Health took a run over, or when a watch has it too.
    @Test func aRunKeepsWhatWasSentUnderEveryId() throws {
        func copy(_ id: UUID, recorded: UUID? = nil) -> HealthRun {
            HealthRun(id: id, activity: .run, startedAt: .now, time: 1800, distance: 5000, weather: nil, recordedID: recorded)
        }
        let here = UUID(), health = UUID(), watch = UUID()
        var book = FriendBook()
        let before = [copy(here, recorded: here)], after = [copy(health, recorded: here), copy(watch)]
        #expect(book.original(of: before) == nil)
        let id = book.sentID(of: before), run = CourseRun(course: .loop)
        let whole = try #require(outing(run, ShareChoice(), id: id)), map = try #require(outing(run, ShareChoice(map: true), id: id))
        let first = book.promise(before, as: whole), other = book.promise(after, as: map), again = book.promise(after, as: whole)
        #expect(first != nil && other == nil && again != nil)
        #expect(book.original(of: after) == whole && book.original(of: [copy(watch)]) == whole && book.sentID(of: after) == id)
        // Closing the second sheet doesn't take back the first one.
        if let again { book.takeBack(again) }
        #expect(book.original(of: before) == whole)
        if let first { book.takeBack(first) }
        #expect(book.original(of: before) == nil)
        let isMap = book.promise(before, as: map) != nil
        #expect(isMap && book.original(of: after)?.hasMap == true)
    }

    /// A group sends a run while the page for sending it to a friend is open.
    /// Closing that page must not make the phone forget what the group has.
    @Test func closingAPageTakesBackOnlyItsOwn() throws {
        let copies = [HealthRun(id: UUID(), activity: .run, startedAt: .now, time: 1800, distance: 5000, weather: nil)]
        let run = CourseRun(course: .loop), whole = try #require(outing(run, ShareChoice())), map = try #require(outing(run, ShareChoice(map: true)))
        /// What is known after the first page was closed without sending.
        func known(after edit: (inout FriendBook, FriendBook.Promise) -> Void) throws -> SharedOuting? {
            var book = FriendBook()
            let promise = book.promise(copies, as: map), first = try #require(promise)
            edit(&book, first)
            // It has to be in the file, too.
            book = try JSONDecoder().decode(FriendBook.self, from: JSONEncoder().encode(book))
            book.takeBack(first)
            return book.original(of: copies)
        }
        let alone = try known { _, _ in }
        #expect(alone == nil)
        // The group gets what is promised, and never another version.
        var given: SharedOuting?
        let group = try known { book, _ in given = book.give(copies, as: whole) }
        #expect(given == map && group == map)
        let sent = try known { book, first in book.keep(first) }
        #expect(sent == map)
        // A second page is still open, was sent, or was closed as well.
        let open = try known { book, _ in _ = book.promise(copies, as: map) }
        #expect(open == map)
        let second = try known { book, _ in if let promise = book.promise(copies, as: map) { book.keep(promise) } }
        #expect(second == map)
        let closed = try known { book, _ in if let promise = book.promise(copies, as: map) { book.takeBack(promise) } }
        #expect(closed == nil)
    }

    /// The Watch's copy turns up later, and the phone's own is deleted then.
    @Test func aNewCopyIsKnownToo() throws {
        func copy(_ id: UUID) -> HealthRun { HealthRun(id: id, activity: .run, startedAt: .now, time: 1800, distance: 5000, weather: nil) }
        let phone = copy(UUID()), watch = copy(UUID()), whole = try #require(outing(CourseRun(course: .loop), ShareChoice()))
        for _ in 0..<8 {
            var book = FriendBook()
            // Both already had a name, and only one was sent.
            _ = (book.sentID(of: [watch]), book.give([phone], as: whole))
            let both = book.give([phone, watch], as: whole)
            #expect(both == whole && book.original(of: [watch]) == whole)
            #expect(book.sentStarts.values.contains(min(phone.startedAt, watch.startedAt)))
        }
    }

    /// From before a promise could be taken back only once.
    @Test func readsABookFromBeforeGroups() throws {
        let copies = [HealthRun(id: UUID(), activity: .run, startedAt: .now, time: 1800, distance: 5000, weather: nil)]
        var book = FriendBook()
        let whole = try #require(outing(CourseRun(course: .loop), ShareChoice()))
        _ = book.give(copies, as: whole)
        var old = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(book)) as? [String: Any])
        old["open"] = nil
        var read = try JSONDecoder().decode(FriendBook.self, from: JSONSerialization.data(withJSONObject: old))
        let promise = read.promise(copies, as: whole)
        read.takeBack(try #require(promise))
        #expect(read.original(of: copies) == whole)
    }

    /// Nobody knows anymore what was sent, so nothing from before can go out again
    /// with other numbers.
    @Test func aDamagedBookSendsNothingTwice() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString), file = FriendBookFile(url: folder.appending(path: "friends.json"))
        defer { try? FileManager.default.removeItem(at: folder) }
        func run(_ days: Double, copyOf recorded: UUID? = nil) -> [HealthRun] {
            [HealthRun(id: UUID(), activity: .run, startedAt: Date(timeIntervalSince1970: 1_800_000_000 + days * 86_400), time: 1800, distance: 5000, weather: nil, recordedID: recorded)]
        }
        let new = try file.load()
        #expect(!new.isForgotten(run(0)))
        try file.save(new)
        try Data("{\"me\":".utf8).write(to: file.url)
        _ = try file.load(now: Date(timeIntervalSince1970: 1_800_000_000))
        // Also after the app was closed.
        var book = try file.load()
        #expect(book.isForgotten(run(-1)) && !book.isForgotten(run(1)))
        #expect(FileManager.default.fileExists(atPath: file.url.path + ".damaged"))
        let known = run(-2)
        _ = book.give(known, as: try #require(outing(CourseRun(course: .loop), ShareChoice())))
        #expect(!book.isForgotten(known))
    }

    /// Health leaves out the runs of other apps when it isn't allowed to show them.
    @Test func aListWithoutOtherAppsIsNotWhole() throws {
        func run(recorded: UUID? = nil) -> HealthRun { HealthRun(id: UUID(), activity: .run, startedAt: .now, time: 1800, distance: 5000, weather: nil, recordedID: recorded) }
        let own = run(recorded: UUID()), watch = run(), whole = try #require(outing(CourseRun(course: .loop), ShareChoice()))
        var book = FriendBook()
        _ = book.give([own], as: whole)
        #expect(book.seemsWhole([]) && book.seemsWhole([own]))
        _ = book.give([watch], as: whole)
        #expect(!book.seemsWhole([]) && !book.seemsWhole([own]) && book.seemsWhole([own, run()]))
    }

    /// Some phones are in the year 2570.
    @Test func theDayIsTheSameInEveryCalendar() throws {
        let recording = CourseRun(course: .loop).recording(), run = RunAnalysis(recording)
        for kind in [Calendar.Identifier.gregorian, .buddhist, .islamicUmmAlQura, .hebrew, .japanese] {
            var calendar = Calendar(identifier: kind)
            calendar.timeZone = try #require(TimeZone(identifier: "UTC"))
            let sent = try #require(SharedOuting.make(recording, run, choice: ShareChoice(), by: theo, id: UUID(), key: key, calendar: calendar))
            #expect(sent.day == "2027-01-15")
        }
    }

    @Test func aWrongRecordIsNotSent() throws {
        let sent = try #require(outing(CourseRun(course: .loop.laps(2)), ShareChoice(), wrong: [5000]))
        #expect(!sent.bests.contains { $0.meters == 5000 } && sent.bests.contains { $0.meters == 1000 })
    }

    @Test func aFlyoverNeedsTheMap() {
        var choice = ShareChoice.usual(.run)
        #expect(!choice.map && !choice.flyover && ShareChoice.usual(.hike).flyover)
        choice.setFlyover(true)
        #expect(choice.map && choice.flyover)
        choice.setMap(false)
        #expect(!choice.map && !choice.flyover)
    }
}

@Suite struct TrailWalkTests {
    private static let ridge = SyntheticCourse(corners: [(0, 0), (300, 900), (100, 2000), (500, 3000)], hills: [(200, 3000, 0.1)])

    private func best(_ run: CourseRun, on trail: Trail) -> Double? {
        let recording = run.recording()
        return RouteTrack(recording, RunAnalysis(recording)).flatMap { trail.bestTime(along: $0.lines) }
    }

    private func hike(_ course: SyntheticCourse, seed: UInt64 = 1, speed: Double = 1.2) -> CourseRun {
        CourseRun(course: course, speed: speed, error: .drifting(8), seed: seed, activity: .hike)
    }

    @Test func timesTheWayUp() throws {
        for seed in UInt64(1)...8 {
            let up = hike(Self.ridge, seed: seed), both = hike(Self.ridge.thereAndBack, seed: seed)
            let real = up.time(from: 0, to: Self.ridge.length)
            // Nobody has to touch the very ends.
            for run in [up, both] {
                let time = try #require(best(run, on: trail(Self.ridge)))
                #expect(abs(time - real) < 0.04 * real, "\(time) s for \(real) s")
            }
            // Only down is no match for the way up, unless it is flat.
            #expect(best(hike(Self.ridge.reversed, seed: seed), on: trail(Self.ridge)) == nil)
            #expect(best(hike(Self.ridge.reversed, seed: seed), on: trail(Self.ridge, climb: 10)) != nil)
        }
    }

    /// Someone who begins in the middle of a loop has to come back there.
    @Test func mostOfALoopIsNoLoop() throws {
        let loop = SyntheticCourse.loop, length = loop.length
        for (course, isForward) in [(loop, true), (loop.reversed, false)] {
            for begin in [0.3, 0.5, 0.7] {
                func walked(_ share: Double) -> CourseRun {
                    var run = hike(course.laps(3), speed: 1.2)
                    (run.error, run.startsAt, run.endsAt) = (.none, begin * length, -(3 - begin - share) * length)
                    return run
                }
                #expect(best(walked(0.96), on: trail(loop, isLoop: true)) == nil, "\(isForward) \(begin)")
                #expect(best(walked(1), on: trail(loop, isLoop: true)) != nil, "\(isForward) \(begin)")
                #expect(best(walked(1.6), on: trail(loop, isLoop: true)) != nil, "\(isForward) \(begin)")
            }
        }
    }

    /// The first and last 60 m are too much of a short one.
    @Test func aShortLoopHasNoTime() {
        let small = SyntheticCourse(corners: [(0, 0), (0, 100), (100, 100), (100, 0), (0, 0)])
        #expect(best(hike(small), on: trail(small, isLoop: true)) == nil)
    }

    /// All two kilometers, and not the fastest part of them.
    @Test func timesAllOfIt() throws {
        let straight = SyntheticCourse(corners: [(0, 0), (0, 2000)]), slowEnd = { (meters: Double) in meters > 1800 ? 0.5 : 1.0 }
        for (pacing, seconds) in [({ _ in 1 }, 2000.0), (slowEnd, 2200)] {
            let run = CourseRun(course: straight, speed: 1, pacing: pacing, activity: .hike)
            #expect(abs(try #require(best(run, on: trail(straight))) - seconds) < 60, "\(best(run, on: trail(straight)) ?? 0)")
        }
        // Trees hide the sky for a while, but the steps add up.
        #expect(best(CourseRun(course: straight, speed: 1, gap: (450, 550), activity: .hike), on: trail(straight)) != nil)
        #expect(best(CourseRun(course: straight, speed: 1, gap: (300, 700), activity: .hike), on: trail(straight)) == nil)
    }

    @Test func aPartIsNoTime() {
        let half = SyntheticCourse(corners: [(0, 0), (300, 900), (100, 2000)]).thereAndBack
        for seed in UInt64(1)...5 { #expect(best(hike(half, seed: seed), on: trail(Self.ridge)) == nil) }
        // Up the first half, then by car to the end.
        #expect(best(hike(SyntheticCourse(corners: [(0, 0), (300, 900), (100, 1700), (900, 1700), (900, 3000), (500, 3000)])), on: trail(Self.ridge)) == nil)
    }

    @Test func timesALoopInBothDirections() throws {
        let loop = SyntheticCourse.loop
        for seed in UInt64(1)...5 {
            for course in [loop, loop.reversed] {
                let run = hike(course, seed: seed), real = run.time(from: 0, to: loop.length)
                let time = try #require(best(run, on: trail(loop, isLoop: true)))
                #expect(abs(time - real) < 0.04 * real, "\(time) s for \(real) s")
            }
            // The better of two laps, and not both.
            var twice = hike(loop.laps(2), seed: seed)
            twice.pacing = { $0 > loop.length ? 1.25 : 1 }
            let time = try #require(best(twice, on: trail(loop, isLoop: true)))
            #expect(time < twice.time(from: 0, to: loop.length) * 0.9)
        }
    }

    @Test func aHikeShowsTheTrailAndNotTheRecording() throws {
        let ridge = trail(Self.ridge), run = hike(Self.ridge.thereAndBack)
        let sent = try #require(outing(run, .usual(.hike), trail: ridge))
        #expect(sent.trail == ridge && sent.route.isEmpty && sent.trailTime != nil)
        let steps = try #require(sent.steps.first), last = try #require(sent.steps.last?.last)
        #expect(steps[0] == (60, 0) && last.meters == 60 && abs(last.time - sent.seconds) <= 2)
        #expect(steps.map(\.meters).max() ?? 0 > ridge.distance - 60)
        let data = try sent.file()
        #expect(try SharedOuting.read(data) == sent && data.count < 3000, "\(data.count) bytes")
        // Without a trail there is nothing that may show.
        let other = try #require(outing(run, .usual(.hike)))
        #expect(other.trail == nil && other.steps.isEmpty && other.route.isEmpty)
        #expect(try #require(outing(run, ShareChoice(map: true), trail: ridge)).steps.isEmpty)
    }

    /// A door 45 m up the trail is as good as the parking lot.
    @Test func nothingTellsWhereNearTheEndSomeoneStarted() throws {
        let id = UUID()
        for straight in [300.0, 1000, 1500].map({ SyntheticCourse(corners: [(0, 0), (0, $0)]) }) {
            for course in [straight, straight.thereAndBack] { try startsAlike(course, on: straight, id: id) }
        }
    }

    private func startsAlike(_ course: SyntheticCourse, on straight: SyntheticCourse, id: UUID) throws {
        do {
            let files = try [0.0, 20, 45].map { offset in
                let run = CourseRun(course: course, speed: 1.2, startsAt: offset, endsAt: course.length > straight.length ? -offset : 0, activity: .hike)
                return try #require(outing(run, .usual(.hike), trail: trail(straight), id: id))
            }
            for file in files.dropFirst() {
                #expect(try file.text(without: ["bests", "walks"]) == files[0].text(without: ["bests", "walks"]))
                // Around the turn, a few meters depend on where the recording has
                // its places.
                let moments = Array(zip(file.steps.flatMap { $0 }, files[0].steps.flatMap { $0 }))
                #expect(moments.allSatisfy { $0.time == $1.time && abs($0.meters - $1.meters) <= 5 })
                #expect(moments.filter { max($0.meters, $1.meters) < straight.length - 100 }.allSatisfy { $0 == $1 })
                // Tenths of a second, from where the recording has its places.
                #expect(zip(file.bests, files[0].bests).allSatisfy { $0.meters == $1.meters && abs($0.seconds - $1.seconds) <= 0.5 }, "\(file.bests) \(files[0].bests)")
                #expect(file.bests.count == files[0].bests.count)
                #expect((file.trailTime != nil) == (straight.length > 1200))
                #expect(file.steps[0][0] == (60, 0))
            }
        }
    }

    /// From a door 700 m away, down the road to the trail.
    @Test func theWayToTheTrailStaysHidden() throws {
        let corners = Self.ridge.corners
        let near = SyntheticCourse(corners: [(-300, 0)] + corners), far = SyntheticCourse(corners: [(-700, 0)] + corners)
        let a = try #require(outing(hike(near), .usual(.hike), trail: trail(Self.ridge))), b = try #require(outing(hike(far), .usual(.hike), trail: trail(Self.ridge)))
        #expect(abs((a.meters ?? 0) - (b.meters ?? 0)) < 40 && abs(a.seconds - b.seconds) < 40)
        #expect(abs((a.meters ?? 0) - (Self.ridge.length - 60)) < 90)
    }

    /// Someone lives next to the trail, 1.5 km from its end.
    @Test func aDoorOnTheTrailStaysHidden() throws {
        let corners: [SyntheticCourse.Corner] = [(191, 1500), (100, 2000), (500, 3000)], door = 948.7 + 607.5
        let sent = try #require(outing(hike(SyntheticCourse(corners: corners)), .usual(.hike), trail: trail(Self.ridge)))
        let steps = sent.steps.flatMap { $0 }
        #expect(!steps.isEmpty && steps.allSatisfy { $0.meters > door - 948.7 + 200 - 607.5 + 948.7 })
        #expect(steps.first?.time == 0 && sent.trailTime == nil)
        // The total says no more than the steps do.
        let shown = (steps.map(\.meters).max() ?? 0) - (steps.map(\.meters).min() ?? 0)
        #expect(abs((sent.meters ?? 0) - shown) < 60, "\(sent.meters ?? 0) m said, \(shown) m shown")
    }
}

@Suite struct FriendBookTests {
    private func sent(_ person: SharedOuting.Person, speed: Double, id: UUID = UUID(), day: Double = 0) throws -> SharedOuting {
        let start = Date(timeIntervalSince1970: 1_800_000_000 + day * 86_400)
        return try #require(outing(CourseRun(course: .loop.laps(3), speed: speed, startedAt: start), ShareChoice(), by: person, id: id))
    }

    @Test func keepsTheBestOfEach() throws {
        let maya = SharedOuting.Person(id: UUID(), name: "Maya")
        var book = FriendBook()
        for (person, speed, day) in [(theo, 3.0, 0.0), (theo, 3.4, 2), (maya, 3.2, 1), (maya, 2.8, 3)] {
            let isAdded = book.add(try sent(person, speed: speed, day: day))
            #expect(isAdded)
        }
        #expect(book.times(over: 5000, .run).map(\.person.name) == ["Theo", "Maya"] && book.times(over: 5000, .hike).isEmpty)
        #expect(book.people.map(\.name) == ["Maya", "Theo"] && book.outings.map(\.day) == book.outings.map(\.day).sorted(by: >))
        book.remove(person: maya.id)
        #expect(book.people == [theo] && book.outings.count == 2)
    }

    @Test func aNewCopyReplacesTheOldOne() throws {
        var book = FriendBook()
        let id = UUID(), renamed = SharedOuting.Person(id: theo.id, name: "Theodore")
        for one in try [sent(theo, speed: 3, id: id), sent(theo, speed: 3), sent(renamed, speed: 3.3, id: id)] {
            let isAdded = book.add(one)
            #expect(isAdded)
        }
        #expect(book.outings.count == 2 && Set(book.outings.map(\.by.name)) == ["Theodore"])
        // Nobody else can replace it, and one's own isn't a friend's.
        for one in try [sent(.init(id: UUID(), name: "X"), speed: 5, id: id), sent(book.me, speed: 3)] {
            let isAdded = book.add(one)
            #expect(!isAdded)
        }
        #expect(book.outing(.init(person: theo.id, outing: id))?.by.name == "Theodore" && book.outing(.init(person: UUID(), outing: id)) == nil)
    }

    @Test func comesBackFromAFile() throws {
        let url = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString).appending(path: "friends.json")
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        let file = FriendBookFile(url: url)
        var book = try file.load()
        book.call(me: "  Rae\n ")
        let run = [HealthRun(id: UUID(), activity: .run, startedAt: .now, time: 1800, distance: 5000, weather: nil)], id = book.sentID(of: run)
        book.choose(ShareChoice(map: true), for: .run)
        _ = book.add(try sent(theo, speed: 3))
        try file.save(book)
        var read = try file.load()
        #expect(read == book && read.me.name == "Rae" && read.sentID(of: run) == id && id != run[0].id)
        #expect(read.choice(.run).map && read.choice(.hike) == .usual(.hike))
    }
}
