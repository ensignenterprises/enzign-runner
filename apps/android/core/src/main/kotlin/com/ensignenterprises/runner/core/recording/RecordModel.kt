package com.ensignenterprises.runner.core.recording

import com.ensignenterprises.runner.core.map.Place
import kotlinx.coroutines.CoroutineDispatcher
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import java.io.IOException
import java.time.Instant
import java.util.UUID

/** One position from the phone. */
data class Fix(
    val at: Instant,
    val latitude: Double,
    val longitude: Double,
    val altitude: Double,
    /** Meters. Negative means it isn't valid. */
    val accuracy: Double,
    val altitudeAccuracy: Double,
) {
    /** Good enough to measure a run with. */
    val isUsable get() = accuracy in 0.0..50.0
}

enum class LocationAccess {
    DENIED,

    /** Only the rough area, which is no use for distance. */
    APPROXIMATE,

    /** Allowed, but location is switched off for the whole phone. */
    OFF,
    ALLOWED,
    ;

    val hasPermission get() = this == OFF || this == ALLOWED
}

/** Where positions and heights come from: the phone, or a made-up run in tests. */
interface RunSensors {
    val access: LocationAccess

    /** A clock that isn't moved when someone changes the phone's time. */
    val now: Instant
    var onFix: (Fix) -> Unit

    /** Meters since the barometer started. */
    var onHeight: (Double) -> Unit

    /** Android can refuse or end [keepRunning] later, too. */
    var onNotKept: () -> Unit

    /** Needs the permission. When location is off for the whole phone, positions come once it is on. */
    fun start()

    /** From here on, keeps going while the phone is locked. False when the phone doesn't let it. */
    fun keepRunning(): Boolean

    fun stop()
}

/** What the recording screens and the notification show. */
data class RecordState(
    val phase: Phase = Phase.CLOSED,
    val activity: Activity = Activity.RUN,
    /** Seconds left before the start. */
    val countdown: Int? = null,
    val access: LocationAccess = LocationAccess.DENIED,
    /** The newest position, also before the start. */
    val fix: Fix? = null,
    val problem: Problem? = null,
    val isPaused: Boolean = false,
    /** Meters, running seconds, and meters per second right now. */
    val distance: Double = 0.0,
    val time: Double = 0.0,
    val speed: Double? = null,
    val climb: Double? = null,
    val trail: List<List<Place>> = emptyList(),
) {
    enum class Phase {
        CLOSED,
        READY,
        LIVE,

        /** The app was closed in the middle of this run. */
        INTERRUPTED,

        /** Finished, but the phone has no room for the end of it. */
        FULL,
    }

    enum class Problem { STORAGE, LOCATION, GPS, BACKGROUND }

    val canStart get() = phase == Phase.READY && countdown == null && access == LocationAccess.ALLOWED && fix?.isUsable == true
}

/**
 * A recording from getting ready to saving. Lives as long as the app does, not
 * as long as a screen. Use it from one thread; [scope] must run there too.
 */
