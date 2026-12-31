package com.ensignenterprises.runner.core

import com.ensignenterprises.runner.core.analysis.RunAnalysis
import com.ensignenterprises.runner.core.analysis.Tracks
import com.ensignenterprises.runner.core.friends.SharedOuting
import com.ensignenterprises.runner.core.friends.SigningKey
import com.ensignenterprises.runner.core.map.Place
import com.ensignenterprises.runner.core.map.metersToLine
import com.ensignenterprises.runner.core.recording.Activity
import com.ensignenterprises.runner.core.recording.Measured
import com.ensignenterprises.runner.core.recording.RoutePoint
import com.ensignenterprises.runner.core.recording.RunRecording
import com.ensignenterprises.runner.core.recording.Span
import com.ensignenterprises.runner.core.sharing.PrivacyKey
import com.ensignenterprises.runner.core.sharing.visibleRoute
import java.time.Instant
import java.time.ZoneOffset
import java.util.UUID
import kotlin.math.PI
import kotlin.math.ceil
import kotlin.math.cos
import kotlin.math.hypot
import kotlin.math.max
import kotlin.math.sin
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertNotNull
import kotlin.test.assertTrue

/** Meters north and east of home. */
private typealias Spot = Pair<Double, Double>

private fun point(time: Double, at: Spot, accuracy: Double = 5.0) = RoutePoint(
    time, 30 + at.first / 111_195, -40 + at.second / (111_195 * cos(30 * PI / 180)), altitude = 0.0, accuracy = accuracy, altitudeAccuracy = 3.0,
)

/** Tries to make shared routes show where someone lives. The iPhone app's tests try the same. */
class HiddenPlacesTest {
    private val home = point(0.0, 0.0 to 0.0)

    private class Leg(val to: Spot, val speed: Double, val isPaused: Boolean = false)

    /**
     * Runs away from home, comes back past it at a random distance and keeps going, while
     * GPS, pauses and measured distance go wrong in random ways. Also gives the finish.
     */
    private fun trial(seed: Long): Pair<RunRecording, RoutePoint> {
        val random = SeededRandom(seed * 7919 + 13)
        fun pick(low: Double, high: Double) = (low + high) / 2 + random.next((high - low) / 2)
        fun chance(share: Double) = pick(0.0, 1.0) < share
        fun near(place: Spot, meters: Double): Spot = pick(0.0, 2 * PI).let { place.first + meters * cos(it) to place.second + meters * sin(it) }

        val speed = pick(1.0, 4.5)
        val side = pick(-300.0, 300.0)
        val legs = mutableListOf<Leg>()
        if (chance(0.4)) {
            // Pauses soon after starting and walks somewhere else.
            val first = pick(5.0, 90.0) * speed to 0.0
            legs += Leg(first, speed)
            legs += Leg(near(first, pick(1.0, 900.0)), pick(0.8, 2.8), isPaused = true)
        }
        legs += Leg(pick(900.0, 2500.0) to 0.0, speed)
        legs += Leg(300.0 to side, speed)
        val end = -pick(1500.0, 4000.0) to side
        legs += Leg(end, speed)
        if (chance(0.3)) legs += Leg(near(end, pick(1.0, 900.0)), pick(0.8, 2.8), isPaused = true)

        // The true position every second.
        val truth = mutableListOf((0.0 to 0.0) to false)
        val pauses = mutableListOf<Span>()
        var here = 0.0 to 0.0
        for (leg in legs) {
            val north = leg.to.first - here.first
            val east = leg.to.second - here.second
            val seconds = max(1.0, ceil(hypot(north, east) / leg.speed)).toInt()
            if (leg.isPaused) pauses += (truth.size - 1.0).let { Span(it, it + seconds) }
            for (second in 1..seconds) (second.toDouble() / seconds).let { truth += (here.first + north * it to here.second + east * it) to leg.isPaused }
            here = leg.to
        }
        val elapsed = truth.size - 1.0

        val lock = if (chance(0.5)) pick(0.0, 200.0) else 0.0
        val dropout = if (chance(0.5)) pick(0.0, 200.0) else 0.0
        val settle = if (chance(0.4)) pick(5.0, 45.0) else 0.0
        val settleFrom = near(0.0 to 0.0, pick(0.0, 300.0))
        // Or the first point is right and the next ones wander off.
        val wander = if (settle == 0.0 && chance(0.3)) near(0.0 to 0.0, pick(0.0, 0.9)) else 0.0 to 0.0
        val gapStart = pick(0.2, 0.7) * elapsed
        val gap = gapStart..<gapStart + if (chance(0.4)) pick(30.0, 600.0) else 0.0
        val accuracy = pick(4.0, 45.0)
        val bias = near(0.0 to 0.0, accuracy * pick(0.0, 1.0))
        val keepsBadPoints = chance(0.5)
        val route = mutableListOf<RoutePoint>()
        for ((index, actual) in truth.withIndex()) {
            val time = index.toDouble()
            val isLost = time < lock || time > elapsed - dropout
            if (actual.second || isLost && !keepsBadPoints || time in gap) continue
            val left = if (settle > 0 && time >= lock) max(0.0, 1 - (time - lock) / settle) else 0.0
            val lost = if (time >= lock && time < lock + 90) time - lock else 0.0
            val north = actual.first.first + bias.first + settleFrom.first * left + wander.first * lost
            val east = actual.first.second + bias.second + settleFrom.second * left + wander.second * lost
            route += point(time, north to east, if (isLost) 65.0 else accuracy)
        }
        // A few old or wild positions that claim to be good.
        repeat(pick(0.0, 4.0).toInt()) {
            val time = if (chance(0.5)) pick(-30.0, max(lock, 5.0)) else pick(elapsed - max(dropout, 5.0), elapsed + 10)
            route += point(time, pick(-1500.0, 1500.0) to pick(-1500.0, 1500.0), pick(5.0, 50.0))
        }
        val distance = mutableListOf<Measured>()
        if (chance(0.7)) {
            // Steps can read low or high.
            val error = pick(0.82, 1.1)
            for (index in pick(0.0, 20.0).toInt() + 1..truth.lastIndex) {
                if (truth[index].second) continue
                val (a, b) = truth[index - 1].first to truth[index].first
                distance += Measured(index - 1.0, index.toDouble(), error * hypot(b.first - a.first, b.second - a.second))
            }
        }
        val run = RunRecording(Instant.ofEpochSecond(1_800_000_000), elapsed, route = route.sortedBy { it.time }, distance = distance, pauses = pauses)
        return run to point(elapsed, here)
    }

