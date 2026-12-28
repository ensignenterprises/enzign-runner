import Foundation
import Observation
import OSLog
import RunnerCore
import RunnerHealth

@MainActor @Observable
final class ActivityModel {
    enum State { case loading, needsAccess, ready, failed }

    let source: any RunSource
    private(set) var state = State.loading
    private(set) var runs: [HealthRun] = []
    private(set) var outlines: [UUID: RouteShape] = [:]
    private var finishedOutlines: Set<UUID> = []
    private var hasMore = false
    private var isLoadingMore = false
    private let pageSize = 50
    /// Stays on the phone, and never includes a run.
    private let log = Logger(subsystem: "com.ensignenterprises.runner", category: "health")

    init(source: any RunSource) {
        self.source = source
    }

    func refresh() async {
        do {
            if try await source.needsAccess() {
                state = .needsAccess
                return
            }
            // Covers every run already listed, so deleted ones disappear.
            let limit = max(pageSize, runs.count)
            let current = try await source.runs(before: nil, limit: limit)
            if current != runs { runs = current }
            hasMore = current.count >= limit
            await fillRuns()
            state = .ready
        } catch {
            log.error("Reading Health failed: \(error.localizedDescription, privacy: .public)")
            if runs.isEmpty { state = .failed }
        }
    }

    /// A run recorded here. Its id changes once Health has it.
    func run(recordedAs id: UUID) -> HealthRun? { runs.first { $0.recordedID == id } }

    func allowAccess() async {
        do {
            try await source.requestAccess()
            state = .loading
            await refresh()
        } catch {
            log.error("Asking for Health access failed: \(error.localizedDescription, privacy: .public)")
            state = .failed
        }
    }

    func appeared(_ run: HealthRun) async {
        // A list of only runs ends before the hikes that follow.
        if run.id == runs.last(where: { $0.activity == run.activity })?.id { await loadMore(of: run.activity) }
        guard !finishedOutlines.contains(run.id) else { return }
        let outline = await Self.outline(of: run.id, from: source)
        // When the row scrolls away first, it asks again once it's back.
        if outline == nil && Task.isCancelled { return }
        finishedOutlines.insert(run.id)
        outlines[run.id] = outline
    }

    /// Someone who hikes a lot can have no run among the newest ones.
    private func fillRuns() async {
        if !runs.contains(where: { $0.activity == .run }) { await loadMore(of: .run) }
    }

    /// Goes on until there is another one of a kind.
    private func loadMore(of activity: Activity) async {
        guard hasMore, !isLoadingMore else { return }
        isLoadingMore = true
        defer { isLoadingMore = false }
        var found = false
        while hasMore, !found, let last = runs.last {
            guard let older = try? await source.runs(before: last.startedAt, limit: pageSize) else { return }
            runs += older
            hasMore = older.count >= pageSize
            found = older.contains { $0.activity == activity }
        }
    }

    private nonisolated static func outline(of id: UUID, from source: any RunSource) async -> RouteShape? {
        (try? await source.routeOnly(of: id)).flatMap(RouteShape.whole)
    }
}
