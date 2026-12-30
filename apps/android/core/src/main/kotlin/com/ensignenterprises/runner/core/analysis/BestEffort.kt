package com.ensignenterprises.runner.core.analysis

import com.ensignenterprises.runner.core.recording.Activity
import com.ensignenterprises.runner.core.recording.Span
import kotlin.math.abs
import kotlin.math.max
import kotlin.math.min

/** The fastest a run or hike covered one distance. */
data class BestEffort(
    /** Meters. */
    val distance: Double,
    /** Seconds on the clock. Pauses and rests count, as they do in a race. */
    val time: Double,
    /** Where it began, in meters from the start of the run. */
    val start: Double,
) {
    val end get() = start + distance
    val speed get() = distance / time

    companion object {
        /** 400 m, 1 km, 1 mile, 5 km, 10 km, half marathon and marathon. */
        val mainDistances = listOf(400.0, 1000.0, 1609.344, 5000.0, 10_000.0, 21_097.5, 42_195.0)

        /** The distances records are kept for. */
        val distances = (mainDistances + listOf(500.0, 2000.0, 3000.0)).sorted()

        /** Fewer for hikes, where a short stretch says little. */
        val hikeDistances = mainDistances.filter { it >= 1000 }
    }
}

/**
 * The best effort for each distance the run or hike is long enough for. Leaves
 * out what can't be trusted, because one false record is worse than a missing
 * one: treadmills, stretched distances, drops that are steep or unknown, and any
 * part at a speed nobody runs or hikes.
 */
fun RunAnalysis.bestEfforts(
    distances: List<Double> = if (activity == Activity.HIKE) BestEffort.hikeDistances else BestEffort.distances,
): List<BestEffort> {
    val elevation = tracks.elevation
    if (isIndoor || !tracks.canPlaceDistance || elevation == null || abs(tracks.distanceStretch - 1) > 0.03) return emptyList()
    val clock = RaceClock(tracks, activity)
    return distances.mapNotNull { distance ->
        // A run saved as 4.99 km isn't a 5 km.
        if (distance <= 0 || distance > total.distance + 0.01) return@mapNotNull null
        var best: BestEffort? = null
        for (start in clock.starts(distance)) {
            val end = start + distance
            val time = clock.time(start, end)
            if (time >= (best?.time ?: Double.POSITIVE_INFINITY) || clock.isTooFast(start, end)) continue
            // Losing over 1% of the distance in height is a real help.
            if (elevation.height(start) - elevation.height(end) > 0.01 * distance) continue
            best = BestEffort(distance, time, start)
        }
        best
    }
}

/** Distance against the time on the clock, with pauses put back in. */
private class RaceClock(tracks: Tracks, activity: Activity) {
    private val times: DoubleArray
    private val meters: DoubleArray

    /** Where it moved faster than anyone can, such as in a car. */
    private val tooFast = mutableListOf<Span>()

    init {
        val times = mutableListOf<Double>()
        val meters = mutableListOf<Double>()
        var paused = 0.0
        var next = 0
        for (index in 0 until tracks.distance.size) {
            val time = tracks.distance.x(index)
            while (next < tracks.pauses.size && tracks.pauses[next].first <= time) {
                val (at, length) = tracks.pauses[next]
                val there = tracks.distance.value(at)
                times += listOf(at + paused, at + paused + length)
                meters += listOf(there, there)
                paused += length
                next += 1
            }
            times += time + paused
            meters += tracks.distance.y(index)
        }
        this.times = times.toDoubleArray()
        this.meters = meters.toDoubleArray()

        // Each length has its own limit. A car in slow traffic is no faster than a
        // sprinter, but nobody sprints for a kilometer. Half of a running record is
        // still faster than any hike, and slower than most drives home.
        val last = meters.lastOrNull() ?: 0.0
        for ((length, record) in LIMITS) {
            val speed = if (activity == Activity.HIKE) record / 2 else record
            val step = min(20.0, length / 4)
            for (start in generateSequence(0) { it + 1 }.map { it * step }.takeWhile { it <= last - length }) {
                if (time(start, start + length) * speed >= length) continue
                val before = tooFast.lastOrNull()
                if (before != null && before.start <= start && start <= before.end) {
                    tooFast[tooFast.lastIndex] = before.copy(end = max(before.end, start + length))
                } else {
                    tooFast += Span(start, start + length)
                }
            }
        }
    }

    /**
     * Between two readings the pace is even, so the fastest stretch starts or ends
     * on a reading.
     */
    fun starts(distance: Double): Sequence<Double> {
        val last = meters.lastOrNull() ?: return emptySequence()
        return (meters.asSequence() + meters.asSequence().map { max(0.0, it - distance) }).filter { it + distance <= last + 0.01 }
    }

    /**
     * From leaving one place to reaching another. Standing still at either end
     * isn't part of the effort.
     */
    fun time(start: Double, end: Double) = reached(end) - left(start)

    fun isTooFast(start: Double, end: Double) = tooFast.any { it.start < end && it.end > start }

    /** The first moment at a distance. */
    private fun reached(distance: Double): Double {
        // Standing around after the finish isn't part of getting there.
        val there = min(distance, meters.last())
        return at(there, firstIndex { it >= there })
    }

    /** The last moment at a distance. */
    private fun left(distance: Double) = at(distance, firstIndex { it > distance })

    private fun at(distance: Double, index: Int): Double {
        if (index == 0) return times.first()
        if (index == meters.size) return times.last()
        val width = meters[index] - meters[index - 1]
        if (width <= 0) return times[index]
        return times[index - 1] + (times[index] - times[index - 1]) * (distance - meters[index - 1]) / width
    }

    private inline fun firstIndex(matches: (Double) -> Boolean): Int {
        var low = 0
        var high = meters.size
        while (low < high) {
            val middle = (low + high) / 2
            if (matches(meters[middle])) high = middle else low = middle + 1
        }
        return low
    }

    private companion object {
        /**
         * Meters, and just over the speed of the men's world record in meters per
         * second. The first one is a sprinter's top speed, and catches a jump in the
         * distance.
         */
        val LIMITS = listOf(
            20.0 to 12.5, 100.0 to 10.5, 200.0 to 10.5, 400.0 to 9.3, 1000.0 to 7.6, 1609.0 to 7.25,
            5000.0 to 6.65, 10_000.0 to 6.4, 21_097.0 to 6.2, 42_195.0 to 5.9,
        )
    }
}
