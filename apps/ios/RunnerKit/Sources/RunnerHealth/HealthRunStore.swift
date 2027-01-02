#if canImport(HealthKit)
import CoreLocation
import Foundation
import HealthKit
import RunnerCore

/// Reads runs and hikes from Apple Health. `HealthRunWriter` writes them.
public struct HealthRunStore: Sendable {
    public enum Failure: Error {
        case runNotFound
    }

    let store = HKHealthStore()

    public init() {}

    public static var isAvailable: Bool { HKHealthStore.isHealthDataAvailable() }

    /// Asks for read access. Apple doesn't say whether it was granted: without
    /// it, runs and details are simply missing.
    public func requestAccess() async throws {
        try await store.requestAuthorization(toShare: [], read: Self.readTypes)
    }

    /// Whether Apple's permission sheet still has something to ask.
    public func needsAccess() async throws -> Bool {
        try await store.statusForAuthorizationRequest(toShare: [], read: Self.readTypes) == .shouldRequest
    }

    /// Reading only. Asking for more here would hide the list from everyone who
    /// already answered, until they answer again.
    static let readTypes: Set<HKObjectType> = [
        HKObjectType.workoutType(),
        HKSeriesType.workoutRoute(),
        HKQuantityType(.heartRate),
        HKQuantityType(.activeEnergyBurned),
        HKQuantityType(.distanceWalkingRunning),
    ]

    /// Newest first.
    public func runs(before date: Date? = nil, limit: Int = 50) async throws -> [HealthRun] {
        try await runs(before: date, atMost: limit)
    }

    /// Every run in one read. Pages could miss one that starts in the same
    /// second as the last of the page before.
    public func allRuns() async throws -> [HealthRun] {
        try await runs(before: nil, atMost: nil)
    }

    private func runs(before date: Date?, atMost limit: Int?) async throws -> [HealthRun] {
        var filters: [NSPredicate] = [NSCompoundPredicate(orPredicateWithSubpredicates: [
            HKQuery.predicateForWorkouts(with: .running),
            HKQuery.predicateForWorkouts(with: .hiking),
        ])]
        if let date {
            filters.append(NSPredicate(format: "%K < %@", HKPredicateKeyPathStartDate, date as NSDate))
        }
        let query = HKSampleQueryDescriptor(
            predicates: [.workout(NSCompoundPredicate(andPredicateWithSubpredicates: filters))],
            sortDescriptors: [SortDescriptor(\.startDate, order: .reverse)],
            limit: limit
        )
        return try await query.result(for: store).map { workout in
            HealthRun(
                id: workout.uuid, activity: workout.activity, startedAt: workout.startDate, time: workout.duration,
                distance: workout.runningDistance, weather: workout.weather, recordedID: workout.recordedID
            )
        }
    }

    public func recording(of id: UUID) async throws -> RunRecording {
        let workout = try await workout(id)
        async let route = route(of: workout)
        async let distance = amounts(.distanceWalkingRunning, in: .meter(), during: workout)
        async let energy = amounts(.activeEnergyBurned, in: .kilocalorie(), during: workout)
        async let heartRate = heartRate(during: workout)
        let run = try await RunRecording(
            activity: workout.activity,
            isIndoor: workout.isIndoor,
            startedAt: workout.startDate,
            elapsed: workout.endDate.timeIntervalSince(workout.startDate),
            totalDistance: workout.runningDistance,
            route: route, barometerAccuracy: workout.barometerAccuracy, distance: distance, energy: energy,
            heartRate: heartRate,
            pauses: workout.pauses,
            weather: workout.weather
        )
        return await supplement(run, workout: workout, withEnergy: true)
    }