class RecordModel(
    private val sensors: RunSensors,
    private val shelf: RecordingShelf,
    private val scope: CoroutineScope,
    private val files: CoroutineDispatcher,
) {
    private val _state = MutableStateFlow(RecordState(access = sensors.access))
    val state: StateFlow<RecordState> = _state.asStateFlow()

    private val _finished = MutableStateFlow<UUID?>(null)

    /** A run that was just saved, until a screen has opened it. There may be no screen at that moment. */
    val finished: StateFlow<UUID?> = _finished.asStateFlow()

    fun openedFinished() {
        _finished.value = null
    }

    private var id = UUID.randomUUID()
    private var recorder: RunRecorder? = null
    private var journal: RecordingJournal? = null
    private var session = 0

    /** False while the phone has no room to save what is being recorded. */
    private var isSaved = true
    private var keepsRunning = true

    /** When the last position came that was good enough to count. */
    private var lastUsable: Instant? = null

    /** See [RunRecorder.clockCorrection]. */
    private var correction = 0.0
    private var countdown: Job? = null
    private var ticks: Job? = null
    private var isWaking = false

    /** What someone wanted to start while the app was still looking for a run that was cut off. */
    private var wanted: Activity? = null

    init {
        sensors.onFix = ::receive
        sensors.onNotKept = {
            keepsRunning = false
            show()
        }
        sensors.onHeight = { if (phase == RecordState.Phase.LIVE) add(RunRecorder.Event.Height(it, session, seconds)) }
    }

    private val phase get() = state.value.phase
    private val now get() = sensors.now.plusNanos((correction * 1e9).toLong())
    private val seconds get() = recorder?.seconds(now) ?: 0.0

    /** Finds a run that was cut off. Goes on when the screen that asked is gone, and looks only once at a time. */
    fun wake() {
        if (phase != RecordState.Phase.CLOSED || isWaking) return
        isWaking = true
        scope.launch {
            val item = try {
                withContext(files) { shelf.interrupted() }
            } finally {
                isWaking = false
            }
            woke(item)
        }
    }

    private fun woke(item: RecordingShelf.Item?) {
        val wanted = wanted
        this.wanted = null
        if (phase != RecordState.Phase.CLOSED) return
        if (item == null) {
            wanted?.let(::open)
            return
        }
        id = item.id
        recorder = item.recorder
        show(RecordState.Phase.INTERRUPTED)
    }

    // Before the start

    fun open(activity: Activity) {
        if (phase != RecordState.Phase.CLOSED) return
        if (isWaking) {
            wanted = activity
            return
        }
        _state.value = RecordState(RecordState.Phase.READY, activity, access = sensors.access)
        sensors.start()
    }

    fun choose(activity: Activity) {
        if (phase == RecordState.Phase.READY && state.value.countdown == null) _state.value = state.value.copy(activity = activity)
    }

    /** After someone answered the permission question, or came back from the settings. */
    fun accessChanged() {
        val access = sensors.access
        if (phase == RecordState.Phase.READY || phase == RecordState.Phase.LIVE) {
            // Starting before access was granted did nothing.
            sensors.start()
            // The app is open now, which is when Android allows it.
            if (phase == RecordState.Phase.LIVE && !keepsRunning && access.hasPermission) keepsRunning = sensors.keepRunning()
        }
        _state.value = state.value.copy(access = access, problem = problem())
    }

    fun close() {
        countdown?.cancel()
        ticks?.cancel()
        sensors.stop()
        RecordingShelf.attempt { journal?.close() }
        recorder = null
        journal = null
        isSaved = true
        keepsRunning = true
        lastUsable = null
        correction = 0.0
        _state.value = RecordState(access = sensors.access)
    }

    fun start() {
        if (!state.value.canStart) return
        // Android only allows this while the app is open, and the phone may be
        // in a pocket before the countdown ends.
        keepsRunning = sensors.keepRunning()
        // A warning about the last try ends here, and not before someone has seen it.
        isSaved = true
        _state.value = state.value.copy(problem = null)
        countdown = scope.launch {
            for (left in 3 downTo 1) {
                _state.value = state.value.copy(countdown = left)
                delay(1000)
            }
            begin()
        }
    }

    private fun begin() {
        id = UUID.randomUUID()
        // Whole milliseconds, because that is what gets saved.
        val startedAt = now.toEpochMilli()
        // Without its first line on disk, nothing after it could be read back.
        val journal = RecordingShelf.attempt {
            val new = shelf.journal(id)
            try {
                new.add(RunRecorder.Event.Started(state.value.activity, startedAt))
                new.sync()
                new
            } catch (problem: IOException) {
                new.close()
                throw problem
            }
        }
        if (journal == null) {
            RecordingShelf.attempt { shelf.remove(id) }
            isSaved = false
            _state.value = state.value.copy(countdown = null, problem = RecordState.Problem.STORAGE)
            // Nothing is being recorded, so nothing should go on with the phone locked.
            sensors.stop()
            sensors.start()
            return
        }
        this.journal = journal
        session = 0
        recorder = RunRecorder(state.value.activity, Instant.ofEpochMilli(startedAt))
        goLive()
    }

    private fun goLive() {
        show(RecordState.Phase.LIVE)
        // Time goes on even when no new position arrives.
        ticks = scope.launch {
            while (true) {
                delay(1000)
                show()
            }
        }
    }

    // During the run

    fun pause() = add(RunRecorder.Event.Paused(seconds))

    fun resume() = add(RunRecorder.Event.Resumed(seconds))

    fun finish() {
        if (phase != RecordState.Phase.LIVE) return
        add(RunRecorder.Event.Finished(seconds))
        save()
    }

    fun discard() {
        RecordingShelf.attempt { journal?.close() }
        journal = null
        RecordingShelf.attempt { shelf.remove(id) }
        close()
    }

    // After a crash

    /** Needs the permission, or the clock would run without a single position. */
    fun resumeInterrupted() {
        val recorder = recorder ?: return
        if (phase != RecordState.Phase.INTERRUPTED || !sensors.access.hasPermission || !reopen()) return
        session = recorder.nextSession
        sensors.start()
        keepsRunning = sensors.keepRunning()
        correction = recorder.clockCorrection(sensors.now)
        recorder.eventsToResume(now).forEach(::add)
        goLive()
    }

    fun finishInterrupted() {
        val recorder = recorder ?: return
        if (phase != RecordState.Phase.INTERRUPTED || !reopen()) return
        add(RunRecorder.Event.Finished(recorder.lastTime))
        save()
    }

    private fun reopen(): Boolean {
        journal = RecordingShelf.attempt { shelf.journal(id) }
        isSaved = journal != null
        show()
        return isSaved
    }

    /** Closes the run only once all of it is on disk. */
    fun save() {
        ticks?.cancel()
        sensors.stop()
        try {
            journal?.sync()
        } catch (_: IOException) {
            isSaved = false
            show(RecordState.Phase.FULL)
            return
        }
        _finished.value = id
        close()
    }

    // Sensors

    private fun receive(fix: Fix) {
        val at = fix.at.plusNanos((correction * 1e9).toLong())
        if (fix.isUsable) lastUsable = at
        _state.value = state.value.copy(fix = fix.copy(at = at))
        val recorder = recorder ?: return
        if (phase != RecordState.Phase.LIVE) return
        val point = RoutePoint(recorder.seconds(at), fix.latitude, fix.longitude, fix.altitude, fix.accuracy, fix.altitudeAccuracy)
        add(RunRecorder.Event.Location(point))
    }

    private fun add(event: RunRecorder.Event) {
        val journal = journal ?: return
        recorder?.apply(event)
        journal.add(event)
        isSaved = journal.isSaved
        // The barometer has little to show, and each look copies the trail.
        if (event !is RunRecorder.Event.Height) show()
    }

    private fun show(phase: RecordState.Phase = this.phase) {
        val recorder = recorder ?: return
        val isLive = phase == RecordState.Phase.LIVE
        _state.value = state.value.copy(
            phase = phase,
            activity = recorder.activity,
            countdown = null,
            access = sensors.access,
            problem = problem(phase),
            isPaused = recorder.state == RunRecorder.State.PAUSED,
            distance = recorder.distance,
            // Nobody was running while the app was closed.
            time = if (isLive) recorder.time(now) else recorder.measuredTime,
            speed = if (isLive) recorder.speed(now) else null,
            climb = recorder.climb,
            trail = recorder.trail(),
        )
    }

    /** What stops the run from being recorded properly right now. */
    private fun problem(phase: RecordState.Phase = this.phase): RecordState.Problem? {
        if (!isSaved) return RecordState.Problem.STORAGE
        if (phase != RecordState.Phase.LIVE) return null
        if (sensors.access != LocationAccess.ALLOWED) return RecordState.Problem.LOCATION
        // Positions that are too rough keep coming, but don't count.
        val last = lastUsable
        if (last == null || last.plusSeconds(15) < now) return RecordState.Problem.GPS
        return if (keepsRunning) null else RecordState.Problem.BACKGROUND
    }
}
