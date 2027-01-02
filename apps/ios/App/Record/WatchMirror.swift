import Foundation
import HealthKit
import RunnerCore

/// Only the phone saves a workout. The mirrored session supplies controls
/// and live readings, while GPS and the journal keep working independently.
@MainActor
final class WatchMirror: NSObject, HKWorkoutSessionDelegate {
    private let store = HKHealthStore()
    private var session: HKWorkoutSession?
    private var pending: HKWorkoutSession?
    private weak var model: RecordModel?
    private var startedAt: Date?

    override init() {
        super.init()
        store.workoutSessionMirroringStartHandler = { [weak self] session in
            Task { @MainActor in self?.connect(session) }
        }
    }

    func start(_ model: RecordModel, at date: Date) {
        self.model = model
        startedAt = date
        let config = HKWorkoutConfiguration()
        config.activityType = model.activity == .hike ? .hiking : .running
        config.locationType = .outdoor
        store.startWatchApp(with: config) { _, _ in }
    }

    private func connect(_ incoming: HKWorkoutSession) {
        guard let model, model.phase == .live, session == nil,
              incoming.workoutConfiguration.activityType == (model.activity == .hike ? .hiking : .running) else {
            incoming.end()
            return
        }
        // Wait for the launch time captured before Watch authorization.
        // A session's own start date can be minutes later.
        pending = incoming
        incoming.delegate = self
    }

    func pause() { session?.pause() }
    func resume() { session?.resume() }

    func end() {
        model = nil
        startedAt = nil
        pending?.end()
        pending = nil
        session?.end()
        session = nil
    }

    nonisolated func workoutSession(_ workoutSession: HKWorkoutSession, didChangeTo state: HKWorkoutSessionState,
                                    from old: HKWorkoutSessionState, date: Date) {
        Task { @MainActor in
            guard session === workoutSession, let model, model.phase == .live else { return }
            switch state {
            case .paused: model.watchPaused(true)
            case .running where old == .paused: model.watchPaused(false)
            case .stopped: model.finish()
            case .ended: session = nil
            default: break
            }
        }
    }

    nonisolated func workoutSession(_ workoutSession: HKWorkoutSession, didFailWithError error: Error) {
        Task { @MainActor in
            if session === workoutSession { session = nil }
        }
    }

    nonisolated func workoutSession(_ workoutSession: HKWorkoutSession, didReceiveDataFromRemoteWorkoutSession data: [Data]) {
        Task { @MainActor in
            for packet in data {
                if let launch = try? JSONDecoder().decode(Date.self, from: packet) {
                    if pending === workoutSession {
                        pending = nil
                        guard let startedAt, launch >= startedAt else {
                            workoutSession.end()
                            return
                        }
                        session = workoutSession
                        if workoutSession.state == .paused { model?.watchPaused(true) }
                        else if model?.recorder?.state == .paused { workoutSession.pause() }
                    }
                    // Echo every retry in case the acknowledgement was lost.
                    if session === workoutSession {
                        workoutSession.sendToRemoteWorkoutSession(data: packet) { _, _ in }
                    }
                } else if session === workoutSession, let update = try? JSONDecoder().decode(WatchUpdate.self, from: packet) {
                    model?.receive(update)
                }
            }
        }
    }
}