    /// Without calories, which take long to load and which the run index has no
    /// use for.
    public func movement(of id: UUID) async throws -> RunRecording {
        let workout = try await workout(id)
        async let route = route(of: workout)
        async let distance = amounts(.distanceWalkingRunning, in: .meter(), during: workout)
        async let heartRate = heartRate(during: workout)
        let run = try await RunRecording(
            activity: workout.activity,
            isIndoor: workout.isIndoor,
            startedAt: workout.startDate,
            elapsed: workout.endDate.timeIntervalSince(workout.startDate),
            totalDistance: workout.runningDistance,
            route: route, barometerAccuracy: workout.barometerAccuracy, distance: distance, heartRate: heartRate, pauses: workout.pauses
        )
        return await supplement(run, workout: workout, withEnergy: false)
    }

    /// Whether Health can't be read at all right now, such as on a locked
    /// phone, so the error says nothing about one run.
    public static func isUnavailable(_ error: any Error) -> Bool {
        guard let error = error as? HKError else { return false }
        switch error.code {
        case .errorDatabaseInaccessible, .errorHealthDataUnavailable, .errorHealthDataRestricted,
             .errorAuthorizationNotDetermined:
            return true
        default:
            return false
        }
    }

    /// Only the route, which is much faster to load than everything.
    public func routeOnly(of id: UUID) async throws -> RunRecording {
        let workout = try await workout(id)
        return try await RunRecording(
            activity: workout.activity, startedAt: workout.startDate,
            elapsed: workout.endDate.timeIntervalSince(workout.startDate),
            route: route(of: workout), barometerAccuracy: workout.barometerAccuracy, pauses: workout.pauses
        )
    }

    private func workout(_ id: UUID) async throws -> HKWorkout {
        let query = HKSampleQueryDescriptor(
            // A run recorded here gets a new id in Health, and a screen may
            // still have the old one.
            predicates: [.workout(NSCompoundPredicate(orPredicateWithSubpredicates: [
                HKQuery.predicateForObject(with: id),
                HKQuery.predicateForObjects(withMetadataKey: HKMetadataKeyExternalUUID, allowedValues: [id.uuidString]),
            ]))],
            sortDescriptors: [SortDescriptor(\.startDate)],
            limit: 1
        )
        guard let workout = try await query.result(for: store).first else { throw Failure.runNotFound }
        return workout
    }

    private func route(of workout: HKWorkout) async throws -> [RoutePoint] {
        let query = HKSampleQueryDescriptor(
            predicates: [.workoutRoute(HKQuery.predicateForObjects(from: workout))],
            sortDescriptors: [SortDescriptor(\.startDate)]
        )
        var points: [RoutePoint] = []
        for route in try await query.result(for: store) {
            for try await location in HKWorkoutRouteQueryDescriptor(route).results(for: store) {
                points.append(RoutePoint(
                    time: location.timestamp.timeIntervalSince(workout.startDate),
                    latitude: location.coordinate.latitude,
                    longitude: location.coordinate.longitude,
                    altitude: location.altitude,
                    accuracy: location.horizontalAccuracy,
                    altitudeAccuracy: location.verticalAccuracy
                ))
            }
        }
        return points
    }

    private func heartRate(during workout: HKWorkout) async throws -> [HeartRateSample] {
        try await amounts(.heartRate, in: .count().unitDivided(by: .minute()), during: workout)
            .map { HeartRateSample(time: ($0.span.start + $0.span.end) / 2, bpm: $0.amount) }
    }

    /// Health can pack a whole run into one sample, so this reads the
    /// individual readings inside each sample.
    private func amounts(
        _ type: HKQuantityTypeIdentifier, in unit: HKUnit, during workout: HKWorkout
    ) async throws -> [Measured] {
        let query = HKQuantitySeriesSampleQueryDescriptor(predicate: .quantitySample(
            type: HKQuantityType(type), predicate: HKQuery.predicateForObjects(from: workout)
        ))
        var amounts: [Measured] = []
        for try await reading in query.results(for: store) {
            amounts.append(Measured(
                start: reading.dateInterval.start.timeIntervalSince(workout.startDate),
                end: reading.dateInterval.end.timeIntervalSince(workout.startDate),
                amount: reading.quantity.doubleValue(for: unit)
            ))
        }
        return amounts
    }
}
#endif
