package com.ensignenterprises.runner.core

import com.ensignenterprises.runner.core.analysis.RunAnalysis
import com.ensignenterprises.runner.core.friends.LockingKey
import com.ensignenterprises.runner.core.friends.OwnOuting
import com.ensignenterprises.runner.core.friends.P256
import com.ensignenterprises.runner.core.friends.SentBook
import com.ensignenterprises.runner.core.friends.ShareChoice
import com.ensignenterprises.runner.core.friends.SharedOuting
import com.ensignenterprises.runner.core.friends.SigningKey
import com.ensignenterprises.runner.core.friends.cleaned
import com.ensignenterprises.runner.core.recording.Activity
import com.ensignenterprises.runner.core.recording.SavedRun
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import java.time.Instant
import java.time.ZoneOffset
import java.util.Base64
import java.util.UUID
import kotlin.test.Test
import kotlin.test.assertContentEquals
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertNotEquals
import kotlin.test.assertNotNull
import kotlin.test.assertNull
import kotlin.test.assertTrue

/** A made-up run or hike of someone. */
internal fun outing(
    by: UUID, id: UUID = UUID.randomUUID(), daysAfter: Long = 0, activity: Activity = Activity.RUN, meters: Double = 5200.0, name: String = "X",
): SharedOuting {
    val run = SyntheticRun(listOf(Leg(meters / 2, 0.02, 3.0), Leg(meters / 2, -0.02, 3.2)), activity).recording()
        .let { it.copy(startedAt = it.startedAt.plusSeconds(daysAfter * 86_400)) }
    return assertNotNull(SharedOuting.make(run, RunAnalysis(run), SharedOuting.Person(by, name), id, zone = ZoneOffset.UTC))
}

class SharedOutingTest {
    private val key = SigningKey()
    private val sent = outing(key.person, name = "Theo")

    /** The file with a field of the outing changed, signed by whoever made it. */
    private fun file(by: SigningKey = key, changes: Map<String, JsonElement> = emptyMap()): String {
        val envelope = Json.parseToJsonElement(sent.file(key)).jsonObject
        val good = Json.parseToJsonElement(envelope.getValue("outing").jsonPrimitive.content).jsonObject
        val text = JsonObject(good + changes).toString()
        val seal = by.seal(text)
        fun base64(bytes: ByteArray) = JsonPrimitive(Base64.getEncoder().encodeToString(bytes))
        return JsonObject(
            mapOf("version" to JsonPrimitive(1), "outing" to JsonPrimitive(text), "key" to base64(seal.key.data), "signature" to base64(seal.signature.data)),
        ).toString()
    }

    @Test
    fun `has whole numbers of the whole run, and nothing about where it was`() {
        assertEquals(5200.0, sent.meters)
        assertEquals("2027-01-15", sent.day)
        assertEquals(150.0, sent.heartRate)
        assertFalse(sent.hasMap)
        val text = Json.parseToJsonElement(sent.file(key)).jsonObject.getValue("outing").jsonPrimitive.content
        val fields = Json.parseToJsonElement(text).jsonObject
        assertEquals("5200", fields.getValue("meters").toString())
        assertEquals("\"run\"", fields.getValue("activity").toString())
        assertEquals(setOf("version", "id", "by", "activity", "day", "meters", "seconds", "moving", "climb", "heart", "bests"), fields.keys)
        assertTrue(sent.bests.any { it.meters == 5000.0 })
    }

    @Test
    fun `comes back from its file, and with less in it`() {
        assertEquals(sent, SharedOuting.read(sent.file(key)))
        val less = sent.showing(ShareChoice())
        assertNull(less.heartRate)
        assertEquals(sent.meters, less.meters)
        assertEquals(less, SharedOuting.read(less.file(key)))
    }

    @Test
    fun `refuses files that make no sense`() {
        fun isRefused(name: String, json: String) = SharedOuting.read(file(changes = mapOf(name to Json.parseToJsonElement(json)))) == null
        assertFalse(isRefused("meters", "4000"))
        assertFalse(isRefused("somethingNew", "\"x\""))
        val line = "[{\"line\":\"_p~iF~ps|U_ulLnnqC\"}]"
        assertFalse(isRefused("lines", line))
        for ((name, value) in listOf(
            "version" to "2", "version" to "0", "meters" to "-1", "meters" to "1e9", "seconds" to "0", "seconds" to "1e9", "moving" to "1e8",
            "climb" to "-5", "heart" to "900", "day" to "\"2026-13-01\"", "day" to "\"2026-02-30\"", "day" to "\"yesterday\"", "activity" to "\"swim\"",
            "bests" to "[{\"meters\":5000,\"seconds\":60,\"isRace\":false}]", "bests" to "[{\"meters\":5001,\"seconds\":2000,\"isRace\":false}]",
            "bests" to "[{\"meters\":5000,\"seconds\":1e30,\"isRace\":false}]", "lines" to "[{\"line\":\"??\",\"times\":\"??\"}]", "lines" to "[{\"line\":\"\\u0001\"}]",
            "by" to "{\"id\":\"${UUID.randomUUID()}\",\"name\":\"Theo\"}", "by" to "{\"id\":\"${key.person}\",\"name\":\" \\n \"}",
            "walks" to "[{\"meters\":\"??\",\"times\":\"??\"}]", "trailTime" to "500", "id" to "\"x\"", "id" to "\"1-2-3-4-5\"",
        )) assertTrue(isRefused(name, value), "$name: $value")
        // A recording that says it is a hike.
        assertNull(SharedOuting.read(file(changes = mapOf("activity" to JsonPrimitive("hike"), "lines" to Json.parseToJsonElement(line)))))
        assertNull(SharedOuting.read("{}"))
        assertNull(SharedOuting.read(" ".repeat(SharedOuting.LARGEST + 1)))
    }

