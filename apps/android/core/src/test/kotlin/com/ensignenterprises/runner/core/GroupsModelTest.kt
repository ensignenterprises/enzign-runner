package com.ensignenterprises.runner.core

import com.ensignenterprises.runner.core.friends.SharedOuting
import com.ensignenterprises.runner.core.friends.ShareChoice
import com.ensignenterprises.runner.core.groups.GroupDoor
import com.ensignenterprises.runner.core.groups.GroupException
import com.ensignenterprises.runner.core.groups.GroupInvite
import com.ensignenterprises.runner.core.groups.GroupLink
import com.ensignenterprises.runner.core.groups.GroupProblem
import com.ensignenterprises.runner.core.groups.GroupState
import com.ensignenterprises.runner.core.groups.GroupsModel
import com.ensignenterprises.runner.core.groups.GroupsView
import com.ensignenterprises.runner.core.groups.SecretStore
import com.ensignenterprises.runner.core.recording.Activity
import com.ensignenterprises.runner.core.recording.RecordingShelf
import com.ensignenterprises.runner.core.recording.RoutePoint
import com.ensignenterprises.runner.core.recording.RunRecorder
import com.ensignenterprises.runner.core.recording.SavedRun
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.CoroutineStart
import kotlinx.coroutines.launch
import kotlinx.coroutines.test.StandardTestDispatcher
import kotlinx.coroutines.test.TestScope
import kotlinx.coroutines.test.runTest
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import kotlinx.serialization.json.put
import org.junit.jupiter.api.io.TempDir
import java.io.File
import java.io.IOException
import java.time.Instant
import java.time.ZoneOffset
import java.util.Base64
import java.util.TimeZone
import java.util.UUID
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFailsWith
import kotlin.test.assertFalse
import kotlin.test.assertNotEquals
import kotlin.test.assertNotNull
import kotlin.test.assertNull
import kotlin.test.assertTrue

/** A server as docs/groups.md describes it. It knows callers by their tunnel key. */
private class FakeServer {
    class Box(val number: Long, val from: UUID, val to: UUID, val outing: UUID, val revision: Long, val body: ByteArray)

    class Person(val card: JsonElement, var tunnel: String, var since: String = "first")

    var id: UUID = UUID.randomUUID()
    var address = "group"
    val people = mutableMapOf<UUID, Person>()
    var host: UUID? = null
    val isIn = mutableSetOf<UUID>()
    val boxes = mutableListOf<Box>()
    var isOff = false

    /** As when its disk fails. */
    var refusesCards = false

    /** The answer to a goodbye takes until this is done. */
    var holdDelete: CompletableDeferred<Unit>? = null
    var lostAnswers = 0
    var partSize = 100
    val log = mutableListOf<String>()
    private var count = 0L

    fun answer(tunnel: String, method: String, path: String, body: ByteArray): GroupLink.Answer {
        if (isOff) throw IOException("Nobody there")
        log += "$method ${path.substringBefore('?').split('/').take(3).joinToString("/")}"
        val answer = handle(tunnel, method, path, body)
        if (method == "PUT" && lostAnswers > 0) {
            lostAnswers -= 1
            throw IOException("Cut off")
        }
        return answer
    }

    private fun json(status: Int = 200, value: JsonElement = JsonNull) = GroupLink.Answer(status, value.toString().encodeToByteArray())

    private fun entry(id: UUID) = buildJsonObject {
        val person = people.getValue(id)
        put("card", person.card)
        put("since", person.since)
        if (id == host) put("host", true)
    }

