package com.ensignenterprises.runner.core.friends

import com.ensignenterprises.runner.core.recording.Activity
import kotlinx.serialization.KSerializer
import kotlinx.serialization.Serializable
import kotlinx.serialization.SerializationException
import kotlinx.serialization.descriptors.PrimitiveKind
import kotlinx.serialization.descriptors.PrimitiveSerialDescriptor
import kotlinx.serialization.encoding.Decoder
import kotlinx.serialization.encoding.Encoder
import kotlinx.serialization.json.Json
import java.util.Base64
import java.util.UUID
import kotlin.math.abs
import kotlin.math.floor

/** How both apps and the server write JSON. A field without a value is left out. */
internal val wire = Json {
    ignoreUnknownKeys = true
    encodeDefaults = true
    explicitNulls = false
}

/**
 * How this phone saves its own files. Nothing is left out here: that someone shares
 * nothing is written as null, and must not come back as the usual choice.
 */
internal val disk = Json {
    ignoreUnknownKeys = true
    encodeDefaults = true
}

typealias Id = @Serializable(with = IdSerializer::class) UUID

/** A number that is written without a point when it is whole. */
typealias Amount = @Serializable(with = AmountSerializer::class) Double

typealias ActivityName = @Serializable(with = ActivitySerializer::class) Activity

/** Bytes that compare by what is in them, in Base64 when written. */
@Serializable(with = BytesSerializer::class)
class Bytes(val data: ByteArray) {
    override fun equals(other: Any?) = other is Bytes && data.contentEquals(other.data)

    override fun hashCode() = data.contentHashCode()
}

internal object IdSerializer : KSerializer<UUID> {
    override val descriptor = PrimitiveSerialDescriptor("Id", PrimitiveKind.STRING)

    override fun serialize(encoder: Encoder, value: UUID) = encoder.encodeString(value.toString())

    override fun deserialize(decoder: Decoder): UUID = idOf(decoder.decodeString()) ?: throw SerializationException("Not an id")
}

/** Java also takes shorter ones, which the iPhone and the server don't. */
internal fun idOf(text: String): UUID? = try {
    if (text.length == 36) UUID.fromString(text) else null
} catch (_: IllegalArgumentException) {
    null
}

internal object AmountSerializer : KSerializer<Double> {
    override val descriptor = PrimitiveSerialDescriptor("Amount", PrimitiveKind.DOUBLE)

    override fun serialize(encoder: Encoder, value: Double) =
        if (value == floor(value) && abs(value) < 1e15) encoder.encodeLong(value.toLong()) else encoder.encodeDouble(value)

    override fun deserialize(decoder: Decoder) = decoder.decodeDouble()
}

internal object ActivitySerializer : KSerializer<Activity> {
    override val descriptor = PrimitiveSerialDescriptor("ActivityName", PrimitiveKind.STRING)

    override fun serialize(encoder: Encoder, value: Activity) = encoder.encodeString(if (value == Activity.HIKE) "hike" else "run")

    override fun deserialize(decoder: Decoder) = when (decoder.decodeString()) {
        "run" -> Activity.RUN
        "hike" -> Activity.HIKE
        else -> throw SerializationException("Not an activity")
    }
}

internal object BytesSerializer : KSerializer<Bytes> {
    override val descriptor = PrimitiveSerialDescriptor("Bytes", PrimitiveKind.STRING)

    override fun serialize(encoder: Encoder, value: Bytes) = encoder.encodeString(Base64.getEncoder().encodeToString(value.data))

    override fun deserialize(decoder: Decoder) = try {
        Bytes(Base64.getDecoder().decode(decoder.decodeString()))
    } catch (problem: IllegalArgumentException) {
        throw SerializationException("Not Base64", problem)
    }
}

/** Null when the text isn't what it should be. */
internal inline fun <reified T> readWire(text: String): T? = try {
    wire.decodeFromString<T>(text)
} catch (_: IllegalArgumentException) {
    null
}
