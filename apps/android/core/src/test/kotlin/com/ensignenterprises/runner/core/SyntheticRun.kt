package com.ensignenterprises.runner.core

import com.ensignenterprises.runner.core.recording.Activity
import com.ensignenterprises.runner.core.recording.HeartRateSample
import com.ensignenterprises.runner.core.recording.Measured
import com.ensignenterprises.runner.core.recording.RoutePoint
import com.ensignenterprises.runner.core.recording.RunRecording
import com.ensignenterprises.runner.core.recording.Span
import java.time.Instant
import kotlin.math.PI
import kotlin.math.cos
import kotlin.math.min
import kotlin.math.sin

class Leg(
    val meters: Double,
    val grade: Double,
    val speed: Double,
    val bpm: Double = 150.0,
    /** Kilocalories per minute. */
    val burn: Double = 12.0,
)

/**
 * Builds a made-up run from legs with a known slope and speed, so tests can
 * compare results with the truth. It starts in the ocean, not near anyone.
 * The iPhone app's tests build the same runs, down to the "random" errors.
 */
class SyntheticRun(
    private val legs: List<Leg>,
    private val activity: Activity = Activity.RUN,
    /** Seconds standing still with the watch paused, after a leg. */
    private val pauseAfterLeg: Map<Int, Double> = emptyMap(),
    /** Seconds resting with the watch still running, after a leg. */
    private val restAfterLeg: Map<Int, Double> = emptyMap(),
    /** Meters of random error in each recorded altitude and position. */
    private val altitudeNoise: Double = 0.0,
    private val positionNoise: Double = 0.0,
    /** Degrees the direction changes each second. */
    private val turn: Double = 0.0,
) {
    constructor(vararg legs: Leg) : this(legs.toList())

    fun recording(): RunRecording {
        val random = SeededRandom(7)
        val route = mutableListOf<RoutePoint>()
        val distance = mutableListOf<Measured>()
        val energy = mutableListOf<Measured>()
        val heartRate = mutableListOf<HeartRateSample>()
        val pauses = mutableListOf<Span>()
        var time = 0.0
        var height = 100.0
        var north = 0.0
        var east = 0.0
        var heading = 0.0
        var total = 0.0

        fun record() {
            route += RoutePoint(
                time = time,
                latitude = 30 + (north + random.next(positionNoise)) / 111_195,
                longitude = -40 + (east + random.next(positionNoise)) / (111_195 * cos(30 * PI / 180)),
                altitude = height + random.next(altitudeNoise),
                accuracy = 5.0,
                altitudeAccuracy = 3.0,
            )
        }

        record()
        for ((index, leg) in legs.withIndex()) {
            var left = leg.meters
            while (left > 1e-6) {
                val moved = min(leg.speed, left)
                val seconds = moved / leg.speed
                north += moved * cos(heading)
                east += moved * sin(heading)
                heading += turn * seconds * PI / 180
                height += moved * leg.grade
                total += moved
                left -= moved
                distance += Measured(time, time + seconds, moved)
                energy += Measured(time, time + seconds, leg.burn * seconds / 60)
                heartRate += HeartRateSample(time + seconds / 2, leg.bpm)
                time += seconds
                record()
            }
            restAfterLeg[index]?.let { rest ->
                val end = time + rest
                while (time + 1 < end) {
                    time += 1
                    record()
                }
                time = end
                record()
            }
            pauseAfterLeg[index]?.let { rest ->
                pauses += Span(time, time + rest)
                time += rest
                record()
            }
        }
        return RunRecording(
            startedAt = Instant.ofEpochSecond(1_800_000_000), elapsed = time, activity = activity, totalDistance = total,
            route = route, distance = distance, energy = energy, heartRate = heartRate, pauses = pauses,
        )
    }
}

/** The same "random" numbers every time, and the same as in the iPhone app's tests. */
class SeededRandom(seed: Long) {
    private var state = seed

    fun next(within: Double): Double {
        state = state * 6_364_136_223_846_793_005 + 1_442_695_040_888_963_407
        return ((state ushr 33).toDouble() / (1L shl 31) * 2 - 1) * within
    }
}
