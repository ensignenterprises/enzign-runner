package com.ensignenterprises.runner.core.map

import com.ensignenterprises.runner.core.analysis.ActiveClock
import com.ensignenterprises.runner.core.analysis.RunAnalysis
import com.ensignenterprises.runner.core.recording.RoutePoint
import com.ensignenterprises.runner.core.recording.RunRecording
import com.ensignenterprises.runner.core.recording.cleanRoute
import kotlin.math.max

/**
 * Where a run went, tied to its distance and time, for drawing it on the
 * owner's own map. It holds real coordinates, start and finish included, so
 * never put it in anything shared.
 */
class RouteTrack private constructor(
    /**
     * Lines to draw, in order. A pause or a GPS gap starts a new one, because
     * nobody knows the way taken in between.
     */
    val lines: List<List<Place>>,
) {
    /** The part of the lines between two distances. */
    fun between(start: Double, end: Double): List<List<Place>> =
        lines.map { line -> line.filter { it.distance in start..end } }.filter { it.size > 1 }

    companion object {
        /** Null when there is no route to draw. */
        fun of(recording: RunRecording, run: RunAnalysis): RouteTrack? {
            val clock = ActiveClock(max(0.0, recording.elapsed), recording.pauses)
            val route = recording.cleanRoute(clock)
            val steps = route.zipWithNext { a, b -> a.distance(b) }.sorted()
            // Some recorders save a point only now and then, which isn't a gap.
            val longest = max(50.0, 5 * (steps.getOrNull(steps.size / 2) ?: 0.0))

            val lines = mutableListOf<MutableList<Place>>()
            var previous: RoutePoint? = null
            for (point in route) {
                val time = clock.active(point.time)
                val place = Place(point.latitude, point.longitude, run.tracks.distance.value(time), time)
                // Ran far but ended up close by, such as out and back through a tunnel.
                val ran = if (run.tracks.canPlaceDistance) place.distance - (lines.lastOrNull()?.last()?.distance ?: 0.0) else 0.0
                val continues = previous != null && max(previous.distance(point), ran) <= longest &&
                    !clock.hasPause(previous.time, point.time)
                if (continues) lines.last() += place else lines += mutableListOf(place)
                previous = point
            }
            return lines.filter { it.size > 1 }.ifEmpty { null }?.let(::RouteTrack)
        }
    }
}
