package com.ensignenterprises.runner.groups

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.safeDrawingPadding
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalUriHandler
import androidx.compose.ui.unit.dp
import com.ensignenterprises.runner.R
import com.ensignenterprises.runner.core.friends.SharedOuting
import com.ensignenterprises.runner.core.groups.GroupsView
import com.ensignenterprises.runner.core.groups.MemberHistory
import com.ensignenterprises.runner.core.recording.Activity
import com.ensignenterprises.runner.ui.Glyph
import com.ensignenterprises.runner.ui.Problem
import com.ensignenterprises.runner.ui.Warm
import com.ensignenterprises.runner.ui.currentFormat
import com.ensignenterprises.runner.ui.icon
import java.util.UUID

@Composable
fun MemberScreen(id: UUID, person: UUID, activity: Activity, view: GroupsView, onBack: () -> Unit, onOpen: (SharedOuting) -> Unit) {
    Column(Modifier.fillMaxSize().safeDrawingPadding(), horizontalAlignment = Alignment.CenterHorizontally) {
        PageBar(onBack)
        val group = view.group(id)
        val member = group?.member(person)
        if (group == null || !group.isIn || member == null) {
            if (view.isLoaded) Problem(R.drawable.ic_users, "Not there anymore")
            return@Column
        }
        val history = remember(group, person, activity, view.sent) { MemberHistory(group, person, activity, view.sent) }
        val format = remember { currentFormat() }
        val runs = activity == Activity.RUN
        LazyColumn(Modifier.widthIn(max = 640.dp).fillMaxSize(), contentPadding = PaddingValues(20.dp, 8.dp, 20.dp, 24.dp)) {
            item {
                Row(horizontalArrangement = Arrangement.spacedBy(12.dp), verticalAlignment = Alignment.CenterVertically) {
                    Avatar(member.name, person == group.me, 44.dp)
                    Title(if (person == group.me) "You" else member.name)
                }
                Text(group.title, color = Warm.muted, modifier = Modifier.padding(top = 4.dp))
                SectionWord(activity.icon, if (runs) "All shared runs" else "All shared hikes", Modifier.padding(top = 12.dp))
                if (history.outings.isEmpty()) {
                    Text("Nothing shared yet", color = Warm.muted)
                } else {
                    Column(
                        Modifier.fillMaxWidth().background(Warm.surface, RoundedCornerShape(12.dp)).padding(16.dp),
                        Arrangement.spacedBy(12.dp),
                    ) {
                        Stat(activity.icon, if (runs) "Runs" else "Hikes", history.outings.size.toString())
                        Stat(R.drawable.ic_history, "Active days", history.days.toString())
                        history.distance?.let { Stat(R.drawable.ic_move_right, "Distance", format.total(it)) }
                        Stat(R.drawable.ic_clock, "Total time", format.duration(history.seconds))
                        history.climb?.let { Stat(R.drawable.ic_mountain, "Total climb", format.height(it)) }
                        history.longest?.let { Stat(R.drawable.ic_trophy, if (runs) "Longest run" else "Longest hike", format.distance(it)) }
                        history.biggestClimb?.takeIf { it > 0 }?.let { Stat(R.drawable.ic_trophy, "Biggest climb", format.height(it)) }
                    }
                    SectionWord(R.drawable.ic_history, "History", Modifier.padding(top = 12.dp))
                }
            }
            items(history.outings, key = { it.id.toString() }) { outing -> OutingRow(outing, format) { onOpen(outing) } }
            if (history.outings.any { it.trail != null }) {
                item {
                    val links = LocalUriHandler.current
                    Text(
                        "© OpenStreetMap contributors",
                        Modifier.clickable { links.openUri("https://www.openstreetmap.org/copyright") }.padding(vertical = 12.dp),
                        color = Warm.muted,
                    )
                }
            }
        }
    }
}

@Composable
private fun Stat(icon: Int, label: String, value: String) {
    Row(Modifier.fillMaxWidth(), Arrangement.spacedBy(8.dp), Alignment.CenterVertically) {
        Glyph(icon, size = 16.dp, color = Warm.muted)
        Text(label, Modifier.weight(1f), color = Warm.muted)
        Text(value, style = Warm.figure)
    }
}
