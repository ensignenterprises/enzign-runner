package com.ensignenterprises.runner.core.friends

import kotlinx.serialization.KSerializer
import java.io.File
import java.io.FileOutputStream
import java.io.IOException

/** One file of saved values, always written in one piece. */
internal class SavedFile<T>(private val file: File, private val kind: KSerializer<T>) {
    sealed interface Content<out T> {
        data object Missing : Content<Nothing>

        data object Damaged : Content<Nothing>

        class Value<T>(val value: T) : Content<T>
    }

    val exists get() = file.exists()

    /** Throws when there is a file that can't be read right now. Don't write then. */
    @Throws(IOException::class)
    fun read(): Content<T> {
        if (!file.exists()) return Content.Missing
        val text = file.readText()
        return try {
            Content.Value(disk.decodeFromString(kind, text))
        } catch (_: IllegalArgumentException) {
            Content.Damaged
        }
    }

    @Throws(IOException::class)
    fun write(value: T) {
        val folder = file.absoluteFile.parentFile ?: throw IOException("No folder")
        if (!folder.isDirectory && !folder.mkdirs()) throw IOException("Can't make the folder")
        val draft = File(folder, "${file.name}.draft")
        try {
            FileOutputStream(draft).use {
                it.write(disk.encodeToString(kind, value).encodeToByteArray())
                // Before the old one goes, or a dead battery could leave neither.
                it.fd.sync()
            }
            if (!draft.renameTo(file)) throw IOException("Can't replace the file")
        } finally {
            draft.delete()
        }
    }

    /** Keeps a damaged one, in case it can still be repaired by hand. */
    @Throws(IOException::class)
    fun setAside() {
        file.copyTo(File(file.path + ".damaged"), overwrite = true)
    }
}
