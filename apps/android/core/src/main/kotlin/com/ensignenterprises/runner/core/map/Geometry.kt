package com.ensignenterprises.runner.core.map

import kotlin.math.PI
import kotlin.math.cos
import kotlin.math.floor
import kotlin.math.hypot
import kotlin.math.max
import kotlin.math.min

internal const val METERS_PER_DEGREE = 111_195.0

/** Meters east and north, for places a few kilometers apart at most. */
internal fun Place.offset(to: Place): Pair<Double, Double> {
    // The short way around, also across the date line.
    val degrees = to.longitude - longitude
    val across = degrees - 360 * floor((degrees + 180) / 360)
    return across * cos((latitude + to.latitude) / 2 * PI / 180) * METERS_PER_DEGREE to (to.latitude - latitude) * METERS_PER_DEGREE
}

internal fun Place.meters(to: Place): Double = offset(to).let { hypot(it.first, it.second) }

/** Meters to the closest part of a line between two places. */
internal fun Place.metersToLine(a: Place, b: Place): Double {
    val along = a.offset(b)
    val here = a.offset(this)
    val length = along.first * along.first + along.second * along.second
    val share = if (length > 0) min(1.0, max(0.0, (along.first * here.first + along.second * here.second) / length)) else 0.0
    return hypot(here.first - share * along.first, here.second - share * along.second)
}

/** A line in pieces that meet, each about [meters] long. */
internal fun pieces(line: List<Place>, meters: Double): List<List<Place>> {
    if (line.size < 2) return emptyList()
    val pieces = mutableListOf(mutableListOf(line.first()))
    for (index in 1..line.lastIndex) {
        pieces.last() += line[index]
        val isFull = line[index].distance - pieces.last().first().distance >= meters
        if (isFull && index < line.lastIndex) pieces += mutableListOf(line[index])
    }
    return pieces
}

/** Fewer places: none is further than [tolerance] meters from the line that is left. */
internal fun simplified(line: List<Place>, tolerance: Double = 3.0): List<Place> {
    if (line.size < 3) return line
    val keeps = BooleanArray(line.size)
    keeps[0] = true
    keeps[line.lastIndex] = true
    val open = ArrayDeque(listOf(0 to line.lastIndex))
    while (open.isNotEmpty()) {
        val (from, to) = open.removeLast()
        var furthest = 0.0
        var at = from
        for (index in from + 1..<to) {
            val away = line[index].metersToLine(line[from], line[to])
            if (away > furthest) {
                furthest = away
                at = index
            }
        }
        if (furthest <= tolerance) continue
        keeps[at] = true
        open += from to at
        open += at to to
    }
    return line.filterIndexed { index, _ -> keeps[index] }
}
