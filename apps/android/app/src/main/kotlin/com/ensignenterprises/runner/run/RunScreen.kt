package com.ensignenterprises.runner.run

import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.produceState
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp
import com.ensignenterprises.runner.R
import com.ensignenterprises.runner.core.analysis.RunAnalysis
import com.ensignenterprises.runner.core.analysis.Stretch
import com.ensignenterprises.runner.core.analysis.Terrain
import com.ensignenterprises.runner.core.format.RunFormat
import com.ensignenterprises.runner.core.map.RouteTrack
import com.ensignenterprises.runner.core.recording.RecordingShelf
import com.ensignenterprises.runner.ui.BigDistance
import com.ensignenterprises.runner.ui.Cell
import com.ensignenterprises.runner.ui.Choice
import com.ensignenterprises.runner.ui.Choices
import com.ensignenterprises.runner.ui.DiscardButton
import com.ensignenterprises.runner.ui.Figure
import com.ensignenterprises.runner.ui.Glyph
import com.ensignenterprises.runner.ui.Problem
import com.ensignenterprises.runner.ui.RoundButton
import com.ensignenterprises.runner.ui.RunMap
import com.ensignenterprises.runner.ui.Warm
import com.ensignenterprises.runner.ui.currentFormat
import com.ensignenterprises.runner.ui.icon
import com.ensignenterprises.runner.ui.label
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import java.io.IOException
import java.time.Instant
import java.util.UUID

private sealed interface Loaded {
    data object Missing : Loaded

    class Run(val startedAt: Instant, val analysis: RunAnalysis, val track: RouteTrack?) : Loaded
}

/** One finished run: its map, its numbers and its hills. */
@Composable
fun RunScreen(id: UUID, shelf: RecordingShelf, onBack: () -> Unit, onSend: () -> Unit, onDeleted: () -> Unit) {
    val format = remember { currentFormat() }
    val scope = rememberCoroutineScope()
    val loaded by produceState<Loaded?>(null, id) {
        value = withContext(Dispatchers.Default) {
            val recording = shelf.item(id)?.recorder?.recording() ?: return@withContext Loaded.Missing
            val analysis = RunAnalysis(recording)
            Loaded.Run(recording.startedAt, analysis, RouteTrack.of(recording, analysis))
        }
    }
    Box(Modifier.fillMaxSize()) {
        when (val run = loaded) {
            null -> CircularProgressIndicator(Modifier.align(Alignment.Center), Warm.muted)
            Loaded.Missing -> Problem(R.drawable.ic_triangle_alert, "Can't open this run")
            is Loaded.Run -> RunPage(run, format)
        }
        Row(Modifier.fillMaxWidth().statusBarsPadding().padding(12.dp), Arrangement.SpaceBetween) {
            RoundButton(R.drawable.ic_arrow_left, "Back", onClick = onBack)
            Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                if (loaded is Loaded.Run) RoundButton(R.drawable.ic_send, "Send to a friend", onClick = onSend)
                DiscardButton("Delete", 48.dp) {
                    scope.launch {
                        try {
                            withContext(Dispatchers.IO) { shelf.remove(id) }
                        } catch (_: IOException) {
                            // It is still in the list, which says enough.
                        }
                        onDeleted()
                    }
                }
            }
        }
    }
}