    private fun closest(run: RunRecording, key: PrivacyKey, vararg to: RoutePoint) = run.visibleRoute(key)
        .flatMap { line -> line.zipWithNext { a, b -> to.minOf { it.distanceToLine(a, b) } } }.minOrNull()

    @Test
    fun `nothing within 200 meters is ever drawn`() {
        var drawn = 0
        for (seed in 0L..<400L) {
            val (run, finish) = trial(seed)
            val key = PrivacyKey(seed * 0x9E3779B9)
            val closest = closest(run, key, home, finish) ?: continue
            drawn += 1
            assertTrue(closest >= 200, "$seed came within $closest m")
            // And neither does the file, whose line has fewer places.
            val by = SharedOuting.Person(UUID(0, 0), "Theo")
            val lines = SharedOuting.make(run, RunAnalysis(run), by, UUID(0, 0), key, ZoneOffset.UTC)?.route.orEmpty()
            for (spot in listOf(home, finish)) {
                val place = Place(spot.latitude, spot.longitude, 0.0, 0.0)
                val near = lines.flatMap { line -> line.zipWithNext { a, b -> place.metersToLine(a, b) } }.minOrNull() ?: continue
                assertTrue(near >= 195, "$seed sends a line $near m away")
            }
        }
        // Hiding everything would pass too, so most routes must still show.
        assertTrue(drawn > 250, "only $drawn routes were drawn")
    }

    /** Two runs along one street. One of them takes a detour first, close to the door, where nothing shows. */
    @Test
    fun `nothing tells how far the door is`() {
        fun file(corners: List<Spot>): SharedOuting {
            val route = mutableListOf<RoutePoint>()
            val distance = mutableListOf<Measured>()
            var time = 0.0
            for ((a, b) in corners.zipWithNext()) {
                val meters = hypot(b.first - a.first, b.second - a.second)
                val seconds = Math.round(meters / 3).toInt()
                for (second in 0..<seconds) {
                    val share = second.toDouble() / seconds
                    route += point(time, a.first + (b.first - a.first) * share to a.second + (b.second - a.second) * share)
                    distance += Measured(time, time + 1, meters / seconds)
                    time += 1
                }
            }
            val run = RunRecording(Instant.ofEpochSecond(1_800_000_000), time, route = route, distance = distance)
            return assertNotNull(SharedOuting.make(run, RunAnalysis(run), SharedOuting.Person(UUID(0, 0), "Theo"), UUID(0, 0), PrivacyKey(7), ZoneOffset.UTC))
        }
        val street = listOf(3000.0 to 0.0, 3000.0 to 1500.0)
        val straight = file(listOf(-60.0 to 0.0) + street)
        val winding = file(listOf(-60.0 to 0.0, 150.0 to 0.0, 150.0 to 60.0, 171.0 to 60.0, 171.0 to -60.0, 192.0 to -60.0, 192.0 to 0.0) + street)
        assertTrue(straight.hasMap && straight.hasFlyover)
        assertEquals(straight, winding)
        assertTrue(assertNotNull(straight.meters) < 4100)
    }

