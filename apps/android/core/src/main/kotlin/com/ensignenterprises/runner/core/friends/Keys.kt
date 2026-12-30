package com.ensignenterprises.runner.core.friends

import com.ensignenterprises.runner.core.groups.GroupBox
import com.ensignenterprises.runner.core.groups.GroupFormat
import java.math.BigInteger
import java.nio.ByteBuffer
import java.security.GeneralSecurityException
import java.security.KeyFactory
import java.security.KeyPairGenerator
import java.security.MessageDigest
import java.security.PrivateKey
import java.security.Signature
import java.security.interfaces.ECPrivateKey
import java.security.interfaces.ECPublicKey
import java.security.spec.ECFieldFp
import java.security.spec.ECGenParameterSpec
import java.security.spec.ECParameterSpec
import java.security.spec.ECPoint
import java.security.spec.ECPrivateKeySpec
import java.security.spec.ECPublicKeySpec
import java.util.UUID
import javax.crypto.Cipher
import javax.crypto.KeyAgreement
import javax.crypto.Mac
import javax.crypto.spec.GCMParameterSpec
import javax.crypto.spec.SecretKeySpec

/** One P-256 key pair. */
internal class P256(val secret: PrivateKey, val public: ByteArray) {
    /** Secret: the private number, and then the public key. */
    val saved: ByteArray get() = fixed((secret as ECPrivateKey).s) + public

    companion object {
        private const val SIZE = 32

        private fun generated() = KeyPairGenerator.getInstance("EC").apply { initialize(ECGenParameterSpec("secp256r1")) }.generateKeyPair()

        private val curve: ECParameterSpec by lazy { (generated().public as ECPublicKey).params }

        fun make(): P256 = generated().let { P256(it.private, bytes((it.public as ECPublicKey).w)) }

        /** Null when the bytes are no key, or two halves that don't belong together. */
        fun of(saved: ByteArray): P256? = attempt {
            if (saved.size != SIZE + 65) return null
            val number = BigInteger(1, saved.copyOf(SIZE))
            if (number.signum() == 0 || number >= curve.order) return null
            val key = P256(KeyFactory.getInstance("EC").generatePrivate(ECPrivateKeySpec(number, curve)), saved.copyOfRange(SIZE, saved.size))
            val text = "a test".encodeToByteArray()
            key.takeIf { verifies(text, key.sign(text), key.public) }
        }

        fun verifies(text: ByteArray, signature: ByteArray, public: ByteArray): Boolean = attempt {
            val key = publicKey(public) ?: return false
            Signature.getInstance("SHA256withECDSA").run {
                initVerify(key)
                update(text)
                verify(signature)
            }
        } ?: false

        /** Null unless it is a point on the curve. Others can give a private key away. */
        fun publicKey(bytes: ByteArray): ECPublicKey? {
            if (bytes.size != 1 + 2 * SIZE || bytes[0] != 4.toByte()) return null
            val x = BigInteger(1, bytes.copyOfRange(1, 1 + SIZE))
            val y = BigInteger(1, bytes.copyOfRange(1 + SIZE, bytes.size))
            val p = (curve.curve.field as ECFieldFp).p
            if (x >= p || y >= p) return null
            val right = x.pow(3).add(curve.curve.a.multiply(x)).add(curve.curve.b)
            if (y.pow(2).subtract(right).mod(p).signum() != 0) return null
            return KeyFactory.getInstance("EC").generatePublic(ECPublicKeySpec(ECPoint(x, y), curve)) as ECPublicKey
        }

        private fun bytes(point: ECPoint) = byteArrayOf(4) + fixed(point.affineX) + fixed(point.affineY)

        private fun fixed(number: BigInteger): ByteArray = number.toByteArray().let { bytes ->
            // Java leaves zeros out in front, or adds one for the sign.
            if (bytes.size > SIZE) bytes.copyOfRange(bytes.size - SIZE, bytes.size) else ByteArray(SIZE - bytes.size) + bytes
        }

        inline fun <T> attempt(work: () -> T): T? = try {
            work()
        } catch (_: GeneralSecurityException) {
            null
        }
    }

