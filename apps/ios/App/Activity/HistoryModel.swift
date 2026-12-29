import Foundation
import Observation
import OSLog
import RunnerCore
import RunnerHealth

/// What all runs add up to, for the home, records and map screens. It shows
/// what is saved at once and reads new runs in the background.
@MainActor @Observable
final class HistoryModel {
    private(set) var history = RunHistory()
    private(set) var choices = RunChoices()
    /// The best efforts without the rejected ones. Kept, because the home
    /// screen asks for them each time it draws.
    private(set) var records = Records([])
    private(set) var hikeRecords = Records([])
    private(set) var rejected: [Records.Record] = []
    private(set) var rejectedHikes: [Records.Record] = []
    /// What stands out about each run. Also kept, with the routes and hills.
    private(set) var findings = Findings(RunHistory(), places: MyPlaces(), records: Records([]), choices: RunChoices())
    /// When the app was opened or a run ended. The totals go by it.
    private(set) var now = Date.now
    /// Weeks in a row that met the goal. Kept like the biggest week, because
    /// counting years of weeks is too slow to do each time a screen draws.
    private(set) var streak = 0
    private(set) var biggestWeeks: [Activity: (week: DateInterval, meters: Double)] = [:]
    /// Nil when no runs are being read.
    private(set) var progress: RunHistory.Progress?
    /// Whether every run on this phone is in the list. Nil before the first look
    /// since the app was opened, and false without access to Health.
    private(set) var isComplete: Bool?

    private let source: any RunSource
    private let index: RunIndex
    private let placeIndex: PlaceIndex
    private var found = FoundPlaces()
    private let choicesFile: RunChoicesFile
    private var hasChoices = false
    private var work: Task<Void, Never>?
    private var comparing: Task<Void, Never>?
    private var shownAt = Date.distantPast
    /// Stays on the phone, and never includes a run.
    private let log = Logger(subsystem: "com.ensignenterprises.runner", category: "history")

    /// The folder must be left out of backups.
    init(source: any RunSource, folder: URL) {
        self.source = source
        index = RunIndex(folder: folder.appending(path: "Index", directoryHint: .isDirectory))
        placeIndex = PlaceIndex(folder: folder.appending(path: "Places", directoryHint: .isDirectory), runs: index)
        choicesFile = RunChoicesFile(url: folder.appending(path: "choices.json", directoryHint: .notDirectory))
        loadChoices()
    }

    /// Looks for new and removed runs and reads the new ones. Call it when the
    /// app opens and after a recording. It returns at once.
    func refresh() {
        now = .now
        loadChoices()
        countStreak()
        work?.cancel()
        work = Task(priority: .utility) {
            show(await index.history(), await placeIndex.places())
            do {
                let found = try await source.everyRun()
                // A cancelled read can end early without an error.
                try Task.checkCancellation()
                let list = await index.update(with: found.runs, isComplete: found.isComplete)
                isComplete = found.isComplete
                show(list)
            } catch {
                // What is already known stays, and the next refresh tries again.
                if !Task.isCancelled {
                    log.error("Listing runs failed: \(error.localizedDescription, privacy: .public)")
                    progress = nil
                }
                return
            }
            await build()
        }
    }

    /// Stops reading, such as during a recording. The next refresh goes on.
    func pause() {
        work?.cancel()
        progress = nil
    }

    func isRace(_ run: HealthRun, over distance: Double) -> Bool {
        choices.isRace(history.copies(of: run), over: distance)
    }

    func isRejected(_ run: HealthRun, over distance: Double) -> Bool { choices.isRejected(history.copies(of: run), over: distance) }

    func mark(_ run: HealthRun, over distance: Double, asRace isRace: Bool) {
        change { $0.mark(history.copies(of: run), over: distance, asRace: isRace) }
    }

    func reject(_ run: HealthRun, over distance: Double) {
        change { $0.reject(history.copies(of: run), over: distance) }
    }

    func restore(_ run: HealthRun, over distance: Double) {
        change { $0.restore(history.copies(of: run), over: distance) }
    }

    func setGoal(meters: Double) { change { $0.setGoal(meters: meters) } }

    /// Changes a choice and saves it. Nothing changes when it can't be saved.
    private func change(_ edit: (inout RunChoices) -> Void) {
        loadChoices()
        guard hasChoices else { return }
        var changed = choices
        edit(&changed)
        guard save(changed) else { return }
        rank()
        countStreak()
    }

