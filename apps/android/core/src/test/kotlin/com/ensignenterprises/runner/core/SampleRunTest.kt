package com.ensignenterprises.runner.core

import com.ensignenterprises.runner.core.analysis.ChartPoint
import com.ensignenterprises.runner.core.analysis.RunAnalysis
import com.ensignenterprises.runner.core.analysis.Split
import com.ensignenterprises.runner.core.analysis.Stretch
import com.ensignenterprises.runner.core.friends.SharedOuting
import com.ensignenterprises.runner.core.friends.wire
import com.ensignenterprises.runner.core.recording.Activity
import com.ensignenterprises.runner.core.recording.RunRecorder
import com.ensignenterprises.runner.core.recording.RunRecording
import com.ensignenterprises.runner.core.sharing.PrivacyKey
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.double
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import java.io.File
import java.time.ZoneOffset
import java.util.UUID
import kotlin.math.abs
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertNotNull
import kotlin.test.assertTrue

/** Both apps must give the same numbers for the runs in `testdata`. See its README. */
class SampleRunTest {
    private fun samples(name: String) =
        Json.parseToJsonElement(File(System.getProperty("runner.samples"), name).readText()).jsonObject

    @Test
    fun `gives the same numbers as the iPhone app`() {
        val runs = samples("runs.json")
        assertTrue(runs.size >= 12)
        val found = JsonObject(runs.mapValues { (_, run) -> results(run.jsonObject) })
        assertEquals(emptyList(), differences(found, samples("analysis.json"), "").take(10))
    }

    /** What a friend gets with a map, down to the last place of the line. */
    @Test
    fun `hides and sends the same as the iPhone app`() {
        val found = JsonObject(
            samples("runs.json").mapValues { (_, run) ->
                val recording = recording(run.jsonObject)
                val by = SharedOuting.Person(UUID(0, 0), "Theo")
                val outing = SharedOuting.make(recording, RunAnalysis(recording), by, UUID(0, 0), PrivacyKey(7), ZoneOffset.UTC)
                Json.parseToJsonElement(wire.encodeToString(assertNotNull(outing)))
            },
        )
        assertTrue(found.values.count { it.jsonObject["lines"] != null } >= 5)
        assertEquals(emptyList(), differences(found, samples("shared.json"), "").take(10))
    }

    private fun differences(found: JsonElement, expected: JsonElement, path: String): List<String> = when {
        found == expected -> emptyList()
        found is JsonObject && expected is JsonObject -> (found.keys + expected.keys).sorted().flatMap { key ->
            val a = found[key]
            val b = expected[key]
            if (a == null || b == null) listOf("$path/$key is only in one") else differences(a, b, "$path/$key")
        }
        found is JsonArray && expected is JsonArray && found.size == expected.size ->
            found.indices.flatMap { differences(found[it], expected[it], "$path/$it") }
        found is JsonPrimitive && expected is JsonPrimitive && !found.isString && !expected.isString ->
            if (abs(found.double - expected.double) <= 1e-5) emptyList() else listOf("$path is $found, not $expected")
        else -> listOf("$path is $found, not $expected")
    }

    private fun recording(run: JsonObject): RunRecording {
        fun number(name: String) = run[name]?.jsonPrimitive?.double
        fun byLeg(name: String) =
            run[name]?.jsonObject.orEmpty().entries.associate { it.key.toInt() to it.value.jsonPrimitive.double }

        var recording = SyntheticRun(
            legs = run.getValue("legs").jsonArray.map { leg ->
                fun part(name: String) = leg.jsonObject.getValue(name).jsonPrimitive.double
                Leg(part("meters"), part("grade"), part("speed"), part("bpm"), part("burn"))
            },
            activity = if (run["activity"]?.jsonPrimitive?.content == "hike") Activity.HIKE else Activity.RUN,
            pauseAfterLeg = byLeg("pauseAfterLeg"), restAfterLeg = byLeg("restAfterLeg"),
            altitudeNoise = number("altitudeNoise") ?: 0.0, positionNoise = number("positionNoise") ?: 0.0,
            turn = number("turn") ?: 0.0,
        ).recording().copy(barometerAccuracy = number("barometerAccuracy"))
        for (gap in run["missing"]?.jsonArray.orEmpty()) {
            fun part(name: String) = gap.jsonObject.getValue(name).jsonPrimitive
            val times = part("from").double..<part("to").double
            recording = when (val what = part("what").content) {
                "route" -> recording.copy(route = recording.route.filter { it.time !in times })
                "distance" -> recording.copy(distance = recording.distance.filter { it.span.start !in times })
                "energy" -> recording.copy(energy = recording.energy.filter { it.span.start !in times })
                "heartRate" -> recording.copy(heartRate = recording.heartRate.filter { it.time !in times })
                "total" -> recording.copy(totalDistance = null)
                else -> error("Unknown sensor $what")
            }
        }
        return recording
    }

