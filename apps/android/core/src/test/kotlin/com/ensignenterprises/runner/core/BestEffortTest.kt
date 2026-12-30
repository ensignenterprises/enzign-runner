package com.ensignenterprises.runner.core

import com.ensignenterprises.runner.core.analysis.RunAnalysis
import com.ensignenterprises.runner.core.analysis.bestEfforts
import com.ensignenterprises.runner.core.recording.Activity
import com.ensignenterprises.runner.core.recording.Measured
import com.ensignenterprises.runner.core.recording.RunRecording
import kotlin.math.abs
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertTrue

/** The same runs as in the iPhone app's BestEffortTests. */
class BestEffortTest {
    private fun efforts(recording: RunRecording, vararg distances: Double) = RunAnalysis(recording).bestEfforts(distances.toList())

    private fun efforts(run: SyntheticRun, vararg distances: Double) = efforts(run.recording(), *distances)

    private fun assertNear(expected: Double, found: Double, within: Double) = assertTrue(abs(found - expected) < within, "$found, not $expected")

    @Test
    fun `finds the fastest part`() {
        val run = SyntheticRun(Leg(1500.0, 0.0, 3.0), Leg(1000.0, 0.0, 4.0), Leg(1500.0, 0.0, 3.0))
        val best = efforts(run, 1000.0).single()
        assertNear(250.0, best.time, 1.0)
        assertNear(1500.0, best.start, 5.0)
        assertNear(4.0, best.speed, 0.02)
        assertNear(250 + 1000.0 / 3, efforts(run, 2000.0).single().time, 1.0)
    }

    @Test
    fun `standing before the start doesn't count, and stopping on the way does`() {
        val legs = listOf(Leg(1000.0, 0.0, 1000.0 / 300), Leg(1000.0, 0.0, 1000.0 / 240))
        for (run in listOf(SyntheticRun(legs, pauseAfterLeg = mapOf(0 to 120.0)), SyntheticRun(legs, restAfterLeg = mapOf(0 to 120.0)))) {
            assertNear(240.0, efforts(run, 1000.0).single().time, 1.5)
            assertNear(660.0, efforts(run, 2000.0).single().time, 1.0)
        }
        val after = SyntheticRun(listOf(Leg(4999.995, 0.0, 3.3)), restAfterLeg = mapOf(0 to 300.0))
        assertNear(5000 / 3.3, efforts(after, 5000.0).single().time, 1.0)
    }

    @Test
    fun `skips what can't be trusted`() {
        val steady = SyntheticRun(Leg(3000.0, 0.0, 3.0))
        assertEquals(1, efforts(steady, 1000.0).size)
        assertTrue(efforts(steady, 5000.0).isEmpty())
        assertTrue(efforts(steady.recording().copy(isIndoor = true), 1000.0).isEmpty())
        assertTrue(efforts(steady.recording().copy(totalDistance = 3240.0), 1000.0).isEmpty())
        assertTrue(efforts(SyntheticRun(Leg(3000.0, -0.03, 3.0)), 1000.0).isEmpty())
        val unknown = SyntheticRun(Leg(3000.0, -0.05, 4.0)).recording().let { run ->
            run.copy(route = run.route.map { if (it.time in 200.0..<500.0) it.copy(altitudeAccuracy = -1.0) else it })
        }
        assertTrue(efforts(unknown, 1000.0).isEmpty())
    }

    @Test
    fun `a drive home is no record`() {
        for (speed in listOf(8.0, 9.0, 11.5)) {
            val run = SyntheticRun(Leg(4000.0, 0.0, 3.0), Leg(2000.0, 0.0, speed))
            assertTrue(efforts(run, 5000.0).isEmpty())
            assertNear(3.0, efforts(run, 1000.0).single().speed, 0.2)
        }
        for (speed in listOf(4.5, 5.5, 11.0)) {
            val hike = SyntheticRun(listOf(Leg(4000.0, 0.0, 1.2), Leg(3000.0, 0.0, speed)), Activity.HIKE)
            assertTrue(efforts(hike, 5000.0).isEmpty())
            assertNear(1.2, efforts(hike, 1000.0).single().speed, 0.1)
        }
    }

    @Test
    fun `hikes have their own distances, and rests count`() {
        val legs = listOf(Leg(5200.0, 0.0, 1.3))
        assertEquals(
            listOf(400.0, 500.0, 1000.0, 1609.344, 2000.0, 3000.0, 5000.0),
            RunAnalysis(SyntheticRun(legs).recording()).bestEfforts().map { it.distance },
        )
        assertEquals(
            listOf(1000.0, 1609.344, 5000.0), RunAnalysis(SyntheticRun(legs, Activity.HIKE).recording()).bestEfforts().map { it.distance },
        )
        val hike = SyntheticRun(listOf(Leg(2500.0, 0.0, 1.25), Leg(2500.0, 0.0, 1.25)), Activity.HIKE, restAfterLeg = mapOf(0 to 600.0))
        assertNear(4600.0, efforts(hike, 5000.0).single().time, 2.0)
    }

    @Test
    fun `a jump in distance is no record`() {
        val legs = listOf(Leg(1500.0, 0.0, 3.0), Leg(1500.0, 0.0, 3.0))
        val steady = SyntheticRun(legs).recording()
        val jump = steady.copy(
            distance = steady.distance.mapIndexed { index, it -> if (index == 300) it.copy(amount = it.amount + 57) else it }, totalDistance = 3057.0,
        )
        val paused = SyntheticRun(legs, pauseAfterLeg = mapOf(0 to 60.0)).recording()
        val whilePaused = paused.copy(distance = paused.distance + Measured(520.0, 540.0, 60.0), totalDistance = 3060.0)
        for (recording in listOf(jump, whilePaused)) assertNear(400.0 / 3, efforts(recording, 400.0).single().time, 1.0)
    }

    @Test
    fun `wobbly GPS alone still has records`() {
        val run = SyntheticRun(listOf(Leg(3000.0, 0.0, 3.0)), positionNoise = 3.0, altitudeNoise = 2.0).recording()
        val found = efforts(run.copy(distance = emptyList(), totalDistance = null), 400.0, 1000.0)
        assertEquals(2, found.size)
        for (effort in found) assertNear(3.0, effort.speed, 0.25)
    }
}
