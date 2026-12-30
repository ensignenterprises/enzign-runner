package com.ensignenterprises.runner.core.groups

import com.ensignenterprises.runner.core.friends.Bytes
import com.ensignenterprises.runner.core.friends.Id
import com.ensignenterprises.runner.core.friends.OwnOuting
import com.ensignenterprises.runner.core.friends.SavedFile
import com.ensignenterprises.runner.core.friends.ShareChoice
import com.ensignenterprises.runner.core.friends.SharedOuting
import com.ensignenterprises.runner.core.friends.idOf
import com.ensignenterprises.runner.core.friends.wire
import com.ensignenterprises.runner.core.recording.Activity
import kotlinx.coroutines.CoroutineDispatcher
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext
import kotlinx.serialization.Serializable
import java.io.File
import java.io.IOException
import java.security.MessageDigest
import java.time.DateTimeException
import java.time.Instant
import java.time.ZoneId
import java.util.Base64
import java.util.UUID
import kotlin.math.max

/**
 * One group, as this phone knows it: who is in it, what each member should have of
 * the owner's outings, and what the others sent. It never changes. Everything that
 * would change it gives a new one. The same as the iPhone app's `GroupState`.
 */
@Serializable
data class GroupState(
    val id: Id,
    val name: String,
    val address: String,
    /** This phone's owner. */
    val me: Id,
    /**
     * The first day whose outings are sent. Everything before stays here. It starts
     * over when the owner was away, because what they did meanwhile is none of the
     * group's business.
     */
    val since: String,
    /**
     * The time zone that [since] is a day in. In another one, a run from the evening
     * before could look like one from that day.
     */
    val zone: String = LAST_ZONE,
    /**
     * The day the owner left. Only what a server could use against them if they come
     * back is still here then.
     */
    val leftOn: String? = null,
    /**
     * What the owner called themselves last. When the group says something else, it is told
     * again: a change can get lost, or arrive after a newer one. Null when they never
     * changed it.
     */
    val called: String? = null,
    /** The server didn't know this phone anymore. */
    private val wasRemoved: Boolean = false,
    val isIn: Boolean = false,
    val isHost: Boolean = false,
    val members: List<Member> = emptyList(),
    /** For everybody without a choice of their own. */
    val choice: Choice = Choice(),
    val ownChoices: Map<Id, Choice> = emptyMap(),
    private val sent: Map<Id, Map<Id, Sent>> = emptyMap(),
    /** The last revision that counted, by sender and outing. It outlives both. */
    private val read: Map<Id, Map<Id, Long>> = emptyMap(),
    /**
     * Also from people who aren't in the group right now. A host who leaves someone
     * out for a moment can't erase what they sent.
     */
    private val received: List<SharedOuting> = emptyList(),
    /** The last box this phone is done with. */
    val lastBox: Long = 0,
) {
    @Serializable
    data class Member(
        val id: Id,
        val name: String,
        /** Letters are locked with it. */
        val box: Bytes,
        /** When they came in, as the server writes it. It changes when someone leaves and comes back. */
        val since: String,
        val isHost: Boolean,
        /** The owner hasn't seen yet that this one came, came back, or has another key now. */
        val isNew: Boolean,
    )

    /** What someone is sent of runs and of hikes. Null sends nothing. */
    @Serializable
    data class Choice(val run: ShareChoice? = ShareChoice(), val hike: ShareChoice? = ShareChoice()) {
        operator fun get(activity: Activity) = if (activity == Activity.HIKE) hike else run

        fun with(activity: Activity, choice: ShareChoice?) = if (activity == Activity.HIKE) copy(hike = choice) else copy(run = choice)
    }

    /** What the owner did, as far as the phone knows right now. */
    class Mine(
        originals: Collection<OwnOuting>,
        /**
         * Null when the originals are all there is, so what is missing was deleted.
         * Otherwise what anybody ever got: a missing one may only be out of sight.
         * Then it stays with those who have it, but as the owner chooses now, and
         * nobody new gets it.
         */
        kept: Collection<OwnOuting>? = null,
    ) {
        internal val originals = originals.associateBy { it.outing.id }
        internal val kept = kept?.associateBy { it.outing.id }
    }

    /** How far a member is with one outing. */
    @Serializable
    data class Sent(
        val revision: Long,
        /** What they have. Null when nobody knows, such as when no answer came. */
        val has: String? = null,
        /**
         * From before the owner was away. The server forgot it, and what the others
         * kept of it stays theirs.
         */
        val isPast: Boolean = false,
        /** What isn't known while [has] is null. Null in files from before it was kept. */
        val doubt: Doubt? = null,
    )

    enum class Doubt {
        /** They have one, and maybe not the last version of it. */
        WHICH,

        /** They may have one or not. */
        WHETHER,

        /** The server forgot what they had. */
        FORGOTTEN,
    }

    /** Whether something happened after the owner came in. The same wherever the phone is now. */
    fun covers(at: Instant): Boolean {
        val zone = try {
            ZoneId.of(zone)
        } catch (_: DateTimeException) {
            ZoneId.of(LAST_ZONE)
        }
        return SharedOuting.day(at, zone) >= since
    }

    // Members

    fun member(id: UUID) = members.firstOrNull { it.id == id }

    val others get() = members.filter { it.id != me }

    /** The owner's name here. A new one shows at once. */
    val myName get() = called ?: member(me)?.name.orEmpty()

    /** The name that the group doesn't know yet. Only members can say it. */
    internal val unknownName get() = called.takeIf { isIn && it != member(me)?.name }

    /** What the members sent, the newest day first. */
    val outings: List<SharedOuting>
        get() {
            val ids = members.mapTo(mutableSetOf()) { it.id }
            return received.filter { it.by.id in ids }
        }

    internal class Listed(val card: GroupCard, val isHost: Boolean, val since: String)

    /** Takes the list from the server. Cards that aren't right are left out before. */
    internal fun updated(name: String, isIn: Boolean, new: List<Listed>, today: String, zone: ZoneId = ZoneId.systemDefault()): GroupState {
        // Before the first look, nobody is news.
        val isFirst = !this.isIn
        if (!isIn) return copy(name = name, isIn = false)
        // The server forgets everything from and for someone who leaves, also when
        // they are back before this phone looks again.
        val beenAway = new.filter { one -> member(one.card.id)?.let { it.since != one.since } ?: false }.mapTo(mutableSetOf()) { it.card.id }
        // Someone with another key has to get everything again, locked with it.
        val newKey = new.filter { one -> member(one.card.id)?.let { it.box != one.card.box } ?: false }.mapTo(mutableSetOf()) { it.card.id }
        val ids = new.mapTo(mutableSetOf()) { it.card.id }
        val names = new.associate { it.card.id to it.card.name }
        val start = if (me in beenAway) startedOver(today, zone) else this
        return start.copy(
            name = name, isIn = true, wasRemoved = false, isHost = new.any { it.card.id == me && it.isHost },
            members = new.map { one ->
                val id = one.card.id
                Member(
                    id, one.card.name, one.card.box, one.since, one.isHost,
                    isNew = id != me && (id in newKey || id in beenAway || member(id)?.isNew ?: !isFirst),
                )
            },
            sent = start.sent.mapValues { (id, all) -> if (id in beenAway || id in newKey || id !in ids) forgotten(all) else all },
            received = received.map { one -> names[one.by.id]?.let { one.copy(by = one.by.copy(name = it)) } ?: one },
        )
    }

    /** Nobody knows what they have. The revisions stay. */
    private fun forgotten(all: Map<UUID, Sent>) = all.mapValues { it.value.copy(has = null, doubt = Doubt.FORGOTTEN) }

    private fun startedOver(today: String, zone: ZoneId) = copy(
        since = today, zone = zone.id, sent = sent.mapValues { (_, all) -> all.mapValues { it.value.copy(has = null, doubt = Doubt.FORGOTTEN, isPast = true) } },
    )

    // Leaving

    /**
     * Forgets the group, except which revisions were there. Without them the host
     * could show an old result again, once the owner is back. What the owner chose to
     * share stays too, so that coming back never shares more.
     */
    fun left(today: String) =
        copy(name = "", isIn = false, isHost = false, members = emptyList(), received = emptyList(), leftOn = today, called = null)

    fun removed() = copy(wasRemoved = true)

    /**
     * Uses another invite of the same group. Unless the owner was in it all the time,
     * sharing starts today. They may have been turned away before.
     */
    fun cameBack(today: String, zone: ZoneId = ZoneId.systemDefault()) =
        (if (leftOn != null || wasRemoved || members.isEmpty()) startedOver(today, zone) else this).copy(leftOn = null, wasRemoved = false)

    /** The owner saw who is new. */
    fun seen() = copy(members = members.map { it.copy(isNew = false) })

    // Choices

    fun choice(member: UUID) = ownChoices[member] ?: choice

    /**
     * Whether anybody gets a map of this activity. All get the numbers of that map then,
     * because two versions would tell what is hidden.
     */
    fun showsMap(activity: Activity) = others.any { choice(it.id)[activity]?.map == true }

    /** Null takes the group's again. */
    fun choosing(choice: Choice?, member: UUID) = copy(ownChoices = if (choice == null) ownChoices - member else ownChoices + (member to choice))

    // Sending

    /** One thing to send, to make what a member has the same as what they should. */
    data class Task(
        val member: UUID,
        val outing: UUID,
        /** Null takes it back. */
        val content: SharedOuting?,
        internal val mark: String,
    )

    /** Everything that isn't as it should be. */
    fun tasks(mine: Mine): List<Task> {
        if (!isIn) return emptyList()
        return others.flatMap { member ->
            val had = sent[member.id].orEmpty().keys.filter { mine.kept == null || it in mine.kept }
            (mine.originals.keys + had).mapNotNull { task(member.id, it, mine) }
        }.sortedWith(
            // The newest first, and everything that is taken back before that.
            compareBy<Task> { it.content != null }.thenByDescending { it.content?.day.orEmpty() }
                .thenBy { it.outing.toString() }.thenBy { it.member.toString() },
        )
    }

    /** What is to be done for one member and outing now. Null when it's as it should be. */
    fun task(member: UUID, outing: UUID, mine: Mine): Task? {
        if (!isIn || member == me || member(member) == null) return null
        val known = sent[member]?.get(outing)
        val original = mine.originals[outing] ?: mine.kept?.let {
            // Out of sight, and not theirs.
            if (known == null) return null
            it[outing] ?: return null
        }
        val isCovered = original != null && covers(Instant.ofEpochMilli(original.at))
        var content = original?.outing?.takeIf { isCovered }?.let { choice(member)[it.activity]?.let(it::showing) }
        // Out of sight, it only stays with those who have it. It may have been deleted, and
        // must not go out again.
        if (content != null && outing !in mine.originals && (known?.has ?: NOTHING) == NOTHING) {
            when {
                known == null || known.has != null || known.doubt == Doubt.FORGOTTEN -> return null
                // They may have more of it than they should now.
                known.doubt != Doubt.WHICH -> content = null
            }
        }
        val mark = content?.let(::mark) ?: NOTHING
        if (known?.has == mark) return null
        if (content == null) {
            // From before the owner was away, unless they changed their mind now.
            if (known == null || known.isPast && !isCovered) return null
        }
        return Task(member, outing, content, mark)
    }

    private fun with(task: Task, sent: Sent) =
        copy(sent = this.sent + (task.member to this.sent[task.member].orEmpty() + (task.outing to sent)))

    /** No answer came yet. */
    private fun waiting(task: Task, revision: Long): GroupState {
        val old = sent[task.member]?.get(task.outing)
        val hadOne = old?.has?.let { it != NOTHING } ?: (old?.doubt == Doubt.WHICH)
        return with(task, Sent(revision, doubt = if (task.content != null && hadOne) Doubt.WHICH else Doubt.WHETHER))
    }

    private fun revision(task: Task) = sent[task.member]?.get(task.outing)?.revision ?: 0

    /** The revision to send something with. Save the state before sending. */
    fun begun(task: Task, now: Instant = Instant.now()): Pair<GroupState, Long> {
        val revision = max(max(1, now.toEpochMilli()), revision(task) + 1)
        return waiting(task, revision) to revision
    }

    /** The server took it. */
    fun finished(task: Task, revision: Long): GroupState {
        val last = sent[task.member]?.get(task.outing)
        return if (last?.revision == revision) with(task, last.copy(has = task.mark)) else this
    }

    /**
     * The server has one that is as new. Null when what it says can't be true, and the
     * phone has to stop there.
     */
    fun skipped(task: Task, latest: Long, now: Instant = Instant.now()): GroupState? =
        if (latest > max(1, now.toEpochMilli() + 86_400_000)) null else waiting(task, max(revision(task), latest))

    /**
     * Those of the owner's outings that somebody here has. The others can't see the
     * rest, so it doesn't count in this group.
     */
    fun shared(originals: Collection<SharedOuting>): List<SharedOuting> {
        val ids = others.flatMapTo(mutableSetOf()) { member ->
            sent[member.id].orEmpty().filterValues { it.has != null && it.has != NOTHING }.keys
        }
        return originals.filter { it.id in ids }
    }

    // Reading

    enum class Reading {
        /** It counts now. */
        READ,

        /** Damaged, old or not for this phone. Later ones don't wait for it. */
        IGNORED,

        /** Someone this phone doesn't know. Ask for the group again, and then read the box again. */
        UNKNOWN_SENDER,
    }

    /**
     * Takes what came in a box. [letter] is null when it couldn't be opened, and [file]
     * is the good file in it, if any. Save the state afterwards.
     */
    internal fun reading(
        number: Long, from: UUID, outing: UUID, letter: GroupLetter?, file: SharedOuting?, isLastTry: Boolean = false,
    ): Pair<GroupState, Reading> {
        val done = copy(lastBox = max(lastBox, number))
        val sender = member(from)
        if (sender == null || from == me) {
            return if (isLastTry || from == me) done to Reading.IGNORED else this to Reading.UNKNOWN_SENDER
        }
        val isRight = letter != null && letter.group == id && letter.to == me && letter.outing == outing &&
            letter.revision > (read[from]?.get(outing) ?: 0) &&
            (letter.file == null || file != null && file.id == outing && file.by.id == from)
        if (!isRight) return done to Reading.IGNORED
        val rest = received.filterTo(mutableListOf()) { it.id != outing || it.by.id != from }
        if (letter.file != null && file != null) {
            val at = rest.indexOfFirst { it.day <= file.day }
            rest.add(if (at < 0) rest.size else at, file.copy(by = file.by.copy(name = sender.name)))
        }
        return done.copy(read = read + (from to read[from].orEmpty() + (outing to letter.revision)), received = rest) to Reading.READ
    }

    companion object {
        /** Nobody has it. */
        private const val NOTHING = "-"

        /** Where a day begins last, so that nothing from before can look newer. */
        private const val LAST_ZONE = "-12:00"

        /** The same for the same content. The name isn't in it: everybody gets that with the card. */
        private fun mark(outing: SharedOuting): String {
            val text = wire.encodeToString(outing.copy(by = outing.by.copy(name = "")))
            return Base64.getEncoder().encodeToString(MessageDigest.getInstance("SHA-256").digest(text.encodeToByteArray()).copyOf(16))
        }
    }
}

