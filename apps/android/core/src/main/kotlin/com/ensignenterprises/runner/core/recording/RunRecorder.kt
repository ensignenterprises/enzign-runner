package com.ensignenterprises.runner.core.recording

import com.ensignenterprises.runner.core.analysis.Curve
import com.ensignenterprises.runner.core.map.Place
import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable
import java.time.Duration
import java.time.Instant
import kotlin.math.max

/**
 * Records a run or hike from the phone's sensors. It is nothing more than the
 * sum of its events, so reading them back from disk after a crash gives
 * exactly the run that was on screen.
 */
class RunRecorder(val activity: Activity, val startedAt: Instant) {
    /** Times are in seconds from the start. */
    @Serializable
    sealed interface Event {
        /** [at] is in milliseconds since 1970. */
        @Serializable
        @SerialName("started")
        data class Started(val activity: Activity, val at: Long) : Event

        @Serializable
        @SerialName("location")
        data class Location(val point: RoutePoint) : Event

        /**
         * Meters from the barometer. It counts from zero again each time the
         * sensor starts, so each start is its own session.
         */
        @Serializable
        @SerialName("height")
        data class Height(val meters: Double, val session: Int, val time: Double) : Event

        @Serializable
        @SerialName("paused")
        data class Paused(val time: Double) : Event

        @Serializable
        @SerialName("resumed")
        data class Resumed(val time: Double) : Event

        @Serializable
        @SerialName("finished")
        data class Finished(val time: Double) : Event
    }

    enum class State { RECORDING, PAUSED, FINISHED }

    var state = State.RECORDING
        private set

    /** Meters. */
    var distance = 0.0
        private set

    /**
     * Meters climbed so far. Null without a barometer: GPS height jumps around
     * too much to count while running.
     */
    val climb: Double? get() = climbs?.meters

    /** The time of the newest event. */
    var lastTime = 0.0
        private set

    private val pieces = mutableListOf<MutableList<Place>>()
    private val route = mutableListOf<RoutePoint>()
    private val steps = mutableListOf<Measured>()
    private val pauses = mutableListOf<Span>()
    private var pausedAt: Double? = null
    private val sessions = sortedMapOf<Int, Curve>()

    /** The newest believable point, and the one distance was last counted from. */
    private var newest: RoutePoint? = null
    private var counted: RoutePoint? = null

    /** When the runner was last still next to [counted]. */
    private var stillUntil = 0.0

    /** Points too far away to have been reached. */
    private var strays = emptyList<RoutePoint>()
    private var climbs: ClimbCounter? = null

    /**
     * The way so far, for the map. Full pieces never change again, so only the
     * last one is copied.
     */
    fun trail(): List<List<Place>> = pieces.mapIndexed { index, piece -> if (index == pieces.lastIndex) piece.toList() else piece }

    fun apply(event: Event) {
        if (state == State.FINISHED) return
        when (event) {
            is Event.Started -> Unit
            is Event.Location -> locate(event.point)
            is Event.Height -> {
                if (event.time < 0 || !event.meters.isFinite()) return
                lastTime = max(lastTime, event.time)
                sessions.getOrPut(event.session) { Curve() }.append(event.time, event.meters)
                if (state == State.RECORDING) (climbs ?: ClimbCounter().also { climbs = it }).add(event.meters, event.time)
            }
            is Event.Paused -> {
                if (state != State.RECORDING) return
                lastTime = max(lastTime, event.time)
                countRest()
                climbs?.stop()
                state = State.PAUSED
                pausedAt = lastTime
            }
            is Event.Resumed -> {
                val start = pausedAt ?: return
                lastTime = max(lastTime, event.time)
                pauses += Span(start, lastTime)
                pausedAt = null
                state = State.RECORDING
                // Whatever happened during the pause isn't part of the run.
                newest = null
                counted = null
                strays = emptyList()
            }
            is Event.Finished -> {
                lastTime = max(lastTime, event.time)
                val start = pausedAt
                if (start != null) {
                    pauses += Span(start, lastTime)
                } else {
                    countRest()
                    climbs?.stop()
                }
                pausedAt = null
                state = State.FINISHED
            }
        }
    }

    /** Running seconds, pauses left out. */
    fun time(at: Instant) = time(if (state == State.FINISHED) lastTime else max(lastTime, seconds(at)))

    private fun time(elapsed: Double) = max(0.0, (pausedAt ?: elapsed) - pauses.totalLength())

    /**
     * Running seconds up to the newest event. After a crash, the clock says
     * nothing about the run.
     */
    val measuredTime: Double get() = time(lastTime)

    /** Seconds from the start, pauses included. */
    fun seconds(at: Instant): Double = Duration.between(startedAt, at).let { it.seconds + it.nano / 1e9 }

    /**
     * Meters per second over about the last 20 seconds. Null when standing
     * still, paused, or without a recent position.
     */
    fun speed(at: Instant): Double? {
        val resumed = pauses.lastOrNull()?.end ?: 0.0
        val last = steps.lastOrNull() ?: return null
        val newest = newest ?: return null
        val counted = counted ?: return null
        if (state != State.RECORDING || last.span.start < resumed || seconds(at) - newest.time > 10) return null
        var meters = 0.0
        var from = last.span.end
        for (step in steps.asReversed()) {
            if (step.span.start < resumed || last.span.end - from >= 20) break
            meters += step.amount
            from = step.span.start
        }
        if (last.span.end - from < 5) return null
        val speed = meters / (last.span.end - from)
        // A slow walker with weak GPS needs a while for the next step, but
        // gets further away in the meantime. Someone standing still doesn't.
        val waited = newest.time - counted.time
        return if (waited > 10 && counted.distance(newest) < 0.3 * speed * waited) null else speed
    }

