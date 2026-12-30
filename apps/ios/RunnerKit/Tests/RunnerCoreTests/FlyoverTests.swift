import Foundation
import Testing
@testable import RunnerCore

private let maya = SharedOuting.Person(id: UUID(), name: "Maya"), theo = SharedOuting.Person(id: UUID(), name: "Theo"), rae = SharedOuting.Person(id: UUID(), name: "Rae")

/// Straight north for 3 km, or a square of 4 km.
private func trail(isLoop: Bool = false, heights: [Double] = []) -> Trail {
    let corners: [(Double, Double)] = isLoop ? [(0, 0), (1000, 0), (1000, 1000), (0, 1000), (0, 0)] : [(0, 0), (3000, 0)]
    return Trail(id: "us/x/a", name: "Ridge", area: nil, isLoop: isLoop, climb: 300, descent: 0, level: .hard, heights: heights, line: corners.map {
        RouteTrack.Place(latitude: 30 + $0.0 / 111_195, longitude: -40 + $0.1 / (111_195 * cos(30 * Double.pi / 180)))
    })
}

/// Goes from place to place, each with its speed in meters per second. Zero waits
/// for ten minutes.
private func steps(_ way: [(to: Double, speed: Double)], from start: Double = 60) -> [[(meters: Double, time: Double)]] {
    var steps = [(meters: start, time: 0.0)]
    for (to, speed) in way {
        let last = steps[steps.count - 1], seconds = speed == 0 ? 600 : abs(to - last.meters) / speed
        for part in 1...50 { steps.append((last.meters + (to - last.meters) * Double(part) / 50, last.time + seconds * Double(part) / 50)) }
    }
    return [steps]
}

@Suite struct FlyoverTests {
    /// Meters north of the start.
    private func north(_ position: Flyover.Position) -> Double { (position.place.latitude - 30) * 111_195 }

    @Test func theSlowerOneIsAsFarBehindAsTheOneInFrontWasEarlier() throws {
        let there = [(2940.0, 1.0), (60.0, 1.0)], slower = [(2940.0, 0.5), (60.0, 0.5)]
        let flyover = try #require(Flyover(on: trail(), [(theo, false, steps(slower)), (maya, true, steps(there))]))
        #expect(flyover.flyers.map(\.person) == [theo, maya] && flyover.duration == 11_520 && flyover.flyers[1].seconds == 5760)
        let start = flyover.positions(at: 0)
        #expect(start.allSatisfy { abs(north($0) - 60) < 1 } && start.compactMap(\.behind) == [0])
        // Maya is 1060 m in, and passed 560 m 500 seconds ago.
        let soon = flyover.positions(at: 1000)
        #expect(abs(north(soon[0]) - 560) < 2 && abs(north(soon[1]) - 1060) < 2)
        #expect(abs((soon[0].behind ?? 0) - 500) < 2 && soon[1].behind == nil)
        // She is on the way back, and he still goes up. He was there later than she.
        let later = flyover.positions(at: 4000)
        #expect(abs(north(later[0]) - 2060) < 2 && abs(north(later[1]) - 1820) < 2 && abs((later[0].behind ?? 0) - 2000) < 2)
        // Her clock stops, and his goes on to the end.
        let end = flyover.positions(at: 11_520)
        #expect(end.allSatisfy(\.isDone) && abs((end[0].behind ?? 0) - 5760) < 2)
        #expect(!flyover.positions(at: 6000)[0].isDone && flyover.positions(at: 6000)[1].isDone)
    }

    @Test func whoTurnedAroundEarlierIsNotCompared() throws {
        let flyover = try #require(Flyover(on: trail(), [(theo, false, steps([(1000, 1), (60, 1)])), (maya, false, steps([(2940, 0.9), (60, 0.9)]))]))
        // Together at first.
        #expect((flyover.positions(at: 500)[1].behind ?? 0) > 10)
        // He is on his way back, and she never was there by then.
        #expect(flyover.positions(at: 1700).allSatisfy { $0.behind == nil })
        // He is long done, and she is in front.
        #expect(flyover.positions(at: 5000).allSatisfy { $0.behind == nil } && flyover.positions(at: 5000)[0].isDone)
    }

