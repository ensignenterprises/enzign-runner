import Foundation
import Testing
@testable import RunnerCore

/// Goes 2 km north, `east` meters from the others.
private func saved(_ name: String, east: Double = 0) -> SavedTrail {
    let longitude = -71 + east / 80_000
    let line = [44, 44.018].map { RouteTrack.Place(latitude: $0, longitude: longitude, distance: 0, time: 0) }
    return SavedTrail(
        trail: Trail(id: name, name: name, area: nil, isLoop: false, line: line), region: "us/x", savedAt: .now,
        folder: URL(fileURLWithPath: "/\(name)")
    )
}

@Suite struct TrailChoiceTests {
    private let ridge = saved("Ridge"), creek = saved("Creek", east: 3000)

    private func moved(_ choice: TrailChoice, east: Double, isHike: Bool = true, among shelf: [SavedTrail]? = nil) -> TrailChoice {
        var choice = choice
        choice.move(latitude: 44.009, longitude: -71 + east / 80_000, isHike: isHike, among: shelf ?? [ridge, creek])
        return choice
    }

    @Test func aHikeFindsTheTrailItIsOn() {
        #expect(moved(TrailChoice(), east: 40).map == ridge)
        #expect(moved(TrailChoice(), east: 2950).map == creek)
        #expect(moved(TrailChoice(), east: 500) == TrailChoice())
        #expect(moved(TrailChoice(), east: 40, among: []) == TrailChoice())
    }

    @Test func aRunThatPassesOneKeepsItsMap() {
        #expect(moved(TrailChoice(), east: 0, isHike: false) == TrailChoice())
        // Also when it became a run only after the map was found.
        #expect(moved(moved(TrailChoice(), east: 0), east: 0, isHike: false) == TrailChoice())
        // Someone who started from the trail wants it either way.
        #expect(moved(TrailChoice(ridge.trail, saved: ridge), east: 0, isHike: false).map == ridge)
    }

    @Test func leavesAMapThatEnds() {
        let found = moved(TrailChoice(), east: 0)
        #expect(moved(found, east: 1400).map == ridge)
        // Off its map, and later on another trail.
        let gone = moved(found, east: 2000)
        #expect(gone.map == nil && gone.trail == nil)
        #expect(moved(gone, east: 3000).map == creek)
    }

    @Test func aChosenTrailStaysTheOne() {
        // Still at home, so its map would be empty.
        let far = moved(TrailChoice(ridge.trail, saved: ridge), east: 9000)
        #expect(far.trail == ridge.trail && far.map == nil)
        #expect(moved(far, east: 100).map == ridge)
        // Not even another trail right here changes that.
        #expect(moved(far, east: 3000).trail == ridge.trail)

        // Without its map at first, and saved later.
        let unsaved = TrailChoice(ridge.trail)
        #expect(moved(unsaved, east: 0, among: [creek]) == unsaved)
        #expect(moved(unsaved, east: 0).map == ridge)
    }
}
