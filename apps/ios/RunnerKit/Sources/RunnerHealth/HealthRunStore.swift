#if canImport(HealthKit)
import CoreLocation
import Foundation
import HealthKit
import RunnerCore

/// A run or hike in the list, before its details are loaded.
public struct HealthRun: Identifiable, Hashable, Sendable {
    public let id: UUID
    public let activity: Activity
    public let startedAt: Date
    /// Running seconds, pauses left out.
    public let time: Double
    public let distance: Double?
    public let weather: Weather?

    public init(
        id: UUID, activity: Activity, startedAt: Date, time: Double, distance: Double?, weather: Weather?
    ) {
        self.id = id
        self.activity = activity
        self.startedAt = startedAt
        self.time = time
        self.distance = distance
        self.weather = weather
    }
}

/// Reads runs and hikes from Apple Health. It never writes to Health.
public struct HealthRunStore: Sendable {
    public enum Failure: Error {
        case runNotFound
    }

    private let store = HKHealthStore()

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

    private static let readTypes: Set<HKObjectType> = [
        HKObjectType.workoutType(),
        HKSeriesType.workoutRoute(),
        HKQuantityType(.heartRate),
        HKQuantityType(.activeEnergyBurned),
        HKQuantityType(.distanceWalkingRunning),
    ]

    /// Newest first.
    public func runs(before date: Date? = nil, limit: Int = 50) async throws -> [HealthRun] {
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
                distance: workout.runningDistance, weather: workout.weather
            )
        }
    }

    public func recording(of id: UUID) async throws -> RunRecording {
        let workout = try await workout(id)
        async let route = route(of: workout)
        async let distance = amounts(.distanceWalkingRunning, in: .meter(), during: workout)
        async let energy = amounts(.activeEnergyBurned, in: .kilocalorie(), during: workout)
        async let pulse = amounts(.heartRate, in: .count().unitDivided(by: .minute()), during: workout)
        return try await RunRecording(
            activity: workout.activity,
            startedAt: workout.startDate,
            elapsed: workout.endDate.timeIntervalSince(workout.startDate),
            totalDistance: workout.runningDistance,
            route: route, distance: distance, energy: energy,
            heartRate: pulse.map { HeartRateSample(time: ($0.span.start + $0.span.end) / 2, bpm: $0.amount) },
            pauses: workout.pauses,
            weather: workout.weather
        )
    }

    /// Only the route, which is much faster to load than everything.
    public func routeOnly(of id: UUID) async throws -> RunRecording {
        let workout = try await workout(id)
        return try await RunRecording(
            activity: workout.activity, startedAt: workout.startDate,
            elapsed: workout.endDate.timeIntervalSince(workout.startDate),
            route: route(of: workout), pauses: workout.pauses
        )
    }

    private func workout(_ id: UUID) async throws -> HKWorkout {
        let query = HKSampleQueryDescriptor(
            predicates: [.workout(HKQuery.predicateForObject(with: id))],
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
