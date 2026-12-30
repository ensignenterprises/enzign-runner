package com.ensignenterprises.runner.core.analysis

import com.ensignenterprises.runner.core.recording.Activity
import com.ensignenterprises.runner.core.recording.HeartRateSample
import com.ensignenterprises.runner.core.recording.RoutePoint
import com.ensignenterprises.runner.core.recording.RunRecording
import com.ensignenterprises.runner.core.recording.Span
import com.ensignenterprises.runner.core.recording.cleanRoute
import com.ensignenterprises.runner.core.recording.partsBetweenPauses
import kotlin.math.abs
import kotlin.math.max
import kotlin.math.min

/** A recording turned into curves over running time. */
internal class Tracks(recording: RunRecording, bodyMass: Double?) {
    private val cost = MovingCost(recording.activity)
    private val clock = ActiveClock(max(0.0, recording.elapsed), recording.pauses)
    val duration = clock.duration
    val distance: Curve

    /** False when only the total distance is known. */
    val canPlaceDistance: Boolean

    /** How much the measured distance was stretched. 1 is not at all. */
    val distanceStretch: Double

    /** Where in running time each pause was, and how long it took. */
    val pauses: List<Pair<Double, Double>> = clock.pauses.map { clock.active(it.start) to it.length }
    val elevation: Elevation?
    val energySource: RunAnalysis.EnergySource?

    /** Rests during a hike, in running time. Empty for runs. */
    val stops: List<Span>
    /** Without distance or GPS for minutes, so nobody knows whether it was a rest. */
    private val unknown: List<Span>
    private val activity = recording.activity
    private val heartRate: HeartRateTrack
    private val energy: Curve
    private val energyCoverage: Coverage

    init {
        val route = recording.cleanRoute(clock)
        val track = DistanceTrack(recording, route, clock)
        distance = track.curve
        canPlaceDistance = track.isMeasured
        distanceStretch = track.stretch
        unknown = track.unknown
        stops = if (recording.activity == Activity.HIKE && track.isMeasured) {
            stops(distance, 0.0, duration, track.unknown)
        } else {
            emptyList()
        }
        heartRate = HeartRateTrack(beats(recording).map { it.reading }, duration)
        elevation = if (track.isMeasured) elevation(route, recording.barometerAccuracy, Part(0.0, distance.last, 0.0, duration), distance) else null

        val burned = clock.active(recording.energy.filter { it.amount > 0 })
        val coverage = Coverage(burned.map { it.span }, until = duration, joining = 60.0)
        // Resting may record nothing, which is right and not a gap.
        if (burned.isNotEmpty() && coverage.covers(0.0, duration, ENOUGH_ENERGY, ignoring = stops)) {
            energy = Curve.runningTotal(burned, until = duration)
            energyCoverage = coverage
            energySource = RunAnalysis.EnergySource.RECORDED
        } else if (bodyMass != null && bodyMass > 0 && distance.last > 0) {
            energy = estimatedEnergy(bodyMass)
            energyCoverage = Coverage(listOf(Span(0.0, duration)), until = duration)
            energySource = RunAnalysis.EnergySource.ESTIMATED
        } else {
            energy = Curve()
            energyCoverage = Coverage(emptyList(), until = duration)
            energySource = null
        }
    }

    fun stretch(start: Double, end: Double) = stretch(
        start, end, from = if (start <= 0) 0.0 else distance.position(start),
        // Standing still after the last meter still counts as running time.
        to = if (end >= distance.last) duration else distance.position(end),
    )

    /** A part of the way, such as a line on a map. Running seconds from the start of the run, and plain meters. See [measure]. */
    class Part(val start: Double, val end: Double, val from: Double, val to: Double) {
        val length get() = end - start
    }

    /** A reading, with its time in the recording and its running time. */
    private class Read<T>(val reading: T, val time: Double, val active: Double)

    /**
     * The readings that were made in a part. Running time alone can't tell when a pause
     * is right where the part begins or ends: the last reading before it can be from
     * somewhere hidden.
     */
    private fun <T> Part.own(all: List<Read<T>>, pauses: List<Read<Span>>): List<T> {
        val first = pauses.lastOrNull { abs(it.active - from) < 1e-6 }?.reading?.end ?: Double.NEGATIVE_INFINITY
        val last = pauses.firstOrNull { abs(it.active - to) < 1e-6 }?.reading?.start ?: Double.POSITIVE_INFINITY
        return all.filter { it.active in from..to && it.time in first..last }.map { it.reading }
    }

