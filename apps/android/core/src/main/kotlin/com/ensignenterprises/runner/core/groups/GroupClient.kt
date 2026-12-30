package com.ensignenterprises.runner.core.groups

import com.ensignenterprises.runner.core.friends.Bytes
import com.ensignenterprises.runner.core.friends.Id
import com.ensignenterprises.runner.core.friends.LockingKey
import com.ensignenterprises.runner.core.friends.PhoneKeys
import com.ensignenterprises.runner.core.friends.ShareChoice
import com.ensignenterprises.runner.core.friends.SharedOuting
import com.ensignenterprises.runner.core.friends.cleaned
import com.ensignenterprises.runner.core.friends.readWire
import com.ensignenterprises.runner.core.friends.wire
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.ensureActive
import kotlinx.serialization.Serializable
import java.io.IOException
import java.time.Instant
import java.time.ZoneId
import java.util.UUID

enum class GroupProblem {
    /** Nobody answers. The host's computer may be off. */
    UNREACHABLE,

    /** The host removed this phone, or the group is gone. */
    REMOVED,
    REFUSED,

    /** The invite was used already, or is too old. */
    USED_INVITE,
    FULL,

    /** The answer makes no sense. */
    BROKEN,

    /** The phone's storage is full, or its keys can't be read. */
    STORAGE,
}

class GroupException(val problem: GroupProblem) : Exception(problem.name)

private fun fail(problem: GroupProblem): Nothing = throw GroupException(problem)

/** Someone who waits for the host. */
data class Waiting(val id: UUID, val name: String)

/** Talks to a group's server as `docs/groups.md` says. Everything throws a [GroupException]. */
class GroupClient(private val link: GroupLink, private val keys: PhoneKeys) {
    fun close() = link.close()

    private suspend fun send(method: String, path: String, body: ByteArray = ByteArray(0), seconds: Int = 30) = link.ask(method, path, body, seconds)

    private suspend fun ask(method: String, path: String, body: ByteArray = ByteArray(0), seconds: Int = 30): String {
        val answer = send(method, path, body, seconds)
        when (answer.status) {
            200, 204 -> return answer.body.decodeToString()
            401 -> fail(GroupProblem.REMOVED)
            403, 404, 409 -> fail(GroupProblem.REFUSED)
            413, 507 -> fail(GroupProblem.FULL)
            else -> fail(GroupProblem.BROKEN)
        }
    }

    // Members

    @Serializable
    private data class Group(val id: Id, val name: String, val isIn: Boolean, val members: List<Entry>? = null, val waiting: List<Entry>? = null)

    @Serializable
    private data class Entry(val card: SignedCard, val host: Boolean? = null, val since: String? = null)

    /** Asks who is in the group. The host also learns who waits. */
    suspend fun refresh(keeper: GroupKeeper): List<Waiting> {
        // Together, because the phone can be elsewhere when the answer comes.
        val zone = ZoneId.systemDefault()
        val today = SharedOuting.day(Instant.now(), zone)
        val answer = try {
            ask("GET", "/v1/group")
        } catch (problem: GroupException) {
            // For when they come back. Not worth another problem now.
            if (problem.problem == GroupProblem.REMOVED) {
                try {
                    keeper.edit { it.removed() }
                } catch (_: GroupException) {
                }
            }
            throw problem
        }
        val group = readWire<Group>(answer) ?: fail(GroupProblem.BROKEN)
        val members = group.members.orEmpty().mapNotNull { entry ->
            GroupCard.of(entry.card)?.let { GroupState.Listed(it, entry.host == true, entry.since.orEmpty()) }
        }.distinctBy { it.card.id }
        val isRight = keeper.changed { state ->
            if (state.id != group.id) return@changed state to false
            state.updated(cleaned(group.name.replace('\n', ' ')).orEmpty(), group.isIn, members, today, zone) to true
        }
        if (!isRight) fail(GroupProblem.BROKEN)
        return group.waiting.orEmpty().mapNotNull { GroupCard.of(it.card) }.distinctBy { it.id }.map { Waiting(it.id, it.name) }
    }

    /**
     * Asks who is in the group, and tells it what the owner is called now, if that is
     * new. Someone who waits can only do that once they are in.
     */
    suspend fun look(keeper: GroupKeeper): List<Waiting> {
        val waiting = refresh(keeper)
        val state = keeper.state
        val name = state.newName
        if (!state.isIn || name == null) return waiting
        val isNew = name != state.member(keys.me)?.name
        if (isNew) {
            try {
                val card = GroupCard(keys.me, name, Bytes(keys.locking.public)).signed(keys.signing)
                ask("PUT", "/v1/card", wire.encodeToString(card).encodeToByteArray())
            } catch (problem: GroupException) {
                // The server will never take it, and asking again would hold up the rest.
                if (problem.problem == GroupProblem.BROKEN) keeper.edit { it.knowing(name) }
                throw problem
            }
        }
        keeper.edit { it.knowing(name) }
        return if (isNew) refresh(keeper) else waiting
    }