    private fun handle(tunnel: String, method: String, path: String, body: ByteArray): GroupLink.Answer {
        val way = path.substringBefore('?').split('/').drop(2)
        val query = path.substringAfterLast('=', "").toLongOrNull() ?: 0
        if (way == listOf("join")) {
            val request = Json.parseToJsonElement(body.decodeToString()).jsonObject
            if (request.getValue("code").jsonPrimitive.content != "CODE") return json(403)
            val card = request.getValue("card")
            val text = Json.parseToJsonElement(card.jsonObject.getValue("card").jsonPrimitive.content).jsonObject
            val caller = UUID.fromString(text.getValue("id").jsonPrimitive.content)
            people[caller] = Person(card, tunnel)
            if (host == null) {
                host = caller
                isIn += caller
            }
            return json(value = buildJsonObject {
                put("group", id.toString().uppercase())
                put("address", address)
                put("isIn", caller in isIn)
            })
        }
        val caller = people.entries.firstOrNull { it.value.tunnel == tunnel }?.key ?: return json(401)
        if (method == "GET" && way == listOf("group")) {
            return json(value = buildJsonObject {
                put("id", id.toString())
                put("name", "Sunday crew")
                put("isIn", caller in isIn)
                if (caller in isIn) put("members", JsonArray(isIn.map(::entry)))
                if (caller == host) put("waiting", JsonArray((people.keys - isIn).map(::entry)))
            })
        }
        if (method == "DELETE") {
            val gone = UUID.fromString(way[1])
            if (caller != host && caller != gone) return json(403)
            forget(gone)
            return json(204)
        }
        if (caller !in isIn) return json(403)
        return when (method to way[0]) {
            "GET" to "boxes" -> {
                val mine = boxes.filter { it.to == caller && it.number > query }.sortedBy { it.number }
                json(value = buildJsonObject {
                    put("more", mine.size > partSize)
                    put("boxes", JsonArray(mine.take(partSize).map {
                        buildJsonObject {
                            put("number", it.number)
                            put("from", it.from.toString())
                            put("outing", it.outing.toString())
                            put("revision", it.revision)
                            put("box", Base64.getEncoder().encodeToString(it.body))
                        }
                    }))
                })
            }
            "PUT" to "boxes" -> {
                val to = UUID.fromString(way[1])
                val outing = UUID.fromString(way[2])
                if (to !in isIn) return json(404)
                val old = boxes.firstOrNull { it.from == caller && it.to == to && it.outing == outing }
                if (old != null && query <= old.revision) return json(409, JsonObject(mapOf("latest" to JsonPrimitive(old.revision))))
                boxes.remove(old)
                count += 1
                boxes += Box(count, caller, to, outing, query, body)
                json(204)
            }
            "PUT" to "card" -> if (refusesCards) json(500) else json(204).also { people[caller] = Person(Json.parseToJsonElement(body.decodeToString()), tunnel, people.getValue(caller).since) }
            "POST" to "members" -> if (caller == host) json(204).also { isIn += UUID.fromString(way[1]) } else json(403)
            "POST" to "invites" -> json(value = JsonObject(mapOf("link" to JsonPrimitive("enzign-runner://join?addr=a&code=CODE"))))
            else -> json(400)
        }
    }

    fun forget(id: UUID) {
        isIn -= id
        people -= id
        boxes.removeAll { it.from == id || it.to == id }
    }
}

private class FakeDoor(private val server: FakeServer) : GroupDoor {
    override fun newKey() = UUID.randomUUID().toString().let { it to "nodekey:$it" }

    override fun link(address: String, secret: String) = object : GroupLink {
        private var isClosed = false

        override suspend fun send(method: String, path: String, body: ByteArray, seconds: Int): GroupLink.Answer {
            if (isClosed) throw IOException("Closed")
            if (method == "DELETE") server.holdDelete?.await()?.let { return GroupLink.Answer(401, ByteArray(0)) }
            return server.answer(secret, method, path, body)
        }

        override fun close() {
            isClosed = true
        }
    }
}

private class FakeSecrets : SecretStore {
    val all = mutableMapOf<String, ByteArray>()
    var isLocked = false

    override fun read(name: String) = if (isLocked) throw IOException("Locked") else all[name]

    override fun write(name: String, secret: ByteArray) {
        if (isLocked) throw IOException("Locked")
        all[name] = secret
    }