    class Measure(val stretch: Stretch, val elevation: Elevation?)

    /**
     * Each part by its own times, with heights from its beginning on, and as if nothing
     * else was recorded. Smoothing would mix in what is around it, which may be hidden. So
     * may a stop right where it begins, or a part of a rest.
     *
     * The meters are plain: divided by [distanceStretch], which comes from the whole run.
     */
    fun measure(recording: RunRecording, parts: List<Part>): List<Measure> {
        val pauses = clock.pauses.map { Read(it, it.start, clock.active(it.start)) }
        val route = recording.cleanRoute(clock).map { Read(it, it.time, clock.active(it.time)) }
        val beats = beats(recording)
        val distance = if (distanceStretch == 1.0) distance else distance.scaled(1 / distanceStretch)
        return parts.map { part ->
            val pulse = HeartRateTrack(part.own(beats, pauses), duration).stats(part.from, part.to)
            val rests = if (activity == Activity.HIKE) stops(distance, part.from, part.to, unknown) else emptyList()
            val elevation = elevation(part.own(route, pauses), recording.barometerAccuracy, part, distance)
            val time = part.to - part.from
            val stretch = Stretch(
                part.start, part.end, time, movingTime = time - Coverage.overlap(rests, part.from, part.to),
                averageHeartRate = pulse?.average, maxHeartRate = pulse?.highest, energy = null,
                // Too short to say anything about.
                gain = elevation?.climb(0.0, part.length)?.gain ?: if (part.length < 2 * Elevation.STEP) 0.0 else null,
                loss = null, grade = null, flatDistance = null,
            )
            Measure(stretch, elevation)
        }
    }

    /** The good readings, oldest first, in running time. */
    private fun beats(recording: RunRecording) = recording.heartRate
        .filter { it.bpm > 0 && it.time >= 0 && it.time <= recording.elapsed && !clock.isPaused(it.time) }
        .sortedBy { it.time }
        .map { beat -> clock.active(beat.time).let { Read(HeartRateSample(it, beat.bpm), beat.time, it) } }

    private fun stretch(start: Double, end: Double, from: Double, to: Double): Stretch {
        val climb = elevation?.climb(start, end)
        val pulse = heartRate.stats(from, to)
        val hasEnergy = energySource != null && energyCoverage.covers(from, to, ENOUGH_ENERGY, ignoring = stops)
        return Stretch(
            start = start,
            end = end,
            time = to - from,
            movingTime = to - from - Coverage.overlap(stops, from, to),
            averageHeartRate = pulse?.average,
            maxHeartRate = pulse?.highest,
            energy = if (hasEnergy) energy.value(to) - energy.value(from) else null,
            gain = climb?.gain,
            loss = climb?.loss,
            grade = elevation?.takeIf { end > start }?.let { (it.height(end) - it.height(start)) / (end - start) },
            flatDistance = elevation?.flatDistance(start, end, cost),
        )
    }

    /** Someone resting stays in one position while the readings go on. */
    fun chartPoint(position: Double, time: Double = distance.position(position)): ChartPoint {
        val elevation = elevation?.takeIf { it.isMeasured(position) }
        return ChartPoint(
            distance = position,
            time = time,
            speed = rate(distance, time, reach = 10.0),
            altitude = elevation?.altitude(position),
            grade = elevation?.grade(position),
            heartRate = heartRate.stats(time, time)?.average,
            energyRate = if (energyCoverage.covers(time, time, share = 1.0)) rate(energy, time, reach = 30.0) * 60 else null,
        )
    }

    private fun rate(curve: Curve, time: Double, reach: Double): Double {
        val from = max(0.0, time - reach)
        val to = min(duration, time + reach)
        return if (to > from) (curve.value(to) - curve.value(from)) / (to - from) else 0.0
    }

