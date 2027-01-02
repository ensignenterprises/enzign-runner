package com.ensignenterprises.runner.core

import com.ensignenterprises.runner.core.friends.Bytes
import com.ensignenterprises.runner.core.friends.LockingKey
import com.ensignenterprises.runner.core.friends.OwnOuting
import com.ensignenterprises.runner.core.friends.P256
import com.ensignenterprises.runner.core.friends.ShareChoice
import com.ensignenterprises.runner.core.friends.SharedOuting
import com.ensignenterprises.runner.core.friends.SigningKey
import com.ensignenterprises.runner.core.friends.disk
import com.ensignenterprises.runner.core.friends.wire
import com.ensignenterprises.runner.core.groups.GroupBox
import com.ensignenterprises.runner.core.groups.GroupCard
import com.ensignenterprises.runner.core.groups.GroupFormat
import com.ensignenterprises.runner.core.groups.GroupInvite
import com.ensignenterprises.runner.core.groups.GroupLetter
import com.ensignenterprises.runner.core.groups.GroupState
import com.ensignenterprises.runner.core.groups.GroupState.Choice
import com.ensignenterprises.runner.core.groups.GroupState.Mine
import com.ensignenterprises.runner.core.groups.GroupState.Reading
import com.ensignenterprises.runner.core.groups.MemberHistory
import com.ensignenterprises.runner.core.groups.Leaderboard
import com.ensignenterprises.runner.core.groups.SignedCard
import com.ensignenterprises.runner.core.recording.Activity
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import kotlinx.serialization.json.long
import java.io.File
import java.time.Instant
import java.time.LocalDate
import java.time.ZoneOffset
import java.util.Base64
import java.util.UUID
import kotlin.test.Test
import kotlin.test.assertContentEquals
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertNotNull
import kotlin.test.assertNull
import kotlin.test.assertTrue

class GroupFormatTest {
    /** The server's tests made it, and the iPhone app opens the same one. */
    @Test
    fun `opens and makes the example`() {
        val example = Json.parseToJsonElement(File(System.getProperty("runner.samples"), "group-letter.json").readText()).jsonObject
        fun text(name: String) = example.getValue(name).jsonPrimitive.content
        fun bytes(name: String) = Base64.getDecoder().decode(text(name))
        fun id(name: String) = UUID.fromString(text(name))

        val card = assertNotNull(GroupCard.of(wire.decodeFromString<SignedCard>(example.getValue("senderCard").toString())))
        assertEquals("Theo", card.name)
        val authenticated = GroupFormat.authenticated(id("group"), card.id, id("member"), id("outing"))
        assertContentEquals(bytes("authenticated"), authenticated)

        val member = assertNotNull(P256.of(bytes("memberBoxKey") + bytes("memberBoxPublicKey")))
        val box = assertNotNull(GroupBox.of(bytes("box")))
        assertContentEquals(bytes("sharedSecret"), member.agree(box.once))
        assertContentEquals(bytes("aesKey"), LockingKey.derived(bytes("sharedSecret"), box.once + member.public))
        val plain = assertNotNull(LockingKey(member).unlock(bytes("box"), authenticated)).decodeToString()
        assertEquals(text("envelope"), plain)
        val letter = GroupLetter(id("group"), id("member"), id("outing"), example.getValue("revision").jsonPrimitive.long, null)
        assertEquals(letter, GroupLetter.of(plain, card.id))
        assertNull(GroupLetter.of(plain, UUID.randomUUID()))

        val once = assertNotNull(P256.of(bytes("onceKey") + box.once))
        assertContentEquals(bytes("box"), LockingKey.lock(plain.encodeToByteArray(), member.public, authenticated, once))

        val join = example.getValue("join").jsonObject.mapValues { it.value.jsonPrimitive.content }
        assertEquals(join["text"], GroupFormat.proof(join.getValue("code"), join.getValue("tunnel")))
    }