    override fun remove(name: String) {
        all -= name
    }
}

class GroupsModelTest {
    @Test
    fun `the name shortcut shows the group name even after sending as someone else`() {
        val first = GroupState(UUID.randomUUID(), "", "tc", UUID.randomUUID(), "2027-01-01").copy(called = "Rae")
        val second = first.copy(id = UUID.randomUUID())
        val view = GroupsView(name = "Alex")
        assertEquals("Alex", view.commonName)
        assertEquals("Rae", view.copy(groups = listOf(first, second)).commonName)
        assertNull(view.copy(groups = listOf(first, second.copy(called = "Lee"))).commonName)
    }

    @TempDir
    lateinit var folder: File
    private val server = FakeServer()
    private val invite = GroupInvite("invite", "CODE")

    private inner class Phone(val name: String, private val test: TestScope) {
        val home = File(folder, name)
        val secrets = FakeSecrets()
        val shelf = RecordingShelf(File(home, "runs"))
        var groups = opened()

        private fun opened(): GroupsModel {
            val dispatcher = StandardTestDispatcher(test.testScheduler)
            return GroupsModel(File(home, "groups"), FakeDoor(server), secrets, shelf, CoroutineScope(test.backgroundScope.coroutineContext + dispatcher), dispatcher)
        }

        /** The app was closed and opened again. */
        fun restart() {
            groups = opened()
        }

        val view get() = groups.view.value
        val group get() = view.groups.single()
        val outings get() = group.outings

        suspend fun join() = groups.join(invite, name)

        /** A finished run of 40 minutes, now or in the past. */
        fun run(daysAgo: Long = 0, hoursAgo: Long = 0, activity: Activity = Activity.RUN): SavedRun {
            val id = UUID.randomUUID()
            val start = Instant.now().minusSeconds(daysAgo * 86_400 + hoursAgo * 3600)
            shelf.journal(id).use { journal ->
                journal.add(RunRecorder.Event.Started(activity, start.toEpochMilli()))
                for (second in 0..2400) {
                    journal.add(RunRecorder.Event.Location(RoutePoint(second.toDouble(), 30 + second * 3 / 111_195.0, -40.0, 100.0, 5.0, 3.0)))
                }
                journal.add(RunRecorder.Event.Finished(2400.0))
                journal.sync()
            }
            return shelf.finished().first { it.id == id.toString() }
        }
    }

    /** A host and a member who was let in. */
    private suspend fun TestScope.two(): Pair<Phone, Phone> {
        val host = Phone("Rae", this)
        val maya = Phone("Maya", this)
        val id = host.join()
        maya.join()
        maya.groups.syncAll()
        assertFalse(maya.group.isIn)
        host.groups.syncAll()
        assertTrue(host.group.isHost)
        val waiting = host.view.waiting.getValue(id).single()
        assertEquals("Maya", waiting.name)
        host.groups.approve(waiting.id, id)
        assertEquals(emptyList(), host.view.waiting[id])
        maya.groups.syncAll()
        assertTrue(maya.group.isIn)
        assertEquals("Sunday crew", maya.group.name)
        return host to maya
    }

    @Test
    fun `a run goes from one phone to another, and is taken back`() = runTest {
        val (host, maya) = two()
        val run = maya.run()
        maya.run(daysAgo = 3)
        maya.groups.syncAll()
        host.groups.syncAll()
        // Only from the day they joined on, and only the time and the numbers.
        val got = host.outings.single()
        assertEquals("Maya", got.by.name)
        assertEquals(Math.round(run.distance).toDouble(), assertNotNull(got.meters), 60.0)
        assertFalse(got.hasMap)
        assertEquals(listOf(got.id), maya.group.shared(maya.view.sent).map { it.id })
        // Nothing new, so nothing goes out.
        server.log.clear()
        maya.groups.syncAll()
        assertTrue(server.log.all { it.startsWith("GET") })
        maya.shelf.remove(UUID.fromString(run.id))
        maya.groups.syncAll()
        host.groups.syncAll()
        assertTrue(host.outings.isEmpty())
    }