    /**
     * Uses the barometer alone when it covers the run. Going from one source to
     * the other in the middle would look like a hill.
     */
    private fun elevation(route: List<RoutePoint>, barometerAccuracy: Double?, part: Part, distance: Curve): Elevation? {
        val points = route.filter { it.hasAltitude }
        val (barometer, gps) = points.partition { barometerAccuracy != null && it.altitudeAccuracy <= barometerAccuracy }
        elevation(barometer, part, Elevation.BAROMETER_NOISE, distance)?.let { return it }
        if (gps.isEmpty()) return null
        val accuracies = gps.map { it.altitudeAccuracy }.sorted()
        return elevation(points, part, Elevation.gpsNoise(accuracies[accuracies.size / 2]), distance)
    }

    /**
     * Null when a long part of the run has no altitude. Filling it in would
     * turn unknown hills into flat ground.
     */
    private fun elevation(points: List<RoutePoint>, part: Part, noise: Double, distance: Curve): Elevation? {
        val height = Curve()
        val lifts = mutableListOf<Lift>()
        var lift = 0.0
        var last: RoutePoint? = null
        for (piece in points.partsBetweenPauses(clock)) {
            val steady = withoutSpikes(piece)
            // Taking a cable car during a pause isn't climbing. Nor is what
            // happened next to it without any readings.
            if (last != null && abs(steady.first().altitude - last.altitude) >= noise) {
                lift += steady.first().altitude - last.altitude
                lifts += Lift(distance.value(clock.active(last.time)) - part.start, lift)
            }
            for (point in steady) height.append(clock.active(point.time), point.altitude - lift)
            last = steady.last()
        }
        if (height.size < 2) return null
        val total = part.length
        val places = (0 until height.size).map { distance.value(height.x(it)) - part.start }
        if (max(places.first(), total - places.last()) > min(200.0, total * 0.1)) return null
        val gaps = places.zipWithNext(::Span).filter { it.length > 50 }
        if (gaps.any { it.length > min(500.0, total * 0.1) }) return null
        return Elevation.make(total, noise, gaps, lifts) { height.value(distance.position(part.start + it)) }
    }

    /**
     * Each height becomes the middle one of five in a row. A phone sometimes
     * sends one or two that are far off, up to a kilometer.
     */
    private fun withoutSpikes(points: List<RoutePoint>): List<RoutePoint> {
        if (points.size < 5) return points
        return points.mapIndexed { index, point ->
            val start = min(max(index - 2, 0), points.size - 5)
            // Further apart, they can be on different sides of a hill.
            if (points[start + 4].time - points[start].time > 15) return@mapIndexed point
            point.copy(altitude = DoubleArray(5) { points[start + it].altitude }.apply { sort() }[2])
        }
    }

    /** Rests of a minute or more. Hikers rarely pause their watch for one. */
    private fun stops(distance: Curve, from: Double, until: Double, unknown: List<Span>): List<Span> {
        fun moved(start: Double, end: Double) = distance.value(end) - distance.value(start)
        val stops = mutableListOf<Span>()
        for (start in steps(from, until, 1.0)) {
            val stop = min(start + 1, until)
            if (moved(start, stop) >= 0.2 * (stop - start)) continue
            val last = stops.lastOrNull()
            // Shuffling a step doesn't end a rest, but slow climbing isn't one.
            if (last != null && start - last.end <= 3 && moved(last.end, start) < 1) {
                stops[stops.lastIndex] = last.copy(end = stop)
            } else {
                stops += Span(start, stop)
            }
        }
        return stops.filter { it.length >= SHORTEST_STOP && moved(it.start, it.end) < 0.2 * it.length }
            .flatMap { Coverage.cut(unknown, it) }.filter { it.length >= SHORTEST_STOP }
    }

    private fun estimatedEnergy(bodyMass: Double): Curve {
        val curve = Curve()
        curve.append(0.0, 0.0)
        if (elevation == null) {
            for (index in 0 until distance.size) {
                curve.append(distance.x(index), cost.kilocalories(distance.y(index), bodyMass))
            }
            return curve
        }
        var flat = 0.0
        for ((index, grade) in elevation.grades.withIndex()) {
            val from = elevation.positions[index]
            val to = elevation.positions[index + 1]
            flat += (to - from) * cost.comparedToFlat(grade)
            curve.append(distance.position(to), cost.kilocalories(flat, bodyMass))
        }
        return curve
    }

    private companion object {
        /** The share of a stretch that needs calorie readings before it gets a number. */
        const val ENOUGH_ENERGY = 0.9

        /** A minute, less the seconds at each end that are partly moving. */
        const val SHORTEST_STOP = 58.0
    }
}
