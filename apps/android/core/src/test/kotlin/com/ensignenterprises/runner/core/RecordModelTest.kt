package com.ensignenterprises.runner.core

import com.ensignenterprises.runner.core.recording.Activity
import com.ensignenterprises.runner.core.recording.Fix
import com.ensignenterprises.runner.core.recording.LocationAccess
import com.ensignenterprises.runner.core.recording.RecordModel
import com.ensignenterprises.runner.core.recording.RecordState.Phase
import com.ensignenterprises.runner.core.recording.RecordState.Problem
import com.ensignenterprises.runner.core.recording.RecordingShelf
import com.ensignenterprises.runner.core.recording.RunSensors
import kotlinx.coroutines.CoroutineStart
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.cancelChildren
import kotlinx.coroutines.launch
import kotlinx.coroutines.test.StandardTestDispatcher
import kotlinx.coroutines.test.TestScope
import kotlinx.coroutines.test.advanceTimeBy
import kotlinx.coroutines.test.runCurrent
import kotlinx.coroutines.test.runTest
import org.junit.jupiter.api.io.TempDir
import java.io.File
import java.time.Instant
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertNotNull
import kotlin.test.assertNull
import kotlin.test.assertTrue

@OptIn(ExperimentalCoroutinesApi::class)
class RecordModelTest {
    @TempDir
    lateinit var folder: File
    private val shelf by lazy { RecordingShelf(File(folder, "runs")) }

    private inner class Phone(private val scope: TestScope, private val clockStart: Instant = Instant.ofEpochSecond(1_800_000_000)) : RunSensors {
        override var access = LocationAccess.ALLOWED
        override val now: Instant get() = clockStart.plusMillis(scope.testScheduler.currentTime)
        override var onFix: (Fix) -> Unit = {}
        override var onHeight: (Double) -> Unit = {}
        override var onNotKept: () -> Unit = {}
        var isOn = false
        var runsLocked = false
        var allowsRunning = true
        var north = 0.0

        override fun start() {
            if (access.hasPermission) isOn = true
        }

        override fun keepRunning(): Boolean {
            runsLocked = allowsRunning
            return allowsRunning
        }

        override fun stop() {
            isOn = false
            runsLocked = false
        }

        fun fix(accuracy: Double = 5.0) = if (!isOn) Unit else onFix(Fix(now, 30 + north / 111_195, -40.0, 100.0, accuracy, 4.0))

        fun pass(milliseconds: Long) = scope.advanceTimeBy(milliseconds)

        /** Runs at 3 m/s, up a 5% hill. */
        fun run(seconds: Int, moves: Boolean = true) = repeat(seconds) {
            scope.advanceTimeBy(1000)
            if (moves) north += 3
            fix()
            onHeight(north * 0.05)
        }

        val model = RecordModel(this, shelf, scope.backgroundScope, StandardTestDispatcher(scope.testScheduler))
        val state get() = model.state.value

        fun begin() {
            model.open(Activity.RUN)
            fix()
            model.start()
            scope.advanceTimeBy(3001)
        }
    }

    private fun phone(test: Phone.() -> Unit) = runTest { Phone(this).test() }

    @Test
    fun `records, pauses and saves a run`() = phone {
        model.open(Activity.RUN)
        assertTrue(isOn)
        assertFalse(state.canStart)
        fix(accuracy = 80.0)
        assertFalse(state.canStart)
        fix()
        assertTrue(state.canStart)
        model.choose(Activity.HIKE)
        model.start()
        assertTrue(runsLocked)
        begin()
        assertEquals(Phase.LIVE, state.phase)
        run(200)
        assertEquals(600.0, state.distance, 15.0)
        assertEquals(200.0, state.time, 2.0)
        assertEquals(3.0, assertNotNull(state.speed), 0.1)
        assertEquals(30.0, assertNotNull(state.climb), 4.0)
        assertNull(state.problem)
        model.pause()
        run(60, moves = false)
        assertTrue(state.isPaused)
        assertEquals(200.0, state.time, 2.0)
        model.resume()
        run(100)
        model.finish()
        assertEquals(Phase.CLOSED, state.phase)
        assertFalse(isOn || runsLocked)
        val run = shelf.finished().single()
        assertEquals(model.finished.value.toString(), run.id)
        model.openedFinished()
        assertNull(model.finished.value)
        assertEquals(Activity.HIKE, run.activity)
        assertEquals(900.0, run.distance, 20.0)
        assertEquals(300.0, run.time, 3.0)
    }

    @Test
    fun `closing during the countdown records nothing`() = phone {
        model.open(Activity.RUN)
        fix()
        model.start()
        model.close()
        run(10)
        assertEquals(Phase.CLOSED, state.phase)
        assertFalse(isOn)
        assertNull(shelf.interrupted())
    }