    @Test
    fun `nothing is taken back while runs can't be read`() = runTest {
        val (host, maya) = two()
        val run = maya.run()
        maya.groups.syncAll()
        // Something is wrong with the folder.
        val runs = File(maya.home, "runs")
        assertTrue(runs.renameTo(File(maya.home, "aside")) && runs.createNewFile())
        maya.groups.syncAll()
        host.groups.syncAll()
        assertEquals(1, host.outings.size)
        assertTrue(runs.delete() && File(maya.home, "aside").renameTo(runs))
        // The same numbers under the same id, also after a restart.
        val before = maya.view.sent.single()
        maya.restart()
        maya.groups.syncAll()
        assertEquals(before, maya.view.sent.single())
        assertNotNull(run)
    }

    @Test
    fun `what someone chooses not to share stays here`() = runTest {
        val (host, maya) = two()
        maya.run()
        maya.run(activity = Activity.HIKE)
        maya.groups.change(maya.group.id) { it.copy(choice = GroupState.Choice(run = null, hike = ShareChoice())) }
        maya.restart()
        maya.groups.syncAll()
        host.groups.syncAll()
        assertEquals(listOf(Activity.HIKE), host.outings.map { it.activity })
        assertEquals(1, maya.view.sent.size, "Nobody has the run, so its numbers aren't decided")
    }

    private suspend fun Phone.chooses(choice: ShareChoice) = groups.change(group.id) { it.copy(choice = GroupState.Choice(run = choice, hike = choice)) }

    @Test
    fun `a map goes to who should see it, without the start and finish`() = runTest {
        val (host, maya) = two()
        maya.chooses(ShareChoice().withFlyover(true))
        val run = maya.run()
        maya.run(activity = Activity.HIKE)
        maya.groups.syncAll()
        host.groups.syncAll()
        val (hikes, runs) = host.outings.partition { it.activity == Activity.HIKE }
        // This phone doesn't know trails, and a recording of a hike is never sent.
        assertFalse(hikes.single().hasMap)
        val got = runs.single()
        assertTrue(got.hasMap && got.hasFlyover)
        assertTrue(assertNotNull(got.meters) < run.distance - 400)
        assertTrue(got.map.flatten().all { it.latitude > 30 + 200 / 111_195.0 })
        // Taken back to only the time. The numbers stay those of the map.
        maya.chooses(ShareChoice())
        maya.restart()
        maya.groups.syncAll()
        host.groups.syncAll()
        val less = host.outings.first { it.activity == Activity.RUN }
        assertFalse(less.hasMap)
        assertEquals(got.meters, less.meters)
        // The same key after a restart.
        maya.chooses(ShareChoice(map = true))
        maya.groups.syncAll()
        host.groups.syncAll()
        assertEquals(got.map, host.outings.first { it.activity == Activity.RUN }.map)
    }

    /** Its whole distance is out there, and would tell how much a map hides. */
    @Test
    fun `a run that was sent without a map never gets one`() = runTest {
        val (host, maya) = two()
        val run = maya.run()
        maya.groups.syncAll()
        maya.chooses(ShareChoice(map = true))
        maya.groups.syncAll()
        host.groups.syncAll()
        assertFalse(host.outings.single().hasMap)
        val parcel = assertNotNull(maya.groups.parcel(run, ShareChoice(map = true)))
        assertTrue(parcel.isMapLocked && !parcel.outing.hasMap)
        assertEquals(host.outings.single().meters, parcel.outing.meters)
    }