    private fun results(sample: JsonObject): JsonObject {
        val recording = recording(sample)
        val run = RunAnalysis(recording, bodyMass = sample["bodyMass"]?.jsonPrimitive?.double)
        // The same run through the recorder, as if the phone had measured it.
        val recorder = assertNotNull(RunRecorder.of(recording.events(barometer = recording.barometerAccuracy != null)))
        val recorded = RunAnalysis(recorder.recording()).total
        return JsonObject(
            numbers("highest" to run.highest, "pointCount" to run.points.size.toDouble()) + mapOf(
                "total" to values(run.total),
                "recorder" to JsonObject(
                    numbers(
                        "distance" to recorder.distance, "time" to recorder.measuredTime, "climb" to recorder.climb,
                        "savedGain" to recorded.gain, "savedMovingTime" to recorded.movingTime,
                    ),
                ),
                "sections" to JsonArray(
                    run.sections.map { JsonObject(mapOf("terrain" to name(it.terrain), "stretch" to values(it.stretch))) },
                ),
                "terrain" to JsonArray(
                    run.terrain.map {
                        JsonObject(
                            numbers(
                                "distance" to it.distance, "time" to it.time, "movingTime" to it.movingTime, "speed" to it.speed,
                                "averageHeartRate" to it.averageHeartRate, "energy" to it.energy,
                            ) + ("terrain" to name(it.terrain)),
                        )
                    },
                ),
                "kilometers" to splits(run.splits(1000.0)),
                "miles" to splits(run.splits(1609.344)),
                "points" to JsonArray(
                    run.points.filterIndexed { index, _ -> index % 30 == 0 }.map { point ->
                        JsonObject(numbers(*POINT.map { (name, value) -> name to value(point) }.toTypedArray()))
                    },
                ),
                "pointSums" to JsonObject(
                    POINT.associate { (name, value) -> name to JsonPrimitive(run.points.sumOf { value(it) ?: 0.0 }) },
                ),
                "energySource" to (run.energySource?.let(::name) ?: JsonPrimitive("none")),
            ),
        )
    }

    private companion object {
        val POINT: List<Pair<String, (ChartPoint) -> Double?>> = listOf(
            "distance" to { it.distance }, "time" to { it.time }, "speed" to { it.speed }, "altitude" to { it.altitude },
            "grade" to { it.grade }, "heartRate" to { it.heartRate }, "energyRate" to { it.energyRate },
        )
    }

    private fun name(value: Enum<*>) = JsonPrimitive(value.name.lowercase())

    private fun splits(splits: List<Split>) = JsonArray(
        splits.map {
            JsonObject(
                mapOf(
                    "number" to JsonPrimitive(it.number), "isFull" to JsonPrimitive(if (it.isFull) "yes" else "no"),
                    "stretch" to values(it.stretch),
                ),
            )
        },
    )

    private fun values(part: Stretch) = JsonObject(
        numbers(
            "start" to part.start, "end" to part.end, "time" to part.time, "movingTime" to part.movingTime, "speed" to part.speed,
            "averageHeartRate" to part.averageHeartRate, "maxHeartRate" to part.maxHeartRate, "energy" to part.energy,
            "gain" to part.gain, "loss" to part.loss, "grade" to part.grade, "flatDistance" to part.flatDistance,
            "flatSpeed" to part.flatSpeed,
        ),
    )

    private fun numbers(vararg values: Pair<String, Double?>): Map<String, JsonElement> =
        values.mapNotNull { (name, value) -> value?.let { name to JsonPrimitive(it) } }.toMap()
}
