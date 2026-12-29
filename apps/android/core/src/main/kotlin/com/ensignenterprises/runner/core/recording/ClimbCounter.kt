package com.ensignenterprises.runner.core.recording

import com.ensignenterprises.runner.core.analysis.Elevation

/**
 * Meters climbed so far, from a barometer in a pocket during a run. Wind and
 * steps move each reading by a meter or so, and counting those adds up to
 * hundreds of meters on flat ground.
 */
internal class ClimbCounter {
    private class Reading(val time: Double, val meters: Double)

    private val recent = ArrayDeque<Reading>()
    private var done = 0.0

    /** The top of the climb under way, or the lowest place since the last one. */
    private var turn: Double? = null
    private var foot: Double? = null

    val meters: Double
        get() {
            val foot = foot ?: return done
            val turn = turn ?: return done
            return done + turn - foot
        }

    fun add(meters: Double, time: Double) {
        recent += Reading(time, meters)
        recent.removeAll { it.time < time - WINDOW }
        follow(average(since = time - WINDOW))
    }

    /** Before a pause or the finish. What comes next stands alone. */
    fun stop() {
        // The average is some seconds behind.
        recent.lastOrNull()?.let { follow(average(since = it.time - 5)) }
        done = meters
        recent.clear()
        turn = null
        foot = null
    }

    private fun average(since: Double) = recent.filter { it.time >= since }.let { part -> part.sumOf { it.meters } / part.size }

    /**
     * As in [Elevation]: a climb begins and ends only after a change that is
     * bigger than the noise.
     */
    private fun follow(height: Double) {
        val turn = turn
        val foot = foot
        when {
            turn == null -> this.turn = height
            foot != null && height > turn -> this.turn = height
            foot != null -> if (turn - height >= Elevation.BAROMETER_NOISE) {
                done += turn - foot
                this.turn = height
                this.foot = null
            }
            height < turn -> this.turn = height
            height - turn >= Elevation.BAROMETER_NOISE -> {
                this.foot = turn
                this.turn = height
            }
        }
    }

    private companion object {
        /** Seconds of readings that are averaged. */
        const val WINDOW = 30.0
    }
}