    @Test
    fun `a run goes to a friend as a file`() = runTest {
        val rae = Phone("Rae", this)
        val theo = Phone("Theo", this)
        val run = rae.run()
        val choice = ShareChoice(map = true)
        // Looking at it decides nothing.
        val whole = assertNotNull(rae.groups.parcel(run, ShareChoice()))
        assertFalse(whole.outing.hasMap)
        val parcel = assertNotNull(rae.groups.parcel(run, choice))
        assertTrue(parcel.outing.hasMap && parcel.canShowMap && !parcel.isMapLocked && parcel.hidden > 400)
        assertNull(rae.groups.file(parcel, "  ") { it }, "Nobody knows who it is from")
        // A full phone decides nothing either.
        assertNull(rae.groups.file(whole, "Rae") { null as String? })
        assertTrue(rae.view.sent.isEmpty())
        val file = assertNotNull(rae.groups.file(parcel, "Rae") { it })
        assertEquals("Rae", rae.view.name)
        assertEquals(choice, rae.groups.lastChoice(Activity.RUN))
        // An older page is still open, with the numbers of the whole run.
        assertNull(rae.groups.file(whole, "Rae") { it })

        assertEquals(null to GroupsModel.FileProblem.OWN, rae.groups.open(file))
        assertEquals(null to GroupsModel.FileProblem.UNREADABLE, theo.groups.open("{}"))
        val key = assertNotNull(theo.groups.open(file).first)
        // Twice is once, also after a restart.
        theo.groups.open(file)
        theo.restart()
        assertTrue(theo.groups.load())
        assertEquals(listOf(key), theo.view.friends.map { it.key })
        assertTrue(theo.view.friends.single().hasMap)
        theo.groups.removeFriends(key)
        assertTrue(theo.view.friends.isEmpty())
    }

    /** They mistyped it. Results they sent before have the new name, too. */
    @Test
    fun `someone takes another name`() = runTest {
        val (host, maya) = two()
        val run = maya.run()
        maya.groups.syncAll()
        host.groups.syncAll()
        // The group is off. The new name shows on this phone already, also after a restart.
        server.isOff = true
        assertTrue(maya.groups.callMe(" Mia\n"))
        assertFalse(maya.groups.callMe("  "))
        maya.restart()
        maya.groups.syncAll()
        assertEquals("Mia", maya.group.myName)
        assertEquals("Mia", maya.view.name)
        server.isOff = false
        maya.groups.syncAll()
        host.groups.syncAll()
        assertEquals("Mia", host.outings.single().by.name)
        assertEquals("Mia", host.group.others.single().name)
        assertEquals("Mia", assertNotNull(maya.groups.parcel(run, ShareChoice())).outing.by.name)
        // Only once.
        server.log.clear()
        maya.groups.syncAll()
        assertTrue(server.log.none { it.startsWith("PUT") })
        // The server has a problem of its own. Results don't wait, and it is tried again.
        server.refusesCards = true
        maya.run()
        assertTrue(maya.groups.callMe("Maya"))
        maya.groups.syncAll()
        assertEquals(2, server.boxes.size)
        server.refusesCards = false
        maya.groups.syncAll()
        host.groups.syncAll()
        assertEquals("Maya", host.group.others.single().name)
        // The phone is full. It says so, and doesn't claim that it worked.
        val file = File(maya.home, "groups/group-${maya.group.id}.json")
        val kept = file.readBytes()
        assertTrue(file.delete() && file.mkdir() && File(file, "x").createNewFile())
        assertFalse(maya.groups.callMe("Mo"))
        assertEquals(GroupProblem.STORAGE, maya.view.problems[maya.group.id])
        assertTrue(file.deleteRecursively())
        file.writeBytes(kept)
    }

    /** Someone who waits isn't allowed to, so it goes out once they are in. */
    @Test
    fun `a new name waits for the host`() = runTest {
        val host = Phone("Rae", this)
        val maya = Phone("Mya", this)
        val id = host.join()
        maya.join()
        assertTrue(maya.groups.callMe("Maya"))
        assertEquals("Maya", maya.group.myName)
        host.groups.syncAll()
        host.groups.approve(host.view.waiting.getValue(id).single().id, id)
        maya.groups.syncAll()
        host.groups.syncAll()
        assertEquals("Maya", host.group.others.single().name)
    }