    @Test
    fun `reads invites`() {
        assertEquals(GroupInvite("tc_A-b+c", "ABC"), GroupInvite.of(" enzign-runner://join?addr=tc_A-b%2Bc&code=ABC\n"))
        assertEquals(GroupInvite("a", "B"), GroupInvite.find("Join my group.\nPaste it under Friends:\nenzign-runner://join?addr=a&code=B thanks"))
        for (link in listOf(
            "", "https://join?addr=a&code=b", "enzign-runner://pair?addr=a&code=b", "enzign-runner://join?addr=a", "enzign-runner://join?code=b&addr=",
            "enzign-runner://join?addr=%&code=b", "enzign-runner://join", "x".repeat(9000),
        )) assertNull(GroupInvite.of(link), link.take(40))
    }

    @Test
    fun `cards and letters come back, and only from who signed them`() {
        val key = SigningKey()
        val box = Bytes(LockingKey().public)
        val card = GroupCard(key.person, "Maya", box)
        assertEquals(card, GroupCard.of(card.signed(key)))
        assertNull(GroupCard.of(card.signed(SigningKey())))
        for (name in listOf("", " Maya", "a\nb", "x".repeat(41))) assertNull(GroupCard.of(GroupCard(key.person, name, box).signed(key)), name)
        assertNull(GroupCard.of(GroupCard(key.person, "Maya", Bytes(ByteArray(65) { 4 })).signed(key)))
        val letter = GroupLetter(UUID.randomUUID(), UUID.randomUUID(), UUID.randomUUID(), 7, "{\"a\":\"b\"}")
        assertEquals(letter, GroupLetter.of(letter.signed(key), key.person))
        for (size in listOf(0, 81, GroupFormat.LARGEST_BOX + 1)) assertNull(GroupBox.of(ByteArray(size) { if (it == 0) 1 else 4 }))
    }
}

/** The same cases as in the iPhone app's GroupStateTests. */
class GroupStateTest {
    private val me = UUID.randomUUID()
    private val maya = UUID.randomUUID()
    private val theo = UUID.randomUUID()

    private fun cards(vararg people: UUID, key: Byte = 1, back: Set<UUID> = emptySet()) = people.map {
        GroupState.Listed(GroupCard(it, if (it == maya) "Maya" else "Theo", Bytes(byteArrayOf(4, key))), it == me, if (it in back) "later" else "first")
    }

    private fun GroupState.listed(vararg people: UUID, key: Byte = 1, back: Set<UUID> = emptySet(), today: String = "2027-01-01") =
        updated("Sunday crew", true, cards(*people, key = key, back = back), today)

    private fun group(vararg others: UUID = arrayOf(maya, theo)) =
        GroupState(UUID.randomUUID(), "", "tc", me, "2027-01-01").listed(me, *others)

    private fun own(outing: SharedOuting) = OwnOuting(outing, assertNotNull(outing.date).atTime(12, 0).toInstant(ZoneOffset.UTC).toEpochMilli())

    /** Sends everything there is to send, as a phone would. */
    private fun GroupState.sending(vararg originals: SharedOuting): Pair<GroupState, List<GroupState.Task>> {
        val tasks = tasks(Mine(originals.map(::own)))
        return tasks.fold(this) { state, task -> state.begun(task).let { (begun, revision) -> begun.finished(task, revision) } } to tasks
    }

    private fun GroupState.sent(vararg originals: SharedOuting) = sending(*originals).first

    private fun GroupState.tasks(vararg originals: SharedOuting) = tasks(Mine(originals.map(::own)))

    @Test
    fun `everybody gets what was chosen`() {
        val run = outing(me)
        var state = group().choosing(Choice(run = ShareChoice(heartRate = true)), maya)
        val (sent, tasks) = state.sending(run)
        assertEquals(setOf(maya to 150.0, theo to null), tasks.map { it.member to it.content?.heartRate }.toSet())
        assertEquals(setOf(run.meters), tasks.map { it.content?.meters }.toSet())
        assertTrue(sent.tasks(run).isEmpty())
        // Less for one, and nothing for the other.
        state = sent.choosing(null, maya).choosing(Choice(run = null), theo)
        val (changed, second) = state.sending(run)
        assertEquals(listOf(theo to false, maya to true), second.map { it.member to (it.content != null) })
        // Deleted here, so gone there.
        val (gone, third) = changed.sending()
        assertEquals(listOf(maya to null), third.map { it.member to it.content })
        assertTrue(gone.tasks().isEmpty())
    }