    /** The run so far, ready to analyze. */
    fun recording() = RunRecording(
        startedAt = startedAt,
        elapsed = lastTime,
        activity = activity,
        totalDistance = distance.takeIf { it > 0 },
        route = withBarometer(),
        barometerAccuracy = BAROMETER_ACCURACY,
        distance = steps.toList(),
        pauses = pauses + listOfNotNull(pausedAt?.let { Span(it, lastTime) }),
    )

    /**
     * What to add before going on after the app was closed. Nobody measured
     * the time in between, so it counts as a pause.
     */
    fun eventsToResume(at: Instant): List<Event> {
        val time = max(lastTime, seconds(at))
        return when (state) {
            State.RECORDING -> listOf(Event.Paused(lastTime), Event.Resumed(time))
            State.PAUSED -> listOf(Event.Resumed(time))
            State.FINISHED -> emptyList()
        }
    }

    /**
     * Seconds to add to the phone's clock when it was set back while the app
     * was closed. Otherwise every new position would seem older than the run.
     */
    fun clockCorrection(at: Instant) = max(0.0, lastTime - seconds(at))

    /** The next free barometer session. */
    val nextSession: Int get() = if (sessions.isEmpty()) 0 else sessions.lastKey() + 1

    // Distance

    private fun locate(point: RoutePoint) {
        // GPS can repeat an old position when it starts.
        if (!point.isUsable || !point.altitude.isFinite() || point.time < 0 || point.time <= (route.lastOrNull()?.time ?: -1.0)) return
        lastTime = max(lastTime, point.time)
        // Kept during a pause too. Sharing uses them to hide home.
        route += point
        // After going on, the first position can still be one from the pause.
        if (state == State.RECORDING && point.time >= (pauses.lastOrNull()?.end ?: 0.0)) follow(point)
    }

    private fun follow(point: RoutePoint) {
        val newest = newest ?: return begin(point)
        val counted = counted ?: return begin(point)
        if (!isReachable(point, newest)) {
            // One wild point is a GPS error. Several that agree with each other
            // mean the earlier position was the wrong one.
            strays = if (strays.isNotEmpty() && isReachable(point, strays.last())) strays + point else listOf(point)
            if (strays.size == 5) begin(point)
            return
        }
        strays = emptyList()
        this.newest = point
        val moved = counted.distance(point)
        // GPS wobbles while standing still, so distance counts in steps of
        // 10 m or the accuracy, whichever is longer.
        if (moved >= max(10.0, point.accuracy)) {
            count(moved, point)
        } else if (moved < 3) {
            stillUntil = point.time
        }
        draw(point)
    }

    /** Starts a new line without counting the way to it. */
    private fun begin(point: RoutePoint) {
        newest = point
        counted = point
        stillUntil = point.time
        strays = emptyList()
        pieces += mutableListOf<Place>()
        draw(point)
    }

    /** The last few meters before a pause or the finish. */
    private fun countRest() {
        val newest = newest ?: return
        val counted = counted ?: return
        if (newest.time > counted.time) count(counted.distance(newest), newest)
    }

    private fun count(moved: Double, point: RoutePoint) {
        val counted = counted ?: return
        if (moved <= 0) return
        // A rest before these meters isn't part of them.
        val start = if (stillUntil - counted.time >= 10) stillUntil else counted.time
        steps += Measured(start, point.time, moved)
        distance += moved
        this.counted = point
        stillUntil = point.time
    }

    private fun draw(point: RoutePoint) {
        val place = Place(point.latitude, point.longitude, distance, time(max(lastTime, point.time)))
        pieces.last() += place
        if (pieces.last().size == 200) pieces += mutableListOf(place)
    }

    // Height

    /**
     * The barometer knows small changes in height well and GPS knows the
     * height itself roughly, so this moves each session's line to where GPS
     * puts it on average.
     */
    private fun withBarometer(): List<RoutePoint> {
        val route = route.mapTo(mutableListOf()) {
            if (it.altitudeAccuracy > 0) it.copy(altitudeAccuracy = max(it.altitudeAccuracy, BAROMETER_ACCURACY + 1)) else it
        }
        for (line in sessions.values) {
            if (line.size == 0) continue
            val times = line.x(0) - 5..line.x(line.size - 1) + 5
            val covered = route.indices.filter { route[it].time in times }
            val offsets = covered.filter { route[it].hasAltitude }.map { route[it].altitude - line.value(route[it].time) }.sorted()
            if (offsets.isEmpty()) continue
            val offset = offsets[offsets.size / 2]
            for (index in covered) {
                route[index] = route[index].copy(
                    altitude = line.value(route[index].time) + offset, altitudeAccuracy = BAROMETER_ACCURACY,
                )
            }
        }
        return route
    }

    companion object {
        /** Marks a height as coming from the barometer. */
        const val BAROMETER_ACCURACY = 3.0

        /** Null when the events don't begin with a start. */
        fun of(events: List<Event>): RunRecorder? {
            val start = events.firstOrNull() as? Event.Started ?: return null
            return RunRecorder(start.activity, Instant.ofEpochMilli(start.at)).apply { events.drop(1).forEach(::apply) }
        }

        /** Nobody runs faster than 12 m/s. */
        private fun isReachable(point: RoutePoint, from: RoutePoint) = from.distance(point) <= 12 * (point.time - from.time)
    }
}
