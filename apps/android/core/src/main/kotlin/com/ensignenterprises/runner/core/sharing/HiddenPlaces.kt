package com.ensignenterprises.runner.core.sharing

import com.ensignenterprises.runner.core.analysis.ActiveClock
import com.ensignenterprises.runner.core.analysis.Coverage
import com.ensignenterprises.runner.core.recording.Measured
import com.ensignenterprises.runner.core.recording.RoutePoint
import com.ensignenterprises.runner.core.recording.RunRecording
import com.ensignenterprises.runner.core.recording.Span
import com.ensignenterprises.runner.core.recording.cleanRoute
import kotlin.math.max
import kotlin.math.min

/**
 * The circles around the start and finish that nothing shared may enter. The same as
 * the iPhone app's `HiddenPlaces`, which says more about why it works.
 *
 * GPS can begin with an old position, lock on late, drift into place or drop out early,
 * so no single point can be trusted to be the start. Instead, every point from the first
 * steady minute of GPS gets a circle wide enough to reach back to the start from there.
 * If any of those points is right, everything within [DISTANCE] of the real start is
 * covered.
 */
internal class HiddenPlaces(private val recording: RunRecording, route: List<RoutePoint>, clock: ActiveClock, private val key: PrivacyKey) {
    private class Circle(val center: RoutePoint, val radius: Double)

    /** A point, and running time and paused time since the start. */
    private class Seen(val point: RoutePoint, val time: Double, val paused: Double)

    private val circles = mutableListOf<Circle>()

    /** GPS never held for a minute, so nobody can say where the start was. */
    private var isUnknown = false

    init {
        val length = clock.duration
        val samples = clock.active(recording.distance.filter { it.amount > 0 })
        val backward = samples.map { Measured(length - it.span.end, length - it.span.start, it.amount) }
        // Cleaning can keep a wrong point and drop a right one, so use both sets.
        for (points in listOf(recording.route.filter { it.isUsable }, route)) {
            val seen = points.map { point ->
                val time = clock.active(point.time)
                Seen(point, time, min(max(point.time, 0.0), recording.elapsed) - time)
            }
            hideStart(seen, samples, length)
            // The finish is the start of the run played backward.
            val paused = max(0.0, recording.elapsed) - length
            hideStart(seen.map { Seen(it.point, length - it.time, paused - it.paused) }, backward, length)
        }
    }

    operator fun contains(point: RoutePoint) = isUnknown || circles.any { it.center.distance(point) <= it.radius }

    fun touchesLine(a: RoutePoint, b: RoutePoint) = isUnknown || circles.any { it.center.distanceToLine(a, b) <= it.radius }

    private fun hideStart(points: List<Seen>, samples: List<Measured>, length: Double) {
        val steady = Coverage(points.map { Span(it.time, it.time) }, until = length, joining = 15.0).spans.firstOrNull { it.end - it.start >= 60 }
        if (steady == null) isUnknown = true
        val last = steady?.let { it.start + 60 } ?: points.minOfOrNull { it.time } ?: return
        // 25 m more because the drawn line skips points and can cut a corner.
        val margin = DISTANCE + PrivacyKey.MOST + 25
        for (seen in points) {
            if (seen.time > last) continue
            // People walk while paused, but a forgotten pause shouldn't hide everything.
            val walked = min(3 * seen.paused, 1000.0)
            insert(Circle(key.center(seen.point), margin + seen.point.accuracy + furthest(samples, seen.time) + walked))
        }
    }

    /** Keeps only circles that aren't inside another one. */
    private fun insert(new: Circle) {
        fun isInside(a: Circle, b: Circle) = a.center.distance(b.center) + a.radius <= b.radius
        if (circles.any { isInside(new, it) }) return
        circles.removeAll { isInside(it, new) }
        circles += new
    }

    /**
     * The most someone can have run since the start: a quarter more than was measured,
     * because steps can read low, and 8 m/s, faster than anyone runs a minute, wherever
     * nothing was measured.
     */
    private fun furthest(samples: List<Measured>, until: Double): Double {
        val before = samples.filter { it.span.start < until }
        val measured = Coverage(before.map { it.span }, until, joining = 1.0).pieces(0.0, until).fold(0.0) { sum, it -> sum + it.end - it.start }
        return 1.25 * before.fold(0.0) { sum, it -> sum + it.amount } + 8 * max(0.0, until - measured)
    }

    companion object {
        /** How far around the real start and finish is always hidden, in meters. */
        const val DISTANCE = 200.0
    }
}

/** The parts of a route that are safe to share, with real coordinates. */
internal fun RunRecording.visibleRoute(key: PrivacyKey): List<List<RoutePoint>> {
    val clock = ActiveClock(max(0.0, elapsed), pauses)
    val route = cleanRoute(clock)
    val hidden = HiddenPlaces(this, route, clock, key)
    // Also hides the middle of a run that passes home again.
    val visible = mutableListOf(mutableListOf<RoutePoint>())
    for (point in route) {
        val isHidden = point in hidden
        // A line across a GPS gap can cross a circle that no point is in.
        val crosses = visible.last().lastOrNull()?.let { it.distance(point) > 20 && hidden.touchesLine(it, point) } ?: false
        if ((isHidden || crosses) && visible.last().isNotEmpty()) visible += mutableListOf<RoutePoint>()
        if (!isHidden) visible.last() += point
    }
    return visible.filter { it.size >= 2 }
}