    @Test
    fun `nothing from before is sent`() {
        val state = GroupState(UUID.randomUUID(), "", "", me, "2027-01-16")
        val before = outing(me)
        val after = outing(me, daysAfter = 1)
        assertTrue(state.tasks(after).isEmpty(), "Nobody let them in yet")
        assertEquals(listOf(after.id), state.listed(me, maya).tasks(before, after).map { it.outing })
    }

    /** No answer came, so nobody knows whether the first one arrived. By then the owner wants it back. */
    @Test
    fun `a retry can't undo a withdrawal`() {
        val run = outing(me)
        var state = group(maya)
        val first = state.tasks(run).single()
        val (begun, old) = state.begun(first)
        val back = begun.tasks().single()
        assertNull(back.content)
        val (again, new) = begun.begun(back)
        assertTrue(new > old)
        // The first answer comes late.
        state = again.finished(first, old)
        assertEquals(1, state.tasks().size)
        assertTrue(state.finished(back, new).tasks().isEmpty())
    }

    @Test
    fun `revisions only go up`() {
        val now = Instant.ofEpochSecond(1_800_000_000)
        val task = group(maya).let { it.tasks(outing(me)).single() }
        val (one, first) = group(maya).begun(task, now)
        assertEquals(1_800_000_000_000, first)
        // The clock was set back.
        val (two, second) = one.begun(task, now.minusSeconds(1000))
        assertEquals(first + 1, second)
        val three = assertNotNull(two.skipped(task, first + 5000, now))
        assertEquals(first + 5001, three.begun(task, now).second)
        // A server that lies can't use the numbers up.
        assertNull(three.skipped(task, Long.MAX_VALUE, now))
    }

    @Test
    fun `someone with another key, or who was away, gets everything again`() {
        val run = outing(me)
        val state = group(maya).sent(run)
        assertTrue(state.others.none { it.isNew })
        val changed = state.listed(me, maya, key = 2)
        assertTrue(assertNotNull(changed.member(maya)).isNew)
        assertEquals(1, changed.tasks(run).size)
        // Someone new shows, and the first ones didn't.
        assertEquals(listOf(theo), changed.seen().listed(me, maya, theo, key = 2).members.filter { it.isNew }.map { it.id })
        assertEquals(listOf(maya), changed.sent(run).listed(me, key = 2).listed(me, maya, key = 2).tasks(run).map { it.member })
        // Back before this phone looked.
        val both = group().sent(run)
        assertEquals(listOf(run), both.shared(listOf(run)))
        val back = both.listed(me, maya, theo, back = setOf(maya))
        assertEquals(listOf(maya), back.members.filter { it.isNew }.map { it.id })
        assertEquals(listOf(maya), back.tasks(run).map { it.member })
    }

    /** Removed in January, and let in again later. What they did meanwhile stays theirs. */
    @Test
    fun `an owner who was away starts over`() {
        val before = outing(me)
        val after = outing(me, daysAfter = 9)
        val all = arrayOf(before, outing(me, daysAfter = 5), after)
        var state = group().sent(before).choosing(Choice(run = null), theo).sent(before)
        state = state.listed(me, maya, theo, back = setOf(me), today = after.day)
        assertEquals(after.day, state.since)
        assertTrue(state.shared(all.toList()).isEmpty())
        assertEquals(listOf(after.id to maya), state.tasks(*all).map { it.outing to it.member })
        assertTrue(state.tasks().isEmpty())
        state = state.sent(*all)
        assertEquals(listOf(after), state.shared(all.toList()))
        assertEquals(listOf(after.id), state.tasks(before).map { it.outing })
        assertEquals(listOf(after.id to null), state.copy(choice = Choice(run = null)).tasks(*all).map { it.outing to it.content })
    }