    /** The ground next to the line is hidden, too. */
    @Test
    fun `hidden heights and heartbeats change nothing`() {
        val key = PrivacyKey(7)
        val whole = SyntheticRun(Leg(6000.0, 0.0, 3.0)).recording()
        val shown = whole.visibleRoute(key).flatten()
        val from = shown.first().time
        val to = shown.last().time
        // The strap has nothing to say for a while, right where the line begins.
        val flat = whole.copy(heartRate = whole.heartRate.filter { it.time !in from..from + 20 })
        fun sent(run: RunRecording) =
            assertNotNull(SharedOuting.make(run, RunAnalysis(run), SharedOuting.Person(UUID(0, 0), "Theo"), UUID(0, 0), key, ZoneOffset.UTC))
        val hill = flat.copy(
            route = flat.route.map { if (it.time < from || it.time > to) it.copy(altitude = it.altitude + 25) else it },
            heartRate = flat.heartRate.map { if (it.time < from || it.time > to) it.copy(bpm = 3000.0) else it },
        )
        assertTrue(sent(flat).hasMap)
        assertEquals(150.0, sent(flat).heartRate)
        assertEquals(sent(flat), sent(hill))
        // The phone counted more meters than GPS, and only where nothing shows. Best times may be from there.
        val more = hill.copy(totalDistance = 6120.0)
        assertEquals(sent(flat).copy(bests = emptyList()), sent(more).copy(bests = emptyList()))
        // A hill that shows still counts.
        val middle = (from + to) / 2
        val real = flat.copy(route = flat.route.map { it.copy(altitude = it.altitude + 0.05 * 3 * (it.time - middle + 200).coerceIn(0.0, 200.0)) })
        assertEquals(30.0, assertNotNull(sent(real).climb), 3.0)
    }

    /** Half of a rest is hidden, and the other half is too short to be one. */
    @Test
    fun `a rest counts only as far as it shows`() {
        val hike = SyntheticRun(listOf(Leg(900.0, 0.0, 1.5), Leg(900.0, 0.0, 1.5)), Activity.HIKE, restAfterLeg = mapOf(0 to 80.0)).recording()
        val tracks = RunAnalysis(hike).tracks
        fun moving(from: Double) = tracks.measure(hike, listOf(Tracks.Part(tracks.distance.value(from), 1800.0, from, 1280.0))).single().stretch.let { it.time - it.movingTime }
        assertEquals(80.0, moving(300.0), 3.0)
        assertEquals(0.0, moving(640.0))
    }

    /** A red light at every corner. */
    @Test
    fun `a run in many pieces still opens`() {
        val flat = SyntheticRun(Leg(9000.0, 0.0, 3.0)).recording()
        val run = flat.copy(pauses = (3..<2998 step 4).map { Span(it + 0.2, it + 0.8) })
        val key = SigningKey()
        val sent = assertNotNull(SharedOuting.make(run, RunAnalysis(run), SharedOuting.Person(key.person, "Theo"), UUID(0, 0), PrivacyKey(7)))
        assertEquals(500, sent.route.size)
        assertEquals(sent, SharedOuting.read(sent.file(key)))
    }

    /** Someone waits at home, pauses, and starts again far away. The distance is the same all along, but the wait is hidden. */
    @Test
    fun `a stop where nothing shows stays out`() {
        val route = mutableListOf<RoutePoint>()
        val distance = mutableListOf<Measured>()
        var time = 0.0
        fun add(north: Double, meters: Double) {
            route += point(time, north to 0.0)
            distance += Measured(time, time + 1, meters)
            time += 1
        }
        for (second in 0..<30) add(second * 3.0, 3.0)
        repeat(300) { add(90.0, 0.0) }
        val pause = Span(time, time + 600)
        time = pause.end
        for (second in 0..<1500) add(3000 + second * 3.0, 3.0)
        val run = RunRecording(Instant.ofEpochSecond(1_800_000_000), time, route = route, distance = distance, pauses = listOf(pause))
        val sent = assertNotNull(SharedOuting.make(run, RunAnalysis(run), SharedOuting.Person(UUID(0, 0), "Theo"), UUID(0, 0), PrivacyKey(7)))
        assertTrue(sent.hasMap)
        // The last reading at home is at the same running time as the first one away.
        fun moved(up: Double) = run.copy(route = run.route.map { if (it.time <= pause.start) it.copy(altitude = up) else it } + point(pause.start, 90.0 to 0.0).copy(altitude = up) + point(pause.end, 3000.0 to 0.0))
        fun heights(run: RunRecording) = SharedOuting.make(run, RunAnalysis(run), SharedOuting.Person(UUID(0, 0), "Theo"), UUID(0, 0), PrivacyKey(7))
        assertEquals(heights(moved(0.0)), heights(moved(400.0)))
        // At 3 m/s all along.
        assertEquals(assertNotNull(sent.meters) / 3, sent.seconds, 2.0)
    }

    @Test
    fun `the key moves a circle, always the same way`() {
        val key = PrivacyKey()
        val moved = key.center(home)
        assertTrue(home.distance(moved) in 49.0..151.0)
        assertEquals(moved, assertNotNull(PrivacyKey.of(key.saved)).center(home))
        assertEquals(null, PrivacyKey.of(ByteArray(3)))
    }
}
