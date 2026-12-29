package com.ensignenterprises.runner.core

import com.ensignenterprises.runner.core.analysis.RunAnalysis
import com.ensignenterprises.runner.core.analysis.Terrain.DOWNHILL
import com.ensignenterprises.runner.core.analysis.Terrain.FLAT
import com.ensignenterprises.runner.core.analysis.Terrain.UPHILL
import com.ensignenterprises.runner.core.recording.Activity
import com.ensignenterprises.runner.core.recording.HeartRateSample
import com.ensignenterprises.runner.core.recording.Measured
import com.ensignenterprises.runner.core.recording.RunRecording
import com.ensignenterprises.runner.core.recording.Span
import java.time.Instant
import kotlin.math.PI
import kotlin.math.exp
import kotlin.math.sin
import kotlin.math.sqrt
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertNotNull
import kotlin.test.assertNull
import kotlin.test.assertTrue

private fun assertClose(expected: Double, value: Double?, within: Double) =
    assertEquals(expected, assertNotNull(value), within)

/** Compares results with the truth, which `SampleRunTest` can't: both apps could be wrong. */
class RunAnalysisTest {
    /** 1 km flat, 800 m up at 5%, 600 m down at 4%, 700 m flat. */
    private val hilly = listOf(
        Leg(1000.0, 0.0, 3.2, 145.0, 11.0),
        Leg(800.0, 0.05, 2.5, 168.0, 14.0),
        Leg(600.0, -0.04, 3.8, 150.0, 9.0),
        Leg(700.0, 0.0, 3.1, 148.0, 11.0),
    )

    /** 4 km up at 12%, 4 km back down. */
    private val mountain = listOf(Leg(4000.0, 0.12, 0.9, 135.0, 8.0), Leg(4000.0, -0.12, 1.2, 110.0, 5.0))
    private val steady = SyntheticRun(Leg(5000.0, 0.0, 3.33)).recording()

    @Test
    fun `finds and measures each hill, also with noisy sensors`() {
        for (noise in listOf(0.0, 1.5)) {
            val run = RunAnalysis(SyntheticRun(hilly, altitudeNoise = noise, positionNoise = noise).recording())
            assertEquals(listOf(FLAT, UPHILL, DOWNHILL, FLAT), run.sections.map { it.terrain })
            for ((section, end) in run.sections.zip(listOf(1000.0, 1800.0, 2400.0, 3100.0))) assertClose(end, section.stretch.end, 60.0)
            assertClose(40.0, run.total.gain, 5.0)
            assertClose(24.0, run.total.loss, 5.0)
        }
        val up = RunAnalysis(SyntheticRun(hilly).recording()).sections[1].stretch
        assertClose(2.5, up.speed, 0.08)
        assertClose(168.0, up.averageHeartRate, 2.0)
        assertClose(800 / 2.5 / 60 * 14, up.energy, 3.0)
        assertClose(0.05, up.grade, 0.004)
        // Climbing at 2.5 m/s is as hard as running faster on flat ground.
        assertTrue(assertNotNull(up.flatSpeed) > 3)
    }

    @Test
    fun `parts add up to the run`() {
        val run = RunAnalysis(SyntheticRun(hilly).recording())
        for (parts in listOf(run.sections.map { it.stretch }, run.splits(1000.0).map { it.stretch })) {
            assertClose(run.total.distance, parts.sumOf { it.distance }, 0.01)
            assertClose(run.total.time, parts.sumOf { it.time }, 0.01)
            assertClose(assertNotNull(run.total.energy), parts.sumOf { it.energy ?: 0.0 }, 0.01)
        }
    }

    @Test
    fun `leaves pauses out`() {
        val paused = RunAnalysis(SyntheticRun(hilly, pauseAfterLeg = mapOf(0 to 300.0)).recording())
        assertClose(RunAnalysis(SyntheticRun(hilly).recording()).total.time, paused.total.time, 0.01)
    }

    @Test
    fun `a tiny remainder joins the last split`() {
        val splits = RunAnalysis(SyntheticRun(Leg(2004.0, 0.0, 3.0)).recording()).splits(1000.0)
        assertEquals(listOf(true, true), splits.map { it.isFull })
        assertEquals(listOf(true, true, true, false), RunAnalysis(SyntheticRun(hilly).recording()).splits(1000.0).map { it.isFull })
    }