    @Test
    fun `the time without the group is never shared`() {
        assertEquals("2027-03-01", GroupState(UUID.randomUUID(), "", "", me, "2027-01-01").cameBack("2027-03-01").since)
        // The host says that they were in it all along, but the server didn't know them.
        val run = outing(me)
        val state = group().sent(run).removed().cameBack("2027-03-01").listed(me, maya, theo, today = "2027-03-02")
        assertEquals("2027-03-01", state.since)
        assertTrue(state.tasks(run).isEmpty())
        // Only a new key for the way there changes nothing.
        assertEquals("2027-03-01", state.cameBack("2027-04-01").since)
    }

    /** Not everything can be read. */
    @Test
    fun `what is only out of sight stays`() {
        val run = outing(me)
        val other = outing(me)
        val state = group().sent(run, other)
        val unsure = Mine(listOf(own(run)), kept = listOf(run, other, outing(me)).map(::own))
        assertTrue(state.tasks(unsure).isEmpty())
        assertTrue(state.tasks(Mine(emptyList(), kept = listOf(run, other).map(::own))).isEmpty())
        assertTrue(state.tasks(Mine(listOf(own(run)), kept = emptyList())).isEmpty())
        assertEquals(listOf(other.id, other.id), state.tasks(run).map { it.outing })
        // What the owner chooses still counts.
        val none = state.choosing(Choice(run = null), maya).tasks(unsure)
        assertEquals(setOf(run.id, other.id), none.map { it.outing }.toSet())
        assertTrue(none.all { it.member == maya && it.content == null })
        // Nobody new gets it.
        val sam = UUID.randomUUID()
        assertEquals(listOf(sam to run.id), state.listed(me, maya, theo, sam).tasks(unsure).map { it.member to it.outing })
    }

    /** They were away, and now no run can be read. */
    @Test
    fun `nothing from before goes out again when runs can't be read`() {
        val run = outing(me)
        val state = group().sent(run).listed(me, maya, theo, back = setOf(me), today = "2027-01-20")
        assertTrue(state.tasks(Mine(emptyList(), kept = listOf(own(run)))).isEmpty())
        // The day in it says otherwise, because the phone was elsewhere when it was made.
        assertTrue(state.tasks(Mine(emptyList(), kept = listOf(OwnOuting(run.copy(day = "2027-01-20"), own(run).at)))).isEmpty())
    }

    /** Deleted and taken back. Then the phone can't read its runs, and only knows that it was sent once. */
    @Test
    fun `a deleted run never goes out again`() {
        val run = outing(me)
        val unsure = Mine(emptyList(), kept = listOf(own(run)))
        val sent = group(maya).sent(run)
        assertTrue(sent.sent().tasks(unsure).isEmpty())
        // Nobody answered, so they may still have it.
        val asked = sent.begun(sent.tasks().single()).first
        assertNull(asked.tasks(unsure).single().content)
        // It is still taken back as soon as it's known, and when the owner chooses that.
        assertNull(asked.tasks().single().content)
        assertNull(asked.copy(choice = Choice(run = null)).tasks(unsure).single().content)
        // Someone who has it gets less when the owner chooses that.
        val more = group(maya).choosing(Choice(run = ShareChoice(heartRate = true)), maya).sent(run)
        assertNull(assertNotNull(more.choosing(null, maya).tasks(unsure).single().content).heartRate)
    }

