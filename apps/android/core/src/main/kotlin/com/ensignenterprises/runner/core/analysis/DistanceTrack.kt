package com.ensignenterprises.runner.core.analysis

import com.ensignenterprises.runner.core.recording.Measured
import com.ensignenterprises.runner.core.recording.RoutePoint
import com.ensignenterprises.runner.core.recording.RunRecording
import com.ensignenterprises.runner.core.recording.Span
import kotlin.math.abs
import kotlin.math.max
import kotlin.math.min

/** Distance over running time. */
internal class DistanceTrack(recording: RunRecording, route: List<RoutePoint>, private val clock: ActiveClock) {
    val curve: Curve

    /**
     * False when the distance of some part isn't known. Then nothing can be
     * said about the pace of any part.
     */
    val isMeasured: Boolean

    /**
     * Over five minutes with neither distance nor GPS. Nobody knows what
     * happened there, so it can't be called a rest.
     */
    val unknown: List<Span>

    /**
     * How much the measured distance was stretched to match the device's
     * total. 1 is not at all.
     */
    val stretch: Double

    init {
        val samples = clock.active(recording.distance.filter { it.amount > 0 })
        val lengths = samples.map { it.span.length }.sorted()
        val typical = if (lengths.isEmpty()) Double.POSITIVE_INFINITY else lengths[lengths.size / 2]
        val sampled = Curve.runningTotal(samples, until = clock.duration)
        val located = route.map { clock.active(it.time).let { time -> Span(time, time) } }
        val traced = traced(route)
        val filled = filled(samples, route, located, traced)
        unknown = Coverage(samples.map { it.span } + located, until = clock.duration).gaps(LONGEST_QUIET, clock.duration)

        // The device's own distance beats GPS because it also uses steps, but
        // some devices save it in pieces too long to place hills with.
        val choices = listOfNotNull(filled.takeIf { typical <= 15 }, traced, filled.takeIf { typical <= 60 })

        var total = recording.totalDistance ?: 0.0
        if (total <= 0) total = max(sampled.last, traced.last)
        // The device's total can be the sum of the same incomplete samples.
        if (filled != null && filled.last > total * 1.03 && sampled.last < filled.last) total = filled.last

        // A curve far from the total is missing part of the run.
        val best = if (total > 0) choices.firstOrNull { abs(it.last / total - 1) <= 0.15 } else null
        isMeasured = best != null
        stretch = if (best != null) total / best.last else 1.0
        curve = best?.scaled(stretch) ?: Curve().apply {
            append(0.0, 0.0)
            append(clock.duration, total)
        }
    }

    /**
     * The device's samples, with the route used where they are missing for
     * over a minute. Null when the route can't tell a gap from standing still.
     */
    private fun filled(samples: List<Measured>, route: List<RoutePoint>, located: List<Span>, traced: Curve): Curve? {
        if (samples.isEmpty()) return null
        val gaps = Coverage(samples.map { it.span }, until = clock.duration).gaps(60.0, clock.duration)
        val seen = Coverage(located, until = clock.duration, joining = 60.0)
        val all = samples.toMutableList()
        for (gap in gaps) {
            if (staysPut(route, gap)) continue
            if (!seen.covers(gap.start, gap.end, share = 0.9)) return null
            for (start in steps(gap.start, gap.end, 10.0)) {
                val end = min(start + 10, gap.end)
                all += Measured(start, end, traced.value(end) - traced.value(start))
            }
        }
        return Curve.runningTotal(all, until = clock.duration)
    }

    /**
     * Whether the route is in one place, give or take GPS wobble, from the
     * start of a gap to its end. That is a rest, with nothing to fill in.
     */
    private fun staysPut(route: List<RoutePoint>, gap: Span): Boolean {
        fun nearest(time: Double) = route.minByOrNull { abs(clock.active(it.time) - time) }
            ?.takeIf { abs(clock.active(it.time) - time) <= 10 }

        val before = nearest(gap.start) ?: return false
        val after = nearest(gap.end) ?: return false
        val inside = route.filter { clock.active(it.time).let { time -> gap.start < time && time < gap.end } }
        if (inside.isEmpty() && gap.length > LONGEST_QUIET) return false

        fun stays(meters: Double, accuracies: Double) =
            (inside + after).all { before.distance(it) <= max(meters, accuracies * it.accuracy) }
        // Over a long rest GPS wanders further, but it ends up near where it began.
        return stays(20.0, 1.0) || (stays(50.0, 3.0) && before.distance(after) < 0.2 * gap.length)
    }

    /**
     * GPS wobbles even when standing still, so distance counts in steps of
     * 10 m or the accuracy, whichever is longer.
     */
    private fun traced(route: List<RoutePoint>): Curve {
        val curve = Curve()
        curve.append(0.0, 0.0)
        var counted = route.firstOrNull() ?: return curve
        var total = 0.0
        // Points since the last counted one, as a time and the distance from it.
        val pending = mutableListOf<Pair<Double, Double>>()
        curve.append(clock.active(counted.time), 0.0)

        // Adds a step. Within it, distance grows only when a point gets
        // further away than any before, so a rest inside a step stays flat.
        fun count(moved: Double, time: Double) {
            var furthest = 0.0
            for ((at, away) in pending) {
                furthest = min(max(furthest, away), moved)
                curve.append(at, total + furthest)
            }
            pending.clear()
            total += moved
            curve.append(time, total)
        }

        for (index in 1 until route.size) {
            val point = route[index]
            val previous = route[index - 1]
            if (clock.hasPause(previous.time, point.time)) {
                count(counted.distance(previous), clock.active(previous.time))
                counted = point
                curve.append(clock.active(point.time), total)
                continue
            }
            val moved = counted.distance(point)
            if (moved >= max(10.0, point.accuracy) || index == route.lastIndex) {
                count(moved, clock.active(point.time))
                counted = point
            } else {
                pending += clock.active(point.time) to moved
            }
        }
        curve.append(clock.duration, total)
        return curve
    }

    private companion object {
        const val LONGEST_QUIET = 300.0
    }
}

/** [start], then every [step] after it, without reaching [end]. */
internal fun steps(start: Double, end: Double, step: Double): Sequence<Double> =
    generateSequence(0) { it + 1 }.map { start + it * step }.takeWhile { it < end }
