#if canImport(HealthKit)
import CoreLocation
import Foundation
import HealthKit
import RunnerCore

/// Copies runs the app recorded to Apple Health. It writes the workout, its
/// distance and its route, and nothing that was only estimated.
public struct HealthRunWriter: Sendable {
    public enum Failure: Error {
        /// Health hands out no workout while the phone is locked.
        case phoneIsLocked
    }

    private let store = HKHealthStore()

    public init() {}

    private static let distance = HKQuantityType(.distanceWalkingRunning)
    private static let shareTypes: Set<HKSampleType> = [HKObjectType.workoutType(), HKSeriesType.workoutRoute(), distance]

    /// Asks for reading too, so someone who starts by recording sees one sheet.
    public func requestAccess() async throws {
        try await store.requestAuthorization(toShare: Self.shareTypes, read: HealthRunStore.readTypes)
    }

    /// Unlike reading, Apple says whether writing is allowed.
    public var isAllowed: Bool {
        Self.shareTypes.allSatisfy { store.authorizationStatus(for: $0) == .sharingAuthorized }
    }

    /// Saves a run, or the parts of it that are missing. Trying again never
    /// makes a second workout.
    public func save(_ recording: RunRecording, id: UUID) async throws {
        let workout: HKWorkout
        if let saved = try await existing(id) { workout = saved } else { workout = try await create(recording, id: id) }
        WatchHistory.keep(recording, for: workout.uuid)
        guard !recording.route.isEmpty, try await !hasRoute(workout) else { return }
        let route = HKWorkoutRouteBuilder(healthStore: store, device: .local())
        let places = recording.route.map { point in
            CLLocation(
                coordinate: CLLocationCoordinate2D(latitude: point.latitude, longitude: point.longitude),
                altitude: point.altitude, horizontalAccuracy: point.accuracy, verticalAccuracy: point.altitudeAccuracy,
                timestamp: recording.startedAt.addingTimeInterval(point.time)
            )
        }
        for start in stride(from: 0, to: places.count, by: 1000) {
            try await route.insertRouteData(Array(places[start..<min(start + 1000, places.count)]))
        }
        _ = try await route.finishRoute(with: workout, metadata: nil)
    }

    private func create(_ recording: RunRecording, id: UUID) async throws -> HKWorkout {
        func date(_ time: Double) -> Date { recording.startedAt.addingTimeInterval(time) }
        let configuration = HKWorkoutConfiguration()
        configuration.activityType = recording.activity == .hike ? .hiking : .running
        configuration.locationType = .outdoor
        // Samples reach Health before their workout does. A try that was cut
        // off in between left some, and they would count twice.
        let mine = HKQuery.predicateForObjects(
            withMetadataKey: HKMetadataKeyExternalUUID, allowedValues: [id.uuidString]
        )
        let left = HKSampleQueryDescriptor(
            predicates: [.quantitySample(type: Self.distance, predicate: mine)],
            sortDescriptors: [SortDescriptor(\.startDate)], limit: 1
        )
        if try await !left.result(for: store).isEmpty {
            try await store.deleteObjects(of: Self.distance, predicate: mine)
        }
        let builder = HKWorkoutBuilder(healthStore: store, configuration: configuration, device: .local())
        try await builder.beginCollection(at: recording.startedAt)
        let meters = recording.distance.map { piece in
            HKQuantitySample(
                type: Self.distance, quantity: HKQuantity(unit: .meter(), doubleValue: piece.amount),
                start: date(piece.span.start), end: date(piece.span.end),
                metadata: [HKMetadataKeyExternalUUID: id.uuidString]
            )
        }
        if !meters.isEmpty { try await builder.addSamples(meters) }
        let pauses = recording.pauses.flatMap { pause in
            var events = [HKWorkoutEvent(type: .pause, dateInterval: DateInterval(start: date(pause.start), duration: 0), metadata: nil)]
            // Finishing during a pause never resumes it.
            if pause.end < recording.elapsed {
                events.append(HKWorkoutEvent(type: .resume, dateInterval: DateInterval(start: date(pause.end), duration: 0), metadata: nil))
            }
            return events
        }
        if !pauses.isEmpty { try await builder.addWorkoutEvents(pauses) }
        try await builder.addMetadata([
            HKMetadataKeyExternalUUID: id.uuidString, HKMetadataKeyIndoorWorkout: false,
            // Health itself then refuses a second one, should the first not show up yet.
            HKMetadataKeySyncIdentifier: id.uuidString, HKMetadataKeySyncVersion: 1,
        ])
        try await builder.endCollection(at: date(recording.elapsed))
        guard let workout = try await builder.finishWorkout() else { throw Failure.phoneIsLocked }
        return workout
    }

    private func existing(_ id: UUID) async throws -> HKWorkout? {
        let query = HKSampleQueryDescriptor(
            predicates: [.workout(HKQuery.predicateForObjects(
                withMetadataKey: HKMetadataKeyExternalUUID, allowedValues: [id.uuidString]
            ))],
            sortDescriptors: [SortDescriptor(\.startDate)],
            limit: 1
        )
        return try await query.result(for: store).first
    }

    private func hasRoute(_ workout: HKWorkout) async throws -> Bool {
        let query = HKSampleQueryDescriptor(
            predicates: [.workoutRoute(HKQuery.predicateForObjects(from: workout))],
            sortDescriptors: [SortDescriptor(\.startDate)],
            limit: 1
        )
        return try await !query.result(for: store).isEmpty
    }
}
#endif
