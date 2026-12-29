import Foundation
import Observation
import RunnerCore

/// Which trail each past hike went along. Health doesn't know, so the phone
/// compares the routes with the trails it has.
@MainActor @Observable
final class HikesModel {
    /// What the answer depends on.
    struct Source: Equatable {
        let hikes: Int
        let trails: Int
        let isLoaded: Bool
    }

    /// By the id of the hike. A hike somewhere else has none.
    private(set) var trails: [UUID: Trail] = [:]
    private var compared: Set<UUID> = []
    @ObservationIgnored private var revision = 0

    func source(_ history: HistoryModel, _ trails: TrailsModel) -> Source {
        Source(hikes: history.history.revision, trails: trails.revision, isLoaded: trails.isLoaded)
    }

    /// Compares what is new, the newest hikes first. Cancel it when the source
    /// changes.
    func update(from history: HistoryModel, _ known: TrailsModel) async {
        guard known.isLoaded else { return }
        if revision != known.revision {
            // The names stay until there are better ones.
            (revision, compared) = (known.revision, [])
        }
        let list = known.list, all = history.history
        var left = all.runs.filter { $0.activity == .hike && all.summaries[$0.id]?.hasRoute == true && !compared.contains($0.id) }[...]
        while !left.isEmpty {
            let some = Array(left.prefix(10))
            left = left.dropFirst(10)
            let found = await history.trails(of: some, in: list)
            guard !Task.isCancelled else { return }
            for (id, trail) in found {
                compared.insert(id)
                if trails[id] != trail { trails[id] = trail }
            }
        }
    }

    /// Whether a hike's trail is known by now, or that it has none.
    func isCompared(_ hike: HealthRun) -> Bool { compared.contains(hike.id) }
    var comparedCount: Int { compared.count }

    /// The hikes along one trail, newest first.
    func hikes(along trail: Trail, in history: RunHistory) -> [HealthRun] {
        history.runs.filter { trails[$0.id]?.id == trail.id }
    }
}