@OptIn(ExperimentalLayoutApi::class)
@Composable
private fun RunPage(loaded: Loaded.Run, format: RunFormat) {
    val run = loaded.analysis
    var selected by remember { mutableStateOf<Stretch?>(null) }
    Column(Modifier.fillMaxSize().verticalScroll(rememberScrollState())) {
        val track = loaded.track
        if (track != null) {
            val lit = remember(selected) { selected?.let { track.between(it.start, it.end) }.orEmpty() }
            RunMap(track.lines, Modifier.fillMaxWidth().height(360.dp), highlight = lit)
        } else {
            Box(Modifier.statusBarsPadding().height(72.dp))
        }
        Column(Modifier.navigationBarsPadding().padding(16.dp), Arrangement.spacedBy(16.dp)) {
            Row(Modifier.fillMaxWidth(), Arrangement.SpaceBetween, Alignment.CenterVertically) {
                BigDistance(run.total.distance, format, 54, Modifier.weight(1f))
                Text(loaded.startedAt.label(), color = Warm.muted)
            }
            FlowRow(horizontalArrangement = Arrangement.spacedBy(20.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
                Figure(R.drawable.ic_clock, "Time", format.duration(run.total.time))
                if (run.total.time - run.total.movingTime >= 60) {
                    Figure(R.drawable.ic_footprints, "Moving time", format.duration(run.total.movingTime))
                }
                format.pace(run.total.speed)?.let { Figure(R.drawable.ic_gauge, "Pace", it) }
                run.total.gain?.let { Figure(R.drawable.ic_mountain, "Climbed", format.height(it)) }
            }
            if (run.sections.isNotEmpty()) Hills(run, selected) { selected = if (selected == it) null else it }
            Parts(run, format, selected) { selected = if (selected == it) null else it }
        }
    }
}

/** The height along the run, with each hill apart. Tapping one lights it up. */
@Composable
private fun Hills(run: RunAnalysis, selected: Stretch?, onSelect: (Stretch) -> Unit) {
    val total = run.total.distance
    Canvas(
        Modifier.fillMaxWidth().height(84.dp).clearAndSetSemantics { contentDescription = "Hills" }.pointerInput(run) {
            detectTapGestures { tap ->
                val at = tap.x / size.width * total
                run.sections.firstOrNull { at <= it.stretch.end }?.let { onSelect(it.stretch) }
            }
        },
    ) {
        val heights = run.points.mapNotNull { point -> point.altitude?.let { point.distance to it } }
        if (heights.size < 2) return@Canvas
        val low = heights.minOf { it.second }
        // Flat ground stays flat instead of filling the whole height.
        val range = maxOf(heights.maxOf { it.second } - low, 30.0)
        fun place(point: Pair<Double, Double>) = Offset(
            (point.first / total * size.width).toFloat(), (size.height * (0.9 - 0.8 * (point.second - low) / range)).toFloat(),
        )
        for (section in run.sections) {
            val part = heights.filter { it.first in section.stretch.start..section.stretch.end }.map(::place)
            if (part.size < 2) continue
            val area = Path().apply {
                moveTo(part.first().x, size.height)
                part.forEach { lineTo(it.x, it.y) }
                lineTo(part.last().x, size.height)
                close()
            }
            val color = if (section.stretch == selected) Warm.ink else if (section.terrain == Terrain.FLAT) Warm.line else Warm.lineStrong
            drawPath(area, color)
            drawLine(Warm.paper, Offset(part.last().x, 0f), Offset(part.last().x, size.height), 1.5.dp.toPx())
        }
    }
}

/** The run in parts, by hill or by mile. Tapping one lights it up on the map. */
@Composable
private fun Parts(run: RunAnalysis, format: RunFormat, selected: Stretch?, onSelect: (Stretch) -> Unit) {
    var showsSplits by rememberSaveable { mutableStateOf(run.sections.isEmpty()) }
    val splits = remember(run) { run.splits(format.units.length) }
    if (splits.isEmpty() && run.sections.isEmpty()) return
    val hasPulse = run.total.averageHeartRate != null
    Column {
        Row(Modifier.padding(horizontal = 8.dp).clearAndSetSemantics {}) {
            Box(Modifier.width(24.dp))
            Cell(format.units.symbol, Warm.muted)
            Cell("/${format.units.symbol}", Warm.muted)
            Cell(if (format.units == RunFormat.Units.MILES) "ft" else "m", Warm.muted)
            if (hasPulse) Cell("bpm", Warm.muted)
        }
        for (kind in run.terrain) {
            val parts = run.sections.filter { it.terrain == kind.terrain }.map { it.stretch }
            PartRow(
                kind.terrain, null, kind.distance, kind.speed, slope(kind.terrain, parts, format), kind.averageHeartRate.takeIf { hasPulse },
                format,
            )
        }
        if (run.sections.isNotEmpty()) {
            val names = listOf(
                Choice(R.drawable.ic_mountain, "Hills"),
                Choice(R.drawable.ic_flag, if (format.units == RunFormat.Units.MILES) "Miles" else "Kilometers"),
            )
            Choices(names, if (showsSplits) 1 else 0, Modifier.padding(vertical = 12.dp)) { showsSplits = it == 1 }
        }
        if (showsSplits) {
            for (split in splits) {
                val part = split.stretch
                val climb = part.gain?.let { heightNumber(it, format) } ?: "–"
                PartRow(null, split.number, part.distance, part.speed, climb, part.averageHeartRate, format, part == selected) { onSelect(part) }
            }
        } else {
            for (section in run.sections) {
                val part = section.stretch
                PartRow(
                    section.terrain, null, part.distance, part.speed, slope(section.terrain, listOf(part), format), part.averageHeartRate,
                    format, part == selected,
                ) { onSelect(part) }
            }
        }
    }
}

/** Meters or feet up on a hill, and down with a minus. */
private fun slope(terrain: Terrain, parts: List<Stretch>, format: RunFormat) = when (terrain) {
    Terrain.UPHILL -> heightNumber(parts.sumOf { it.gain ?: 0.0 }, format)
    Terrain.DOWNHILL -> "−" + heightNumber(parts.sumOf { it.loss ?: 0.0 }, format)
    Terrain.FLAT -> "–"
}

private fun heightNumber(meters: Double, format: RunFormat) = format.height(meters).substringBefore(' ')

@Composable
private fun PartRow(
    terrain: Terrain?, number: Int?, distance: Double, speed: Double, climb: String, pulse: Double?, format: RunFormat,
    isSelected: Boolean = false, onClick: (() -> Unit)? = null,
) {
    val name = terrain?.label ?: "${if (format.units == RunFormat.Units.MILES) "Mile" else "Kilometer"} $number"
    val pace = format.paceNumber(speed) ?: "–"
    val row = Modifier.fillMaxWidth().clip(RoundedCornerShape(10.dp)).background(if (isSelected) Warm.surface else Color.Transparent)
        .let { if (onClick != null) it.selectable(isSelected, onClick = onClick) else it }
        .semantics(mergeDescendants = true) { contentDescription = "$name, ${format.spokenDistance(distance)}, $pace per ${format.units.symbol}" }
        .heightIn(min = if (onClick != null) 48.dp else 40.dp).padding(horizontal = 8.dp)
    Row(row, verticalAlignment = Alignment.CenterVertically) {
        Box(Modifier.width(24.dp)) {
            if (terrain != null) Glyph(terrain.icon, size = 16.dp, color = Warm.muted) else Text("$number", color = Warm.muted, style = Warm.figure)
        }
        Cell(format.distanceNumber(distance))
        Cell(pace)
        Cell(climb)
        if (pulse != null) Cell("${Math.round(pulse)}")
    }
}