    /// They start at the two ends, and are as far as each other in the middle.
    @Test func whoComesTowardsYouIsNotBehind() throws {
        let up = steps([(2940, 1)]), down = steps([(60, 0.5)], from: 2940)
        let flyover = try #require(Flyover(on: trail(), [(theo, false, up), (maya, false, down)]))
        #expect(stride(from: 0.0, through: 5760, by: 60).allSatisfy { flyover.positions(at: $0).allSatisfy { $0.behind == nil } })
        // Also when a part is left out that makes it look like turning around.
        let skipped = [steps([(1500, 1)], from: 0)[0], steps([(3000, 1)], from: 1300)[0]]
        let odd = try #require(Flyover(on: trail(), [(theo, false, skipped), (maya, false, steps([(0, 0.9)], from: 3000))]))
        #expect(stride(from: 0.0, through: 3300, by: 5).allSatisfy { odd.positions(at: $0).allSatisfy { $0.behind == nil } })
        // Around a loop in both directions, from the same start.
        let loop = trail(isLoop: true), length = try #require(loop.places.last?.distance)
        let right = (0...100).map { (meters: Double($0) * length / 100, time: Double($0) * 40) }
        let both = try #require(Flyover(on: loop, [(theo, false, [right]), (maya, false, [right.map { (length - $0.meters, $0.time * 1.3) }])]))
        #expect(stride(from: 0.0, through: 5200, by: 40).allSatisfy { both.positions(at: $0).allSatisfy { $0.behind == nil } })
    }

    /// One looks at the view from a bit further up.
    @Test func turningAroundAtAnotherTreeIsFine() throws {
        let flyover = try #require(Flyover(on: trail(), [(theo, false, steps([(2900, 1), (60, 1)])), (maya, false, steps([(2940, 0.9), (60, 0.9)]))]))
        for time in stride(from: 100.0, through: 6000, by: 50) {
            #expect((flyover.positions(at: time)[1].behind ?? 0) > 5, "\(time)")
        }
    }

    /// GPS moves someone who has lunch.
    @Test func aRestIsNoWay() throws {
        let still = steps([(1500, 1)]), lunch = (1...60).map { (meters: 1500 + ($0.isMultiple(of: 2) ? 12.0 : -12.0), time: 1440 + Double($0) * 30) }
        let rested = [still[0] + lunch + steps([(2940, 1)], from: 1500)[0].dropFirst().map { ($0.meters, $0.time + 3240) }]
        let flyover = try #require(Flyover(on: trail(), [(theo, false, rested), (maya, false, steps([(2940, 1)]))]))
        let after = flyover.positions(at: 3500)
        #expect(after[1].isDone && abs((after[0].behind ?? 0) - 1800) < 40, "\(after)")
    }

    @Test func aLoopGoesOnAfterItsStart() throws {
        let loop = trail(isLoop: true), length = try #require(loop.places.last?.distance)
        // One and a half times around, from the middle of a side.
        let around = (0...150).map { (meters: (500 + Double($0) * 40).truncatingRemainder(dividingBy: length), time: Double($0) * 40) }
        let flyover = try #require(Flyover(on: loop, [(theo, false, [around]), (maya, true, [around.map { ($0.meters, $0.time * 2) }])]))
        #expect(flyover.duration == 12_000)
        // Past the start, where the meters begin again.
        for time in stride(from: 0.0, through: 6000, by: 250) {
            let both = flyover.positions(at: time)
            #expect(both.count == 2 && abs((both[1].behind ?? -1) - time / 2) < 3, "\(time)")
        }
    }

