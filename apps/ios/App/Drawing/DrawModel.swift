import Foundation
import Observation
import RunnerCore

/// Draws one hike along the mapped paths, on a map that is on the phone.
@MainActor @Observable
final class DrawModel {
    /// Where a drawing begins.
    enum Start: Hashable {
        /// Around the phone.
        case here
        /// With the way a past hike went.
        case along(HealthRun)
        /// With a hike of one's own, to change it.
        case edit(String)
    }

    enum State: Equatable {
        /// A share from 0 to 1.
        case loading(Double)
        case ready
        case failed(TrailsModel.Problem)
    }

    private(set) var state = State.loading(0)
    /// The map to draw on. Stays while a larger one is on its way.
    private(set) var board: SavedTrail?
    private(set) var drawing = TrailMap.Drawing()
    /// What is drawn so far, measured. Nil while it is too short.
    private(set) var trail: Trail?
    /// What to show first.
    private(set) var framing: [RouteTrack.Place] = []
    /// The middle of the map is beyond the paths on the phone.
    private(set) var isFar = false
    var name = ""
    var notes = ""
    let isNew: Bool

    private let start: Start
    private let id: String
    private let trails: TrailsModel
    private let history: HistoryModel
    private var draft: HikeDraft?
    private var middle: (latitude: Double, longitude: Double)?

    init(_ start: Start, trails: TrailsModel, history: HistoryModel) {
        (self.start, self.trails, self.history) = (start, trails, history)
        if case .edit(let known) = start, let own = trails.own.hike(known) {
            (id, isNew) = (known, false)
            name = own.trail.name
            notes = own.trail.notes ?? ""
        } else {
            (id, isNew) = (OwnHikes.newID(), true)
        }
    }

    var isEmpty: Bool { drawing.stops.isEmpty }

    // MARK: The map

    /// Gets the map and what was there before. Call it when the page opens, and
    /// again after a failure.
    func load() async {
        guard board == nil else { return }
        state = .loading(0)
        switch start {
        case .here:
            guard let place = await here() else { return state = .failed(.nowhere) }
            framing = [RouteTrack.Place(latitude: place.latitude, longitude: place.longitude)]
            await open(.board(aroundLatitude: place.latitude, longitude: place.longitude))
        case .along(let hike):
            let lines = await lines(of: hike)
            guard !lines.isEmpty else { return state = .failed(.failed) }
            framing = lines.flatMap { $0 }
            await open(.board(along: lines), following: lines)
        case .edit:
            guard let line = trails.own.hike(id)?.trail.places else { return state = .failed(.failed) }
            framing = line
            await open(.board(along: [line]), following: [line], isRecorded: false)
        }
    }

    /// The phone can take a moment to know where it is.
    private func here() async -> (latitude: Double, longitude: Double)? {
        for _ in 0..<20 where trails.whereabouts.fix == nil && !Task.isCancelled { try? await Task.sleep(for: .milliseconds(250)) }
        return trails.whereabouts.fix.map { ($0.latitude, $0.longitude) }
            ?? trails.found.first?.trail.places.first.map { ($0.latitude, $0.longitude) }
    }

    /// A hike that just ended may still be on its way to the map of all hikes.
    private func lines(of hike: HealthRun) async -> [[RouteTrack.Place]] {
        for _ in 0..<20 where !Task.isCancelled {
            let lines = await history.lines(of: hike)
            if !lines.isEmpty { return lines }
            try? await Task.sleep(for: .milliseconds(500))
        }
        return []
    }

    /// Adds the paths around the middle of the map.
    func loadMore() async {
        guard let middle, let board, state == .ready else { return }
        framing = [RouteTrack.Place(latitude: middle.latitude, longitude: middle.longitude)]
        await open(board.trail.board(withLatitude: middle.latitude, longitude: middle.longitude))
    }

    private func open(_ area: Trail, following lines: [[RouteTrack.Place]] = [], isRecorded: Bool = true) async {
        state = .loading(0)
        do {
            let new = try await trails.board(area) { share in
                // The last ones can arrive after the end.
                if case .loading = self.state { self.state = .loading(share) }
            }
            let stops = drawing.stops
            let (draft, missing) = try await Self.draft(on: new, following: lines, adding: stops)
            guard !Task.isCancelled else { return }
            self.draft = draft
            board = new
            drawing.missing = isRecorded ? missing : []
            if isRecorded { drawing.recorded = drawing.recorded.isEmpty ? lines : drawing.recorded }
            isFar = false
            state = .ready
            refresh()
        } catch {
            guard !Task.isCancelled else { return }
            // The smaller map still works.
            state = board == nil ? .failed(TrailsModel.Problem(error)) : .ready
        }
    }

    /// Off the main thread, because an area has thousands of paths.
    private nonisolated static func draft(
        on board: SavedTrail, following lines: [[RouteTrack.Place]], adding stops: [RouteTrack.Place]
    ) async throws -> (HikeDraft, missing: [RouteTrack.Place]) {
        var draft = try await board.draft { HeightPicture.colors($0) }
        let missing = lines.isEmpty ? [] : draft.follow(lines)
        for stop in stops { _ = draft.add(latitude: stop.latitude, longitude: stop.longitude, within: 5) }
        return (draft, missing)
    }

    func settled(latitude: Double, longitude: Double) {
        middle = (latitude, longitude)
        guard let board else { return }
        isFar = board.trail.away(fromLatitude: latitude, longitude: longitude) > 2500
    }

    // MARK: Drawing

    /// Goes on along the paths to a place. False when no path leads there.
    func tap(latitude: Double, longitude: Double, reach: Double) -> Bool {
        guard state == .ready, draft?.add(latitude: latitude, longitude: longitude, within: reach) == true else { return false }
        refresh()
        return true
    }

    func undo() {
        draft?.undo()
        refresh()
    }

    private func refresh() {
        guard let draft else { return }
        drawing.line = draft.line
        drawing.stops = draft.stops
        trail = draft.trail(id: id, name: "")
    }

    // MARK: Saving

    var canSave: Bool { trail != nil && HikeFile.cleaned(name, longest: HikeFile.longestName) != nil }

    /// Keeps the hike on the phone, and returns its id.
    func save() -> String? {
        guard let name = HikeFile.cleaned(name, longest: HikeFile.longestName), let start = drawing.line.first,
              let hike = draft?.trail(id: id, name: name, area: area(near: start), notes: HikeFile.cleaned(notes, longest: HikeFile.longestNotes)),
              trails.keep(hike, region: board?.region, isMine: trails.own.hike(id)?.isMine ?? true) else { return nil }
        return id
    }

    /// The park of the closest trail from a list.
    private func area(near place: RouteTrack.Place) -> String? {
        trails.list.search(near: (place.latitude, place.longitude), limit: 20)
            .first { !OwnHikes.isOwn($0.id) && $0.trail.area != nil && $0.away ?? .infinity < 3000 }?.trail.area
    }

    func delete() { trails.removeOwn(id) }

    func close() { trails.clearBoards() }
}
