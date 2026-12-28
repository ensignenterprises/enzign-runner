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

    /// A drawing with all that a change to it means, worked out together.
    private struct Page: Sendable {
        var draft: HikeDraft
        var line: [RouteTrack.Place] = []
        var stops: [RouteTrack.Place] = []
        var steps: [HikeDraft.Step] = []
        var trail: Trail?

        init(_ draft: HikeDraft, id: String) {
            self.draft = draft
            (line, stops, steps) = (draft.line, draft.stops, draft.steps)
            trail = draft.trail(id: id, name: "")
        }
    }

    private struct LostStops: Error {}

    private(set) var state = State.loading(0)
    /// The map to draw on. Stays while a larger one is on its way.
    private(set) var board: SavedTrail?
    private(set) var drawing = TrailMap.Drawing()
    /// What is drawn so far, measured. Nil while it is too short.
    private(set) var trail: Trail?
    /// The ways on from its end, for people who can't point at the map.
    private(set) var steps: [HikeDraft.Step] = []
    /// What to show first.
    private(set) var framing: [RouteTrack.Place] = []
    /// The middle of the map is beyond the paths on the phone.
    private(set) var isFar = false
    /// The person changed something, which would be lost.
    private(set) var hasChanged = false
    var name = ""
    var notes = ""
    let isNew: Bool

    private let start: Start
    private let id: String
    private let trails: TrailsModel
    private let history: HistoryModel
    private var draft: HikeDraft?
    private var isBusy = false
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
    /// Not while a larger map is on its way, or it would undo the change.
    var isReady: Bool { state == .ready }
    /// The hike as it was before. Its line stays until someone changes it, also
    /// where the map has other paths by now.
    private var original: Trail? { hasChanged ? nil : trails.own.hike(id)?.trail }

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
            // The whole way is only for finding the map. What the app hides
            // never gets onto it.
            guard let whole = await whole(hike), !whole.isEmpty else { return state = .failed(.failed) }
            let shown = await history.lines(of: hike, hidingEnds: true) ?? []
            framing = (shown.isEmpty ? whole : shown).flatMap { $0 }
            drawing.recorded = shown
            await open(.board(along: whole), following: shown, hidesEnds: true)
        case .edit:
            guard let line = trails.own.hike(id)?.trail.places else { return state = .failed(.failed) }
            framing = line
            await open(.board(along: [line]), following: [line])
        }
    }

    /// The phone can take a moment to know where it is.
    private func here() async -> (latitude: Double, longitude: Double)? {
        for _ in 0..<20 where trails.whereabouts.fix == nil && !Task.isCancelled { try? await Task.sleep(for: .milliseconds(250)) }
        return trails.whereabouts.fix.map { ($0.latitude, $0.longitude) }
            ?? trails.found.first?.trail.places.first.map { ($0.latitude, $0.longitude) }
    }

    /// A hike that just ended may still be on its way to the map of all hikes.
    private func whole(_ hike: HealthRun) async -> [[RouteTrack.Place]]? {
        for _ in 0..<20 where !Task.isCancelled {
            if let lines = await history.lines(of: hike, hidingEnds: false) { return lines }
            try? await Task.sleep(for: .milliseconds(500))
        }
        return nil
    }

    /// Adds the paths around the middle of the map.
    func loadMore() async {
        guard let middle, let board, isReady, !isBusy else { return }
        framing = [RouteTrack.Place(latitude: middle.latitude, longitude: middle.longitude)]
        await open(board.trail.board(withLatitude: middle.latitude, longitude: middle.longitude))
    }

    private func open(_ area: Trail, following lines: [[RouteTrack.Place]] = [], hidesEnds: Bool = false) async {
        state = .loading(0)
        do {
            let new = try await trails.board(area) { share in
                // The last ones can arrive after the end.
                if case .loading = self.state { self.state = .loading(share) }
            }
            let (page, missing) = try await Self.page(on: new, following: lines, hidesEnds: hidesEnds, moving: draft, id: id)
            guard !Task.isCancelled else { return }
            if board == nil { drawing.missing = missing }
            (board, isFar, state) = (new, false, .ready)
            show(page)
        } catch {
            guard !Task.isCancelled else { return }
            // The smaller map still works.
            state = board == nil ? .failed(TrailsModel.Problem(error)) : .ready
        }
    }

    /// Off the main thread, because an area has thousands of paths.
    private nonisolated static func page(
        on board: SavedTrail, following lines: [[RouteTrack.Place]], hidesEnds: Bool, moving old: HikeDraft?, id: String
    ) async throws -> (Page, missing: [RouteTrack.Place]) {
        var draft = try await board.draft { HeightPicture.colors($0) }
        let missing = lines.isEmpty ? [] : draft.follow(lines, hidesEnds: hidesEnds)
        if let old {
            // The paths are the same on the larger map.
            guard let moved = old.moved(to: draft) else { throw LostStops() }
            draft = moved
        }
        return (Page(draft, id: id), missing)
    }

    func settled(latitude: Double, longitude: Double) {
        middle = (latitude, longitude)
        guard let board else { return }
        isFar = board.trail.away(fromLatitude: latitude, longitude: longitude) > 2500
    }

    // MARK: Drawing

    /// Goes on along the paths to a place. False when no path leads there, and
    /// nil while something else is worked out.
    func tap(latitude: Double, longitude: Double, reach: Double) async -> Bool? {
        await change { $0.add(latitude: latitude, longitude: longitude, within: reach) }
    }

    /// The same for one of the `steps`.
    func go(_ step: HikeDraft.Step) async -> Bool? { await change { $0.go(step) } }

    /// The last tap may still be looking for its way.
    func finishChange() async {
        while isBusy { try? await Task.sleep(for: .milliseconds(20)) }
    }

    func undo() async {
        _ = await change { draft in
            draft.undo()
            return true
        }
    }

    private func change(_ edit: @escaping @Sendable (inout HikeDraft) -> Bool) async -> Bool? {
        guard isReady, !isBusy, let draft else { return nil }
        isBusy = true
        defer { isBusy = false }
        guard let page = await Self.changed(draft, id: id, by: edit) else { return false }
        hasChanged = true
        show(page)
        return true
    }

    /// Off the main thread: finding the way can mean looking at every path.
    private nonisolated static func changed(
        _ draft: HikeDraft, id: String, by edit: @Sendable (inout HikeDraft) -> Bool
    ) async -> Page? {
        var draft = draft
        return edit(&draft) ? Page(draft, id: id) : nil
    }

    private func show(_ page: Page) {
        (draft, steps) = (page.draft, page.steps)
        drawing.line = original?.places ?? page.line
        drawing.stops = page.stops
        trail = original ?? page.trail
    }

    // MARK: Saving

    var canSave: Bool { trail != nil && HikeFile.cleaned(name, longest: HikeFile.longestName) != nil }

    /// Keeps the hike on the phone, and returns its id.
    func save() -> String? {
        let notes = HikeFile.cleaned(notes, longest: HikeFile.longestNotes)
        guard let name = HikeFile.cleaned(name, longest: HikeFile.longestName) else { return nil }
        if let original, let own = trails.own.hike(id) {
            return trails.keep(original.renamed(name, notes: notes), region: own.region, isMine: own.isMine) ? id : nil
        }
        // One that came as a file stays that way. It can still begin where
        // someone else's recording did.
        guard !isBusy, let trail, let start = trail.places.first,
              trails.keep(
                  trail.renamed(name, notes: notes, area: area(near: start)), region: board?.region,
                  isMine: trails.own.hike(id)?.isMine ?? true
              ) else { return nil }
        return id
    }

    /// The park of the closest trail from a list.
    private func area(near place: RouteTrack.Place) -> String? {
        trails.list.search(near: (place.latitude, place.longitude), limit: 20)
            .first { !OwnHikes.isOwn($0.id) && $0.trail.area != nil && $0.away ?? .infinity < 3000 }?.trail.area
    }

    /// False when the hike is still there.
    func delete() -> Bool { trails.removeOwn(id) }

    func close() { trails.clearBoards() }
}
