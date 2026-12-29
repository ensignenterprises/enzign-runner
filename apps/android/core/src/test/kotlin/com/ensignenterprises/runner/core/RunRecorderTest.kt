package com.ensignenterprises.runner.core

import com.ensignenterprises.runner.core.analysis.RunAnalysis
import com.ensignenterprises.runner.core.analysis.Terrain.FLAT
import com.ensignenterprises.runner.core.map.RouteTrack
import com.ensignenterprises.runner.core.recording.Activity
import com.ensignenterprises.runner.core.recording.RoutePoint
import com.ensignenterprises.runner.core.recording.RunRecorder
import com.ensignenterprises.runner.core.recording.RunRecorder.Event
import com.ensignenterprises.runner.core.recording.RunRecording
import java.time.Instant
import kotlin.math.abs
import kotlin.math.exp
import kotlin.math.sqrt
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertNotNull
import kotlin.test.assertNull
import kotlin.test.assertTrue

/**
 * The events a phone would send for a made-up run. Pauses in it are taps on
 * the pause button.
 */
fun RunRecording.events(barometer: Boolean = false): List<Event> {
    val events = route.mapTo(mutableListOf<Pair<Double, Event>>()) { it.time to Event.Location(it) }
    // Counts from zero, wherever the run started.
    if (barometer) route.mapTo(events) { it.time to Event.Height(it.altitude - route[0].altitude, 0, it.time) }
    for (pause in pauses) {
        events += pause.start to Event.Paused(pause.start)
        events += pause.end to Event.Resumed(pause.end)
    }
    return listOf(Event.Started(activity, startedAt.toEpochMilli())) + events.sortedBy { it.first }.map { it.second } +
        Event.Finished(elapsed)
}

val loopLegs = listOf(Leg(1500.0, 0.0, 3.0), Leg(800.0, 0.05, 2.5), Leg(1200.0, -0.03, 3.6))
val loop = SyntheticRun(loopLegs, turn = 0.1).recording()

private fun recorder(events: List<Event>) = assertNotNull(RunRecorder.of(events))

private fun assertClose(expected: Double, value: Double?, within: Double) = assertEquals(expected, assertNotNull(value), within)

class RunRecorderTest {
    private val epoch: Instant = Instant.EPOCH

    private fun point(time: Int, north: Double) =
        Event.Location(RoutePoint(time.toDouble(), 30 + north / 111_195, -40.0, 0.0, accuracy = 5.0, altitudeAccuracy = -1.0))

    @Test
    fun `measures a run`() {
        val recorder = recorder(loop.events(barometer = true))
        assertClose(3500.0, recorder.distance, 15.0)
        assertClose(40.0, recorder.climb, 2.5)
        assertClose(loop.elapsed, recorder.measuredTime, 0.01)
        assertEquals(RunRecorder.State.FINISHED, recorder.state)
    }

    @Test
    fun `the saved run matches the screen`() {
        val run = SyntheticRun(loopLegs, pauseAfterLeg = mapOf(0 to 120.0), positionNoise = 3.0, turn = 0.1).recording()
        val recorder = recorder(run.events(barometer = true))
        val analysis = RunAnalysis(recorder.recording())
        assertClose(recorder.distance, analysis.total.distance, 0.01)
        assertClose(recorder.measuredTime, analysis.total.time, 0.01)
        assertClose(3500.0, recorder.distance, 100.0)
        assertTrue(analysis.points.isNotEmpty() && analysis.sections.isNotEmpty())
        assertEquals(2, assertNotNull(RouteTrack.of(recorder.recording(), analysis)).lines.size)
    }

    @Test
    fun `a pause stops time and distance`() {
        val recorder = RunRecorder(Activity.RUN, epoch)
        for (second in 0..100) recorder.apply(point(second, second * 3.0))
        assertClose(3.0, recorder.speed(epoch.plusSeconds(100)), 0.1)
        recorder.apply(Event.Paused(100.0))
        val distance = recorder.distance
        assertClose(300.0, distance, 0.5)
        // Walks 400 m to a shop and back on.
        for (second in 101..400) recorder.apply(point(second, 300.0 + (second - 100)))
        assertEquals(distance, recorder.distance)
        assertEquals(100.0, recorder.time(epoch.plusSeconds(400)))
        assertNull(recorder.speed(epoch.plusSeconds(400)))
        recorder.apply(Event.Resumed(400.0))
        for (second in 401..500) recorder.apply(point(second, 600 + (second - 400) * 3.0))
        recorder.apply(Event.Finished(500.0))
        assertClose(597.0, recorder.distance, 1.0)
        assertEquals(200.0, recorder.time(epoch.plusSeconds(900)))
        assertEquals(2, recorder.trail().count { it.size > 1 })
        // Sharing needs to know about the walk to hide home.
        assertEquals(501, recorder.recording().route.size)
    }

