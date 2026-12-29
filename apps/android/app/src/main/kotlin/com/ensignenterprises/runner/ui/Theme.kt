package com.ensignenterprises.runner.ui

import android.icu.util.LocaleData
import android.icu.util.ULocale
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Typography
import androidx.compose.material3.darkColorScheme
import androidx.compose.runtime.Composable
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.ExperimentalTextApi
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.Font
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontVariation
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.sp
import com.ensignenterprises.runner.R
import com.ensignenterprises.runner.core.analysis.Terrain
import com.ensignenterprises.runner.core.format.RunFormat
import com.ensignenterprises.runner.core.recording.Activity
import java.time.Instant
import java.time.ZoneId
import java.time.format.DateTimeFormatter
import java.util.Locale

/** The Warm style. Gold is only for the one main action on a screen. */
object Warm {
    val paper = Color(0xFF12100D)
    val surface = Color(0xFF1C1915)
    val ink = Color(0xFFF1EBE1)
    val muted = Color(0xFFA59C8D)
    val line = Color(0xFF2E2923)
    val lineStrong = Color(0xFF6E6557)
    val gold = Color(0xFFD9A35B)
    val onGold = Color(0xFF1A1208)

    @OptIn(ExperimentalTextApi::class)
    private val newsreader = FontFamily(
        Font(R.font.newsreader, FontWeight.Medium, variationSettings = FontVariation.Settings(FontVariation.weight(500))),
    )

    /** Numbers and names. Digits have one width, so they don't jump while counting. */
    val serif = TextStyle(fontFamily = newsreader, fontWeight = FontWeight.Medium, fontFeatureSettings = "tnum, lnum")
    val figure = TextStyle(fontSize = 15.sp, lineHeight = 22.sp, fontFeatureSettings = "tnum")
}

@Composable
fun RunnerTheme(content: @Composable () -> Unit) {
    val colors = darkColorScheme(
        primary = Warm.ink, onPrimary = Warm.paper, secondary = Warm.muted, background = Warm.paper, onBackground = Warm.ink,
        surface = Warm.paper, onSurface = Warm.ink, onSurfaceVariant = Warm.muted, surfaceContainerHigh = Warm.surface,
        surfaceContainer = Warm.surface, outline = Warm.lineStrong, outlineVariant = Warm.line, error = Color(0xFFE58C7A),
    )
    MaterialTheme(colorScheme = colors, typography = Typography(), content = content)
}

/** Miles where road signs use them. */
fun currentFormat(): RunFormat {
    val system = LocaleData.getMeasurementSystem(ULocale.forLocale(Locale.getDefault(Locale.Category.FORMAT)))
    return RunFormat(if (system == LocaleData.MeasurementSystem.SI) RunFormat.Units.KILOMETERS else RunFormat.Units.MILES)
}

fun Instant.label(): String {
    val date = atZone(ZoneId.systemDefault())
    val isThisYear = date.year == Instant.now().atZone(ZoneId.systemDefault()).year
    return date.format(DateTimeFormatter.ofPattern(if (isThisYear) "EEE, MMM d" else "MMM d, yyyy", Locale.ENGLISH))
}

val Activity.icon get() = if (this == Activity.HIKE) R.drawable.ic_footprints else R.drawable.ic_route

val Terrain.icon
    get() = when (this) {
        Terrain.UPHILL -> R.drawable.ic_trending_up
        Terrain.DOWNHILL -> R.drawable.ic_trending_down
        Terrain.FLAT -> R.drawable.ic_move_right
    }

val Terrain.label
    get() = when (this) {
        Terrain.UPHILL -> "Uphill"
        Terrain.DOWNHILL -> "Downhill"
        Terrain.FLAT -> "Flat"
    }