    @Test
    fun `ignores GPS jumps and a bad first fix`() {
        for ((index, degrees) in listOf(500 to 0.02, 0 to 0.01)) {
            val route = steady.route.toMutableList()
            route[index] = route[index].copy(latitude = route[index].latitude + degrees)
            assertClose(5000.0, RunAnalysis(steady.copy(route = route, distance = emptyList(), totalDistance = null)).total.distance, 15.0)
        }
    }

    @Test
    fun `empty recordings do not crash`() {
        for (elapsed in listOf(0.0, 600.0)) {
            val run = RunAnalysis(RunRecording(Instant.EPOCH, elapsed), bodyMass = 70.0)
            assertTrue(run.points.isEmpty() && run.splits(1000.0).isEmpty())
            assertNull(run.energySource)
            assertTrue(RunAnalysis(steady).splits(Double.NaN).isEmpty())
            assertNull(run.knownDistance)
        }
    }

    // Missing readings must stay missing, never turn into made-up numbers.

    @Test
    fun `estimates calories only when they are missing`() {
        val recording = SyntheticRun(hilly).recording()
        assertEquals(RunAnalysis.EnergySource.RECORDED, RunAnalysis(recording, 70.0).energySource)
        val without = recording.copy(energy = emptyList())
        assertNull(RunAnalysis(without).total.energy)
        val estimate = RunAnalysis(without, 70.0)
        assertEquals(RunAnalysis.EnergySource.ESTIMATED, estimate.energySource)
        // Running takes roughly 1 kcal per kg per km.
        assertClose(70 * 3.1, estimate.total.energy, 45.0)
    }

    @Test
    fun `a few heart rate readings are not an average`() {
        val sparse = steady.copy(heartRate = listOf(HeartRateSample(5.0, 100.0), HeartRateSample(1490.0, 180.0)))
        val run = RunAnalysis(sparse)
        assertNull(run.total.averageHeartRate)
        assertNull(run.total.maxHeartRate)
        assertNull(run.points[250].heartRate)
    }

    /** Exactly half of the time is the limit, where the order of adding decides. */
    @Test
    fun `counts seconds like the iPhone app at the limit`() {
        fun average(run: RunRecording, vararg times: Double) =
            RunAnalysis(run.copy(heartRate = times.map { HeartRateSample(it, 150.0) })).total.averageHeartRate
        assertNull(average(RunRecording(Instant.EPOCH, 180.2), 0.1, 98.2))
        assertNull(average(RunRecording(Instant.EPOCH, 100.0, pauses = listOf(Span(0.0, 1.1), Span(24.1, 63.0))), 0.0))
    }

    @Test
    fun `only a total gives no splits`() {
        for (distance in listOf(emptyList(), listOf(Measured(0.0, steady.elapsed, 5000.0)))) {
            val run = RunAnalysis(steady.copy(route = emptyList(), distance = distance))
            assertEquals(5000.0, run.total.distance)
            assertTrue(run.splits(1000.0).isEmpty() && run.points.isEmpty() && run.sections.isEmpty())
        }
    }

    @Test
    fun `a hidden hill is not flat ground`() {
        val hill = SyntheticRun(Leg(500.0, 0.05, 3.0), Leg(500.0, -0.05, 3.0)).recording()
        assertNull(RunAnalysis(hill.copy(route = hill.route.filter { it.time !in 70.0..<232.0 })).total.gain)
        val gap = RunAnalysis(steady.copy(route = steady.route.filter { it.time !in 600.0..<700.0 }))
        assertNull(gap.points[216].altitude)
        assertNotNull(gap.points[100].altitude)
    }

    @Test
    fun `GPS noise adds little distance`() {
        for ((speed, noise) in listOf(3.0 to 1.0, 3.0 to 2.0, 1.0 to 1.0, 1.0 to 2.0)) {
            val recording = SyntheticRun(listOf(Leg(6000.0, 0.0, speed)), positionNoise = noise).recording()
            assertClose(6000.0, RunAnalysis(recording.copy(distance = emptyList(), totalDistance = null)).total.distance, 360.0)
        }
    }

    // Climbs

    @Test
    fun `wandering GPS height is not a climb`() {
        val hill = listOf(Leg(4000.0, 0.05, 3.0), Leg(4000.0, -0.05, 3.0))
        for ((legs, climb) in listOf(listOf(Leg(10_000.0, 0.0, 3.0)) to 0.0, hill to 200.0)) {
            val recording = SyntheticRun(legs).recording()
            for ((meters, accuracy) in listOf(2.0 to 5.0, 5.0 to 10.0, 10.0 to 20.0)) for (seed in 1L..3L) {
                val error = wander(meters, lasts = 60.0, recording.route.size, seed)
                val route = recording.route.mapIndexed { index, point ->
                    point.copy(altitude = point.altitude + error[index], altitudeAccuracy = accuracy)
                }
                assertClose(climb, RunAnalysis(recording.copy(route = route)).total.gain, 15.0)
            }
        }
    }

