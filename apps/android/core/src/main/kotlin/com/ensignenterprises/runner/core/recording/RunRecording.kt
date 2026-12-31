package com.ensignenterprises.runner.core.recording

import kotlinx.serialization.Serializable
import java.time.Instant
import kotlin.math.PI
import kotlin.math.asin
import kotlin.math.cos
import kotlin.math.hypot
import kotlin.math.max
import kotlin.math.min
import kotlin.math.sin
import kotlin.math.sqrt

@Serializable
enum class Activity { RUN, HIKE }

/**
 * A run or hike as a device recorded it. Every time is in seconds from [startedAt],
 * pauses included.
 */
data class RunRecording(
    val startedAt: Instant,
    val elapsed: Double,
    val activity: Activity = Activity.RUN,
    /** On a treadmill, or anywhere else without GPS. */
    val isIndoor: Boolean = false,
    /** The total the device reported, in meters. */
    val totalDistance: Double? = null,
    val route: List<RoutePoint> = emptyList(),
    /**
     * Heights in [route] with this vertical accuracy or better come from a
     * barometer. Null when none are known to.
     */
    val barometerAccuracy: Double? = null,
    val distance: List<Measured> = emptyList(),
    /** Active energy, in kilocalories. */
    val energy: List<Measured> = emptyList(),
    val heartRate: List<HeartRateSample> = emptyList(),
    val pauses: List<Span> = emptyList(),
)

@Serializable
data class RoutePoint(
    val time: Double,
    val latitude: Double,
    val longitude: Double,
    val altitude: Double,
    /** Horizontal accuracy in meters. Negative means the position is invalid. */
    val accuracy: Double,
    /** Vertical accuracy in meters. Zero or less means the altitude is invalid. */
    val altitudeAccuracy: Double,
) {
    /** Good enough to measure distance with. */
    internal val isUsable get() = accuracy in 0.0..50.0
    internal val hasAltitude get() = altitudeAccuracy > 0 && altitudeAccuracy <= WORST_ALTITUDE

    /** Meters along the ground to another point. */
    internal fun distance(to: RoutePoint): Double {
        val lat1 = latitude * PI / 180
        val lat2 = to.latitude * PI / 180
        val north = sin((lat2 - lat1) / 2)
        val east = sin((to.longitude - longitude) * PI / 180 / 2)
        val a = north * north + cos(lat1) * cos(lat2) * east * east
        return 2 * EARTH_RADIUS * asin(min(1.0, sqrt(a)))
    }

    /** Meters to the closest part of a line between two points nearby. */
    internal fun distanceToLine(a: RoutePoint, b: RoutePoint): Double {
        val north = 111_195.0
        val east = north * cos(latitude * PI / 180)
        val ax = (a.longitude - longitude) * east
        val ay = (a.latitude - latitude) * north
        val dx = (b.longitude - longitude) * east - ax
        val dy = (b.latitude - latitude) * north - ay
        val length = dx * dx + dy * dy
        val share = if (length > 0) min(1.0, max(0.0, -(ax * dx + ay * dy) / length)) else 0.0
        return hypot(ax + share * dx, ay + share * dy)
    }

    companion object {
        /** Meters. Anything less accurate doesn't count as an altitude. */
        const val WORST_ALTITUDE = 30.0
        private const val EARTH_RADIUS = 6_371_008.8
    }
}

data class Span(val start: Double, val end: Double) {
    internal val length get() = end - start
}

/**
 * Adds in the same order as the iPhone app. Another order can differ in the last
 * digit, which is enough to land on the other side of a limit.
 */
internal fun List<Span>.totalLength(): Double = fold(0.0) { sum, span -> sum + span.end - span.start }

/** An amount that built up over a span, such as calories or meters. */
data class Measured(val span: Span, val amount: Double) {
    constructor(start: Double, end: Double, amount: Double) : this(Span(start, end), amount)
}

data class HeartRateSample(val time: Double, val bpm: Double)
