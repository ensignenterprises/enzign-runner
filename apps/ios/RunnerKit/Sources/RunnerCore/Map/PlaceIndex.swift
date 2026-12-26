import Foundation

/// Finds the routes and hills in all runs and keeps them on disk.
///
/// Show `places()` at once, then call `update` when the run index has read
/// something new. An update without new runs reads nothing.
public actor PlaceIndex {
    private let file: SavedFile<FoundPlaces>
    private let runs: RunIndex
    private var found = FoundPlaces()
    private var isLoaded = false

    /// Don't use the folder of the run index, which removes what isn't its own.
    public init(folder: URL, runs: RunIndex) {
        file = SavedFile(url: folder.appendingPathComponent("places.json"))
        self.runs = runs
    }

    /// What was found up to the last update.
    public func places() -> FoundPlaces {
        load()
        return found
    }

    /// Compares the runs that are new, changed or gone. Cancel the task to
    /// stop; the next update goes on from there.
    @discardableResult
    public func update(for history: RunHistory) async -> FoundPlaces {
        load()
        // The file is there but locked, so don't replace it.
        guard isLoaded, history.revision > 0 else { return found }
        let before = found
        let lost = (try? found.update(with: history) { try runs.trace(of: $0) }) ?? []
        if found != before { try? file.write(found) }
        if !lost.isEmpty { await runs.readAgain(lost) }
        return found
    }

    /// Other runs next to this one for a replay, in the order given. Leaves out
    /// those that can't be compared. `start` is the running time when the clock
    /// starts, such as at the foot of a hill.
    public nonisolated func race(
        _ run: RunAnalysis, on track: RouteTrack, against rivals: [Attempt]
    ) async -> Race? {
        Race(run, on: track, against: rivals.compactMap { rival in (try? runs.trace(of: rival.run)).map { (rival, $0) } })
    }

    /// The same for one hill, where each clock starts on its start line.
    public nonisolated func race(
        _ run: RunAnalysis, on track: RouteTrack, during attempt: Attempt, against rivals: [Attempt]
    ) async -> Race? {
        Race(run, on: track, during: attempt, against: rivals.compactMap { rival in (try? runs.trace(of: rival.run)).map { (rival, $0) } })
    }

    private func load() {
        guard !isLoaded, let content = try? file.read() else { return }
        isLoaded = true
        // One from another version is made again, like a damaged one.
        if case .value(let saved) = content, saved.version == FoundPlaces.currentVersion { found = saved }
    }
}
