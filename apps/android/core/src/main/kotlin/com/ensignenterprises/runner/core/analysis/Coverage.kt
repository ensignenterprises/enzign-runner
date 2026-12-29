package com.ensignenterprises.runner.core.analysis

import com.ensignenterprises.runner.core.recording.Span
import kotlin.math.max
import kotlin.math.min

/**
 * The parts of a recording that a sensor covered, in running time. Joins spans
 * that are at most [joining] seconds apart.
 */
internal class Coverage(covered: List<Span>, until: Double, joining: Double = 0.0) {
    private val spans: List<Span> = buildList {
        for (span in covered.sortedBy { it.start }) {
            val start = max(0.0, span.start)
            val stop = min(until, span.end)
            if (stop < start) continue
            val last = lastOrNull()
            if (last != null && start - last.end <= joining) {
                this[lastIndex] = last.copy(end = max(last.end, stop))
            } else {
                add(Span(start, stop))
            }
        }
    }

    /** The covered pieces between two times. */
    fun pieces(from: Double, to: Double): List<Span> = spans.mapNotNull {
        val start = max(from, it.start)
        val end = min(to, it.end)
        if (end >= start) Span(start, end) else null
    }

    /**
     * Whether at least [share] of the time between two times is covered, not
     * counting the time in [ignoring].
     */
    fun covers(from: Double, to: Double, share: Double, ignoring: List<Span> = emptyList()): Boolean {
        val found = pieces(from, to)
        if (to <= from) return found.isNotEmpty()
        val needed = to - from - overlap(ignoring, from, to)
        // In the same order as the iPhone app, like `totalLength`.
        val covered = found.fold(0.0) { sum, it -> sum + it.end - it.start - overlap(ignoring, it.start, it.end) }
        return covered >= share * needed
    }

    /** The uncovered parts longer than [length] seconds, up to [until]. */
    fun gaps(length: Double, until: Double): List<Span> = buildList {
        var reached = 0.0
        for (span in spans + Span(until, until)) {
            if (span.start - reached > length) add(Span(reached, span.start))
            reached = max(reached, span.end)
        }
    }

    companion object {
        /** What is left of a span after taking others out of it. */
        fun cut(removed: List<Span>, from: Span): List<Span> = removed.fold(listOf(from)) { pieces, cut ->
            pieces.flatMap { piece ->
                if (cut.start >= piece.end || cut.end <= piece.start) {
                    listOf(piece)
                } else {
                    listOf(Span(piece.start, cut.start), Span(cut.end, piece.end)).filter { it.end > it.start }
                }
            }
        }

        fun overlap(spans: List<Span>, from: Double, to: Double): Double =
            spans.sumOf { max(0.0, min(to, it.end) - max(from, it.start)) }
    }
}