/** Keeps one group in its file. Every change is on disk before it returns. */
class GroupKeeper(
    state: GroupState,
    folder: File,
    private val files: CoroutineDispatcher,
    private val onChange: (GroupState) -> Unit = {},
) {
    /** The owner left. Whatever still runs has to stop. */
    class Retired : Exception("The group was left")

    @Volatile
    var state = state
        private set
    private var isRetired = false
    private val file = file(state.id, folder)

    /** One change at a time. */
    private val turn = Mutex()

    /** Saves a new one, before anything else happens with it. */
    @Throws(IOException::class)
    suspend fun save() = turn.withLock {
        if (isRetired) throw Retired()
        withContext(files) { file.write(state) }
    }

    /** Nothing changes when it can't be saved. */
    @Throws(IOException::class)
    suspend fun <T> change(edit: (GroupState) -> Pair<GroupState, T>): T = turn.withLock {
        if (isRetired) throw Retired()
        val (new, answer) = edit(state)
        if (new != state) {
            withContext(files) { file.write(new) }
            state = new
            onChange(new)
        }
        answer
    }

    /**
     * Before leaving it. Nothing changes from here on, so what still runs can't send
     * more, or bring the file back.
     */
    suspend fun retire() = turn.withLock { isRetired = true }

    companion object {
        private fun file(id: UUID, folder: File) = SavedFile(File(folder, "group-$id.json"), GroupState.serializer())

        /** Saves one that nobody keeps, such as after leaving it. */
        @Throws(IOException::class)
        fun save(state: GroupState, folder: File) = file(state.id, folder).write(state)

        class Found(
            val groups: List<GroupState>,
            /** What was in these is lost, such as what the owner chose not to share. */
            val damaged: Set<UUID>,
        )

        /** Every group the owner is in or was in. Throws when they can't be read right now. */
        @Throws(IOException::class)
        fun all(folder: File): Found {
            if (!folder.exists()) return Found(emptyList(), emptySet())
            val groups = mutableListOf<GroupState>()
            val damaged = mutableSetOf<UUID>()
            for (file in folder.listFiles() ?: throw IOException("Can't read the folder")) {
                if (!file.name.startsWith("group-") || file.extension != "json") continue
                when (val content = SavedFile(file, GroupState.serializer()).read()) {
                    is SavedFile.Content.Value -> groups += content.value
                    else -> idOf(file.nameWithoutExtension.removePrefix("group-"))?.let { damaged += it }
                }
            }
            return Found(groups.sortedWith(compareBy({ it.name }, { it.id.toString() })), damaged)
        }
    }
}