    /** Steps are longer than 10 s apart for all of these. */
    @Test
    fun `a slow walk keeps its pace`() {
        for ((speed, accuracy) in listOf(1.0 to 15.0, 1.0 to 25.0, 0.7 to 20.0)) {
            val walk = SyntheticRun(listOf(Leg(700.0, 0.0, speed)), Activity.HIKE).recording().route.map { it.copy(accuracy = accuracy) }
            val recorder = RunRecorder(Activity.HIKE, epoch)
            fun now(seconds: Double) = recorder.speed(epoch.plusNanos((seconds * 1e9).toLong()))
            for (point in walk) {
                recorder.apply(Event.Location(point))
                if (point.time > 60) assertClose(speed, now(point.time), 0.1)
            }
            // Stops for a rest.
            for (second in 1..40) recorder.apply(Event.Location(walk.last().copy(time = walk.last().time + second)))
            assertNull(now(walk.last().time + 40))
        }
    }

    @Test
    fun `an old position after a pause adds nothing`() {
        val recorder = RunRecorder(Activity.RUN, epoch)
        for (second in 0..100) recorder.apply(point(second, second * 3.0))
        recorder.eventsToResume(epoch.plusSeconds(700)).forEach(recorder::apply)
        // The phone first hands out a position from the middle of the pause.
        recorder.apply(point(400, 1200.0))
        for (second in 701..800) recorder.apply(point(second, 2100 + (second - 700) * 3.0))
        recorder.apply(Event.Finished(800.0))
        assertClose(597.0, recorder.distance, 1.0)
    }

    @Test
    fun `a clock set back during a crash loses nothing`() {
        val recorder = recorder(loop.events().take(901))
        val distance = recorder.distance
        val stopped = recorder.lastTime
        // The clock says that the run is only 5 minutes old.
        val wrong = recorder.startedAt.plusSeconds(300)
        val correction = recorder.clockCorrection(wrong)
        assertClose(stopped, 300 + correction, 1e-6)
        recorder.eventsToResume(wrong.plusNanos((correction * 1e9).toLong())).forEach(recorder::apply)
        for (second in 1..100) {
            val point = RoutePoint(300 + second + correction, 31 + second * 3 / 111_195.0, -40.0, 0.0, 5.0, -1.0)
            recorder.apply(Event.Location(point))
        }
        assertClose(distance + 297, recorder.distance, 12.0)
        assertClose(stopped + 100, recorder.measuredTime, 0.01)
        assertEquals(0.0, recorder.clockCorrection(recorder.startedAt.plusSeconds(5000)))
    }

    @Test
    fun `standing still adds almost nothing`() {
        val legs = listOf(Leg(900.0, 0.0, 3.0), Leg(900.0, 0.0, 3.0))
        val recorder = recorder(SyntheticRun(legs, restAfterLeg = mapOf(0 to 600.0), positionNoise = 3.0).recording().events())
        assertClose(1800.0, recorder.distance, 60.0)
        assertNull(recorder.climb)
    }

    @Test
    fun `wild positions add nothing`() {
        val route = loop.route.toMutableList()
        route[400] = route[400].copy(latitude = route[400].latitude + 0.02)
        for (index in 700..702) route[index] = route[index].copy(longitude = route[index].longitude + 0.05)
        assertClose(3500.0, recorder(loop.copy(route = route).events()).distance, 15.0)

        val lost = loop.route.mapIndexed { index, point -> if (index < 3) point.copy(latitude = point.latitude + 0.1) else point }
        val recorder = recorder(loop.copy(route = lost).events())
        assertClose(3480.0, recorder.distance, 25.0)
        assertTrue(abs(recorder.trail().last { it.size > 1 }.first().latitude - 30) < 0.04)
    }

    @Test
    fun `ignores points that can't be used`() {
        val recorder = RunRecorder(Activity.HIKE, epoch)
        for ((time, accuracy) in listOf(-5.0 to 5.0, 1.0 to -1.0, 2.0 to 80.0)) {
            recorder.apply(Event.Location(RoutePoint(time, 30.0, -40.0, 0.0, accuracy, 3.0)))
        }
        assertTrue(recorder.recording().route.isEmpty() && recorder.trail().isEmpty())
        recorder.apply(Event.Finished(60.0))
        assertNull(RunAnalysis(recorder.recording()).knownDistance)
    }