    @Test
    fun `time goes on and says so when GPS is lost`() = runTest {
        val phone = Phone(this)
        phone.begin()
        phone.run(20)
        advanceTimeBy(30_000)
        assertEquals(50.0, phone.state.time, 2.0)
        assertEquals(Problem.GPS, phone.state.problem)
        assertNull(phone.state.speed)
        phone.access = LocationAccess.OFF
        phone.model.accessChanged()
        assertEquals(Problem.LOCATION, phone.state.problem)
        phone.access = LocationAccess.ALLOWED
        phone.run(1)
        assertNull(phone.state.problem)
    }

    @Test
    fun `says when Android stops it from running locked`() = phone {
        allowsRunning = false
        begin()
        run(5)
        assertEquals(Problem.BACKGROUND, state.problem)
        // Opening the app again is a new chance.
        allowsRunning = true
        model.accessChanged()
        run(1)
        assertTrue(runsLocked)
        assertNull(state.problem)
        // Android can also end it later.
        onNotKept()
        assertEquals(Problem.BACKGROUND, state.problem)
    }

    @Test
    fun `an interrupted run waits for the permission`() = runTest {
        val before = Phone(this)
        before.begin()
        before.run(60)
        backgroundScope.coroutineContext.cancelChildren()
        val after = Phone(this)
        after.access = LocationAccess.APPROXIMATE
        after.model.wake()
        after.model.resumeInterrupted()
        assertEquals(Phase.INTERRUPTED, after.state.phase)
        assertFalse(after.isOn)
        // Off for the whole phone is fine: positions come once it is on.
        after.access = LocationAccess.OFF
        after.model.resumeInterrupted()
        assertEquals(Phase.LIVE, after.state.phase)
        assertEquals(Problem.LOCATION, after.state.problem)
        after.access = LocationAccess.ALLOWED
        after.run(30)
        assertNull(after.state.problem)
        assertEquals(90.0, after.state.time, 3.0)
    }

    @Test
    fun `goes on after the app was closed`() = runTest {
        val before = Phone(this)
        before.begin()
        before.run(100)
        backgroundScope.coroutineContext.cancelChildren()
        advanceTimeBy(60_000)

        // The clock was set back in the meantime.
        val after = Phone(this, Instant.ofEpochSecond(1_800_000_000 - 100))
        after.north = before.north
        after.model.wake()
        assertEquals(Phase.INTERRUPTED, after.state.phase)
        assertEquals(100.0, after.state.time, 2.0)
        assertEquals(300.0, after.state.distance, 15.0)
        after.model.resumeInterrupted()
        assertTrue(after.isOn && after.runsLocked)
        after.run(50)
        assertEquals(150.0, after.state.time, 3.0)
        after.model.finish()
        assertEquals(450.0, shelf.finished().single().distance, 25.0)
    }

    @Test
    fun `starting waits until the app has looked for a cut-off run`() = runTest {
        val before = Phone(this)
        val first = launch(start = CoroutineStart.UNDISPATCHED) { before.model.wake() }
        // It is reading the files now.
        before.model.open(Activity.RUN)
        assertEquals(Phase.CLOSED, before.state.phase)
        first.join()
        assertEquals(Phase.READY, before.state.phase)
        before.fix()
        before.model.start()
        advanceTimeBy(3001)
        before.run(60)
        backgroundScope.coroutineContext.cancelChildren()

        val after = Phone(this)
        val second = launch(start = CoroutineStart.UNDISPATCHED) { after.model.wake() }
        after.model.open(Activity.RUN)
        second.join()
        assertEquals(Phase.INTERRUPTED, after.state.phase)
        assertEquals(180.0, after.state.distance, 15.0)
    }

    @Test
    fun `an interrupted run can be saved or thrown away`() = runTest {
        repeat(2) { round ->
            val before = Phone(this)
            before.begin()
            before.run(60)
            backgroundScope.coroutineContext.cancelChildren()
            val after = Phone(this)
            after.model.wake()
            runCurrent()
            if (round == 0) after.model.finishInterrupted() else after.model.discard()
            assertEquals(Phase.CLOSED, after.state.phase)
            assertEquals(1, shelf.finished().size)
            assertNull(shelf.interrupted())
        }
    }

    @Test
    fun `without room it doesn't start`() = phone {
        File(folder, "runs").writeText("not a folder")
        begin()
        assertEquals(Phase.READY, state.phase)
        assertEquals(Problem.STORAGE, state.problem)
        assertNull(state.countdown)
        assertTrue(isOn)
        assertFalse(runsLocked)
    }

    /** Everything after an unsaved first line would be lost in a crash. */
    @Test
    fun `without room for its first line it doesn't start either`() = phone {
        shelf.isDiskFull = true
        begin()
        assertEquals(Phase.READY, state.phase)
        assertEquals(Problem.STORAGE, state.problem)
        assertFalse(runsLocked)
        assertTrue(File(folder, "runs").listFiles().orEmpty().isEmpty())
        // Someone takes the phone out of a pocket and must still see why.
        model.accessChanged()
        assertEquals(Problem.STORAGE, state.problem)
        // Someone deletes a video and tries again.
        shelf.isDiskFull = false
        model.start()
        pass(3001)
        run(5)
        assertEquals(Phase.LIVE, state.phase)
        assertNull(state.problem)
    }
}
