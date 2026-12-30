package com.ensignenterprises.runner.core.friends

import com.ensignenterprises.runner.core.analysis.BestEffort
import com.ensignenterprises.runner.core.analysis.Elevation
import com.ensignenterprises.runner.core.analysis.RunAnalysis
import com.ensignenterprises.runner.core.analysis.bestEfforts
import com.ensignenterprises.runner.core.analysis.Stretch
import com.ensignenterprises.runner.core.analysis.Tracks
import com.ensignenterprises.runner.core.map.Place
import com.ensignenterprises.runner.core.map.RouteTrack
import com.ensignenterprises.runner.core.map.pieces
import com.ensignenterprises.runner.core.map.simplified
import com.ensignenterprises.runner.core.recording.Activity
import com.ensignenterprises.runner.core.recording.RunRecording
import com.ensignenterprises.runner.core.sharing.PrivacyKey
import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable
import java.time.DateTimeException
import java.time.Instant
import java.time.LocalDate
import java.time.ZoneId
import java.util.Locale
import java.util.UUID
import kotlin.math.floor

/** What to show of a run or hike besides its time. The owner chooses. */
@Serializable
data class ShareChoice(
    /** The route of a run, or the trail of a hike. */
    val map: Boolean = false,
    /** Where they were at each moment. Needs the map. */
    val flyover: Boolean = false,
    val heartRate: Boolean = false,
) {
    fun withMap(isOn: Boolean) = copy(map = isOn, flyover = isOn && flyover)

    fun withFlyover(isOn: Boolean) = copy(map = map || isOn, flyover = isOn)
}

/** Shows who a text is from. `docs/shared-outings.md` has the format. */
data class Seal(
    /** P-256, uncompressed as in X9.63. */
    val key: Bytes,
    /** ECDSA with SHA-256, in DER. */
    val signature: Bytes,
)

/**
 * A run or hike that its owner sent to someone.
 *
 * With a map, every number is only about the part that the map shows. The length of
 * the rest would tell how far it is from the end of the line to someone's door.
 */
