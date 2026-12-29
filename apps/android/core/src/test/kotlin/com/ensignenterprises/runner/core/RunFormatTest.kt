package com.ensignenterprises.runner.core

import com.ensignenterprises.runner.core.format.RunFormat
import com.ensignenterprises.runner.core.format.RunFormat.Units
import java.util.Locale
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertNull

class RunFormatTest {
    @Test
    fun `writes numbers in the runner's units`() {
        val old = Locale.getDefault()
        // The phone's language must not turn 6.13 into 6,13 in the middle of an English app.
        Locale.setDefault(Locale.GERMANY)
        try {
            val miles = RunFormat(Units.MILES)
            val metric = RunFormat(Units.KILOMETERS)
            assertEquals("6.13 mi", miles.distance(9865.0))
            assertEquals("5.00 km", metric.distance(5000.0))
            assertEquals("8:42 /mi", miles.pace(1609.344 / 522))
            assertNull(metric.pace(0.1))
            assertEquals(listOf("0:00", "53:21", "1:00:00", "12:05:09"), listOf(-3.0, 3201.0, 3599.6, 43_509.0).map(miles::duration))
            assertEquals("1,284 ft", miles.height(391.4))
            assertEquals("-3 m", metric.height(-3.2))
            assertEquals("641 cal", miles.energy(640.5))
            assertEquals("0 bpm", miles.heartRate(Double.NaN))
        } finally {
            Locale.setDefault(old)
        }
    }
}
