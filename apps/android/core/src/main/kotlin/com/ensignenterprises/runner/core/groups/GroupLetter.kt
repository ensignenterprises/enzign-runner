package com.ensignenterprises.runner.core.groups

import com.ensignenterprises.runner.core.friends.Bytes
import com.ensignenterprises.runner.core.friends.Id
import com.ensignenterprises.runner.core.friends.P256
import com.ensignenterprises.runner.core.friends.Seal
import com.ensignenterprises.runner.core.friends.SigningKey
import com.ensignenterprises.runner.core.friends.cleaned
import com.ensignenterprises.runner.core.friends.readWire
import com.ensignenterprises.runner.core.friends.wire
import kotlinx.serialization.Serializable
import java.io.IOException
import java.net.URI
import java.net.URISyntaxException
import java.net.URLDecoder
import java.nio.ByteBuffer
import java.util.UUID

/** How phones in a group write to each other. `docs/groups.md` describes every byte. */
internal object GroupFormat {
    /** For HKDF. */
    const val INFO = "enzign-runner group 1"
    const val LARGEST_BOX = 512 shl 10

    /** What a phone signs to join. */
    fun proof(code: String, tunnel: String) = "enzign-runner join 1\n$code\n$tunnel"

    /** What a box can only be opened with, besides the key. */
    fun authenticated(group: UUID, from: UUID, to: UUID, outing: UUID): ByteArray = ByteBuffer.allocate(64).apply {
        for (id in listOf(group, from, to, outing)) putLong(id.mostSignificantBits).putLong(id.leastSignificantBits)
    }.array()
}

/** An invite link, such as from a QR code. */
data class GroupInvite(val address: String, val code: String) {
    companion object {
        /** Null when the link is something else. */
        fun of(link: String): GroupInvite? {
            if (link.length > 8192) return null
            val parts = try {
                URI(link.trim())
            } catch (_: URISyntaxException) {
                return null
            }
            if (parts.scheme?.lowercase() != "enzign-runner" || parts.host != "join") return null
            val query = parts.rawQuery.orEmpty().split('&')
            fun value(name: String) = query.firstOrNull { it.startsWith("$name=") }?.substringAfter('=')?.let {
                // Here a plus is a plus, and not a space.
                try {
                    URLDecoder.decode(it.replace("+", "%2B"), "UTF-8")
                } catch (_: IllegalArgumentException) {
                    null
                }
            }?.ifEmpty { null }
            return GroupInvite(value("addr") ?: return null, value("code") ?: return null)
        }

        /** The first one in a message. People copy the words around it, too. */
        fun find(text: String): GroupInvite? = text.take(100_000).splitToSequence(' ', '\n', '\r', '\t').firstNotNullOfOrNull(::of)
    }
}

/** An envelope with a member's card, as the server passes it on. */
@Serializable
internal data class SignedCard(val version: Int, val card: String, val key: Bytes, val signature: Bytes)

/** Who a member is, as they signed it. */
internal data class GroupCard(
    val id: UUID,
    val name: String,
    /** Their public key for locking. */
    val box: Bytes,
) {
    @Serializable
    private data class Text(val version: Int, val id: Id, val name: String, val box: Bytes)

    fun signed(key: SigningKey): SignedCard {
        val text = wire.encodeToString(Text(1, id, name, box))
        val seal = key.seal(text)
        return SignedCard(1, text, seal.key, seal.signature)
    }

    companion object {
        /** Null unless everything in it is right. */
        fun of(signed: SignedCard): GroupCard? {
            if (signed.version != 1) return null
            val signer = SigningKey.owner(signed.card, Seal(signed.key, signed.signature)) ?: return null
            val text = readWire<Text>(signed.card) ?: return null
            if (text.version != 1 || text.id != signer || P256.publicKey(text.box.data) == null) return null
            if ('\n' in text.name || cleaned(text.name) != text.name) return null
            return GroupCard(text.id, text.name, text.box)
        }
    }
}

/** One outing for one member, or that they shouldn't have it anymore. */
internal data class GroupLetter(
    val group: UUID,
    val to: UUID,
    val outing: UUID,
    val revision: Long,
    /** The signed file. Null when it was taken back. */
    val file: String?,
) {
    @Serializable
    private data class Text(val version: Int, val group: Id, val to: Id, val outing: Id, val revision: Long, val file: String? = null)

    @Serializable
    private data class Envelope(val version: Int, val letter: String, val key: Bytes, val signature: Bytes)

    fun signed(key: SigningKey): String {
        val text = wire.encodeToString(Text(1, group, to, outing, revision, file))
        val seal = key.seal(text)
        return wire.encodeToString(Envelope(1, text, seal.key, seal.signature))
    }

    companion object {
        /** Null unless it is signed by the sender. */
        fun of(envelope: String, from: UUID): GroupLetter? {
            val signed = readWire<Envelope>(envelope)?.takeIf { it.version == 1 } ?: return null
            if (SigningKey.owner(signed.letter, Seal(signed.key, signed.signature)) != from) return null
            val text = readWire<Text>(signed.letter)?.takeIf { it.version == 1 && it.revision >= 1 } ?: return null
            return GroupLetter(text.group, text.to, text.outing, text.revision, text.file)
        }
    }
}

/** The parts of a box, before and after the cryptography. */
internal class GroupBox(
    /** The public key that was made for it. */
    val once: ByteArray,
    /** What AES-GCM encrypted, with the tag at its end and without the nonce. */
    val locked: ByteArray,
) {
    val data: ByteArray get() = byteArrayOf(1) + once + locked

    companion object {
        const val TAG = 16

        fun of(data: ByteArray): GroupBox? {
            if (data.size !in 66 + TAG..GroupFormat.LARGEST_BOX || data[0] != 1.toByte() || data[1] != 4.toByte()) return null
            return GroupBox(data.copyOfRange(1, 66), data.copyOfRange(66, data.size))
        }
    }
}

/** A tunnel to one address. */
interface GroupLink {
    class Answer(val status: Int, val body: ByteArray)

    @Throws(IOException::class)
    suspend fun send(method: String, path: String, body: ByteArray, seconds: Int): Answer

    /** Nothing is sent over it anymore. */
    fun close()
}

/** The way to groups. Tests have a made-up one. */
interface GroupDoor {
    /** A secret for one group, and its public part. */
    @Throws(IOException::class)
    fun newKey(): Pair<String, String>

    @Throws(IOException::class)
    fun link(address: String, secret: String): GroupLink
}