    private func save(_ changed: RunChoices) -> Bool {
        do {
            try choicesFile.save(changed)
            choices = changed
            return true
        } catch {
            log.error("Saving choices failed: \(error.localizedDescription, privacy: .public)")
            return false
        }
    }

    // MARK: Routes and hills

    var places: MyPlaces { findings.places }

    func place(_ id: PlaceID) -> MyPlace? {
        switch id {
        case .route(let id): places.route(id).map(MyPlace.route)
        case .hill(let id): places.hill(id).map(MyPlace.hill)
        }
    }

    /// An empty name removes it.
    func name(_ place: MyPlace, _ name: String) {
        change { choices in
            switch place {
            case .route(let route): choices.name(route, name)
            case .hill(let hill): choices.name(hill, name)
            }
        }
    }

    /// Takes a run out of its route, or puts it back.
    func take(_ run: HealthRun, outOfRoute isOut: Bool) {
        change { $0.take(history.copies(of: run), outOfRoute: isOut) }
    }

    /// The best first. None until every run was read, because an older one may
    /// still turn out to be faster.
    func findings(of run: HealthRun) -> [Finding] { history.progress.isFinished ? findings.of(run) : [] }

    /// Earlier runs on the same route, to race this one against.
    func rivals(of run: HealthRun) -> [Attempt] {
        // The list has every copy of a run, but only one of them is on a route.
        guard let counted = history.copies(of: run).first else { return [] }
        return places.route(of: counted.id)?.attempts.rivals(of: counted.id) ?? []
    }

    /// Other attempts next to a run, for its replay: on the whole way, or on
    /// one hill of it. Nil when none can be compared.
    func race(
        _ run: RunAnalysis, on track: RouteTrack, during hill: Attempt? = nil, against rivals: [Attempt]
    ) async -> Race? {
        guard let hill else { return await placeIndex.race(run, on: track, against: rivals) }
        return await placeIndex.race(run, on: track, during: hill, against: rivals)
    }

    /// The way an attempt went. Empty without a route, or when all of it is hidden.
    func way(of attempt: Attempt, isHill: Bool, hidingEnds: Bool) async -> PlaceWay {
        guard let run = history.run(attempt.run) else { return PlaceWay() }
        return await index.way(of: attempt, by: run, isHill: isHill, hidingEnds: hidingEnds)
    }

    // MARK: Hikes

    /// Where a hike went, between its pauses. Without the area around every
    /// start and finish, unless it is only to find the map. Nil when that isn't
    /// known yet, and empty when all of it is hidden.
    func lines(of hike: HealthRun, hidingEnds: Bool) async -> [[RouteTrack.Place]]? {
        // Only one copy of a hike that two devices saved was read.
        guard let hike = history.copies(of: hike).first, history.summaries[hike.id]?.hasRoute == true else { return nil }
        return await index.routes(of: [hike], hidingEnds: hidingEnds).first?.track.lines ?? []
    }

    /// The trail that each hike went along, if any. Leaves out hikes whose
    /// route can't be read right now.
    func trails(of hikes: [HealthRun], in list: TrailList) async -> [UUID: Trail?] {
        await Self.trails(of: hikes, in: list, from: index)
    }

    private nonisolated static func trails(
        of hikes: [HealthRun], in list: TrailList, from index: RunIndex
    ) async -> [UUID: Trail?] {
        var trails: [UUID: Trail?] = [:]
        for (id, track) in await index.routes(of: hikes, hidingEnds: false) {
            guard !Task.isCancelled else { break }
            trails.updateValue(list.trail(along: track.lines), forKey: id)
        }
        return trails
    }

    /// The best time of some hikes over a whole trail. Nil when none went all
    /// the way.
    func bestTime(on trail: Trail, of hikes: [HealthRun]) async -> OwnTrailTime? {
        let times = await Self.times(on: trail, of: hikes, from: index)
        return hikes.compactMap { hike in times[hike.id].map { OwnTrailTime(hike: hike, seconds: $0) } }.min { $0.seconds < $1.seconds }
    }

    /// Where one of the owner's hikes was along a trail, for a flyover.
    func steps(of hike: HealthRun, along trail: Trail) async -> [[(meters: Double, time: Double)]]? {
        await Self.steps(of: hike, along: trail, from: index)
    }

