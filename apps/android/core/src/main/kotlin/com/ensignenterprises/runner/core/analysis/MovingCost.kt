package com.ensignenterprises.runner.core.analysis

import com.ensignenterprises.runner.core.recording.Activity
import kotlin.math.max
import kotlin.math.min

/**
 * The energy running or hiking takes at a given slope, from Minetti et al., "Energy cost
 * of walking and running at extreme uphill and downhill slopes" (2002).
 */
internal class MovingCost(private val activity: Activity) {
    /** Joules per kilogram per meter. The study covered slopes up to 45%. */
    fun joules(grade: Double): Double {
        val i = min(max(grade, -0.45), 0.45)
        return when (activity) {
            Activity.RUN -> ((((155.4 * i - 30.4) * i - 43.3) * i + 46.3) * i + 19.5) * i + 3.6
            Activity.HIKE -> ((((280.5 * i - 58.7) * i - 76.8) * i + 51.9) * i + 19.6) * i + 2.5
        }
    }

    fun comparedToFlat(grade: Double) = joules(grade) / joules(0.0)

    fun kilocalories(flatDistance: Double, bodyMass: Double) = flatDistance * joules(0.0) * bodyMass / 4184
}
