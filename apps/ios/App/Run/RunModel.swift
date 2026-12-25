import Foundation
import Observation
import RunnerCore

@MainActor @Observable
final class RunModel {
    struct Loaded: Sendable {
        let recording: RunRecording
        let analysis: RunAnalysis
        let outline: RouteShape?
        let charts: [MetricSeries]
    }

    enum State {
        case loading, failed
        case ready(Loaded)
    }

    private(set) var state = State.loading

    func load(_ id: UUID, from source: any RunSource) async {
        if case .ready = state { return }
        state = .loading
        do {
            state = .ready(try await Self.analyze(id, from: source))
        } catch is CancellationError {
            // The screen closed; it loads again when it opens.
        } catch {
            state = .failed
        }
    }

    /// Runs off the main thread: an all-day hike has a lot of readings.
    private nonisolated static func analyze(_ id: UUID, from source: any RunSource) async throws -> Loaded {
        let recording = try await source.recording(of: id)
        let analysis = RunAnalysis(recording)
        return Loaded(
            recording: recording, analysis: analysis, outline: RouteShape.whole(recording),
            charts: Metric.allCases.compactMap { MetricSeries($0, points: analysis.points) }
        )
    }
}
