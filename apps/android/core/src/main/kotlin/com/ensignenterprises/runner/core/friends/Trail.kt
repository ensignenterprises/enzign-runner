package com.ensignenterprises.runner.core.friends

import com.ensignenterprises.runner.core.map.Place
import com.ensignenterprises.runner.core.map.meters
import com.ensignenterprises.runner.core.map.metersToLine
import com.ensignenterprises.runner.core.map.offset
import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable
import kotlin.math.abs
import kotlin.math.floor
import kotlin.math.hypot
import kotlin.math.max

/**
 * A trail from OpenStreetMap, as someone's hike comes with it. Its length and
 * climb come from a map, so show them as estimates.
 */
@Serializable
data class Trail(
    val id: String,
    val name: String,
    /** The park around it, or else the nearest town. */
    @SerialName("where") val area: String? = null,
    /** One way, from end to end. */
    @SerialName("meters") val distance: Amount,
    @SerialName("loop") val isLoop: Boolean,
    /** Null where the ground's height isn't known, like everything below. */
    @SerialName("up") val climb: Amount? = null,
    @SerialName("down") val descent: Amount? = null,
    val level: Int? = null,
    /** Meters above the sea, evenly spaced from end to end. */
    val heights: List<Amount> = emptyList(),
    val notes: String? = null,
    private val line: String,
    private val sides: List<String>? = null,
) {
    /** From end to end, starting at the lower one. Distances are along the line. */
    val places: List<Place> by lazy { Polyline.places(line) }

    /** Has a line on the map and numbers that a trail can have. Files can be made up. */
    internal val isSound: Boolean
        get() {
            val sides = sides.orEmpty()
            // Before anything is unpacked: two letters can be a whole place.
            if (line.length + sides.sumOf { it.length + 1 } > 1_000_000) return false
            val others = sides.map(Polyline::places)
            val drawn = places.lastOrNull()?.distance ?: 0.0
            val extra = others.sumOf { it.lastOrNull()?.distance ?: 0.0 }
            val heights = heights + listOfNotNull(climb, descent)
            // Drawn with fewer points than it was measured with, but not another
            // trail. That also keeps its map from covering half the world.
            return places.size > 1 && distance in 1.0..LONGEST && abs(drawn - distance) < 100 + distance / 4 &&
                extra <= max(FARTHEST_ASIDE, distance) &&
                // More than any trail has, and enough to keep a phone busy for minutes.
                others.size.toLong() * places.size <= 20_000_000 &&
                others.all { side -> side.firstOrNull()?.isNear(places, FARTHEST_ASIDE) ?: true } &&
                heights.size < 10_000 && heights.all { it in -1000.0..100_000.0 } && listOfNotNull(climb, descent).all { it >= 0 } &&
                id.isNotEmpty() && name.isNotEmpty()
        }

    companion object {
        /** Meters. No trail is longer, not even one across a continent. */
        private const val LONGEST = 6_000_000.0

        /** Meters. How far from its trail a side path may begin. */
        private const val FARTHEST_ASIDE = 100_000.0
    }
}

/** Google's text format for lines, with places about a meter apart at best. */
internal object Polyline {
    fun places(text: String): List<Place> {
        val places = mutableListOf<Place>()
        var latitude = 0L
        var longitude = 0L
        var isLongitude = false
        var bits = 0L
        var shift = 0
        for (byte in text.encodeToByteArray()) {
            val value = (byte.toInt() and 0xFF) - 63
            if (value < 0 || shift >= 40) return places
            bits = bits or ((value and 31).toLong() shl shift)
            shift += 5
            if (value >= 32) continue
            val change = if (bits and 1 == 1L) (bits shr 1).inv() else bits shr 1
            bits = 0
            shift = 0
            if (isLongitude) {
                longitude += change
                val place = Place(latitude / 1e5, longitude / 1e5, 0.0, 0.0)
                // Nothing that isn't on Earth.
                if (abs(place.latitude) > 90 || abs(place.longitude) > 180) return places
                places += places.lastOrNull()?.let { place.copy(distance = it.distance + it.meters(place)) } ?: place
            } else {
                latitude += change
            }
            isLongitude = !isLongitude
        }
        return places
    }

    fun packed(line: List<Place>): String = buildString {
        var latitude = 0L
        var longitude = 0L
        for (place in line) {
            val north = nearest(place.latitude * 1e5)
            val east = nearest(place.longitude * 1e5)
            add(north - latitude)
            add(east - longitude)
            latitude = north
            longitude = east
        }
    }

    fun packedNumbers(numbers: List<Long>): String = buildString {
        var last = 0L
        for (number in numbers) {
            add(number - last)
            last = number
        }
    }

    /** A half goes away from zero, as on the iPhone. */
    fun nearest(value: Double): Long = (if (value < 0) -floor(0.5 - value) else floor(value + 0.5)).toLong()

    private fun StringBuilder.add(change: Long) {
        var bits = if (change < 0) (change shl 1).inv() else change shl 1
        while (bits >= 32) {
            append(((32 or (bits and 31).toInt()) + 63).toChar())
            bits = bits shr 5
        }
        append((bits.toInt() + 63).toChar())
    }

    /** Whole numbers, each as the change from the one before. Empty when the text is damaged. */
    fun numbers(text: String): List<Long> {
        val numbers = mutableListOf<Long>()
        var last = 0L
        var bits = 0L
        var shift = 0
        for (byte in text.encodeToByteArray()) {
            val value = byte.toInt() - 63
            if (value !in 0..63 || shift >= 40) return emptyList()
            bits = bits or ((value and 31).toLong() shl shift)
            shift += 5
            if (value >= 32) continue
            last += if (bits and 1 == 1L) (bits shr 1).inv() else bits shr 1
            // Far more than any height or time, and too little to overflow.
            if (abs(last) >= 1L shl 40) return emptyList()
            numbers += last
            bits = 0
            shift = 0
        }
        return if (shift == 0) numbers else emptyList()
    }
}

/** Whether some part of a line is at most so many meters away. */
private fun Place.isNear(line: List<Place>, limit: Double): Boolean {
    for (index in line.indices) {
        val a = line[index]
        val here = a.offset(this)
        val away = hypot(here.first, here.second)
        if (away <= limit) return true
        val b = line.getOrNull(index + 1) ?: return false
        // Too far away to matter, which saves most of the work.
        if (away - (b.distance - a.distance) > limit) continue
        if (metersToLine(a, b) <= limit) return true
    }
    return false
}