    @Test func partsAndDamage() throws {
        let one = trail()
        #expect(Flyover(on: one, []) == nil && Flyover(on: one, [(theo, false, [])]) == nil && Flyover(on: one, [(theo, false, [[(5, 0)]])]) == nil)
        // The time goes on through a part that is left out.
        let parts = [[(meters: 60.0, time: 0.0), (1000.0, 940.0)], [(1500.0, 940.0), (2940.0, 2380.0)]]
        let flyover = try #require(Flyover(on: one, [(theo, false, parts), (maya, false, [])]))
        #expect(flyover.flyers.count == 1 && flyover.duration == 2380)
        #expect(abs(north(flyover.positions(at: 939)[0]) - 999) < 2 && abs(north(flyover.positions(at: 941)[0]) - 1501) < 2)
        // A file that says how long the rest took doesn't make anyone walk there.
        let late = [parts[0], parts[1].map { ($0.0, $0.1 + 500) }]
        let same = try #require(Flyover(on: one, [(theo, false, late)]))
        #expect(same.duration == 2380 && same.positions(at: 941) == flyover.positions(at: 941) && same.positions(at: 2000) == flyover.positions(at: 2000))
        // Someone's file says more than the trail has.
        let far = try #require(Flyover(on: one, [(theo, false, [[(0, 0), (4400, 1000)]])]))
        #expect(abs(north(far.positions(at: 1000)[0]) - 3000) < 1 && far.positions(at: -5).count == 1 && far.positions(at: 1e9).count == 1)
        #expect(Flyover(on: one, [(theo, false, [[(0, 50), (100, 10)]])]) == nil)
    }

    @Test func theHillsAreThoseOfTheFirstOne() throws {
        let flyover = try #require(Flyover(on: trail(heights: [100, 400]), [(theo, false, steps([(2940, 1), (60, 1)])), (maya, false, steps([(2940, 0.5), (60, 0.5)]))]))
        let line = try #require(flyover.strip?.lines.first)
        // Up and down again in half of the time that everything takes.
        #expect(abs((line.last?.x ?? 0) - 0.5) < 0.001 && line.first?.y == 1 && line.map(\.y).min() == 0 && abs((line.last?.y ?? 0) - 1) < 0.001)
        #expect(Flyover(on: trail(), [(theo, false, steps([(2940, 1)]))])?.strip == nil)
    }

    /// What a friend really sends, and one's own hike measured the same way.
    @Test func fliesWithAFriend() throws {
        let course = SyntheticCourse(corners: [(0, 0), (300, 900), (100, 2000), (500, 3000)], hills: [(200, 3000, 0.1)])
        let ridge = Trail(id: "us/x/ridge", name: "Ridge", area: nil, isLoop: false, climb: 300, descent: 0, level: .hard, line: course.corners.map {
            RouteTrack.Place(latitude: 30 + $0.north / 111_195, longitude: -40 + $0.east / (111_195 * cos(30 * Double.pi / 180)))
        })
        func hike(_ speed: Double) -> RunRecording { CourseRun(course: course, speed: speed, error: .drifting(4), activity: .hike).recording() }
        let theirs = hike(1.2), mine = hike(1)
        let sent = try #require(SharedOuting.make(theirs, RunAnalysis(theirs), choice: .usual(.hike), by: theo, id: UUID(), trail: ridge, key: PrivacyKey(value: 7)))
        let track = try #require(RouteTrack(mine, RunAnalysis(mine))), own = try #require(ridge.steps(along: track.lines))
        let flyover = try #require(Flyover(on: ridge, [(theo, false, sent.steps), (rae, true, own)]))
        for time in stride(from: 300.0, through: 2100, by: 300) {
            let both = flyover.positions(at: time)
            // A sixth slower.
            #expect(abs((both[1].behind ?? 0) - time / 6) < 30 && both[0].behind == nil, "\(time): \(both)")
        }
        // Only the number: it has no steps.
        #expect(Flyover(on: ridge, [(theo, false, sent.showing(ShareChoice()).steps)]) == nil)
    }

    @Test func aRunFliesAlone() throws {
        let recording = CourseRun(course: .loop, error: .drifting(4)).recording(), run = RunAnalysis(recording)
        let sent = try #require(SharedOuting.make(recording, run, choice: ShareChoice(flyover: true), by: theo, id: UUID(), key: PrivacyKey(value: 7)))
        let flyover = try #require(Flyover(sent))
        #expect(flyover.flyers.map(\.person) == [theo] && abs(flyover.duration - sent.seconds) < 3)
        let start = try #require(flyover.positions(at: 0).first), first = try #require(sent.route.first?.first?.place)
        #expect(start.place.meters(toLatitude: first.latitude, longitude: first.longitude) < 5 && start.behind == nil)
        #expect(Flyover(sent.showing(ShareChoice(map: true))) == nil && Flyover(sent.showing(ShareChoice())) == nil)
    }

