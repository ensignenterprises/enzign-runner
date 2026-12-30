package com.ensignenterprises.runner.core.friends

import com.ensignenterprises.runner.core.recording.SavedRun
import kotlinx.serialization.Serializable
import java.util.UUID

/** One of the owner's runs or hikes, as others get it, and when it really began. */
@Serializable
data class OwnOuting(
    val outing: SharedOuting,
    /**
     * In milliseconds since 1970. It never leaves the phone. The day in the outing
     * depends on where the phone was, so it can't say what is from before a group.
     */
    val at: Long,
)

/**
 * What others have of the owner's runs and hikes. Once somebody has one, it keeps
 * its numbers: two versions could tell more than either. The same as the sending
 * part of the iPhone app's `FriendBook`.
 */
@Serializable
data class SentBook(
    /** What the owner is called. Empty until they choose. */
    val name: String = "",
    /** What each run is called when it is sent, by its id here. */
    private val names: Map<Id, Id> = emptyMap(),
    /** What somebody has, by the name it was sent under, with everything it could show. */
    private val sent: Map<Id, OwnOuting> = emptyMap(),
    /**
     * When an older book was damaged, in milliseconds since 1970. What was sent
     * before isn't known anymore.
     */
    val lostAt: Long? = null,
) {
    val outings: Collection<OwnOuting> get() = sent.values

    internal val shown get() = sent.values.map { it.outing }

    /** Null before anybody has the run. */
    fun original(run: SavedRun): OwnOuting? = idOf(run.id)?.let { sent[names[it]] }

    /**
     * Whether somebody may have a run without this book knowing it. It has to stay
     * here then, because it could have other numbers now.
     */
    fun isForgotten(run: SavedRun) = lostAt != null && run.at < lostAt && original(run) == null

    /** Remembers for good that it goes out. What somebody has already stays. */
    fun give(run: SavedRun, outing: SharedOuting): SentBook {
        val id = idOf(run.id)
        if (id == null || original(run) != null) return this
        return copy(names = names + (id to outing.id), sent = sent + (outing.id to OwnOuting(outing, run.at)))
    }

    companion object {
        fun newID(): UUID = UUID.randomUUID()
    }
}