    /**
     * Whether this phone is in a certain group, or waits for it. An invite only says
     * so, and the server at the group's own address knows.
     */
    suspend fun isKnown(id: UUID): Boolean = try {
        (readWire<Group>(ask("GET", "/v1/group")) ?: fail(GroupProblem.BROKEN)).id == id
    } catch (problem: GroupException) {
        if (problem.problem != GroupProblem.REMOVED) throw problem
        false
    }

    @Serializable
    private data class Invited(val link: String)

    /** For the host: a link for one more person. */
    suspend fun invite(minutes: Int): String {
        val answer = ask("POST", "/v1/invites", "{\"minutes\":$minutes}".encodeToByteArray(), seconds = 40)
        return readWire<Invited>(answer)?.link?.takeIf { GroupInvite.of(it) != null } ?: fail(GroupProblem.BROKEN)
    }

    suspend fun approve(id: UUID) {
        ask("POST", "/v1/members/$id/approve")
    }

    /** Someone else for the host, or oneself. */
    suspend fun remove(id: UUID) {
        ask("DELETE", "/v1/members/$id")
    }

    @Serializable
    private data class Name(val name: String)

    suspend fun rename(name: String) {
        ask("PUT", "/v1/group", wire.encodeToString(Name(name)).encodeToByteArray())
    }

    // Reading

    @Serializable
    private data class Boxes(val boxes: List<Box>, val more: Boolean)

    @Serializable
    private data class Box(val number: Long, val from: Id, val outing: Id, val box: Bytes)

    private class Opened(val box: Box, val letter: GroupLetter?, val file: SharedOuting?)

    /** Takes out everything that came. Says whether something new counts. */
    suspend fun receive(keeper: GroupKeeper): Boolean {
        var isNew = false
        do {
            currentCoroutineContext().ensureActive()
            val state = keeper.state
            val part = readWire<Boxes>(ask("GET", "/v1/boxes?after=${state.lastBox}", seconds = 60)) ?: fail(GroupProblem.BROKEN)
            // A server that sends the same again would never end.
            if (part.boxes.any { it.number <= state.lastBox } || part.more && part.boxes.isEmpty()) fail(GroupProblem.BROKEN)
            val boxes = part.boxes.sortedBy { it.number }.map { open(it, state.id) }
            var at = 0
            var hasAsked = false
            while (at < boxes.size) {
                // All of them at once, up to one from someone unknown.
                val start = at
                val isLastTry = hasAsked
                val (next, hasNew) = keeper.changed { before ->
                    var state = before
                    var hasNew = false
                    for (index in start until boxes.size) {
                        val one = boxes[index]
                        val (new, reading) = state.reading(one.box.number, one.box.from, one.box.outing, one.letter, one.file, isLastTry)
                        state = new
                        when (reading) {
                            GroupState.Reading.READ -> hasNew = true
                            GroupState.Reading.IGNORED -> Unit
                            GroupState.Reading.UNKNOWN_SENDER -> return@changed state to (index to hasNew)
                        }
                    }
                    state to (boxes.size to hasNew)
                }
                at = next
                isNew = isNew || hasNew
                if (at < boxes.size) {
                    refresh(keeper)
                    hasAsked = true
                }
            }
        } while (part.more)
        return isNew
    }

    private fun open(box: Box, group: UUID): Opened {
        val plain = keys.locking.unlock(box.box.data, GroupFormat.authenticated(group, box.from, keys.me, box.outing))
        val letter = plain?.let { GroupLetter.of(it.decodeToString(), box.from) }
        return Opened(box, letter, letter?.file?.let(SharedOuting::read))
    }

    // Sending

    @Serializable
    private data class Newer(val latest: Long)

    private class Next(val task: GroupState.Task, val group: UUID, val box: Bytes, val name: String, val revision: Long)