    /** Someone has the heart rate, and the owner turns it off while the phone can't read its runs. */
    @Test
    fun `less goes out also without an answer`() {
        val run = outing(me)
        val other = outing(me)
        val unsure = Mine(emptyList(), kept = listOf(run, other).map(::own))
        var state = group(maya).copy(choice = Choice(run = ShareChoice(heartRate = true))).sent(run)
        // Nobody knows whether the other one arrived.
        state = state.begun(state.tasks(run, other).single()).first
        assertNull(state.tasks(unsure).single().content, "It could be there with the heart rate")
        state = state.copy(choice = Choice(run = ShareChoice()))
        repeat(2) {
            val less = state.tasks(unsure).first { it.outing == run.id }
            assertNull(assertNotNull(less.content).heartRate)
            // No answer comes.
            state = state.begun(less).first
        }
        // The server forgot everything of someone who left, so nothing is sent before
        // the phone knows that the run is still there.
        state = state.listed(me, maya, back = setOf(maya))
        assertTrue(state.tasks(unsure).isEmpty())
        assertEquals(2, state.tasks(run, other).size)
    }

    private fun GroupState.reads(
        number: Long, sent: SharedOuting?, id: UUID, revision: Long = 1, from: UUID = maya, to: UUID = me, group: UUID = this.id, isLastTry: Boolean = false,
    ) = reading(number, from, id, GroupLetter(group, to, id, revision, sent?.let { "file" }), sent, isLastTry)

    @Test
    fun `reads what others send`() {
        val run = outing(maya)
        val id = run.id
        val (state, reading) = group().reads(1, run, id)
        assertEquals(Reading.READ, reading)
        assertEquals(listOf("Maya"), state.outings.map { it.by.name })
        // An old one again, for someone else, from another group, as someone else, or as another one.
        for ((next, answer) in listOf(
            state.reads(6, run, id), state.reads(6, run, id, 2, to = theo), state.reads(6, run, id, 2, group = UUID.randomUUID()),
            state.reads(6, run, id, 2, from = theo), state.reads(6, run, UUID.randomUUID(), 2), state.reading(6, maya, id, null, null),
            state.reading(6, maya, id, GroupLetter(state.id, me, id, 2, "damaged"), null),
        )) {
            assertEquals(Reading.IGNORED, answer)
            assertEquals(state.copy(lastBox = 6), next)
        }
        // Taken back, and the old one can't come again. Also not after they left and came back.
        val (back, taken) = state.reads(7, null, id, 3)
        assertEquals(Reading.READ, taken)
        assertTrue(back.outings.isEmpty())
        val again = back.listed(me).listed(me, maya)
        assertEquals(Reading.IGNORED, again.reads(8, run, id, 3).second)
        assertEquals(Reading.READ, again.reads(8, run, id, 4).second)
    }

    @Test
    fun `leaving keeps only what protects the owner`() {
        val run = outing(maya)
        val mine = outing(me)
        var state = group().reads(1, run, run.id, 5).first.reads(2, null, run.id, 6).first.copy(choice = Choice(hike = null))
        val task = state.tasks(mine).first()
        val (begun, revision) = state.begun(task)
        state = begun.left("2027-01-20")
        assertTrue(state.members.isEmpty() && state.outings.isEmpty() && state.name.isEmpty() && !state.isIn)
        state = disk.decodeFromString<GroupState>(disk.encodeToString(state)).cameBack("2027-02-01").listed(me, maya, theo, back = setOf(me), today = "2027-02-01")
        assertNull(state.choice.hike)
        assertEquals(Reading.IGNORED, state.reads(3, run, run.id, 5).second)
        assertEquals(Reading.READ, state.reads(4, run, run.id, 7).second)
        assertTrue(state.tasks(mine).isEmpty())
        assertTrue(state.begun(task, Instant.ofEpochSecond(1)).second > revision)
    }

    @Test
    fun `a host who leaves someone out for a moment erases nothing`() {
        val run = outing(maya)
        val state = group().reads(1, run, run.id).first.listed(me, theo)
        assertTrue(state.outings.isEmpty())
        assertEquals(listOf(run.id), state.listed(me, maya, theo).outings.map { it.id })
    }

