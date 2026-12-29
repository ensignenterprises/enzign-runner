package com.ensignenterprises.runner.core.analysis

import com.ensignenterprises.runner.core.recording.Measured
import com.ensignenterprises.runner.core.recording.Span
import com.ensignenterprises.runner.core.recording.totalLength
import kotlin.math.max
import kotlin.math.min

/** Turns time since the start into running time, which stops during pauses. */
internal class ActiveClock(elapsed: Double, pauses: List<Span>) {
    val pauses: List<Span> = buildList {
        for (pause in pauses.sortedBy { it.start }) {
            val start = min(max(pause.start, 0.0), elapsed)
            val end = min(max(pause.end, 0.0), elapsed)
            if (end <= start) continue
            val last = lastOrNull()
            if (last != null && start <= last.end) {
                this[lastIndex] = last.copy(end = max(last.end, end))
            } else {
                add(Span(start, end))
            }
        }
    }
    val duration = elapsed - this.pauses.totalLength()

    fun active(time: Double): Double {
        var paused = 0.0
        for (pause in pauses) if (pause.start < time) paused += min(time, pause.end) - pause.start
        return min(max(time - paused, 0.0), duration)
    }

    fun active(amounts: List<Measured>): List<Measured> =
        amounts.map { Measured(active(it.span.start), active(it.span.end), it.amount) }

    fun isPaused(time: Double) = pauses.any { it.start < time && time < it.end }

    /** Whether a pause falls anywhere between two times. */
    fun hasPause(from: Double, to: Double) = pauses.any { it.start < to && it.end > from }
}
