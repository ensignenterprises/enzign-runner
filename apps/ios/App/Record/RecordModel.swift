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
        /// Finished, but the phone has no room for the end of it.
        case full
    }

    enum Problem {
        case storage, location, gps

        var text: String {
            switch self {
            case .storage: "Storage full"
            case .location: "Location is off"
            case .gps: "No GPS"
            }
        }
    }

    private(set) var phase = Phase.closed
    var activity = Activity.run {
        didSet {
            guard activity != oldValue, let fix else { return }
            lookedAt = .distantPast
            lookForTrail(at: fix)
        }
    }
    private(set) var recorder: RunRecorder?
    /// The newest position, also before the start.
    private(set) var fix: Fix?
    private(set) var access: LocationAccess
    /// False while the phone has no room to save what is being recorded.
    private(set) var isSaved = true
    /// The trail this hike goes along, and its offline map.
    private(set) var choice = TrailChoice()
    /// The run that was just finished, for the list to open.
    private(set) var finished: UUID?

    private let watch: WatchMirror?
    private(set) var latestWatch: WatchUpdate?
    private let sensors: any RunSensors
    private let shelf: RecordingShelf
    private let keeper: any RunKeeper
    private let savedTrails: @MainActor () -> [SavedTrail]
    private var lookedAt = Date.distantPast
    private var id = UUID()
    private var journal: RecordingJournal?
    private var session = 0
    /// When the last position came that was good enough to count.
    private var lastUsable: Date?
    /// See `RunRecorder.clockCorrection`.
    private var correction = 0.0
    private var countdown: Task<Void, Never>?
    private var isCopying = false
    private var copiesAgain = false
    /// Stays on the phone, and never includes a run.
    private let log = Logger(subsystem: "com.ensignenterprises.runner", category: "record")

    init(
        sensors: any RunSensors, shelf: RecordingShelf, keeper: any RunKeeper,
        watch: WatchMirror? = nil, savedTrails: @escaping @MainActor () -> [SavedTrail]
    ) {
        self.watch = watch
        self.savedTrails = savedTrails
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
    var time: Double {
        guard let recorder else { return 0 }
        // Nobody was running while the app was closed.
        return phase == .interrupted ? recorder.measuredTime : recorder.time(at: now)
    }
    /// What stops the run from being recorded properly right now.
    var problem: Problem? {
        if !isSaved { return .storage }
        guard phase == .live else { return nil }
        if access != .allowed { return .location }
        // Positions that are too rough keep coming, but don't count.
        return lastUsable.map { now.timeIntervalSince($0) > 15 } ?? true ? .gps : nil
    }
    /// Meters per second right now.
    var speed: Double? { recorder?.speed(at: now) }
    var canStart: Bool { access == .allowed && fix?.isUsable == true }

    /// Finds a run that was cut off, and copies finished ones to Health.
    func wake() async {
        guard phase == .closed else { return }
        let interrupted = await Self.interrupted(on: shelf)
        guard phase == .closed else { return }
        if let item = interrupted {
            id = item.id
            recorder = item.recorder
            phase = .interrupted
        } else if keeper.isAllowed {
            await copyToHealth()
        }
    }

    // MARK: Before the start

    func open(_ activity: Activity, along choice: TrailChoice = TrailChoice()) {
        guard phase == .closed else { return }
        self.choice = choice
        self.activity = activity
        phase = .ready
        sensors.start()
        sensors.requestAccess()
    }

    func requestAccess() { sensors.requestAccess() }

    func close() {
        watch?.end()
        latestWatch = nil
        countdown?.cancel()
        sensors.stop()
        (phase, fix, lastUsable, recorder, journal, isSaved) = (.closed, nil, nil, nil, nil, true)
        correction = 0
        (choice, lookedAt) = (TrailChoice(), .distantPast)
    }

    func start() {
        guard phase == .ready, canStart else { return }
        phase = .countdown(3)
        // iOS only allows this while the app is open, and the phone may be in
        // a pocket before the countdown ends.
        sensors.keepRunning()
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
        let startedAt = now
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
        phase = .live
        watch?.start(self, at: now)
    }

    // MARK: During the run

    func pause() {
        watchPaused(true)
        watch?.pause()
    }

    func resume() {
        watchPaused(false)
        watch?.resume()
    }

    func watchPaused(_ paused: Bool) {
        guard phase == .live, let recorder, (recorder.state == .paused) != paused else { return }
        add(paused ? .paused(time: seconds) : .resumed(time: seconds))
    }

    func receive(_ update: WatchUpdate) {
        guard phase == .live, recorder?.state == .recording,
              update.date > (latestWatch?.date ?? .distantPast) else { return }
        latestWatch = update
        add(.watch(update))
    }

    func finish() {
        guard phase == .live else { return }
        watch?.end()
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
        guard let recorder, let journal = try? shelf.journal(id) else {
            isSaved = false
            return
        }
        self.journal = journal
        activity = recorder.activity
        session = recorder.nextSession
        sensors.start()
        sensors.requestAccess()
        sensors.keepRunning()
        correction = recorder.clockCorrection(at: sensors.now)
        for event in recorder.events(resumingAt: now) { add(event) }
        phase = .live
        watch?.start(self, at: now)
    }

    func finishInterrupted() {
        guard let recorder, let journal = try? shelf.journal(id) else {
            isSaved = false
            return
        }
        self.journal = journal
        add(.finished(time: recorder.lastTime))
        save()
    }

    // MARK: Saving

    /// Closes the run only once all of it is on disk.
    func save() {
        sensors.stop()
        do {
            try journal?.sync()
        } catch {
            log.error("Saving a recording failed: \(error.localizedDescription, privacy: .public)")
            (phase, isSaved) = (.full, false)
            return
        }
        phase = .saving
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

    /// What fails stays in the app, still shows in the list, and is tried
    /// again the next time the app opens.
    private func copyToHealth() async {
        guard !isCopying else {
            // The copy under way doesn't know about the newest run.
            copiesAgain = true
            return
        }
        isCopying = true
        defer { isCopying = false }
        repeat {
            copiesAgain = false
            for problem in await Self.handOver(shelf, to: keeper) {
                log.error("Copying to Health failed: \(problem.localizedDescription, privacy: .public)")
            }
        } while copiesAgain
    }

    // Off the main thread: an all-day hike is a long file.

    private nonisolated static func interrupted(on shelf: RecordingShelf) async -> RecordingShelf.Item? {
        shelf.interrupted()
    }

    private nonisolated static func handOver(_ shelf: RecordingShelf, to keeper: any RunKeeper) async -> [any Error] {
        await shelf.handOver { try await keeper.save($0, id: $1) }
    }

    // MARK: Sensors

    private var now: Date { sensors.now + correction }
    private var seconds: Double { recorder.map { now.timeIntervalSince($0.startedAt) } ?? 0 }

    private func accessChanged() {
        access = sensors.access
        if phase == .ready || phase == .live, access == .approximate { sensors.requestAccess() }
    }

    private func receive(_ fix: Fix) {
        var fix = fix
        fix.date += correction
        self.fix = fix
        if fix.isUsable { lastUsable = fix.date }
        lookForTrail(at: fix)
        guard phase == .live, let recorder else { return }
        add(.location(RoutePoint(
            time: fix.date.timeIntervalSince(recorder.startedAt), latitude: fix.latitude, longitude: fix.longitude,
            altitude: fix.altitude, accuracy: fix.accuracy, altitudeAccuracy: fix.altitudeAccuracy
        )))
    }

    /// Someone hiking on a trail they saved gets its offline map without asking,
    /// also after the app was closed in the middle of the hike.
    private func lookForTrail(at fix: Fix) {
        guard fix.isUsable, abs(fix.date.timeIntervalSince(lookedAt)) > 20 else { return }
        lookedAt = fix.date
        var new = choice
        new.move(latitude: fix.latitude, longitude: fix.longitude, isHike: activity == .hike, among: savedTrails())
        if new != choice { choice = new }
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