    @Test
    fun `a lost answer does no harm`() = runTest {
        val (host, maya) = two()
        val run = maya.run()
        server.lostAnswers = 1
        maya.groups.syncAll()
        assertEquals(GroupProblem.UNREACHABLE, maya.view.problems[maya.group.id])
        // The server has it, but the owner deleted it by now.
        maya.shelf.remove(UUID.fromString(run.id))
        maya.groups.syncAll()
        assertNull(maya.view.problems[maya.group.id])
        host.groups.syncAll()
        assertTrue(host.outings.isEmpty())
        assertEquals(1, server.boxes.size)
    }

    @Test
    fun `many come in parts, and damaged or made up ones are skipped`() = runTest {
        val (host, maya) = two()
        server.partSize = 2
        repeat(5) { maya.run() }
        maya.groups.syncAll()
        server.boxes[1] = server.boxes[1].let { FakeServer.Box(it.number, it.from, it.to, it.outing, it.revision, "x".encodeToByteArray()) }
        // The box of one outing as another one, and as from someone else.
        server.boxes[2] = server.boxes[2].let { FakeServer.Box(it.number, it.from, it.to, UUID.randomUUID(), it.revision, it.body) }
        server.boxes[3] = server.boxes[3].let { FakeServer.Box(it.number, UUID.randomUUID(), it.to, it.outing, it.revision, it.body) }
        host.groups.syncAll()
        assertEquals(2, host.outings.size)
        assertEquals(5, host.group.lastBox)
        assertNull(host.view.problems[host.group.id])
    }

    @Test
    fun `someone who is removed hears it, and shares nothing from before when they are back`() = runTest {
        val (host, maya) = two()
        maya.run()
        maya.groups.syncAll()
        host.groups.syncAll()
        val person = host.group.others.single().id
        host.groups.remove(person, host.group.id)
        assertTrue(host.group.others.isEmpty() && host.outings.isEmpty())
        maya.groups.syncAll()
        assertEquals(GroupProblem.REMOVED, maya.view.problems[maya.group.id])
        maya.join()
        assertNull(maya.view.problems[maya.group.id])
        assertEquals(person, maya.group.me)
    }

    @Test
    fun `leaving is over at once, and the server hears it later`() = runTest {
        val (host, maya) = two()
        val id = maya.group.id
        server.isOff = true
        maya.groups.leave(id)
        assertTrue(maya.view.groups.isEmpty())
        testScheduler.runCurrent()
        assertTrue("tunnel-$id" in maya.secrets.all)
        assertEquals(2, server.people.size)
        maya.restart()
        assertTrue(maya.groups.load())
        assertTrue(maya.view.groups.isEmpty())
        server.isOff = false
        maya.groups.syncAll()
        testScheduler.runCurrent()
        assertEquals(1, server.people.size)
        assertFalse("tunnel-$id" in maya.secrets.all)
        assertTrue(maya.join() == id && maya.view.groups.size == 1)
        assertNotNull(host)
    }

    /** Anyone can make an invite that claims to be for a group someone is in. */
    @Test
    fun `an invite can't take the place of a group`() = runTest {
        val (_, maya) = two()
        val key = maya.secrets.all.getValue("tunnel-${maya.group.id}")
        server.address = "elsewhere"
        assertEquals(GroupProblem.REFUSED, assertFailsWith<GroupException> { maya.join() }.problem)
        assertEquals("group", maya.group.address)
        assertTrue(key.contentEquals(maya.secrets.all.getValue("tunnel-${maya.group.id}")))
    }

    @Test
    fun `an old invite says so`() = runTest {
        val phone = Phone("Maya", this)
        assertEquals(GroupProblem.USED_INVITE, assertFailsWith<GroupException> { phone.groups.join(GroupInvite("a", "OLD"), "Maya") }.problem)
        server.isOff = true
        assertEquals(GroupProblem.UNREACHABLE, assertFailsWith<GroupException> { phone.join() }.problem)
        assertTrue(phone.view.groups.isEmpty())
        // The name stays for the next try.
        assertEquals("Maya", phone.view.name)
    }