    @Test
    fun `member history uses only this groups shared activity`() {
        val first = outing(maya)
        val last = outing(maya, daysAfter = 3)
        val other = outing(theo, id = first.id)
        val mine = outing(me)
        val state = group().reads(1, first, first.id).first.reads(2, other, other.id, from = theo).first.reads(3, last, last.id).first
        val history = MemberHistory(state, maya, Activity.RUN, listOf(mine))
        assertEquals(listOf(last.key, first.key), history.outings.map { it.key })
        assertEquals(2, history.days)
        assertEquals(first.seconds + last.seconds, history.seconds)
        assertEquals(first.meters, history.longest)
        assertTrue(MemberHistory(state, maya, Activity.HIKE, emptyList()).outings.isEmpty())
        assertTrue(MemberHistory(state, me, Activity.RUN, listOf(mine)).outings.isEmpty())
        assertEquals(listOf(mine.showing(ShareChoice())), MemberHistory(state.sending(mine).first, me, Activity.RUN, listOf(mine)).outings)
    }

    /** The sender chooses the id, so two can have the same. */
    @Test
    fun `two can send the same id`() {
        val mayas = outing(maya)
        val theos = outing(theo, id = mayas.id)
        val state = group().reads(1, mayas, mayas.id).first.reads(2, theos, mayas.id, from = theo).first
        assertEquals(2, state.outings.size)
        val board = Leaderboard(state.outings, listOf(maya, theo), Activity.RUN, Leaderboard.Kind.DISTANCE, Leaderboard.Span.ALL)
        assertTrue(board.places.all { it.amount > 0 && it.rank == 1 })
        assertEquals(listOf(mayas.key), state.reads(3, null, mayas.id, 2, from = theo).first.outings.map { it.key })
    }

    @Test
    fun `waits for someone who just joined`() {
        val run = outing(maya)
        val (state, reading) = group(theo).reads(5, run, run.id)
        assertEquals(Reading.UNKNOWN_SENDER, reading)
        assertEquals(0, state.lastBox)
        assertEquals(Reading.READ, state.listed(me, theo, maya).reads(5, run, run.id, isLastTry = true).second)
        // Someone who was removed doesn't hold up the others.
        val (after, last) = state.reads(6, run, run.id, 9, from = UUID.randomUUID(), isLastTry = true)
        assertEquals(Reading.IGNORED, last)
        assertEquals(6, after.lastBox)
    }

    @Test
    fun `comes back from a file`() {
        val run = outing(maya)
        val state = group().choosing(Choice(hike = null), theo).sent(outing(me)).reads(1, run, run.id).first
        assertEquals(state, disk.decodeFromString<GroupState>(disk.encodeToString(state)))
    }

    @Test
    fun `adds up a month`() {
        val runs = listOf(
            outing(maya), outing(maya, daysAfter = 3), outing(theo, daysAfter = 1),
            // In February, and by someone who left.
            outing(theo, daysAfter = 30), outing(UUID.randomUUID()),
        )
        val month = Leaderboard.Span.month(LocalDate.of(2027, 1, 31))
        val january = Leaderboard(runs + runs, listOf(me, maya, theo), Activity.RUN, Leaderboard.Kind.DISTANCE, month)
        assertEquals(listOf(maya to 1, theo to 2, me to 3), january.places.map { it.id to it.rank })
        assertEquals(10_400.0, january.places[0].amount)
        assertEquals(0.5, january.places[1].share)
        val all = Leaderboard(runs, listOf(me, maya, theo), Activity.RUN, Leaderboard.Kind.DISTANCE, Leaderboard.Span.ALL)
        assertEquals(listOf(1, 1, 3), all.places.map { it.rank })
        assertEquals(3, all.rank(me))
        assertEquals(0.0, Leaderboard(runs, listOf(maya), Activity.HIKE, Leaderboard.Kind.CLIMB, Leaderboard.Span.ALL).places.single().share)
        assertFalse(Leaderboard(emptyList(), emptyList(), Activity.RUN, Leaderboard.Kind.CLIMB, Leaderboard.Span.ALL).places.isNotEmpty())
    }
}
