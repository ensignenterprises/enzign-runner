package com.ensignenterprises.runner.core.friends

import com.ensignenterprises.runner.core.recording.Activity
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
 * What others have of the owner's runs and hikes, and what friends sent as a file. Once
 * somebody has a run, it keeps its numbers: two versions could tell more than either. The
 * same as the iPhone app's `FriendBook`.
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
    /** From friends, the newest day first. What groups bring isn't here. */
    val friends: List<SharedOuting> = emptyList(),
    /** What was sent of a run or hike to a friend the last time. */
    private val choices: Map<ActivityName, ShareChoice> = emptyMap(),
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

    fun choice(activity: Activity) = choices[activity] ?: ShareChoice()

    fun choosing(choice: ShareChoice, activity: Activity) = copy(choices = choices + (activity to choice))

    /**
     * Adds one, or puts it in the place of an older copy. Null for one that claims to be
     * another person's. [me] can't be a friend.
     */
    fun adding(outing: SharedOuting, me: UUID): SentBook? {
        if (outing.by.id == me || friends.any { it.id == outing.id && it.by.id != outing.by.id }) return null
        // Someone who changed their name has the new one everywhere.
        val rest = friends.filter { it.id != outing.id }.map { if (it.by.id == outing.by.id) it.copy(by = outing.by) else it }
        val at = rest.indexOfFirst { it.day <= outing.day }.let { if (it < 0) rest.size else it }
        return copy(friends = rest.take(at) + outing + rest.drop(at))
    }

    fun removing(key: SharedOuting.Key) = copy(friends = friends.filter { it.key != key })

    companion object {
        fun newID(): UUID = UUID.randomUUID()
    }
}
