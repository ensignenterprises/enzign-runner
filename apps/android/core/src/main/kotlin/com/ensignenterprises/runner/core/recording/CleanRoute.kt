package com.ensignenterprises.runner.core.recording

import com.ensignenterprises.runner.core.analysis.ActiveClock

/** The route without paused points, inaccurate points and GPS jumps. */
internal fun RunRecording.cleanRoute(clock: ActiveClock): List<RoutePoint> =
    route
        .filter { it.isUsable && it.time >= 0 && it.time <= elapsed && !clock.isPaused(it.time) }
        .sortedBy { it.time }
        // Someone may really move far during a pause, so each part stands alone.
        .partsBetweenPauses(clock)
        .flatMap(::withoutJumps)

/** Points in time order, split wherever the runner paused. */
internal fun List<RoutePoint>.partsBetweenPauses(clock: ActiveClock): List<List<RoutePoint>> =
    groupBy { point -> clock.pauses.count { it.end <= point.time } }.toSortedMap().values.toList()

/**
 * Sorts points into chains a person could have moved along and keeps the
 * longest. Any point can be the wrong one, including the first.
 */
private fun withoutJumps(points: List<RoutePoint>): List<RoutePoint> {
    val chains = mutableListOf<MutableList<RoutePoint>>()
    for (point in points) {
        val best = chains.filter { chain ->
            val seconds = point.time - chain.last().time
            // Nobody runs faster than 12 m/s.
            seconds > 0 && chain.last().distance(point) <= 12 * seconds
        }.maxByOrNull { it.size }
        if (best != null) {
            best += point
            continue
        }
        if (chains.size == 8) chains.removeAt(chains.indices.minBy { chains[it].size })
        chains += mutableListOf(point)
    }
    return chains.maxByOrNull { it.size }.orEmpty()
}