    private nonisolated static func steps(of hike: HealthRun, along trail: Trail, from index: RunIndex) async -> [[(meters: Double, time: Double)]]? {
        await index.routes(of: [hike], hidingEnds: false).first.flatMap { trail.steps(along: $0.track.lines) }
    }

    private nonisolated static func times(on trail: Trail, of hikes: [HealthRun], from index: RunIndex) async -> [UUID: Double] {
        var times: [UUID: Double] = [:]
        for (id, track) in await index.routes(of: hikes, hidingEnds: false) {
            guard !Task.isCancelled else { break }
            times[id] = trail.bestTime(along: track.lines)
        }
        return times
    }

    // MARK: The map

    /// Everywhere some runs went, worked out off the main thread. It stays
    /// right until `history.revision` changes.
    func visitMap(of runs: [HealthRun], hidingEnds: Bool) async -> VisitMap {
        await Self.visitMap(of: runs, hidingEnds: hidingEnds, from: index)
    }

    private nonisolated static func visitMap(
        of runs: [HealthRun], hidingEnds: Bool, from index: RunIndex
    ) async -> VisitMap {
        VisitMap(await index.routes(of: runs, hidingEnds: hidingEnds))
    }

    private func build() async {
        let key = await Self.privacyKey(), source = source
        guard !Task.isCancelled else { return }
        await index.build(hidingEndsWith: key, reading: { run in
            do {
                return try await source.movement(of: run.id)
            } catch where HealthRunStore.isUnavailable(error) {
                throw RunIndex.Unavailable()
            }
        }, onProgress: { [weak self] progress in
            await self?.show(progress)
        })
        // A newer refresh shows its own.
        guard !Task.isCancelled else { return }
        progress = nil
        let read = await index.history()
        show(read)
        let compared = await placeIndex.update(for: read)
        guard !Task.isCancelled else { return }
        show(read, compared)
    }

    private nonisolated static func privacyKey() async -> PrivacyKey? { PrivacyKeyStore.load() }

    private func show(_ new: RunHistory, _ places: FoundPlaces? = nil) {
        shownAt = .now
        let hasNewPlaces = places.map { $0 != found } ?? false
        // The list of runs is long, so views only hear about real changes.
        guard hasNewPlaces || new.revision != history.revision || new.progress != history.progress else { return }
        let hasNewRuns = new.runs != history.runs
        history = new
        if let places { found = places }
        // What was just read changes no route or hill until the runs are compared.
        rank(comparing: hasNewPlaces || hasNewRuns)
        guard hasNewRuns else { return }
        for activity in Activity.allCases { biggestWeeks[activity] = history.only(activity).biggestWeek() }
        countStreak()
    }

    /// The goal is for running.
    private func countStreak() { streak = choices.goal?.streak(of: history.only(.run).runs, now: now) ?? 0 }

    /// The routes and hills follow a moment later, because sorting out years of
    /// runs would hold up the screen.
    private func rank(comparing hasNewPlaces: Bool = true) {
        records = history.records(choices)
        hikeRecords = history.records(choices, of: .hike)
        rejected = history.rejected(choices)
        rejectedHikes = history.rejected(choices, of: .hike)
        findings = Findings(history, places: places, records: records, hikeRecords: hikeRecords, choices: choices)
        guard hasNewPlaces else { return }
        comparing?.cancel()
        comparing = Task {
            let new = await Self.places(in: found, history: history, choices: choices)
            guard !Task.isCancelled else { return }
            findings = Findings(history, places: new, records: records, hikeRecords: hikeRecords, choices: choices)
            var named = choices
            named.keepNames(of: new)
            if hasChoices, named != choices { _ = save(named) }
        }
    }

    private nonisolated static func places(in found: FoundPlaces, history: RunHistory, choices: RunChoices) async -> MyPlaces {
        MyPlaces(found, history: history, choices: choices)
    }

    private func show(_ new: RunHistory.Progress) async {
        // One that was stopped can still have a last run to report.
        guard !Task.isCancelled else { return }
        progress = new.isFinished ? nil : new
        // Once a second is enough for the screens to keep up.
        if Date.now.timeIntervalSince(shownAt) > 1 { show(await index.history()) }
    }

    private func loadChoices() {
        guard !hasChoices else { return }
        do {
            choices = try choicesFile.load()
            hasChoices = true
            rank()
        } catch {
            log.error("Loading choices failed: \(error.localizedDescription, privacy: .public)")
        }
    }
}
