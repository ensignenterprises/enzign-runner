import Foundation
import Observation
import OSLog
import RunnerCore

@MainActor @Observable
final class RecordModel {
    enum Phase: Equatable {
        case closed, ready
        /// Seconds left.
        case countdown(Int)
        case live
        /// The app was closed in the middle of this run.
        case interrupted
        case saving
    }

    private(set) var phase = Phase.closed
    var activity = Activity.run
    private(set) var recorder: RunRecorder?
    /// The newest position, also before the start.
    private(set) var fix: Fix?
    private(set) var access: LocationAccess
    /// False while the phone has no room to save what is being recorded.
    private(set) var isSaved = true
    /// The run that was just finished, for the list to open.
    private(set) var finished: UUID?

    private let sensors: any RunSensors
    private let shelf: RecordingShelf
    private let keeper: any RunKeeper
    private var id = UUID()
    private var journal: RecordingJournal?
    private var session = 0
    private var countdown: Task<Void, Never>?
    private var isCopying = false
    /// Stays on the phone, and never includes a run.
    private let log = Logger(subsystem: "com.ensignenterprises.runner", category: "record")

    init(sensors: any RunSensors, shelf: RecordingShelf, keeper: any RunKeeper) {
        self.sensors = sensors
        self.shelf = shelf
        self.keeper = keeper
        access = sensors.access
        sensors.onAccess = { [weak self] in self?.accessChanged() }
        sensors.onFix = { [weak self] in self?.receive($0) }
        sensors.onHeight = { [weak self] in self?.receive(height: $0) }
    }

    var isOpen: Bool { phase != .closed }
    /// Running seconds.
    var time: Double { recorder?.time(at: sensors.now) ?? 0 }
    /// Meters per second right now.
    var speed: Double? { recorder?.speed(at: sensors.now) }
    /// GPS that is off by more than this can't measure a run.
    var canStart: Bool { access == .allowed && (fix.map { $0.accuracy >= 0 && $0.accuracy <= 50 } ?? false) }

    /// Finds a run that was cut off, and copies finished ones to Health.
    func wake() async {
        guard phase == .closed else { return }
        let items = await Self.items(on: shelf)
        guard phase == .closed else { return }
        if let item = items.last(where: { $0.recorder.state != .finished }) {
            id = item.id
            recorder = item.recorder
            phase = .interrupted
        } else if keeper.isAllowed {
            await copyToHealth()
        }
    }

    // MARK: Before the start

    func open() {
        guard phase == .closed else { return }
        phase = .ready
        sensors.start()
        sensors.requestAccess()
    }

    func requestAccess() { sensors.requestAccess() }

    func close() {
        countdown?.cancel()
        sensors.stop()
        (phase, fix, recorder, journal, isSaved) = (.closed, nil, nil, nil, true)
    }

    func start() {
        guard phase == .ready, canStart else { return }
        phase = .countdown(3)
        countdown = Task {
            for left in [2, 1, 0] {
                try? await Task.sleep(for: .seconds(1))
                guard !Task.isCancelled else { return }
                if left > 0 { phase = .countdown(left) }
            }
            begin()
        }
    }

    private func begin() {
        id = UUID()
        let startedAt = sensors.now
        do {
            journal = try shelf.journal(id)
        } catch {
            log.error("Starting a recording failed: \(error.localizedDescription, privacy: .public)")
            (phase, isSaved) = (.ready, false)
            return
        }
        session = 0
        recorder = RunRecorder(activity, startedAt: startedAt)
        write(.started(activity, at: startedAt))
        sensors.keepRunning()
        phase = .live
    }

    // MARK: During the run

    func pause() { add(.paused(time: seconds)) }
    func resume() { add(.resumed(time: seconds)) }

    func finish() {
        add(.finished(time: seconds))
        save()
    }

    func discard() {
        journal = nil
        do {
            try shelf.remove(id)
        } catch {
            log.error("Removing a recording failed: \(error.localizedDescription, privacy: .public)")
        }
        close()
    }

    // MARK: After a crash

    func resumeInterrupted() {
        guard let recorder, let journal = try? shelf.journal(id) else { return isSaved = false }
        self.journal = journal
        activity = recorder.activity
        session = recorder.nextSession
        sensors.start()
        sensors.requestAccess()
        sensors.keepRunning()
        for event in recorder.events(resumingAt: sensors.now) { add(event) }
        phase = .live
    }

    func finishInterrupted() {
        guard let recorder, let journal = try? shelf.journal(id) else { return isSaved = false }
        self.journal = journal
        add(.finished(time: recorder.lastTime))
        save()
    }

    // MARK: Saving

    private func save() {
        sensors.stop()
        phase = .saving
        do {
            try journal?.sync()
        } catch {
            log.error("Saving a recording failed: \(error.localizedDescription, privacy: .public)")
        }
        journal = nil
        let id = self.id
        Task {
            // The first time, this shows Apple's permission sheet.
            do {
                try await keeper.requestAccess()
            } catch {
                log.error("Asking to save to Health failed: \(error.localizedDescription, privacy: .public)")
            }
            if keeper.isAllowed { await copyToHealth() }
            close()
            finished = id
        }
    }

    /// A run leaves the shelf only once Health has all of it. Anything that
    /// fails stays there, still shows in the list, and is tried again later.
    private func copyToHealth() async {
        guard !isCopying else { return }
        isCopying = true
        defer { isCopying = false }
        for item in await Self.items(on: shelf) where item.recorder.state == .finished {
            do {
                try await keeper.save(item.recorder.recording(), id: item.id)
                try shelf.remove(item.id)
            } catch {
                log.error("Copying to Health failed: \(error.localizedDescription, privacy: .public)")
            }
        }
    }

    /// Off the main thread: an all-day hike is a long file.
    private nonisolated static func items(on shelf: RecordingShelf) async -> [RecordingShelf.Item] { shelf.items() }

    // MARK: Sensors

    private var seconds: Double { recorder.map { sensors.now.timeIntervalSince($0.startedAt) } ?? 0 }

    private func accessChanged() {
        access = sensors.access
        if phase == .ready, access == .approximate { sensors.requestAccess() }
    }

    private func receive(_ fix: Fix) {
        self.fix = fix
        guard phase == .live, let recorder else { return }
        add(.location(RoutePoint(
            time: fix.date.timeIntervalSince(recorder.startedAt), latitude: fix.latitude, longitude: fix.longitude,
            altitude: fix.altitude, accuracy: fix.accuracy, altitudeAccuracy: fix.altitudeAccuracy
        )))
    }

    private func receive(height: Double) {
        guard phase == .live else { return }
        add(.height(height, session: session, time: seconds))
    }

    private func add(_ event: RunRecorder.Event) {
        recorder?.apply(event)
        write(event)
    }

    private func write(_ event: RunRecorder.Event) {
        journal?.add(event)
        let isSaved = journal?.isSaved ?? false
        if self.isSaved != isSaved { self.isSaved = isSaved }
    }
}
