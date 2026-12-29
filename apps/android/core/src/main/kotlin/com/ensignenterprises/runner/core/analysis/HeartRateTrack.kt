package com.ensignenterprises.runner.core.analysis

import com.ensignenterprises.runner.core.recording.HeartRateSample
import com.ensignenterprises.runner.core.recording.Span
import com.ensignenterprises.runner.core.recording.totalLength
import kotlin.math.max

/**
 * Heart rate over running time. A reading speaks for the 30 seconds around it,
 * and longer gaps stay empty. [samples] are in running time, oldest first.
 */
internal class HeartRateTrack(samples: List<HeartRateSample>, duration: Double) {
    class Stats(val average: Double, val highest: Double)

    private val curve = Curve()
    private val coverage = Coverage(samples.map { Span(it.time - REACH, it.time + REACH) }, until = duration)

    init {
        var previous: HeartRateSample? = null
        for (sample in samples) {
            if (previous != null && sample.time - previous.time > REACH * 2) {
                curve.append(previous.time + REACH, previous.bpm)
                curve.append(sample.time - REACH, sample.bpm)
            }
            curve.append(sample.time, sample.bpm)
            previous = sample
        }
    }

    /** Null when less than half of the time was measured. */
    fun stats(from: Double, to: Double): Stats? {
        if (!coverage.covers(from, to, share = 0.5)) return null
        val pieces = coverage.pieces(from, to)
        val highest = pieces.maxOfOrNull { piece ->
            val ends = max(curve.value(piece.start), curve.value(piece.end))
            max(ends, curve.highest(piece.start, piece.end) ?: ends)
        } ?: 0.0
        val time = pieces.totalLength()
        if (time <= 0) return Stats(highest, highest)
        return Stats(pieces.sumOf { curve.mean(it.start, it.end) * it.length } / time, highest)
    }

    private companion object {
        const val REACH = 30.0
    }
}
