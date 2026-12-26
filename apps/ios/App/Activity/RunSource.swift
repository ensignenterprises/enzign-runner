import Foundation
import RunnerCore
import RunnerHealth

/// Where runs and hikes come from: Apple Health, or made-up ones for tests.
protocol RunSource: Sendable {
    func needsAccess() async throws -> Bool
    func requestAccess() async throws
    func runs(before date: Date?, limit: Int) async throws -> [HealthRun]
    /// Every run, for the run index, or an error when some can't be read. The
    /// list isn't complete while nobody was asked for Health access yet.
    func everyRun() async throws -> (runs: [HealthRun], isComplete: Bool)
    func recording(of id: UUID) async throws -> RunRecording
    /// Where, how far and the heart rate, for the run index.
    func movement(of id: UUID) async throws -> RunRecording
    func routeOnly(of id: UUID) async throws -> RunRecording
}

extension HealthRunStore: RunSource {
    func everyRun() async throws -> (runs: [HealthRun], isComplete: Bool) {
        // Health answers with an error until it was asked for access.
        if try await needsAccess() { return ([], false) }
        return (try await allRuns(), true)
    }
}
