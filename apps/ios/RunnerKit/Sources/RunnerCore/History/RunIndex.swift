import Foundation

/// Keeps a small summary of every run on disk, so no screen has to read them
/// all from Health.
///
/// Give it the list of runs with `update`, then let `build` read the ones that
/// are new. Both work next to each other, and `history` never waits for a read.
public actor RunIndex {
    /// Throw this from a read when no run can be read right now, such as while
    /// the phone is locked. The build stops, and no run is blamed for it.
    public struct Unavailable: Error {
        public init() {}
    }

    /// What is saved for each run, apart from its route.
    private struct Entry: Codable {
        var summary: RunSummary?
        /// Failed reads since the last good one, with this version.
        var tries = 0
        var triedAt = Date.distantPast
        var version: Int
    }

    private static let list = "runs"

    private let folder: URL
    private let version: Int
    private let now: @Sendable () -> Date
    private var isLoaded = false
    private var all: [HealthRun] = []
    private var runs: [HealthRun] = []
    private var entries: [UUID: Entry] = [:]
    private var revision = 0
    /// The build that may go on. A new one takes over from the one before.
    private var turn = UUID()

    /// Nothing else may be in the folder.
    public init(folder: URL) {
        self.init(folder: folder, version: RunSummary.currentVersion)
    }

    init(folder: URL, version: Int, now: @escaping @Sendable () -> Date = { .now }) {
        self.folder = folder
        self.version = version
        self.now = now
    }

    /// What is known so far. The first time, this reads it from disk.
    public func history() -> RunHistory {
        load()
        var history = RunHistory()
        history.all = all
        history.runs = runs
        history.summaries = Dictionary(runs.compactMap { run in entries[run.id]?.summary.map { (run.id, $0) } }) { $1 }
        history.progress = progress
        history.revision = revision
        return history
    }

    // MARK: The list

    /// Takes over a list that was read without an error. Only a complete one
    /// removes runs. Without it, such as before Health access was asked for,
    /// runs are only added.
    @discardableResult
    public func update(with found: [HealthRun], isComplete: Bool) -> RunHistory {
        load()
        let ids = Set(found.map(\.id)), before = Set(found.compactMap(\.recordedID))
        for run in found { carryOver(to: run, keeping: ids) }
        let kept = isComplete ? [] : all.filter { !ids.contains($0.id) && !before.contains($0.id) }
        show((found + kept).sorted { $0.startedAt > $1.startedAt })
        if isComplete { removeOthers() }
        return history()
    }

    /// Health gives a run recorded here a new id. It is still the same run.
    private func carryOver(to run: HealthRun, keeping ids: Set<UUID>) {
        guard entries[run.id] == nil, let old = run.recordedID, !ids.contains(old), var entry = entries[old] else { return }
        entry.summary?.run = run
        // The old files stay until the new ones are complete.
        try? FileManager.default.removeItem(at: file(run.id, Self.route))
        try? FileManager.default.copyItem(at: file(old, Self.route), to: file(run.id, Self.route))
        entries[run.id] = entry
        try? entryFile(run.id).write(entry)
        remove(old)
    }

    private func show(_ list: [HealthRun]) {
        guard list != all else { return }
        all = list
        runs = list.withoutDuplicates()
        revision += 1
        try? listFile.write(list)
    }

    private func remove(_ id: UUID) {
        entries[id] = nil
        for type in [Self.entry, Self.route] { try? FileManager.default.removeItem(at: file(id, type)) }
    }

    /// Goes by the files, so it also finds damaged ones.
    private func removeOthers() {
        let ids = Set(all.map(\.id))
        for id in Set(savedIDs()).union(entries.keys) where !ids.contains(id) { remove(id) }
    }

    // MARK: Reading runs

    /// Reads every run that has no summary yet, newest first. Cancel the task
    /// to stop; the next build goes on from there. `read` should fail when
    /// anything is missing because of an error, because what it returns is
    /// taken as the whole run.
    ///
    /// Without a key, the map can't hide where runs start until a later build
    /// has one.
    public func build(
        hidingEndsWith key: PrivacyKey?,
        reading read: @Sendable (HealthRun) async throws -> RunRecording,
        onProgress: @Sendable (RunHistory.Progress) async -> Void = { _ in }
    ) async {
        load()
        let turn = UUID()
        self.turn = turn
        var tried: Set<UUID> = [], failuresInARow = 0
        while self.turn == turn, !Task.isCancelled, let run = next(after: tried, hasKey: key != nil) {
            tried.insert(run.id)
            // On disk before it starts, so a run that crashes the app counts as
            // failed and can't do it again at every launch.
            let start = now()
            try? entryFile(run.id).write(failed(run))
            do {
                let recording = try await read(run)
                // A cancelled read can end early without an error.
                try Task.checkCancellation()
                let made = await Self.summary(of: run, from: recording, key: key, version: version, at: start)
                keep(made.summary, made.route)
                failuresInARow = 0
            } catch {
                // A run that takes forever can't hold up the others each time.
                let isStuck = now().timeIntervalSince(start) > 60
                if error is Unavailable || (Task.isCancelled && !isStuck) {
                    putBack(run.id)
                    return
                }
                if let run = current(run) { entries[run.id] = failed(run) }
                failuresInARow += 1
            }
            await onProgress(progress)
            // More likely a problem with Health than with ten runs. The next
            // build starts with the runs after these.
            if failuresInARow == 10 { return }
        }
    }

    /// Off the actor, because an all-day hike takes a while.
    private nonisolated static func summary(
        of run: HealthRun, from recording: RunRecording, key: PrivacyKey?, version: Int, at now: Date
    ) async -> (summary: RunSummary, route: LightRoute?) {
        RunSummary.make(run, from: recording, key: key, version: version, at: now)
    }

    private var progress: RunHistory.Progress {
        let done = runs.count { run in
            entries[run.id].map { $0.tries > 0 || $0.summary?.version == version } ?? false
        }
        return RunHistory.Progress(done: done, total: runs.count)
    }

    /// Runs that failed before wait until the others are done.
    private func next(after tried: Set<UUID>, hasKey: Bool) -> HealthRun? {
        var best: (run: HealthRun, tries: Int)?
        for run in runs where !tried.contains(run.id) && needsRead(run, hasKey: hasKey) {
            let tries = entries[run.id]?.tries ?? 0
            if tries < best?.tries ?? .max { best = (run, tries) }
            if tries == 0 { break }
        }
        return best?.run
    }

    private func needsRead(_ run: HealthRun, hasKey: Bool) -> Bool {
        guard let entry = entries[run.id] else { return true }
        // After three failures, once a week is enough.
        if entry.tries >= 3, abs(now().timeIntervalSince(entry.triedAt)) < 7 * 86_400 { return false }
        guard let summary = entry.summary, summary.version == version else { return true }
        return summary.isOutdated(by: run) || summary.mayGetRoute || (hasKey && !summary.knowsEnds)
    }

    private func failed(_ run: HealthRun) -> Entry {
        var entry = entries[run.id] ?? Entry(version: version)
        entry.tries += 1
        entry.triedAt = now()
        return entry
    }

    /// As it was before the read started.
    private func putBack(_ id: UUID) {
        if let entry = entries[id] {
            try? entryFile(id).write(entry)
        } else {
            remove(id)
        }
    }

    private func keep(_ summary: RunSummary, _ route: LightRoute?) {
        // It can get a new id or disappear while it is being read.
        guard let run = current(summary.run) else { return remove(summary.run.id) }
        var summary = summary
        if run.id != summary.run.id { summary.run = run }
        if entries[run.id]?.summary?.saysTheSame(as: summary) != true { revision += 1 }
        let entry = Entry(summary: summary, version: version)
        entries[run.id] = entry
        if let route { try? routeFile(run.id).write(route) }
        try? entryFile(run.id).write(entry)
    }

    private func current(_ run: HealthRun) -> HealthRun? {
        all.first { $0.id == run.id } ?? all.first { $0.recordedID == run.id }
    }

    // MARK: Routes

    /// The routes of some runs for a `VisitMap`, in the same order. Leaves out
    /// runs without one, and with `hidingEnds` also what is near each start
    /// and finish.
    public nonisolated func routes(of runs: [HealthRun], hidingEnds: Bool) async -> [(id: UUID, track: RouteTrack)] {
        var routes: [(id: UUID, track: RouteTrack)] = [], lost: [UUID] = []
        for id in await withRoute(runs) {
            if Task.isCancelled { return [] }
            switch try? routeFile(id).read() {
            case .value(let route): route.track(hidingEnds: hidingEnds).map { routes.append((id, $0)) }
            case .missing, .damaged: lost.append(id)
            // It can't be read right now.
            case nil: break
            }
        }
        await readAgain(lost)
        return routes
    }

    private func withRoute(_ runs: [HealthRun]) -> [UUID] {
        load()
        return runs.map(\.id).filter { entries[$0]?.summary?.hasRoute == true }
    }

    /// The rest of the summary is still right until then.
    private func readAgain(_ ids: [UUID]) {
        for id in ids {
            guard var entry = entries[id] else { continue }
            entry.summary?.version = 0
            entries[id] = entry
            try? entryFile(id).write(entry)
        }
    }

    // MARK: Files

    private static let entry = "json"
    private static let route = "route"

    /// Damaged files are the same as missing ones: the run is read again.
    private func load() {
        guard !isLoaded else { return }
        isLoaded = true
        func value<Value>(_ file: SavedFile<Value>) -> Value? {
            do {
                if case .value(let value) = try file.read() { return value }
            } catch {
                // Such as before the first unlock, so look again next time.
                isLoaded = false
            }
            return nil
        }
        for id in savedIDs() where entries[id] == nil {
            guard var entry = value(entryFile(id)) else { continue }
            // A new version may be able to read what the old one couldn't.
            if entry.version != version { (entry.tries, entry.version) = (0, version) }
            entries[id] = entry
        }
        guard all.isEmpty else { return }
        all = value(listFile) ?? entries.values.compactMap(\.summary?.run).sorted { $0.startedAt > $1.startedAt }
        runs = all.withoutDuplicates()
        revision += 1
    }

    private func savedIDs() -> [UUID] {
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        let ids = files.compactMap { UUID(uuidString: $0.deletingPathExtension().lastPathComponent) }
        return Array(Set(ids))
    }

    private nonisolated func file(_ id: UUID, _ type: String) -> URL {
        folder.appendingPathComponent(id.uuidString).appendingPathExtension(type)
    }

    private nonisolated func routeFile(_ id: UUID) -> SavedFile<LightRoute> { SavedFile(url: file(id, Self.route)) }
    private func entryFile(_ id: UUID) -> SavedFile<Entry> { SavedFile(url: file(id, Self.entry)) }
    private var listFile: SavedFile<[HealthRun]> {
        SavedFile(url: folder.appendingPathComponent(Self.list).appendingPathExtension(Self.entry))
    }
}
