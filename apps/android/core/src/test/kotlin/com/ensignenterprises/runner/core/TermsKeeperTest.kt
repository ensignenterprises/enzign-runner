package com.ensignenterprises.runner.core

import com.ensignenterprises.runner.core.terms.TermsAgreement
import com.ensignenterprises.runner.core.terms.TermsKeeper
import org.junit.jupiter.api.io.TempDir
import java.io.File
import java.time.Instant
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertNull
import kotlin.test.assertTrue

class TermsKeeperTest {
    @TempDir
    lateinit var folder: File
    private val file by lazy { File(folder, "terms/agreed") }

    @Test
    fun `asks once, and again for other terms`() {
        val first = TermsKeeper(file, version = 1)
        assertFalse(first.isAgreed.value)
        assertNull(first.agreement)
        first.agree(Instant.ofEpochMilli(1_800_000_000_123))
        assertTrue(first.isAgreed.value)

        val later = TermsKeeper(file, version = 1)
        assertTrue(later.isAgreed.value)
        assertEquals(TermsAgreement(1, 1_800_000_000_123), later.agreement)

        val changed = TermsKeeper(file, version = 2)
        assertFalse(changed.isAgreed.value)
        changed.agree()
        assertEquals(2, TermsKeeper(file, version = 2).agreement?.version)
    }

    @Test
    fun `asks again when the file is damaged`() {
        TermsKeeper(file, version = 1).agree()
        file.writeText("broken")
        assertFalse(TermsKeeper(file, version = 1).isAgreed.value)
    }

    @Test
    fun `a full phone doesn't lock anybody out`() {
        folder.resolve("terms").writeText("not a folder")
        val keeper = TermsKeeper(file, version = 1)
        keeper.agree()
        assertTrue(keeper.isAgreed.value)
    }
}
