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
            hasMore = current.count == limit
            state = .ready
        } catch {
            log.error("Reading Health failed: \(error.localizedDescription, privacy: .public)")
            if runs.isEmpty { state = .failed }
        }
    }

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
        if run.id == runs.last?.id { await loadMore(before: run.startedAt) }
        guard !finishedOutlines.contains(run.id) else { return }
        let outline = await Self.outline(of: run.id, from: source)
        // When the row scrolls away first, it asks again once it's back.
        if outline == nil && Task.isCancelled { return }
        finishedOutlines.insert(run.id)
        outlines[run.id] = outline
    }

    struct Day: Identifiable {
        let id: Date
        /// Nil when there were runs but none has a distance.
        let meters: Double?
    }

    /// Each day of the current week, first weekday first.
    func week(containing now: Date = .now, calendar: Calendar = .current) -> [Day] {
        guard let week = calendar.dateInterval(of: .weekOfYear, for: now) else { return [] }
        return (0..<7).compactMap { calendar.date(byAdding: .day, value: $0, to: week.start) }.map { day in
            let runs = runs.filter { calendar.isDate($0.startedAt, inSameDayAs: day) }
            let known = runs.compactMap(\.distance)
            return Day(id: day, meters: known.isEmpty && !runs.isEmpty ? nil : known.reduce(0, +))
        }
    }

    private func loadMore(before date: Date) async {
        guard hasMore, !isLoadingMore else { return }
        isLoadingMore = true
        defer { isLoadingMore = false }
        guard let older = try? await source.runs(before: date, limit: pageSize) else { return }
        runs += older
        hasMore = older.count == pageSize
    }

    private nonisolated static func outline(of id: UUID, from source: any RunSource) async -> RouteShape? {
        (try? await source.routeOnly(of: id)).flatMap(RouteShape.whole)
    }
}