    @Test
    fun `the barometer smooths the hills`() {
        val noisy = SyntheticRun(loopLegs, altitudeNoise = 12.0, turn = 0.1).recording()
        val events = noisy.route.map { Event.Location(it) } + loop.route.map { Event.Height(it.altitude - 340, 0, it.time) }
        val route = recorder(listOf(Event.Started(Activity.RUN, 0)) + events + Event.Finished(noisy.elapsed)).recording().route
        for (index in route.indices step 50) assertClose(loop.route[index].altitude, route[index].altitude, 3.0)
    }

    @Test
    fun `the trail only changes at its end`() {
        val events = loop.events()
        val recorder = recorder(events.take(500))
        val before = recorder.trail()
        assertTrue(before.size > 2)
        val copy = before.map { it.toList() }
        events.subList(500, 900).forEach(recorder::apply)
        assertEquals(copy, before)
        assertEquals(before.dropLast(1), recorder.trail().take(before.size - 1))
        recorder.trail().zipWithNext { piece, next -> assertEquals(piece.last(), next.first()) }.let { assertTrue(it.isNotEmpty()) }
    }

    // Climbs, live and saved, compared with courses whose climb is known.

    /** An error of [meters] (one standard deviation) that mostly stays the same for [lasts] seconds. */
    private fun wander(meters: Double, lasts: Double, count: Int, seed: Long): DoubleArray {
        val random = SeededRandom(seed * 7919 + 13)
        repeat(4) { random.next(1.0) }
        fun bell() = (0 until 12).sumOf { random.next(0.5) } * meters
        val keeps = exp(-1 / lasts)
        var error = bell()
        return DoubleArray(count) {
            error = error * keeps + bell() * sqrt(1 - keeps * keeps)
            error
        }
    }

    private fun record(legs: List<Leg>, meters: Double, lasts: Double, seed: Long): RunRecorder {
        val run = SyntheticRun(legs).recording()
        val gps = wander(5.0, 60.0, run.route.size, seed)
        val air = wander(meters, lasts, run.route.size, seed + 50)
        val events = run.route.flatMapIndexed { index, truth ->
            listOf(
                Event.Location(truth.copy(altitude = truth.altitude + gps[index], altitudeAccuracy = 8.0)),
                Event.Height(truth.altitude - 100 + air[index], 0, truth.time),
            )
        }
        return recorder(listOf(Event.Started(Activity.RUN, 0)) + events + Event.Finished(run.elapsed))
    }

    @Test
    fun `the barometer matches a known course`() {
        val flat = listOf(Leg(10_000.0, 0.0, 3.0))
        val rolling = List(20) { Leg(500.0, if (it % 2 == 0) 0.02 else -0.02, 3.0) }
        val mountain = listOf(Leg(4000.0, 0.05, 3.0), Leg(4000.0, -0.05, 3.0))
        for ((legs, climb) in listOf(flat to 0.0, rolling to 100.0, mountain to 200.0)) {
            for ((meters, lasts) in listOf(0.3 to 0.1, 0.7 to 10.0)) for (seed in 1L..3L) {
                val recorder = record(legs, meters, lasts, seed)
                assertClose(climb, recorder.climb, 15.0)
                assertClose(climb, RunAnalysis(recorder.recording()).total.gain, 15.0)
            }
        }
        // A storm on flat ground isn't a mountain.
        for (seed in 1L..3L) assertTrue(assertNotNull(record(flat, 1.0, 10.0, seed).climb) < 45)
    }

    @Test
    fun `a lift during a pause is not a climb`() {
        val level = SyntheticRun(Leg(6000.0, 0.0, 3.0)).recording()
        val events = level.route.flatMap { point ->
            val lift = if (point.time > 1000) 40.0 else 0.0
            val moved = point.copy(time = point.time + if (lift > 0) 600 else 0, altitude = point.altitude + lift)
            listOf(Event.Location(moved), Event.Height(lift, 0, moved.time))
        }
        val (before, after) = events.partition { (it as? Event.Location)?.point?.time?.let { time -> time <= 1000 } ?: ((it as Event.Height).time <= 1000) }
        val pause = listOf(Event.Paused(1000.0), Event.Resumed(1600.0))
        val recorder = recorder(listOf(Event.Started(Activity.RUN, 0)) + before + pause + after + Event.Finished(level.elapsed + 600))
        val run = RunAnalysis(recorder.recording())
        assertClose(0.0, recorder.climb, 1.0)
        assertClose(0.0, run.total.gain, 1.0)
        assertEquals(listOf(FLAT), run.sections.map { it.terrain })
        assertClose(140.0, run.highest, 1.0)
    }
}
