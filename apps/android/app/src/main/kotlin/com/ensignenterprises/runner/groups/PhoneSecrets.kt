package com.ensignenterprises.runner.groups

import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import com.ensignenterprises.runner.core.groups.SecretStore
import java.io.File
import java.io.FileOutputStream
import java.io.IOException
import java.security.GeneralSecurityException
import java.security.KeyStore
import java.security.ProviderException
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec

/**
 * This phone's own secrets, each in a file that only the phone's key store can open.
 * The key store can't keep them itself: before Android 12 it doesn't know the way that
 * results are locked with. [folder] must be one that Android never backs up.
 */
class PhoneSecrets(private val folder: File) : SecretStore {
    override fun read(name: String): ByteArray? {
        val file = File(folder, name)
        if (!file.exists()) return null
        val saved = file.readBytes()
        if (saved.size <= NONCE) throw IOException("The secret is damaged")
        return guarded {
            // A missing key isn't made again here. It couldn't open anything.
            val key = store().getKey(ALIAS, null) as? SecretKey ?: throw IOException("The key is gone")
            Cipher.getInstance(LOCK).run {
                init(Cipher.DECRYPT_MODE, key, GCMParameterSpec(128, saved, 0, NONCE))
                updateAAD(name.encodeToByteArray())
                doFinal(saved, NONCE, saved.size - NONCE)
            }
        }
    }

    override fun write(name: String, secret: ByteArray) {
        val locked = guarded {
            Cipher.getInstance(LOCK).run {
                init(Cipher.ENCRYPT_MODE, store().getKey(ALIAS, null) as? SecretKey ?: make())
                updateAAD(name.encodeToByteArray())
                iv + doFinal(secret)
            }
        }
        if (!folder.isDirectory && !folder.mkdirs()) throw IOException("Can't make the folder")
        val draft = File(folder, "$name.draft")
        try {
            FileOutputStream(draft).use {
                it.write(locked)
                it.fd.sync()
            }
            if (!draft.renameTo(File(folder, name))) throw IOException("Can't replace the secret")
        } finally {
            draft.delete()
        }
    }

    override fun remove(name: String) {
        File(folder, name).delete()
    }

    private fun store() = KeyStore.getInstance(STORE).apply { load(null) }

    private fun make(): SecretKey = KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, STORE).run {
        init(
            KeyGenParameterSpec.Builder(ALIAS, KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT)
                .setBlockModes(KeyProperties.BLOCK_MODE_GCM).setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE).setKeySize(256).build(),
        )
        generateKey()
    }

    /** The key store fails in both ways, sometimes only for a moment. */
    private inline fun <T> guarded(work: () -> T): T = try {
        work()
    } catch (problem: GeneralSecurityException) {
        throw IOException("The key store failed", problem)
    } catch (problem: ProviderException) {
        throw IOException("The key store failed", problem)
    }

    private companion object {
        const val STORE = "AndroidKeyStore"
        const val ALIAS = "secrets"
        const val LOCK = "AES/GCM/NoPadding"
        const val NONCE = 12
    }
}
