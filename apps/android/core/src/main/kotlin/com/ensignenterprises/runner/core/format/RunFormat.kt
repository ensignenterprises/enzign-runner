package com.ensignenterprises.runner.core.format

import java.util.Locale
import kotlin.math.floor
import kotlin.math.max
import kotlin.math.min

/** Turns measurements into short text in the runner's units. */
class RunFormat(val units: Units) {
    enum class Units(
        /** Meters in one mile or kilometer. */
        val length: Double,
        val symbol: String,
        val spoken: String,
    ) {
        MILES(1609.344, "mi", "miles"),
        KILOMETERS(1000.0, "km", "kilometers"),
    }

    fun distance(meters: Double) = "${distanceNumber(meters)} ${units.symbol}"

    fun spokenDistance(meters: Double) = "${distanceNumber(meters)} ${units.spoken}"

    /** Without the unit, for tables and big figures. */
    fun distanceNumber(meters: Double): String = String.format(Locale.ROOT, "%.2f", meters / units.length)

    /** A sum of many, such as "61.4 mi". */
    fun total(meters: Double): String {
        val amount = meters / units.length
        return "${if (amount < 99.95) String.format(Locale.ROOT, "%.1f", amount) else grouped(amount)} ${units.symbol}"
    }

    /**
     * The name of a record distance, such as "400 m", "5 km" or "26.2 mi". Races up to
     * 10 km have the same name everywhere.
     */
    fun recordDistance(meters: Double): String {
        if (meters < 1000) return "${whole(meters)} m"
        val named = if (meters == Units.MILES.length || units == Units.MILES && meters > 10_000) Units.MILES else Units.KILOMETERS
        return "${String.format(Locale.ROOT, "%.1f", meters / named.length).removeSuffix(".0")} ${named.symbol}"
    }

    /** Minutes per mile or kilometer. Null when standing still. */
    fun pace(metersPerSecond: Double) = paceNumber(metersPerSecond)?.let { "$it /${units.symbol}" }

    /** Without the unit, for tables. */
    fun paceNumber(metersPerSecond: Double): String? =
        // Slower than about two hours per mile isn't a pace, even on a steep hike.
        if (metersPerSecond > 0.2) duration(units.length / metersPerSecond) else null

    fun duration(seconds: Double): String {
        val whole = whole(max(0.0, seconds))
        val minutes = whole / 60 % 60
        val rest = padded(whole % 60)
        return if (whole >= 3600) "${whole / 3600}:${padded(minutes)}:$rest" else "$minutes:$rest"
    }

    /** Feet with miles, meters with kilometers. */
    fun height(meters: Double) = if (units == Units.MILES) "${grouped(meters / 0.3048)} ft" else "${grouped(meters)} m"

    fun heartRate(bpm: Double) = "${whole(bpm)} bpm"

    fun energy(kilocalories: Double) = "${grouped(kilocalories)} cal"

    /** Never fails on a number that is too large to be one. Halves round up. */
    private fun whole(value: Double): Long = if (value.isFinite()) floor(min(max(value, -1e15), 1e15) + 0.5).toLong() else 0

    private fun grouped(value: Double): String = String.format(Locale.ROOT, "%,d", whole(value))

    private fun padded(value: Long) = value.toString().padStart(2, '0')
}
