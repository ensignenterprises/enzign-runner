package com.ensignenterprises.runner.core.analysis

import com.ensignenterprises.runner.core.recording.Span
import kotlin.math.max
import kotlin.math.min

/** Meters the height changed during all pauses so far, from a distance on. */
internal class Lift(val at: Double, val meters: Double)

/** Height and slope at even steps along a run. */
internal class Elevation private constructor(
    /**
     * Smoothed heights; index 0 is the start and the last one is the finish.
     * Changes in height during a pause are left out.
     */
    val heights: DoubleArray,
    val positions: DoubleArray,
    /** Rises and falls smaller than this may not be real. */
    val noise: Double,
    /** Stretches with no altitude readings, filled in with a straight line. */
    private val gaps: List<Span>,
    private val lifts: List<Lift>,
) {
    class Climb(val gain: Double, val loss: Double)

    /** Slope of each step between two positions. */
    val grades = DoubleArray(heights.size - 1) { index ->
        val from = max(0, index - 2)
        val to = min(heights.size - 1, index + 3)
        (heights[to] - heights[from]) / (positions[to] - positions[from])
    }
    private val gain = Curve()
    private val loss = Curve()

    init {
        addClimbs()
    }

    /**
     * The highest point. Leaves out the first and last 40 m, where there is too
     * little to smooth: one bad reading while GPS settles would be the highest.
     */
    val highest: Double?
        get() = (4 until heights.size - 4).maxOfOrNull { heights[it] + lift(positions[it]) }

    /** Meters above the sea. */
    fun altitude(distance: Double) = height(distance) + lift(distance)

    private fun lift(distance: Double) = lifts.lastOrNull { it.at < distance }?.meters ?: 0.0

    fun isMeasured(distance: Double) = gaps.none { it.start < distance && distance < it.end }

    /** Only for comparing two places on the run. See [altitude]. */
    fun height(distance: Double): Double {
        val index = min(max((distance / STEP).toInt(), 0), heights.size - 2)
        val width = positions[index + 1] - positions[index]
        val share = min(max((distance - positions[index]) / width, 0.0), 1.0)
        return heights[index] + (heights[index + 1] - heights[index]) * share
    }

    fun grade(distance: Double) = grades[min(max((distance / STEP).toInt(), 0), grades.size - 1)]

    /** Meters climbed and descended. The parts of a run add up to its total. */
    fun climb(from: Double, to: Double) = Climb(gain.value(to) - gain.value(from), loss.value(to) - loss.value(from))

    /** The flat distance that takes the same effort. */
    fun flatDistance(from: Double, to: Double, cost: MovingCost): Double {
        var total = 0.0
        for (index in grades.indices) {
            val overlap = min(to, positions[index + 1]) - max(from, positions[index])
            if (overlap > 0) total += overlap * cost.comparedToFlat(grades[index])
        }
        return total
    }

    /**
     * Where the run turned from climbing to descending or back. Changes
     * smaller than [noise] don't count.
     */
    private fun turns(): List<Int> {
        val turns = mutableListOf<Int>()
        var low = 0
        var high = 0
        var rising: Boolean? = null
        for (index in heights.indices) {
            val height = heights[index]
            if (rising != true && height < heights[low]) low = index
            if (rising != false && height > heights[high]) high = index
            if (rising != true && height - heights[low] >= noise) {
                turns += low
                rising = true
                high = index
            } else if (rising != false && heights[high] - height >= noise) {
                turns += high
                rising = false
                low = index
            }
        }
        if (rising != null) turns += if (rising) high else low
        return turns
    }

    /** Fills in the meters climbed and descended by each position. */
    private fun addClimbs() {
        val up = DoubleArray(heights.size)
        val down = DoubleArray(heights.size)
        for ((from, to) in turns().zipWithNext()) {
            var reached = heights[from]
            for (index in from + 1..to) {
                if (heights[to] > heights[from]) {
                    up[index] = max(0.0, heights[index] - reached)
                    reached = max(reached, heights[index])
                } else {
                    down[index] = max(0.0, reached - heights[index])
                    reached = min(reached, heights[index])
                }
            }
        }
        var climbed = 0.0
        var dropped = 0.0
        for (index in heights.indices) {
            climbed += up[index]
            dropped += down[index]
            gain.append(positions[index], climbed)
            loss.append(positions[index], dropped)
        }
    }

    companion object {
        const val STEP = 10.0

        /** A barometer feels small changes well, but wind moves it by a meter or so. */
        const val BAROMETER_NOISE = 2.0

        /**
         * How far GPS height wanders on flat ground, which goes on for minutes and
         * so can't be averaged out. [accuracy] is what the device says, in meters.
         */
        fun gpsNoise(accuracy: Double) = max(10.0, 3 * accuracy)

        /**
         * [heightAt] gives the recorded height at a distance from the start,
         * without the [lifts]. Null when the run is too short.
         */
        fun make(
            totalDistance: Double,
            noise: Double,
            gaps: List<Span>,
            lifts: List<Lift>,
            heightAt: (Double) -> Double,
        ): Elevation? {
            if (totalDistance < STEP * 2) return null
            val count = (totalDistance / STEP).toInt()
            // Stretch the last step to the finish instead of adding a tiny one.
            val positions = DoubleArray(count + 1) { if (it == count) totalDistance else it * STEP }
            // Two passes over about 50 m each remove sensor noise and keep hills.
            val raw = DoubleArray(count + 1) { heightAt(positions[it]) }
            return Elevation(average(average(raw, 2), 2), positions, noise, gaps, lifts)
        }

        /**
         * Averages each value with its neighbors. The reach shrinks near the ends,
         * so the first and last heights don't move.
         */
        private fun average(values: DoubleArray, reach: Int) = DoubleArray(values.size) { index ->
            val near = min(reach, min(index, values.size - 1 - index))
            var sum = 0.0
            for (neighbor in index - near..index + near) sum += values[neighbor]
            sum / (2 * near + 1)
        }
    }
}