@Serializable
data class SharedOuting(
    val version: Int,
    /** The same each time an outing is sent, so a new copy takes the place of the old one. */
    val id: Id,
    val by: Person,
    val activity: ActivityName,
    /** Such as "2026-10-04", where it was. Never the time of day. */
    val day: String,
    /** Null when it isn't known, such as without GPS. */
    val meters: Amount? = null,
    /** Pauses left out. */
    val seconds: Amount,
    /** Without a hike's rests. */
    @SerialName("moving") val movingSeconds: Amount,
    val climb: Amount? = null,
    @SerialName("heart") val heartRate: Amount? = null,
    val bests: List<Best>,
    /** The trail of a hike, from the map and not from a recording. */
    val trail: Trail? = null,
    /** About how many seconds the whole trail took. Null when only a part of it was hiked. */
    val trailTime: Amount? = null,
    private val lines: List<Line>? = null,
    private val walks: List<Walk>? = null,
) {
    @Serializable
    data class Person(
        /** Comes from their public key. */
        val id: Id,
        val name: String,
    )

    /** The fastest over a distance that records are kept for. */
    @Serializable
    data class Best(
        val meters: Amount,
        val seconds: Amount,
        /** Other times depend on GPS, and are shown as estimates. */
        val isRace: Boolean,
    )

    /** One line on the map without a gap. */
    @Serializable
    data class Line(val line: String, val times: String? = null, val heights: String? = null)

    /** Where on a trail someone was. Both have as many numbers. */
    @Serializable
    data class Walk(val meters: String, val times: String)

    /**
     * Which one it is on this phone. An id alone isn't enough, because its sender
     * chose it: two people could send the same one.
     */
    data class Key(val person: UUID, val outing: UUID)

    val key get() = Key(by.id, id)
    val date: LocalDate? get() = date(day)

    /** The lines of a run, or none. Damaged ones are left out. */
    val route: List<List<Place>> by lazy {
        lines.orEmpty().mapNotNull { line ->
            val places = Polyline.places(line.line)
            val times = line.times?.let(Polyline::numbers)
            val heights = line.heights?.let(Polyline::numbers)
            places.takeIf {
                places.size in 2..20_000 && (times == null || times.size == places.size && isClock(times)) &&
                    (heights == null || heights.size == places.size && heights.all { it in -1000..10_000 })
            }
        }
    }

    /** What the map shows: the trail, or else the route. */
    val map: List<List<Place>> get() = trail?.let { listOf(it.places) } ?: route
    val hasMap get() = trail != null || lines != null
    val hasFlyover get() = walks?.isNotEmpty() == true || lines?.any { it.times != null } == true

    /** The same with less in it, for someone else. Its numbers never change. */
    fun showing(choice: ShareChoice, by: Person = this.by) = copy(
        by = by,
        heartRate = heartRate.takeIf { choice.heartRate },
        trail = trail.takeIf { choice.map },
        trailTime = trailTime.takeIf { choice.map },
        lines = lines.takeIf { choice.map }?.map { if (choice.flyover) it else it.copy(times = null) },
        walks = walks.takeIf { choice.flyover },
    )

    @Serializable
    private data class Envelope(
        val version: Int,
        /** The outing as text, because the seal is about its exact bytes. */
        val outing: String,
        val key: Bytes,
        val signature: Bytes,
    )

    /** The file to send, signed by its owner. */
    fun file(keys: SigningKey): String {
        val text = wire.encodeToString(this)
        val seal = keys.seal(text)
        return wire.encodeToString(Envelope(VERSION, text, seal.key, seal.signature))
    }

    private val isSound: Boolean
        get() {
            val tenDays = 864_000.0
            if (version != VERSION || seconds !in 1.0..tenDays || movingSeconds !in 0.0..tenDays || movingSeconds > seconds + 1) return false
            if (meters != null && meters !in 0.0..1_000_000.0 || climb != null && climb !in 0.0..100_000.0) return false
            if (heartRate != null && heartRate !in 20.0..260.0 || trailTime != null && trailTime !in 1.0..tenDays) return false
            if (date == null || bests.distinctBy { it.meters }.size != bests.size) return false
            // Nobody sprints faster than this, over any distance.
            if (bests.any { it.meters !in BestEffort.distances || it.seconds !in it.meters / 12.5..tenDays }) return false
            if (trail != null) {
                if (activity != Activity.HIKE || !trail.isSound || cleaned(trail.name, 200) != trail.name) return false
            } else if (trailTime != null || walks != null) {
                return false
            }
            // A hike never comes with a recording, whatever a file says.
            if (activity != Activity.RUN && lines != null || lines.orEmpty().size > MOST_LINES || walks.orEmpty().size > MOST_LINES) return false
            return route.size == lines.orEmpty().size && walks.orEmpty().all(::isWalk)
        }

    private fun isWalk(walk: Walk): Boolean {
        val meters = Polyline.numbers(walk.meters)
        val times = Polyline.numbers(walk.times)
        return meters.size in 2..20_000 && meters.size == times.size && isClock(times) &&
            meters.all { it >= 0 && it <= (trail?.distance ?: 0.0) * 1.5 + 100 }
    }

    private fun isClock(times: List<Long>) =
        times.first() >= 0 && times.last() <= 864_000 && times.zipWithNext().all { it.first <= it.second }

    companion object {
        private const val VERSION = 1

        /** Lines or walks. More make a file that nobody opens. */
        private const val MOST_LINES = 500

        /** Larger files are something else. */
        const val LARGEST = 1 shl 20

        /**
         * All there is to say about a run or hike. With a key it has a map and a flyover,
         * and only the numbers of what they show. A map is left out when there is none to
         * show: without a route, or for a hike, whose trail this app doesn't know yet.
         * Null when nothing can be said, such as without any time.
         */
        fun make(
            recording: RunRecording, run: RunAnalysis, by: Person, id: UUID, mapKey: PrivacyKey? = null, zone: ZoneId = ZoneId.systemDefault(),
        ): SharedOuting? {
            if (run.total.time < 1) return null
            val track = mapKey?.takeIf { run.activity == Activity.RUN && run.tracks.canPlaceDistance }?.let { RouteTrack.of(recording, run, it) }
            val shown = track?.lines?.filter { it.last().distance > it.first().distance }?.take(MOST_LINES)?.ifEmpty { null }
            val pieces = shown?.map { Tracks.Part(it.first().distance, it.last().distance, it.first().time, it.last().time) }
            // Only from the ground that shows. Smoothing would mix in what is next to it.
            val measured = pieces?.let { run.tracks.measure(recording, it) }
            val parts = measured?.map { it.stretch } ?: listOf(run.total)
            val elevations = measured?.map { it.elevation }
            val climbs = pieces?.zip(elevations.orEmpty()) { part, heights ->
                // Too short to say anything about.
                heights?.climb(0.0, part.length)?.gain ?: if (part.length < 2 * Elevation.STEP) 0.0 else null
            } ?: listOf(run.total.gain)
            fun sum(of: (Stretch) -> Double) = parts.fold(0.0) { sum, part -> sum + of(part) }
            val seconds = sum { it.time }
            if (seconds < 1) return null
            val meters = if (shown == null) run.knownDistance else sum { it.distance }
            val beats = parts.filter { it.averageHeartRate != null && it.time > 0 }
            val beating = beats.fold(0.0) { sum, part -> sum + part.time }
            return SharedOuting(
                version = VERSION, id = id, by = by, activity = run.activity, day = day(recording.startedAt, zone),
                meters = meters?.let(::rounded), seconds = rounded(seconds), movingSeconds = rounded(sum { it.movingTime }),
                climb = if (null in climbs) null else rounded(climbs.fold(0.0) { sum, climb -> sum + (climb ?: 0.0) }),
                heartRate = if (beating > 0) rounded(beats.fold(0.0) { sum, part -> sum + (part.averageHeartRate ?: 0.0) * part.time } / beating) else null,
                // A longer one would tell that there was more than what shows.
                bests = run.bestEfforts().filter { it.distance <= (meters ?: 0.0) }
                    .map { Best(it.distance, rounded(it.time * 10) / 10, isRace = false) },
                lines = shown?.let { lines(it, elevations.orEmpty()) },
            )
        }

        /** Fewer places, but at least one every 50 m, so a flyover keeps its pace. */
        private fun lines(shown: List<List<Place>>, elevations: List<Elevation?>): List<Line> {
            var before = 0.0
            return shown.zip(elevations) { line, elevation ->
                val kept = pieces(line, 50.0).map { simplified(it) }.flatMapIndexed { index, piece -> if (index == 0) piece else piece.drop(1) }
                val start = line.first().time
                Line(
                    line = Polyline.packed(kept),
                    times = Polyline.packedNumbers(kept.map { Polyline.nearest(before + it.time - start) }),
                    heights = elevation?.let { heights -> Polyline.packedNumbers(kept.map { Polyline.nearest(heights.altitude(it.distance - line.first().distance)) }) },
                ).also { before += line.last().time - start }
            }
        }

        /** Not Kotlin's own, which rounds a half to the even number. */
        private fun rounded(value: Double) = floor(value + 0.5)

        /** Such as "2026-10-04", where the phone is. */
        fun day(at: Instant, zone: ZoneId = ZoneId.systemDefault()): String = at.atZone(zone).run {
            String.format(Locale.ROOT, "%04d-%02d-%02d", year, monthValue, dayOfMonth)
        }

        /** Null when there is no such day. */
        fun date(day: String): LocalDate? = try {
            if (day.length == 10) LocalDate.parse(day).takeIf { it.year in 1900..2200 } else null
        } catch (_: DateTimeException) {
            null
        }

        /** Checks everything, because it can come from anyone. Null when it isn't a good file. */
        fun read(file: String): SharedOuting? {
            if (file.length > LARGEST || file.encodeToByteArray().size > LARGEST) return null
            val envelope = readWire<Envelope>(file)?.takeIf { it.version == VERSION } ?: return null
            val person = SigningKey.owner(envelope.outing, Seal(envelope.key, envelope.signature)) ?: return null
            val outing = readWire<SharedOuting>(envelope.outing)?.takeIf { it.by.id == person && it.isSound } ?: return null
            val name = cleaned(outing.by.name.replace('\n', ' ')) ?: return null
            return outing.copy(by = outing.by.copy(name = name))
        }
    }
}