    /// As long as a friend's file can be.
    @Test func aHugeRunOpensAtOnce() throws {
        let recording = CourseRun(course: .loop).recording()
        let sent = try #require(SharedOuting.make(recording, RunAnalysis(recording), choice: ShareChoice(flyover: true), by: theo, id: UUID(), key: PrivacyKey(value: 7)))
        var huge = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(sent)) as? [String: Any])
        huge["lines"] = (0..<10).map { line in
            let numbers = Array(0..<20_000)
            return [
                "line": Polyline.packed(numbers.map { RouteTrack.Place(latitude: 30 + Double(line) * 0.3 + Double($0) * 0.00001, longitude: -40) }),
                "times": Polyline.packed(numbers.map { line * 25_000 + $0 }), "heights": Polyline.packed(numbers.map { $0 % 1000 }),
            ]
        }
        let run = try JSONDecoder().decode(SharedOuting.self, from: JSONSerialization.data(withJSONObject: huge))
        #expect(run.route.count == 10 && run.route[9].count == 20_000)
        let start = ContinuousClock.now, flyover = try #require(Flyover(run))
        for time in 0..<1000 { #expect(flyover.positions(at: Double(time) * 190).count == 1) }
        #expect(ContinuousClock.now - start < .seconds(15))
        #expect(flyover.duration == 199_990 && (flyover.strip?.lines[0].count ?? 0) <= 310)
    }

    /// The fastest hike has no flyover, and the one before that has.
    @Test func takesTheBestThatFlies() throws {
        let course = SyntheticCourse(corners: [(0, 0), (3000, 0)], hills: [(200, 2800, 0.1)])
        let ridge = Trail(id: "us/x/a", name: "Ridge", area: nil, isLoop: false, climb: 260, descent: 0, level: .hard, line: course.corners.map {
            RouteTrack.Place(latitude: 30 + $0.north / 111_195, longitude: -40 + $0.east / (111_195 * cos(30 * Double.pi / 180)))
        })
        func hike(_ speed: Double, by person: SharedOuting.Person, _ choice: ShareChoice) throws -> SharedOuting {
            let recording = CourseRun(course: course, speed: speed, activity: .hike).recording()
            return try #require(SharedOuting.make(recording, RunAnalysis(recording), choice: choice, by: person, id: UUID(), trail: ridge, key: PrivacyKey(value: 7)))
        }
        let fast = try hike(1.4, by: theo, ShareChoice(map: true)), slow = try hike(1, by: theo, .usual(.hike)), hers = try hike(1.2, by: maya, .usual(.hike))
        var book = FriendBook()
        for one in [fast, slow, hers] {
            let isAdded = book.add(one)
            #expect(isAdded)
        }
        #expect(book.times(on: ridge.id).map(\.outing) == [fast.key, hers.key])
        #expect(book.flyovers(on: ridge.id) == [hers, slow] && book.flyovers(on: ridge.id, and: [hers]) == [hers, slow] && book.flyovers(on: "other").isEmpty)
    }

    @Test func theCameraSeesEverybody() throws {
        let flyover = try #require(Flyover(on: trail(), [(theo, false, steps([(2940, 1), (60, 1)])), (maya, false, steps([(2940, 0.25)]))]))
        var camera = FlyoverCamera(flyover)
        #expect(camera.meters == 600 && abs(camera.heading) < 1)
        camera.jump(to: 2000, in: flyover)
        // 2060 m and 560 m along.
        #expect(abs((camera.latitude - 30) * 111_195 - 1310) < 5 && abs(camera.meters - 3000) < 20 && abs(camera.heading) < 1)
        // He turns around at the top, and the camera does so little by little.
        var last = camera
        for time in stride(from: 2000.0, through: 4000, by: 8) {
            camera.follow(time, in: flyover, seconds: 1.0 / 30)
            let turn = abs((camera.heading - last.heading + 540).truncatingRemainder(dividingBy: 360) - 180)
            #expect(turn <= 3.01 && abs(camera.meters - last.meters) < 60)
            last = camera
        }
        #expect(abs(camera.heading - 180) < 5)
    }
}
