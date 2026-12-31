package com.ensignenterprises.runner.core.terms

import com.ensignenterprises.runner.core.friends.SavedFile
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.serialization.Serializable
import java.io.File
import java.io.IOException
import java.time.Instant

/** Which version of the terms the owner agreed to, and when, in milliseconds since 1970. It stays on the phone. */
@Serializable
data class TermsAgreement(val version: Int, val at: Long)

/** Keeps the last agreement in a file, and says whether it is about [version], the terms as they are now. */
class TermsKeeper(file: File, private val version: Int) {
    private val file = SavedFile(file, TermsAgreement.serializer())
    private val _isAgreed = MutableStateFlow(agreement?.version == version)
    val isAgreed: StateFlow<Boolean> = _isAgreed.asStateFlow()

    /** Null when nobody agreed yet, or when it can't be read. Then the app asks again. */
    val agreement: TermsAgreement?
        get() = try {
            (file.read() as? SavedFile.Content.Value)?.value
        } catch (_: IOException) {
            null
        }

    fun agree(at: Instant = Instant.now()) {
        _isAgreed.value = true
        try {
            file.write(TermsAgreement(version, at.toEpochMilli()))
        } catch (_: IOException) {
            // It counts until the app closes, and then the app asks again.
        }
    }
}