    /** Sends what members should have and don't, and takes back the rest. */
    suspend fun send(mine: GroupState.Mine, keeper: GroupKeeper) {
        val tooLarge = mutableSetOf<UUID>()
        // How often the server said no, for a member and for one of their boxes.
        val missing = mutableMapOf<UUID, Int>()
        val refused = mutableMapOf<Pair<UUID, UUID>, Int>()
        fun isGone(member: UUID) = (missing[member] ?: 0) >= 2
        while (true) {
            val tasks = keeper.state.tasks(mine).filter { it.outing !in tooLarge && !isGone(it.member) }
            if (tasks.isEmpty()) break
            for (one in tasks) {
                if (isGone(one.member)) continue
                currentCoroutineContext().ensureActive()
                // Looks again, because the owner can change their mind while letters go out.
                val next = keeper.changed { state ->
                    val to = state.member(one.member) ?: return@changed state to null
                    val task = state.task(one.member, one.outing, mine) ?: return@changed state to null
                    val (new, revision) = state.begun(task)
                    new to Next(task, state.id, to.box, state.member(state.me)?.name.orEmpty(), revision)
                } ?: continue
                val box = box(next)
                if (box == null) {
                    tooLarge += one.outing
                    continue
                }
                val answer = send("PUT", "/v1/boxes/${one.member}/${one.outing}?revision=${next.revision}", box, seconds = 60)
                when (answer.status) {
                    204 -> keeper.edit { it.finished(next.task, next.revision) }
                    401 -> fail(GroupProblem.REMOVED)
                    404 -> {
                        // They left a moment ago, or are back already.
                        missing.merge(one.member, 1, Int::plus)
                        refresh(keeper)
                    }
                    409 -> {
                        val latest = readWire<Newer>(answer.body.decodeToString())?.latest ?: fail(GroupProblem.BROKEN)
                        val count = refused.merge(one.member to one.outing, 1, Int::plus) ?: 1
                        val isTrue = count < 5 && keeper.changed { state -> state.skipped(next.task, latest).let { (it ?: state) to (it != null) } }
                        if (!isTrue) fail(GroupProblem.BROKEN)
                    }
                    413, 507 -> fail(GroupProblem.FULL)
                    else -> fail(GroupProblem.BROKEN)
                }
            }
        }
        // The others got theirs.
        if (keeper.state.others.any { isGone(it.id) }) fail(GroupProblem.BROKEN)
    }

    /** The whole outing if it fits, or else less of it. Null when even that is too large. */
    private fun box(next: Next): ByteArray? {
        val task = next.task
        val authenticated = GroupFormat.authenticated(next.group, keys.me, task.member, task.outing)
        fun box(outing: SharedOuting?): ByteArray? {
            val letter = GroupLetter(next.group, task.member, task.outing, next.revision, outing?.file(keys.signing))
            return LockingKey.lock(letter.signed(keys.signing).encodeToByteArray(), next.box.data, authenticated)
                ?.takeIf { it.size <= GroupFormat.LARGEST_BOX }
        }
        val content = task.content ?: return box(null)
        val me = SharedOuting.Person(keys.me, next.name.ifEmpty { content.by.name })
        val hasRate = content.heartRate != null
        return listOf(ShareChoice(map = true, flyover = true, hasRate), ShareChoice(map = true, heartRate = hasRate), ShareChoice(heartRate = hasRate))
            .firstNotNullOfOrNull { box(content.showing(it, me)) }
    }

    companion object {
        @Serializable
        private data class Request(val code: String, val card: SignedCard, val proof: Bytes)

        @Serializable
        private data class Joined(val group: Id, val address: String)

        /**
         * Uses an invite. [link] goes to the invite's address, and [tunnel] is the public
         * key it uses, which stays the same for the group.
         */
        suspend fun join(invite: GroupInvite, name: String, tunnel: String, link: GroupLink, keys: PhoneKeys): GroupState {
            val zone = ZoneId.systemDefault()
            val today = SharedOuting.day(Instant.now(), zone)
            val card = GroupCard(keys.me, name, Bytes(keys.locking.public)).signed(keys.signing)
            val request = Request(invite.code, card, keys.signing.seal(GroupFormat.proof(invite.code, tunnel)).signature)
            val answer = link.ask("POST", "/v1/join", wire.encodeToString(request).encodeToByteArray(), seconds = 40)
            when (answer.status) {
                200 -> Unit
                403 -> fail(GroupProblem.USED_INVITE)
                507 -> fail(GroupProblem.FULL)
                else -> fail(GroupProblem.BROKEN)
            }
            val joined = readWire<Joined>(answer.body.decodeToString()) ?: fail(GroupProblem.BROKEN)
            return GroupState(joined.group, "", joined.address, keys.me, today, zone.id)
        }

        private suspend fun GroupLink.ask(method: String, path: String, body: ByteArray, seconds: Int) = try {
            send(method, path, body, seconds)
        } catch (_: IOException) {
            fail(GroupProblem.UNREACHABLE)
        }

        private suspend fun <T> GroupKeeper.changed(edit: (GroupState) -> Pair<GroupState, T>): T = try {
            change(edit)
        } catch (_: IOException) {
            fail(GroupProblem.STORAGE)
        } catch (_: GroupKeeper.Retired) {
            fail(GroupProblem.REMOVED)
        }

        private suspend fun GroupKeeper.edit(edit: (GroupState) -> GroupState) = changed { edit(it) to Unit }
    }
}
