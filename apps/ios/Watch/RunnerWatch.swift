import HealthKit
import SwiftUI
import WatchKit

@main
struct RunnerWatch: App {
    @WKApplicationDelegateAdaptor(WatchRecorder.self) private var recorder

    var body: some Scene {
        WindowGroup { WorkoutView(recorder: recorder) }
    }
}

struct WorkoutView: View {
    @ObservedObject var recorder: WatchRecorder
    @State private var confirming = false

    var body: some View {
        if recorder.active {
            VStack(spacing: 5) {
                TimelineView(.periodic(from: .now, by: 1)) { tick in
                    let pulse = recorder.reading?.pulseDate ?? .distantPast
                    let bpm = tick.date.timeIntervalSince(pulse) < 30 ? recorder.reading?.bpm : nil
                    Text("\(bpm.map { String(Int($0.rounded())) } ?? "–") bpm")
                        .font(.title2.bold())
                }
                Text("\(recorder.reading?.calories.map { String(Int($0.rounded())) } ?? "–") cal")
                Button(recorder.paused ? "Resume" : "Pause") { recorder.togglePause() }
                if recorder.paused {
                    Button("Finish") { confirming = true }
                        .confirmationDialog("Finish on iPhone?", isPresented: $confirming) {
                            Button("Finish workout") { recorder.finish() }
                        }
                }
            }
            .monospacedDigit()
        } else {
            Text(recorder.message).multilineTextAlignment(.center)
        }
    }
}

@MainActor
final class WatchRecorder: NSObject, ObservableObject, WKApplicationDelegate, HKWorkoutSessionDelegate, HKLiveWorkoutBuilderDelegate {
    @Published private(set) var message = "Start a run or hike in Enzign on your iPhone."
    @Published private(set) var active = false
    @Published private(set) var paused = false
    @Published private(set) var reading: WatchUpdate?

    private let store = HKHealthStore()
    private var session: HKWorkoutSession?
    private var builder: HKLiveWorkoutBuilder?
    private var launch: (date: Date, configuration: HKWorkoutConfiguration)?
    private let pulse = HKQuantityType(.heartRate)
    private let energy = HKQuantityType(.activeEnergyBurned)

    func handle(_ workoutConfiguration: HKWorkoutConfiguration) {
        guard session == nil else { return }
        // Capture the request before the permission sheet. A second launch
        // while it is open supersedes the first, including its activity type.
        let pending = launch != nil
        launch = (.now, workoutConfiguration)
        if pending { return }
        message = "Connecting to iPhone…"
        Task {
            do {
                try await store.requestAuthorization(toShare: [HKObjectType.workoutType()], read: [pulse, energy])
                guard let workoutConfiguration = launch?.configuration else { return }
                let workout = try HKWorkoutSession(healthStore: store, configuration: workoutConfiguration)
                let live = workout.associatedWorkoutBuilder()
                session = workout
                builder = live
                workout.delegate = self
                live.delegate = self
                live.dataSource = HKLiveWorkoutDataSource(healthStore: store, workoutConfiguration: workoutConfiguration)
                let start = Date.now
                workout.startActivity(with: start)
                try await live.beginCollection(at: start)
                guard session === workout else { return }
                try await workout.startMirroringToCompanionDevice()
                guard session === workout else { return }
                // A mirror can start before the phone installs its delegate.
                // Retry independently of sensor delivery, even while paused.
                guard let date = launch?.date else { return }
                let hello = try JSONEncoder().encode(date)
                for _ in 0..<15 {
                    guard session === workout, !active else { return }
                    workout.sendToRemoteWorkoutSession(data: hello) { _, _ in }
                    try await Task.sleep(for: .seconds(2))
                }
                if session === workout, !active { clear("Couldn’t connect. Continue on iPhone.") }
            } catch {
                clear("Watch unavailable. Check Health access and continue on iPhone.")
            }
        }
    }

    func togglePause() {
        if paused { session?.resume() } else { session?.pause() }
    }

    func finish() { session?.stopActivity(with: .now) }

    private func clear(_ status: String) {
        let workout = session
        session = nil
        launch = nil
        // The iPhone already journals the stream, distance and route. Finishing
        // this builder too would put a second workout in Apple Health.
        builder?.discardWorkout()
        builder = nil
        if workout?.state != .ended { workout?.end() }
        active = false
        paused = false
        reading = nil
        message = status
    }

    private func publish() {
        guard active, !paused, let session, let builder else { return }
        let heart = builder.statistics(for: pulse)
        let value = WatchUpdate(
            launchedAt: launch?.date, date: .now,
            pulseDate: heart?.mostRecentQuantityDateInterval()?.end,
            bpm: heart?.mostRecentQuantity()?.doubleValue(for: .count().unitDivided(by: .minute())),
            calories: builder.statistics(for: energy)?.sumQuantity()?.doubleValue(for: .kilocalorie())
        )
        reading = value
        guard let packet = try? JSONEncoder().encode(value) else { return }
        session.sendToRemoteWorkoutSession(data: packet) { _, _ in }
    }

    nonisolated func workoutBuilderDidCollectEvent(_ workoutBuilder: HKLiveWorkoutBuilder) {}

    nonisolated func workoutBuilder(_ workoutBuilder: HKLiveWorkoutBuilder, didCollectDataOf types: Set<HKSampleType>) {
        Task { @MainActor in
            if builder === workoutBuilder { publish() }
        }
    }

    nonisolated func workoutSession(_ workoutSession: HKWorkoutSession, didReceiveDataFromRemoteWorkoutSession data: [Data]) {
        Task { @MainActor in
            guard session === workoutSession, !active, let date = launch?.date,
                  data.contains(where: { (try? JSONDecoder().decode(Date.self, from: $0)) == date }) else { return }
            paused = workoutSession.state == .paused
            active = true
            publish()
        }
    }

    nonisolated func workoutSession(_ workoutSession: HKWorkoutSession, didChangeTo state: HKWorkoutSessionState,
                                    from old: HKWorkoutSessionState, date: Date) {
        Task { @MainActor in
            guard session === workoutSession else { return }
            switch state {
            case .paused: paused = true
            case .running: paused = false
            case .stopped, .ended: clear("Check your run or hike on iPhone.")
            default: break
            }
        }
    }

    nonisolated func workoutSession(_ workoutSession: HKWorkoutSession, didFailWithError error: Error) {
        Task { @MainActor in
            if session === workoutSession { clear("Watch recording stopped. Check your iPhone.") }
        }
    }
}
