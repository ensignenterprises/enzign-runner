package com.ensignenterprises.runner.groups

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
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp
import com.ensignenterprises.runner.R
import com.ensignenterprises.runner.core.analysis.BestEffort
import com.ensignenterprises.runner.core.format.RunFormat
import com.ensignenterprises.runner.core.friends.SharedOuting
import com.ensignenterprises.runner.ui.Figure
import com.ensignenterprises.runner.ui.Problem
import com.ensignenterprises.runner.ui.RoundButton
import com.ensignenterprises.runner.ui.RunMap
import com.ensignenterprises.runner.ui.Warm
import com.ensignenterprises.runner.ui.currentFormat
import com.ensignenterprises.runner.ui.label

/**
 * A run or hike that someone shared. What came through a group goes when its sender takes
 * it back, and only what came as a file can be removed here.
 */
@Composable
fun OutingScreen(outing: SharedOuting?, isLoaded: Boolean, onBack: () -> Unit, onRemove: (() -> Unit)? = null) {
    var isAsking by remember { mutableStateOf(false) }
    val format = remember { currentFormat() }
    Box(Modifier.fillMaxSize()) {
        if (outing != null) {
            Column(Modifier.fillMaxSize().verticalScroll(rememberScrollState())) {
                val lines = remember(outing) { outing.map }
                if (lines.isEmpty()) {
                    Box(Modifier.statusBarsPadding().height(72.dp))
                } else {
                    RunMap(lines, Modifier.fillMaxWidth().height(320.dp))
                }
                Details(outing, format)
            }
        } else if (isLoaded) {
            Problem(R.drawable.ic_users, "Not there anymore")
        }
        Row(Modifier.fillMaxWidth().statusBarsPadding().padding(12.dp), Arrangement.SpaceBetween) {
            RoundButton(R.drawable.ic_arrow_left, "Back", onClick = onBack)
            if (outing != null && onRemove != null) RoundButton(R.drawable.ic_trash_2, "Remove") { isAsking = true }
        }
        if (outing != null && onRemove != null && isAsking) Ask("Remove what ${outing.by.name} sent?", "Remove", { isAsking = false }, onRemove)
    }
}

@OptIn(ExperimentalLayoutApi::class)
@Composable
private fun Details(outing: SharedOuting, format: RunFormat) = Column(
    Modifier.navigationBarsPadding().padding(20.dp), Arrangement.spacedBy(16.dp),
) {
    Row(horizontalArrangement = Arrangement.spacedBy(10.dp), verticalAlignment = Alignment.CenterVertically) {
        Avatar(outing.by.name)
        Text(outing.by.name, Modifier.weight(1f, fill = false))
        outing.date?.let { Text(it.label(), color = Warm.muted) }
    }
    Title(outing.title(format))
    FlowRow(horizontalArrangement = Arrangement.spacedBy(20.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
        if (outing.trail != null) outing.meters?.let { Figure(R.drawable.ic_route, "Distance", format.distance(it)) }
        Figure(R.drawable.ic_clock, "Time", format.duration(outing.seconds))
        if (outing.seconds - outing.movingSeconds >= 60) Figure(R.drawable.ic_footprints, "Moving time", format.duration(outing.movingSeconds))
        val speed = outing.meters?.takeIf { outing.movingSeconds > 0 }?.let { it / outing.movingSeconds }
        speed?.let(format::pace)?.let { Figure(R.drawable.ic_gauge, "Pace", it) }
        outing.climb?.let { Figure(R.drawable.ic_mountain, "Climbed", format.height(it)) }
        outing.heartRate?.let { Figure(R.drawable.ic_heart_pulse, "Heart rate", format.heartRate(it)) }
        // Measured between two places on the trail, and scaled.
        outing.trailTime?.let { Figure(R.drawable.ic_trophy, "Whole trail, about", "~${format.duration(it)}") }
    }
    val bests = outing.bests.filter { it.meters in BestEffort.mainDistances }.sortedBy { it.meters }
    if (bests.isNotEmpty()) {
        Column {
            SectionWord(R.drawable.ic_timer, "Best")
            for (best in bests) {
                Row(Modifier.fillMaxWidth().heightIn(min = 40.dp).semantics(mergeDescendants = true) {}, Arrangement.SpaceBetween, Alignment.CenterVertically) {
                    Text(format.recordDistance(best.meters), color = Warm.muted, style = Warm.figure)
                    // Only a race has a measured course.
                    Text((if (best.isRace) "" else "~") + format.duration(best.seconds), style = Warm.figure)
                }
            }
        }
    }
}
