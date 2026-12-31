package com.ensignenterprises.runner.core.sharing

import com.ensignenterprises.runner.core.recording.RoutePoint
import java.nio.ByteBuffer
import java.security.SecureRandom
import kotlin.math.PI
import kotlin.math.cos
import kotlin.math.floor
import kotlin.math.max
import kotlin.math.sin

/**
 * Moves the hidden circles in a shared route off center, so the gap doesn't point at
 * someone's home. One per phone, which never leaves it. The same place always moves
 * the same way; a new random shift each time could be averaged out. The same as the
 * iPhone app's `PrivacyKey`.
 */
class PrivacyKey(private val value: Long) {
    constructor() : this(SecureRandom().nextLong())

    val saved: ByteArray get() = ByteBuffer.allocate(Long.SIZE_BYTES).putLong(value).array()

    internal fun center(near: RoutePoint): RoutePoint {
        // Places in the same square of about 1 km share a shift.
        val row = floor(near.latitude * 100).toLong()
        val column = floor(near.longitude * 100).toLong()
        val bits = mix(mix(mix(value xor row) xor column) xor value)
        val angle = (bits ushr 32) / 4_294_967_296.0 * 2 * PI
        val share = (bits and 0xFFFF_FFFF) / 4_294_967_296.0
        val length = LEAST + share * (MOST - LEAST)
        return near.copy(
            latitude = near.latitude + length * cos(angle) / 111_195,
            longitude = near.longitude + length * sin(angle) / (111_195 * max(0.01, cos(near.latitude * PI / 180))),
        )
    }

    companion object {
        /** Meters. */
        private const val LEAST = 50.0
        internal const val MOST = 150.0

        fun of(saved: ByteArray): PrivacyKey? = if (saved.size == Long.SIZE_BYTES) PrivacyKey(ByteBuffer.wrap(saved).getLong()) else null

        /** The SplitMix64 finalizer. */
        private fun mix(input: Long): Long {
            var z = input + -0x61C8864680B583EBL
            z = (z xor (z ushr 30)) * -0x40A7B892E31B1A47L
            z = (z xor (z ushr 27)) * -0x6B2FB644ECCEEE15L
            return z xor (z ushr 31)
        }
    }
}
