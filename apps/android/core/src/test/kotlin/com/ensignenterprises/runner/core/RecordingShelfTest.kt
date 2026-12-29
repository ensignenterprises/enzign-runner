package com.ensignenterprises.runner.core

import com.ensignenterprises.runner.core.recording.Activity
import com.ensignenterprises.runner.core.recording.RecordingShelf
import com.ensignenterprises.runner.core.recording.RunRecorder
import com.ensignenterprises.runner.core.recording.RunRecorder.Event
import com.ensignenterprises.runner.core.recording.Span
import org.junit.jupiter.api.io.TempDir
import java.io.File
import java.io.IOException
import java.io.RandomAccessFile
import java.util.UUID
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFailsWith
import kotlin.test.assertFalse
import kotlin.test.assertNotNull
import kotlin.test.assertNull
import kotlin.test.assertTrue

class RecordingShelfTest {
    @TempDir
    lateinit var folder: File
    private val shelf by lazy { RecordingShelf(File(folder, "runs")) }

    private fun file(id: UUID) = File(folder, "runs/$id.jsonl")

    private fun add(events: List<Event>) = UUID.randomUUID().also { id -> shelf.journal(id).use { events.forEach(it::add) } }

    private fun saved(id: UUID) = assertNotNull(shelf.item(id)).recorder

    @Test
    fun `reads back the same run`() {
        val events = loop.events(barometer = true)
        val live = assertNotNull(RunRecorder.of(events))
        val saved = saved(add(events))
        assertEquals(live.recording(), saved.recording())
        assertEquals(live.trail(), saved.trail())
        assertEquals(live.climb, saved.climb)
    }

    /** Stops at any event, or in the middle of writing one, and goes on later. */
    @Test
    fun `goes on after a crash`() {
        val events = loop.events()
        val id = add(events.take(400))
        RandomAccessFile(file(id), "rw").use { it.setLength(it.length() - 20) }

        val stopped = saved(id)
        assertEquals(RunRecorder.State.RECORDING, stopped.state)
        assertEquals(397.0, stopped.lastTime)
        assertEquals(id, shelf.interrupted()?.id)
        assertTrue(shelf.finished().isEmpty())
        shelf.journal(id).use { again ->
            stopped.eventsToResume(loop.startedAt.plusSeconds(700)).forEach(again::add)
            events.filter { it is Event.Location && it.point.time > 700 }.forEach(again::add)
            again.add(Event.Finished(loop.elapsed))
        }
        val whole = saved(id)
        assertEquals(listOf(Span(397.0, 700.0)), whole.recording().pauses)
        assertEquals(loop.elapsed - 303, whole.measuredTime, 0.01)
        // The 303 s in between were never measured.
        assertEquals(3500 - (303 * 3 - (700 - 500) * 0.5), whole.distance, 25.0)
    }

    @Test
    fun `the list shows finished runs, newest first`() {
        assertTrue(shelf.finished().isEmpty())
        val old = add(loop.events())
        val new = add(loop.copy(startedAt = loop.startedAt.plusSeconds(86_400)).events())
        val cut = add(loop.events().dropLast(1))
        File(folder, "runs/notes.txt").writeText("hello")
        file(UUID.randomUUID()).writeText("hello\n")
        val runs = shelf.finished()
        assertEquals(listOf(new, old).map { it.toString() }, runs.map { it.id })
        // Now from the summaries.
        assertEquals(runs, shelf.finished())
        assertEquals(saved(old).distance, runs[1].distance)
        assertEquals(saved(old).measuredTime, runs[1].time)
        assertEquals(cut, shelf.interrupted()?.id)

        shelf.remove(old)
        shelf.remove(cut)
        assertEquals(1, shelf.finished().size)
        assertNull(shelf.interrupted())
        assertFailsWith<IOException> { shelf.remove(old) }
    }

    @Test
    fun `a broken summary is made again`() {
        val id = add(loop.events())
        val runs = shelf.finished()
        File(folder, "runs/$id.json").writeText("{\"id\":")
        assertEquals(runs, shelf.finished())
    }

    @Test
    fun `a full disk loses nothing`() {
        val events = loop.events()
        val id = UUID.randomUUID()
        shelf.journal(id).use { journal ->
            events.take(300).forEach(journal::add)
            journal.isDiskFull = true
            events.drop(300).forEach(journal::add)
            assertFalse(journal.isSaved)
            assertFailsWith<IOException> { journal.sync() }
            assertTrue(shelf.finished().isEmpty())
            // Someone deletes a video and tries again.
            journal.isDiskFull = false
            journal.sync()
            assertTrue(journal.isSaved)
        }
        assertEquals(RunRecorder.of(events)?.recording(), saved(id).recording())
    }

    /** Android can take the lines and lose them before they are stored. */
    @Test
    fun `lines lost before a sync are written again`() {
        val events = loop.events()
        val id = UUID.randomUUID()
        shelf.journal(id).use { journal ->
            events.take(300).forEach(journal::add)
            journal.sync()
            val stored = file(id).length()
            journal.failsSync = true
            events.subList(300, 320).forEach(journal::add)
            assertFalse(journal.isSaved)
            val end = file(id).length()
            assertTrue(end > stored)
            RandomAccessFile(file(id), "rw").use {
                it.seek(stored)
                it.write(ByteArray((end - stored).toInt()))
            }
            // The next write fills the hole too, before anything newer counts.
            events.subList(320, 332).forEach(journal::add)
            assertFalse(file(id).readText().contains('\u0000'))
            assertFalse(journal.isSaved)
            journal.failsSync = false
            events.drop(332).forEach(journal::add)
            journal.sync()
            assertTrue(journal.isSaved)
        }
        assertEquals(events.size, file(id).readLines().size)
        assertEquals(RunRecorder.of(events)?.recording(), saved(id).recording())
    }

    @Test
    fun `a broken reading does not stop the rest`() {
        val route = loop.route.toMutableList()
        route[50] = route[50].copy(altitude = Double.NaN)
        val broken = Event.Height(Double.POSITIVE_INFINITY, 0, 1.0)
        val saved = saved(add(listOf(Event.Started(Activity.RUN, 0), broken) + loop.copy(route = route).events().drop(1)))
        assertEquals(RunRecorder.State.FINISHED, saved.state)
        assertEquals(3500.0, saved.distance, 15.0)
    }
}
