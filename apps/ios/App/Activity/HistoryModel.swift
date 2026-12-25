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
    private(set) var rejected: [Records.Record] = []
    /// When the app was opened or a run ended. The totals go by it.
    private(set) var now = Date.now
    /// Weeks in a row that met the goal. Kept like the biggest week, because
    /// counting years of weeks is too slow to do each time a screen draws.
    private(set) var streak = 0
    private(set) var biggestWeek: (week: DateInterval, meters: Double)?
    /// Nil when no runs are being read.
    private(set) var progress: RunHistory.Progress?

    private let source: any RunSource
    private let index: RunIndex
    private let choicesFile: RunChoicesFile
    private var hasChoices = false
    private var work: Task<Void, Never>?
    private var shownAt = Date.distantPast
    /// Stays on the phone, and never includes a run.
    private let log = Logger(subsystem: "com.ensignenterprises.runner", category: "history")

    /// The folder must be left out of backups.
    init(source: any RunSource, folder: URL) {
        self.source = source
        index = RunIndex(folder: folder.appending(path: "Index", directoryHint: .isDirectory))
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
            show(await index.history())
            do {
                let found = try await source.everyRun()
                // A cancelled read can end early without an error.
                try Task.checkCancellation()
                show(await index.update(with: found.runs, isComplete: found.isComplete))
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

    /// Changes the goal, a race or a rejected record, and saves it. Nothing
    /// changes when it can't be saved.
    private func change(_ edit: (inout RunChoices) -> Void) {
        loadChoices()
        guard hasChoices else { return }
        var changed = choices
        edit(&changed)
        do {
            try choicesFile.save(changed)
            choices = changed
            rank()
            countStreak()
        } catch {
            log.error("Saving choices failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    /// The longest distance a run holds the record for. Nil until every run was
    /// read, because an older one may still turn out to be faster.
    func recordDistance(of run: HealthRun) -> Double? {
        // The list has every copy of a run, but only one of them has records.
        guard history.progress.isFinished, let counted = history.copies(of: run).first else { return nil }
        return records.held(by: counted.id).last
    }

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
        show(await index.history())
    }

    private nonisolated static func privacyKey() async -> PrivacyKey? { PrivacyKeyStore.load() }

    private func show(_ new: RunHistory) {
        shownAt = .now
        // The list of runs is long, so views only hear about real changes.
        guard new.revision != history.revision || new.progress != history.progress else { return }
        let hasNewRuns = new.runs != history.runs
        history = new
        rank()
        guard hasNewRuns else { return }
        biggestWeek = history.biggestWeek()
        countStreak()
    }

    private func countStreak() { streak = choices.goal?.streak(of: history.runs, now: now) ?? 0 }

    private func rank() {
        records = history.records(choices)
        rejected = history.rejected(choices)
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
