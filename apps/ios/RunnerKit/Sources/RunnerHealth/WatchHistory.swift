#if canImport(HealthKit)
import Foundation
import HealthKit
import RunnerCore

/// The phone owns the workout and route. Keep a protected, purgeable copy
/// of the live stream so the recap works before the Watch syncs to Health.
/// Never write the same active energy back into the user's rings.
struct WatchHistory: Codable {
    let beats: [HeartRateSample]
    let energy: [Measured]

    private static func file(_ id: UUID) -> URL {
        URL.cachesDirectory.appending(path: "watch-\(id.uuidString).json")
    }

    static func keep(_ run: RunRecording, for id: UUID) {
        guard !run.heartRate.isEmpty || !run.energy.isEmpty else { return }
        let history = WatchHistory(beats: run.heartRate, energy: run.energy)
        try? JSONEncoder().encode(history).write(to: file(id), options: [.atomic, .completeFileProtection])
    }

    static func read(_ id: UUID) -> WatchHistory? {
        guard let data = try? Data(contentsOf: file(id)) else { return nil }
        return try? JSONDecoder().decode(Self.self, from: data)
    }
}

extension HealthRunStore {
    func supplement(_ run: RunRecording, workout: HKWorkout, withEnergy: Bool) async -> RunRecording {
        guard workout.sourceRevision.source == .default(), workout.recordedID != nil else { return run }
        return await recover(run, live: WatchHistory.read(workout.uuid), withEnergy: withEnergy)
    }

    /// Runs on the shelf can also have a partial Watch stream.
    public func supplement(_ run: RunRecording, withEnergy: Bool) async -> RunRecording {
        let live = WatchHistory(beats: run.heartRate, energy: run.energy)
        var result = run
        result.heartRate = []
        if withEnergy { result.energy = [] }
        return await recover(result, live: live, withEnergy: withEnergy)
    }

    private func recover(_ run: RunRecording, live: WatchHistory?, withEnergy: Bool) async -> RunRecording {
        var result = run
        let pulse = run.heartRate.isEmpty ? try? await watchSamples(
            .heartRate, unit: .count().unitDivided(by: .minute()), run: run
        ) : nil
        let energy = withEnergy && run.energy.isEmpty ? try? await watchSamples(
            .activeEnergyBurned, unit: .kilocalorie(), run: run
        ) : nil
        result.recoverWatchData(live: live?.beats ?? [], energy: withEnergy ? live?.energy ?? [] : [],
                                pulse: pulse ?? [], calories: energy ?? [])
        return result
    }

    private func watchSamples(_ type: HKQuantityTypeIdentifier, unit: HKUnit, run: RunRecording) async throws -> [Measured] {
        let dates = HKQuery.predicateForSamples(withStart: run.startedAt, end: run.startedAt + run.elapsed)
        let query = HKQuantitySeriesSampleQueryDescriptor(
            predicate: .quantitySample(type: HKQuantityType(type), predicate: dates), options: [.includeSample]
        )
        var readings: [Measured] = []
        for try await value in query.results(for: store) {
            guard let sample = value.sample, sample.sourceRevision.productType?.hasPrefix("Watch") == true,
                  sample.metadata?[HKMetadataKeyWasUserEntered] as? Bool != true else { continue }
            readings.append(Measured(
                start: value.dateInterval.start.timeIntervalSince(run.startedAt),
                end: value.dateInterval.end.timeIntervalSince(run.startedAt),
                amount: value.quantity.doubleValue(for: unit)
            ))
        }
        return readings
    }
}
#endif