    /** A new key each time would make this phone someone else each time. */
    @Test
    fun `keys that can't be read are never replaced`() = runTest {
        val phone = Phone("Maya", this)
        assertTrue(phone.groups.load())
        val before = phone.secrets.all.toMap()
        phone.restart()
        phone.secrets.isLocked = true
        assertFalse(phone.groups.load())
        assertEquals(GroupProblem.STORAGE, assertFailsWith<GroupException> { phone.join() }.problem)
        phone.secrets.isLocked = false
        assertTrue(phone.groups.load())
        assertEquals(before, phone.secrets.all)
        phone.join()
        // Losing one isn't the first use of the app.
        for (name in listOf("signing", "locking")) {
            phone.restart()
            val lost = assertNotNull(phone.secrets.all.remove(name))
            assertFalse(phone.groups.load())
            assertTrue(phone.view.isLocked)
            assertFalse(name in phone.secrets.all)
            phone.secrets.all[name] = lost
            assertTrue(phone.groups.load())
            assertFalse(phone.view.isLocked)
        }
        phone.restart()
        phone.secrets.all["signing"] = ByteArray(97)
        assertFalse(phone.groups.load())
        assertEquals(97, phone.secrets.all.getValue("signing").size)
    }

    /** Without the book, a run could go out again with other numbers. */
    @Test
    fun `a damaged book sends nothing from before`() = runTest {
        val (host, maya) = two()
        maya.run()
        maya.groups.syncAll()
        val file = File(maya.home, "groups/sent.json")
        file.writeText("{")
        maya.restart()
        maya.groups.syncAll()
        host.groups.syncAll()
        assertTrue(host.outings.isEmpty(), "The group's copy is taken back, because nobody could do that later")
        assertTrue(File(file.path + ".damaged").exists())
        assertNotEquals("{", file.readText())
    }

    @Test
    fun `the day of a run is the phone's`() = runTest {
        val (host, maya) = two()
        maya.run()
        maya.groups.syncAll()
        host.groups.syncAll()
        assertEquals(SharedOuting.day(Instant.now()), host.outings.single().day)
    }

    /** Late in the evening, someone records a run. They join the next day, and travel east. */
    @Test
    fun `another time zone brings no run from before`() = runTest {
        val before = TimeZone.getDefault()
        try {
            // A place where it is just after midnight, so an hour ago was yesterday.
            val now = Instant.now().atOffset(ZoneOffset.UTC)
            val midnight = (5 - now.hour * 60 - now.minute + 720).mod(1440) - 720
            fun zone(later: Int) = TimeZone.getTimeZone(ZoneOffset.ofTotalSeconds((midnight + later) * 60))
            TimeZone.setDefault(zone(0))
            val (host, maya) = two()
            maya.run(hoursAgo = 1)
            maya.groups.syncAll()
            assertTrue(maya.view.sent.isEmpty())
            // Three hours to the east, an hour ago was today.
            TimeZone.setDefault(zone(180))
            maya.groups.syncAll()
            assertTrue(maya.view.sent.isEmpty())
            // A run from after they joined goes out, also when it is still yesterday where
            // they are by then. And it stays, wherever they go.
            maya.run()
            TimeZone.setDefault(zone(-300))
            maya.groups.syncAll()
            assertEquals(1, maya.view.sent.size)
            host.groups.syncAll()
            assertEquals(1, host.outings.size)
            TimeZone.setDefault(zone(0))
            maya.groups.syncAll()
            host.groups.syncAll()
            assertEquals(1, host.outings.size)
        } finally {
            TimeZone.setDefault(before)
        }
    }

