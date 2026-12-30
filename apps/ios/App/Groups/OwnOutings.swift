import Foundation
import RunnerCore

/// Makes what groups get of the owner's runs and hikes.
@MainActor
struct OwnOutings {
    let friends: FriendsModel
    let groups: GroupsModel
    let history: HistoryModel
    let hikes: HikesModel
    let trails: TrailsModel
    let source: any RunSource

    /// Nil when the phone can't tell or remember what others have. Then nothing
    /// goes out or is taken back.
    func outings(for group: GroupState) async -> GroupState.Mine? {
        guard friends.isReady else { return nil }
        let all = history.history, kept = friends.book.sentOutings
        // Not every run is read yet. What the owner stopped sharing doesn't wait.
        guard let isComplete = history.isComplete, history.progress == nil, all.progress.isFinished else { return GroupState.Mine([], kept: kept, starts: friends.book.sentStarts) }
        var runs: [HealthRun] = [], given: [(copies: [HealthRun], original: SharedOuting)] = [], originals: [SharedOuting] = []
        do throws(FriendsModel.Problem) {
            for run in all.runs where group.covers(run.startedAt) {
                guard !Task.isCancelled else { return nil }
                let copies = all.copies(of: run)
                // The group may have it under a name that is lost. It is taken
                // back there, because nobody could do that later.
                if friends.book.isForgotten(copies) { continue }
                var original = friends.known(copies)
                if original == nil { original = try await make(run, copies, for: group) }
                guard let original else { continue }
                runs.append(run)
                given.append((copies, original))
            }
            // Remembered before it leaves the phone. Another copy of a run can
            // have turned up since it was sent, so this counts for old ones too.
            originals = try friends.give(given)
        } catch { return nil }
        var wrong: [UUID: Set<Double>] = [:]
        for (run, original) in zip(runs, originals) { wrong[original.id] = Set(BestEffort.distances.filter { history.isRejected(run, over: $0) }) }
        // More could be on this phone, such as when Health may not show everything.
        let isAll = isComplete && friends.book.seemsWhole(all.all)
        return GroupState.Mine(originals, wrong: wrong, kept: isAll ? nil : kept, starts: friends.book.sentStarts)
    }

    /// Nil when there is nothing to send, or not yet.
    private func make(_ run: HealthRun, _ copies: [HealthRun], for group: GroupState) async throws(FriendsModel.Problem) -> SharedOuting? {
        // Nobody would get it. Then its numbers don't have to be decided either.
        guard group.others.contains(where: { group.choice(for: $0.id)[run.activity] != nil }) else { return nil }
        // Its trail isn't known yet, and it would go out without it for good.
        if run.activity == .hike, history.history.summaries[run.id]?.hasRoute == true, !hikes.isCompared(run) { return nil }
        guard let loaded = try? await RunModel.analyze(run.id, from: source) else { return nil }
        let races = Set(BestEffort.distances.filter { history.isRace(run, over: $0) })
        // One group with a map is enough, because all get the same numbers.
        let withMap = groups.groups.contains { $0.isIn && $0.showsMap(run.activity) }
        return try await friends.original(of: copies, loaded, withMap: withMap, trail: hikes.sharedTrail(of: run, trails), races: races)
    }
}

extension HikesModel {
    /// The trail of a hike, if others may see it. A friend's file can be a
    /// recording that begins at their door, so it is never passed on.
    func sharedTrail(of hike: HealthRun, _ known: TrailsModel) -> Trail? {
        guard let trail = trails[hike.id] else { return nil }
        return OwnHikes.isOwn(trail.id) && known.own.hike(trail.id)?.isMine != true ? nil : trail
    }
}