    fun sign(text: ByteArray): ByteArray = Signature.getInstance("SHA256withECDSA").run {
        initSign(secret)
        update(text)
        sign()
    }

    /** The X coordinate that both sides get. */
    fun agree(other: ByteArray): ByteArray = KeyAgreement.getInstance("ECDH").run {
        init(secret)
        doPhase(publicKey(other) ?: throw GeneralSecurityException("Not on the curve"), true)
        generateSecret()
    }
}

/** A person's key for signing what they send. `docs/shared-outings.md` has the format. */
class SigningKey private constructor(private val key: P256) {
    constructor() : this(P256.make())

    /** Secret. Only for the phone's own storage. */
    val saved get() = key.saved
    val person: UUID = person(key.public)

    fun seal(text: String) = Seal(Bytes(key.public), Bytes(key.sign(text.encodeToByteArray())))

    companion object {
        fun of(saved: ByteArray): SigningKey? = P256.of(saved)?.let(::SigningKey)

        /** The person a seal belongs to. Null when it wasn't made for this text. */
        fun owner(text: String, seal: Seal): UUID? =
            if (P256.verifies(text.encodeToByteArray(), seal.signature.data, seal.key.data)) person(seal.key.data) else null

        /** The first half of the key's SHA-256. Nobody can find another key with the same one. */
        private fun person(key: ByteArray): UUID = ByteBuffer.wrap(MessageDigest.getInstance("SHA-256").digest(key)).let { UUID(it.long, it.long) }
    }
}

/** A person's key for what is locked for them in a group. `docs/groups.md` has the format. */
class LockingKey internal constructor(private val key: P256) {
    constructor() : this(P256.make())

    val saved get() = key.saved
    val public get() = key.public

    /** Null when it isn't for this key, or was changed on the way. */
    fun unlock(data: ByteArray, authenticated: ByteArray): ByteArray? {
        val box = GroupBox.of(data) ?: return null
        return P256.attempt {
            cipher(Cipher.DECRYPT_MODE, key.agree(box.once), box.once, public, authenticated).doFinal(box.locked)
        }
    }

    companion object {
        fun of(saved: ByteArray): LockingKey? = P256.of(saved)?.let(::LockingKey)

        /** Makes a box that only the member can open. Null when their key is none. */
        fun lock(plain: ByteArray, member: ByteArray, authenticated: ByteArray): ByteArray? = lock(plain, member, authenticated, P256.make())

        internal fun lock(plain: ByteArray, member: ByteArray, authenticated: ByteArray, once: P256): ByteArray? = P256.attempt {
            GroupBox(once.public, cipher(Cipher.ENCRYPT_MODE, once.agree(member), once.public, member, authenticated).doFinal(plain)).data
        }

        private fun cipher(mode: Int, agreed: ByteArray, once: ByteArray, member: ByteArray, authenticated: ByteArray): Cipher =
            Cipher.getInstance("AES/GCM/NoPadding").apply {
                // Twelve zeros are fine, because every box has a key of its own.
                init(mode, SecretKeySpec(derived(agreed, once + member), "AES"), GCMParameterSpec(8 * GroupBox.TAG, ByteArray(12)))
                updateAAD(authenticated)
            }

        /** HKDF with SHA-256, for the 32 bytes that one round gives. */
        internal fun derived(secret: ByteArray, salt: ByteArray): ByteArray {
            fun hmac(key: ByteArray, text: ByteArray) = Mac.getInstance("HmacSHA256").run {
                init(SecretKeySpec(key, "HmacSHA256"))
                doFinal(text)
            }
            return hmac(hmac(salt, secret), GroupFormat.INFO.encodeToByteArray() + 1)
        }
    }
}

/** Both keys of this phone's owner. */
class PhoneKeys(val signing: SigningKey, val locking: LockingKey) {
    val me get() = signing.person
}