    @Test
    fun `reads a hike with its trail`() {
        fun hike(trail: String) = SharedOuting.read(file(changes = mapOf("activity" to JsonPrimitive("hike"), "trail" to Json.parseToJsonElement(trail))))
        // About 1.11 km to the north.
        val good = "{\"id\":\"a\",\"name\":\"Ridge\",\"meters\":1112,\"loop\":false,\"up\":120.5,\"line\":\"_c`|@~reqFo}@?\",\"level\":9}"
        val outing = assertNotNull(hike(good))
        assertEquals("Ridge", outing.trail?.name)
        assertEquals(2, outing.map.single().size)
        assertNull(hike(good.replace("1112", "9000")), "Its line is much shorter")
        assertNull(hike(good.replace("120.5", "-3")))
        assertNull(hike(good.replace("Ridge", "Ri\\ndge\\u0007")))
        // Side paths near and far. Thousands of them can't keep the phone busy.
        fun sides(all: String) = good.replace("\"level\"", "\"sides\":[$all],\"level\"")
        assertNotNull(hike(sides("\"_c`|@~reqF??\"")))
        assertNull(hike(sides("\"????\"")))
        val zigzag = "\"line\":\"_c`|@~reqF" + "?A?@".repeat(20_000) + "o}@?\""
        assertNull(hike(sides(List(2000) { "\"_c`|@~reqF??\"" }.joinToString(",")).replace(Regex("\"line\":\"[^\"]*\""), Regex.escapeReplacement(zigzag))))
    }

    /** Someone who has a file knows the ids in it, and can write another one. */
    @Test
    fun `nobody can send as another person`() {
        assertNotNull(SharedOuting.read(file()))
        assertNull(SharedOuting.read(file(by = SigningKey())))
        val good = sent.file(key)
        assertNotEquals(good, good.replace("5200", "5201"))
        assertNull(SharedOuting.read(good.replace("5200", "5201")))
    }

    @Test
    fun `names are cleaned like on the iPhone`() {
        assertEquals("Maya", cleaned("  Maya\u0007\u200B \n"))
        assertNull(cleaned(" \n\t"))
        assertEquals(40, cleaned("x".repeat(50))?.length)
        // Two marks and a letter belong together, so it isn't cut in the middle.
        assertEquals("x".repeat(39), cleaned("x".repeat(39) + "e\u0301"))
        assertEquals("a\nb", cleaned("a\nb"))
        assertNull(cleaned("\uD800"))
    }

    @Test
    fun `keys come back from storage, and damaged ones don't`() {
        val copy = assertNotNull(SigningKey.of(key.saved))
        assertEquals(key.person, copy.person)
        assertEquals(key.person, SigningKey.owner("text", copy.seal("text")))
        assertNull(SigningKey.owner("other", copy.seal("text")))
        assertNull(SigningKey.of(ByteArray(97)))
        assertNull(SigningKey.of(key.saved.copyOf(32) + SigningKey().saved.copyOfRange(32, 97)))
        // Not on the curve. Whoever makes it could learn something about a private key.
        val bad = LockingKey().public.also { it[64] = (it[64] + 1).toByte() }
        assertNull(P256.publicKey(bad))
        assertNull(LockingKey.lock(ByteArray(1), bad, ByteArray(0)))
    }

    @Test
    fun `only the member can open a box`() {
        val member = LockingKey()
        val box = assertNotNull(LockingKey.lock("hello".encodeToByteArray(), member.public, byteArrayOf(1)))
        assertContentEquals("hello".encodeToByteArray(), assertNotNull(LockingKey.of(member.saved)).unlock(box, byteArrayOf(1)))
        assertNull(member.unlock(box, byteArrayOf(2)))
        assertNull(LockingKey().unlock(box, byteArrayOf(1)))
        for (index in box.indices) assertNull(member.unlock(box.clone().also { it[index] = (it[index] + 1).toByte() }, byteArrayOf(1)), "$index")
    }

    /** One run has one set of numbers. */
    @Test
    fun `a run keeps what was sent first`() {
        val run = SavedRun(UUID.randomUUID().toString(), Activity.RUN, 1000, 1800.0, 5200.0)
        val book = SentBook().give(run, sent)
        assertEquals(OwnOuting(sent, 1000), book.original(run))
        assertEquals(book, book.give(run, outing(key.person, meters = 4000.0)))
        assertFalse(book.isForgotten(run))
        val lost = SentBook(lostAt = 2000)
        assertTrue(lost.isForgotten(run))
        assertFalse(lost.isForgotten(run.copy(at = 3000)))
        assertFalse(lost.give(run, sent).isForgotten(run))
    }

    @Test
    fun `the day is where the phone is`() {
        val at = Instant.parse("2026-10-04T03:00:00Z")
        assertEquals("2026-10-03", SharedOuting.day(at, ZoneOffset.ofHours(-6)))
        assertEquals("2026-10-04", SharedOuting.day(at, ZoneOffset.UTC))
    }
}
