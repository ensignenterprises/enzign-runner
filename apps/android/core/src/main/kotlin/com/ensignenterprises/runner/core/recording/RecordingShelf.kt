package com.ensignenterprises.runner.core.recording

import kotlinx.serialization.Serializable
import kotlinx.serialization.json.Json
import java.io.Closeable
import java.io.File
import java.io.IOException
import java.io.RandomAccessFile
import java.time.Instant
import java.util.UUID

/** A finished run, as it shows in the list. */
@Serializable
data class SavedRun(
    val id: String,
    val activity: Activity,
    /** In milliseconds since 1970. */
    val at: Long,
    /** Running seconds. */
    val time: Double,
    /** Meters. */
    val distance: Double,
) {
    val startedAt: Instant get() = Instant.ofEpochMilli(at)
}

/**
 * The app's runs, one file each. A file is a list of events with one per line,
 * so a crash can cost at most the last.
 */
class RecordingShelf(private val folder: File) {
    /** Tests put a full disk here. */
    internal var isDiskFull = false

    class Item(val id: UUID, val recorder: RunRecorder)

    /**
     * Finished runs, newest first. The first look at one saves this summary
     * beside it, because reading a long run takes a while.
     */
    fun finished(): List<SavedRun> = ids(RUN).mapNotNull(::summary).sortedByDescending { it.at }

    /** The same, or null when some can't be read right now. Then a missing one may still be there. */
    fun all(): List<SavedRun>? {
        if (!folder.exists()) return emptyList()
        val names = folder.list() ?: return null
        val ids = names.filter { it.endsWith(".$RUN") }.mapNotNull { attempt { UUID.fromString(it.removeSuffix(".$RUN")) } }
        return ids.mapNotNull { id ->
            summary(id) ?: run {
                // One that was cut off or is being recorded isn't finished. That is no problem.
                val file = file(id)
                if (file.exists() && attempt { file.inputStream().use { it.read() } } == null) return null
                null
            }
        }.sortedByDescending { it.at }
    }

    private fun summary(id: UUID): SavedRun? {
        val file = file(id, SUMMARY)
        attempt { json.decodeFromString<SavedRun>(file.readText()) }?.let { return it }
        val recorder = item(id)?.recorder?.takeIf { it.state == RunRecorder.State.FINISHED } ?: return null
        val run = SavedRun(id.toString(), recorder.activity, recorder.startedAt.toEpochMilli(), recorder.measuredTime, recorder.distance)
        attempt {
            // Never leaves half a summary behind.
            val draft = File(folder, "$id.draft")
            draft.writeText(json.encodeToString(run))
            if (!draft.renameTo(file)) draft.delete()
        }
        return run
    }

    /** The newest run that was cut off before its finish. */
    fun interrupted(): Item? = (ids(RUN) - ids(SUMMARY).toSet()).mapNotNull(::item)
        .filter { it.recorder.state != RunRecorder.State.FINISHED }
        .maxByOrNull { it.recorder.startedAt }

    fun item(id: UUID): Item? {
        val lines = attempt { file(id).readLines() } ?: return null
        // The last line can be cut off in the middle.
        val events = lines.mapNotNull { line -> attempt { json.decodeFromString<RunRecorder.Event>(line) } }
        return RunRecorder.of(events)?.let { Item(id, it) }
    }

    /** Opens a run's file for more events, creating it when it's new. */
    @Throws(IOException::class)
    fun journal(id: UUID): RecordingJournal {
        if (!folder.isDirectory && !folder.mkdirs()) throw IOException("Can't make the folder")
        return RecordingJournal(file(id)).also { it.isDiskFull = isDiskFull }
    }

    @Throws(IOException::class)
    fun remove(id: UUID) {
        if (!file(id).delete()) throw IOException("Can't remove the run")
        file(id, SUMMARY).delete()
    }

    private fun file(id: UUID, type: String = RUN) = File(folder, "$id.$type")

    private fun ids(type: String): List<UUID> =
        folder.listFiles().orEmpty().filter { it.extension == type }.mapNotNull { attempt { UUID.fromString(it.nameWithoutExtension) } }

    internal companion object {
        const val RUN = "jsonl"
        const val SUMMARY = "json"
        val json = Json { ignoreUnknownKeys = true }

        /** Null when reading or writing fails, or the text isn't what it should be. */
        inline fun <T> attempt(work: () -> T): T? = try {
            work()
        } catch (_: IOException) {
            null
        } catch (_: IllegalArgumentException) {
            null
        }
    }
}

/** Writes one run's events to its file as they happen. */
class RecordingJournal internal constructor(path: File) : Closeable {
    private val file = RandomAccessFile(path, "rw")

    /**
     * Lines that may not be on disk yet. Android can take a line and still fail
     * to store it later, so each stays here until a sync has worked. JSON from
     * here is plain ASCII, so a character is a byte.
     */
    private val waiting = StringBuilder()

    /** How much of [waiting] the file has taken. */
    private var written = 0

    /** Where [waiting] begins in the file. */
    private var synced = 0L
    private var skips = 0
    private var unsynced = 0
    private var hasSyncFailed = false

    /** Tests put a full disk here. */
    internal var isDiskFull = false
    internal var failsSync = false

    init {
        try {
            val end = file.length()
            if (end > 0) {
                // Don't add to a line that a crash cut off.
                file.seek(end - 1)
                if (file.read() != '\n'.code) file.write('\n'.code)
            }
            synced = file.length()
        } catch (problem: IOException) {
            file.close()
            throw problem
        }
    }

    /** False while something is known to be missing on disk. */
    val isSaved: Boolean get() = written == waiting.length && !hasSyncFailed

    fun add(event: RunRecorder.Event) {
        // A reading that can't be written must not hold up the others.
        val line = RecordingShelf.attempt { RecordingShelf.json.encodeToString(event) } ?: return
        waiting.append(line).append('\n')
        // On a full disk, trying every second would only cost battery.
        if (skips > 0) {
            skips -= 1
            return
        }
        try {
            write()
            unsynced += 1
            // A crash of the app loses nothing. This is for a dead battery.
            if (unsynced >= 15 || hasSyncFailed) sync()
        } catch (_: IOException) {
            skips = 10
        }
    }

    /** Makes sure that everything is on disk, or says that it isn't. */
    @Throws(IOException::class)
    fun sync() {
        write()
        try {
            if (failsSync) throw IOException("Can't sync")
            file.fd.sync()
        } catch (problem: IOException) {
            // Nobody knows which lines were stored, so the next write begins with
            // all of them again. A newer line alone would hide the hole before it.
            written = 0
            hasSyncFailed = true
            throw problem
        }
        hasSyncFailed = false
        synced += waiting.length
        waiting.clear()
        written = 0
        unsynced = 0
    }

    private fun write() {
        if (written == waiting.length) return
        val end = file.length()
        try {
            if (isDiskFull) throw IOException("No space left")
            file.seek(synced + written)
            file.write(waiting.substring(written).toByteArray())
        } catch (problem: IOException) {
            // Take back half a write, or trying again would add it twice.
            if (file.length() > end) file.setLength(end)
            throw problem
        }
        written = waiting.length
    }

    override fun close() = file.close()
}
