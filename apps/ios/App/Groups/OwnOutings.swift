import RunnerCore

/// Makes what groups get of the owner's runs and hikes.
@MainActor
struct OwnOutings {
    let friends: FriendsModel
    let history: HistoryModel
    let hikes: HikesModel
    let trails: TrailsModel
    let source: any RunSource

    /// Nil until every run is read. An empty list would take everything back.
    func outings(for group: GroupState) async -> (originals: [SharedOuting], wrong: [UUID: Set<Double>])? {
        let all = history.history
        guard history.progress == nil, all.progress.isFinished, !all.all.isEmpty else { return nil }
        var originals: [SharedOuting] = [], wrong: [UUID: Set<Double>] = [:]
        for run in all.runs where SharedOuting.day(of: run.startedAt) >= group.since {
            guard !Task.isCancelled else { return nil }
            let copies = all.copies(of: run)
            guard let original = friends.known(copies) ?? (await make(run, copies, for: group)) else { continue }
            originals.append(original)
            wrong[original.id] = Set(BestEffort.distances.filter { history.isRejected(run, over: $0) })
        }
        return (originals, wrong)
    }

    private func make(_ run: HealthRun, _ copies: [HealthRun], for group: GroupState) async -> SharedOuting? {
        // Nobody would get it. Then its numbers don't have to be decided either.
        guard group.others.contains(where: { group.choice(for: $0.id)[run.activity] != nil }) else { return nil }
        // Its trail isn't known yet, and it would go out without it for good.
        if run.activity == .hike, history.history.summaries[run.id]?.hasRoute == true, !hikes.isCompared(run) { return nil }
        guard let loaded = try? await RunModel.analyze(run.id, from: source) else { return nil }
        let races = Set(BestEffort.distances.filter { history.isRace(run, over: $0) })
        guard let original = try? await friends.original(
            of: copies, loaded, withMap: group.showsMap(run.activity), trail: hikes.sharedTrail(of: run, trails), races: races
        ) else { return nil }
        // Remembered before it leaves the phone.
        return (try? friends.promise(copies, as: original)) == nil ? nil : original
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