    /** The goodbye of the last time must not take the new key with it. */
    @Test
    fun `coming back while the goodbye is on its way`() = runTest {
        val (_, maya) = two()
        val id = maya.group.id
        server.isOff = true
        maya.groups.leave(id)
        testScheduler.runCurrent()
        server.isOff = false
        backgroundScope.launch { maya.groups.syncAll() }
        assertEquals(id, maya.join())
        testScheduler.runCurrent()
        assertTrue("tunnel-$id" in maya.secrets.all)
        maya.restart()
        maya.groups.syncAll()
        assertNull(maya.view.problems[id])
        assertEquals(1, maya.view.groups.size)
    }

    @Test
    fun `joining goes on when its page closes`() = runTest {
        val phone = Phone("Maya", this)
        val page = backgroundScope.launch(start = CoroutineStart.UNDISPATCHED) { phone.join() }
        assertTrue(phone.view.isJoining)
        page.cancel()
        testScheduler.runCurrent()
        assertFalse(phone.view.isJoining)
        assertEquals(phone.group.id, phone.groups.joined.value)
    }

    @Test
    fun `leaving without room changes nothing`() = runTest {
        val (host, maya) = two()
        val id = maya.group.id
        val groups = File(maya.home, "groups")
        val aside = File(maya.home, "aside")
        assertTrue(groups.renameTo(aside) && groups.createNewFile())
        assertFalse(maya.groups.leave(id))
        assertEquals(GroupProblem.STORAGE, maya.view.problems[id])
        assertTrue(groups.delete() && aside.renameTo(groups))
        // It still works, and can be left later.
        maya.run()
        maya.groups.syncAll()
        host.groups.syncAll()
        assertEquals(1, host.outings.size)
        assertTrue(maya.groups.leave(id))
        assertTrue(maya.view.groups.isEmpty())
    }

    /** Nobody knows anymore what was switched off. */
    @Test
    fun `a group whose file is damaged shares nothing until its owner chooses`() = runTest {
        val (_, maya) = two()
        val id = maya.group.id
        maya.groups.change(id) { it.copy(choice = GroupState.Choice(run = null)) }
        File(maya.home, "groups/group-$id.json").writeText("{")
        maya.run()
        maya.restart()
        maya.join()
        maya.groups.syncAll()
        assertEquals(GroupState.Choice(null, null), maya.group.choice)
        assertTrue(maya.view.sent.isEmpty() && server.boxes.isEmpty())
    }

    /** They leave, come back and leave again, and only then the first goodbye gets its answer. */
    @Test
    fun `an old goodbye doesn't end a newer one`() = runTest {
        val (_, maya) = two()
        val id = maya.group.id
        val answer = CompletableDeferred<Unit>()
        server.holdDelete = answer
        maya.groups.leave(id)
        testScheduler.runCurrent()
        maya.join()
        server.holdDelete = null
        server.isOff = true
        maya.groups.leave(id)
        testScheduler.runCurrent()
        answer.complete(Unit)
        testScheduler.runCurrent()
        assertTrue("tunnel-$id" in maya.secrets.all, "It still has to say the second goodbye")
        server.isOff = false
        maya.groups.syncAll()
        testScheduler.runCurrent()
        assertEquals(1, server.people.size)
        assertFalse("tunnel-$id" in maya.secrets.all)
    }

    /** Without its key a group can't be reached, but what is shared there can still be chosen. */
    @Test
    fun `a missing tunnel key says so, and choices still count`() = runTest {
        val (host, maya) = two()
        val id = maya.group.id
        maya.secrets.all -= "tunnel-$id"
        maya.restart()
        maya.groups.syncAll()
        assertEquals(GroupProblem.REMOVED, maya.view.problems[id])
        maya.groups.change(id) { it.copy(choice = GroupState.Choice(run = null)) }
        maya.run()
        maya.join()
        maya.groups.syncAll()
        host.groups.syncAll()
        assertNull(maya.view.problems[id])
        assertTrue(maya.group.isIn && host.outings.isEmpty())
    }
}