    /** An error that mostly stays the same for [lasts] seconds. [meters] is one standard deviation. */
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

    @Test
    fun `one wrong height or a lift during a pause is not a climb`() {
        val legs = listOf(Leg(2400.0, 0.0, 3.0), Leg(2400.0, 0.0, 3.0))
        val recording = SyntheticRun(legs, pauseAfterLeg = mapOf(0 to 300.0)).recording().copy(barometerAccuracy = 3.0)
        for (index in listOf(400, 799, 800, 801, 802)) for (error in listOf(-20.0, 1500.0)) {
            val route = recording.route.toMutableList()
            route[index] = route[index].copy(altitude = route[index].altitude + error)
            val run = RunAnalysis(recording.copy(route = route))
            assertClose(0.0, run.total.gain, 1.0)
            assertClose(100.0, run.highest, 1.0)
        }
        val resumed = recording.pauses[0].end
        val lifted = recording.route.map { if (it.time >= resumed) it.copy(altitude = it.altitude + 40) else it }
        val run = RunAnalysis(recording.copy(route = lifted))
        assertClose(0.0, run.total.gain, 1.0)
        // The chart still shows how high it really was.
        assertClose(140.0, run.highest, 1.0)
        assertClose(140.0, run.points.last().altitude, 1.0)
    }

    // Hikes

    @Test
    fun `resting does not slow a hike, but counts in a run`() {
        val walking = 4000 / 0.9 + 4000 / 1.2
        val hike = RunAnalysis(SyntheticRun(mountain, Activity.HIKE, restAfterLeg = mapOf(0 to 1800.0)).recording())
        assertClose(walking + 1800, hike.total.time, 1.0)
        assertClose(walking, hike.total.movingTime, 15.0)
        assertEquals(listOf(UPHILL, DOWNHILL), hike.sections.map { it.terrain })
        assertClose(0.9, hike.sections[0].stretch.speed, 0.02)
        assertClose(580.0, hike.highest, 5.0)
        val run = RunAnalysis(SyntheticRun(mountain, restAfterLeg = mapOf(0 to 1800.0)).recording()).total
        assertEquals(run.time, run.movingTime)
    }

    @Test
    fun `GPS that wanders during lunch adds no distance`() {
        val legs = listOf(Leg(5000.0, 0.0, 1.2), Leg(5000.0, 0.0, 1.2))
        val recording = SyntheticRun(legs, Activity.HIKE, restAfterLeg = mapOf(0 to 3600.0)).recording()
        val route = recording.route.map {
            val time = it.time - 5000 / 1.2
            if (time <= 0 || time >= 3600) it
            else it.copy(accuracy = 10.0, longitude = it.longitude + 28 * sin(time / 3600 * 6 * PI) / 96_300)
        }
        val total = RunAnalysis(recording.copy(route = route)).total
        assertClose(10_000.0, total.distance, 1.0)
        assertClose(3600.0, total.time - total.movingTime, 3.0)
    }

    @Test
    fun `ten minutes without readings is not a rest`() {
        val legs = listOf(Leg(2000.0, 0.0, 1.0), Leg(2000.0, 0.0, 1.0))
        val recording = SyntheticRun(legs, Activity.HIKE, restAfterLeg = mapOf(0 to 600.0)).recording()
        assertTrue(RunAnalysis(recording).total.movingTime < 4010)
        val total = RunAnalysis(recording.copy(route = recording.route.filter { it.time <= 2000 || it.time >= 2600 })).total
        assertEquals(total.time, total.movingTime)
    }

    /** Twelve hours with a reading every second. */
    @Test
    fun `handles a very long hike`() {
        val legs = List(12) { Leg(3600.0, if (it % 2 == 0) 0.08 else -0.08, 1.0) }
        val recording = SyntheticRun(legs, Activity.HIKE).recording()
        val start = System.nanoTime()
        assertEquals(12, RunAnalysis(recording).sections.size)
        val seconds = (System.nanoTime() - start) / 1e9
        assertTrue(seconds < 10, "took $seconds s")
    }
}
