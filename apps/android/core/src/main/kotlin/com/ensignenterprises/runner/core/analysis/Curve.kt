package com.ensignenterprises.runner.core.analysis

import com.ensignenterprises.runner.core.recording.Measured
import kotlin.math.max
import kotlin.math.min

/**
 * A line through points whose x never decreases. Outside its range it keeps
 * the first or last value.
 */
internal class Curve {
    private var xs = DoubleArray(16)
    private var ys = DoubleArray(16)
    var size = 0
        private set

    val last get() = if (size > 0) ys[size - 1] else 0.0

    fun x(index: Int) = xs[index]

    fun y(index: Int) = ys[index]

    /** Ignores a point that goes back in x. */
    fun append(x: Double, y: Double) {
        if (size > 0 && x < xs[size - 1]) return
        if (size == xs.size) {
            xs = xs.copyOf(size * 2)
            ys = ys.copyOf(size * 2)
        }
        xs[size] = x
        ys[size] = y
        size += 1
    }

    fun value(at: Double) = interpolate(at, xs, ys)

    /** The first x where a rising curve reaches [y]. */
    fun position(y: Double) = interpolate(y, ys, xs)

    /** The average height between two x values. */
    fun mean(from: Double, to: Double): Double {
        if (to <= from) return value(from)
        var area = 0.0
        var previousX = from
        var previousY = value(from)
        var index = firstIndex(xs, from)
        while (index < size && xs[index] < to) {
            area += (xs[index] - previousX) * (ys[index] + previousY) / 2
            previousX = xs[index]
            previousY = ys[index]
            index += 1
        }
        area += (to - previousX) * (value(to) + previousY) / 2
        return area / (to - from)
    }

    /** The highest value recorded between two x values. */
    fun highest(from: Double, to: Double): Double? {
        var highest: Double? = null
        var index = firstIndex(xs, from)
        while (index < size && xs[index] <= to) {
            highest = max(highest ?: ys[index], ys[index])
            index += 1
        }
        return highest
    }

    fun scaled(factor: Double) = Curve().also { copy ->
        for (index in 0 until size) copy.append(xs[index], ys[index] * factor)
    }

    private fun firstIndex(values: DoubleArray, target: Double): Int {
        var low = 0
        var high = size
        while (low < high) {
            val middle = (low + high) / 2
            if (values[middle] < target) low = middle + 1 else high = middle
        }
        return low
    }

    private fun interpolate(target: Double, from: DoubleArray, to: DoubleArray): Double {
        if (size == 0) return 0.0
        val index = firstIndex(from, target)
        if (index == 0) return to[0]
        if (index == size) return to[size - 1]
        val width = from[index] - from[index - 1]
        if (width <= 0) return to[index]
        return to[index - 1] + (to[index] - to[index - 1]) * (target - from[index - 1]) / width
    }

    companion object {
        /** A running total of amounts, each spread evenly over its span. */
        fun runningTotal(amounts: List<Measured>, until: Double): Curve {
            class Change(val at: Double, val rate: Double)

            val changes = mutableListOf<Change>()
            for (item in amounts) {
                if (item.amount <= 0 || item.span.start >= until) continue
                val stop = min(max(item.span.end, 0.0), until)
                // An instant reading counts over the second before it.
                val start = max(0.0, min(max(item.span.start, 0.0), stop - 1))
                if (stop <= start) continue
                val rate = item.amount / (stop - start)
                changes += Change(start, rate)
                changes += Change(stop, -rate)
            }
            changes.sortBy { it.at }

            val curve = Curve()
            curve.append(0.0, 0.0)
            var rate = 0.0
            var total = 0.0
            var time = 0.0
            for (change in changes) {
                if (change.at > time) {
                    total += max(0.0, rate) * (change.at - time)
                    time = change.at
                    curve.append(time, total)
                }
                rate += change.rate
            }
            curve.append(until, total)
            return curve
        }
    }
}
