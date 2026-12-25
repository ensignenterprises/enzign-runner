import Foundation
import RunnerCore
import RunnerHealth

/// Where runs and hikes come from: Apple Health, or made-up ones for tests.
protocol RunSource: Sendable {
    func needsAccess() async throws -> Bool
    func requestAccess() async throws
    func runs(before date: Date?, limit: Int) async throws -> [HealthRun]
    func recording(of id: UUID) async throws -> RunRecording
    func routeOnly(of id: UUID) async throws -> RunRecording
}

extension HealthRunStore: RunSource {}
