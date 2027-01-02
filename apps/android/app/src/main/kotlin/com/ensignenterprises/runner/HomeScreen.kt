package com.ensignenterprises.runner

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.asPaddingValues
import androidx.compose.foundation.layout.calculateEndPadding
import androidx.compose.foundation.layout.calculateStartPadding
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.safeDrawing
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.selection.selectableGroup
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalLayoutDirection
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.ensignenterprises.runner.core.format.RunFormat
import com.ensignenterprises.runner.core.groups.GroupsView
import com.ensignenterprises.runner.core.recording.Activity
import com.ensignenterprises.runner.core.recording.SavedRun
import com.ensignenterprises.runner.groups.FriendsRow
import com.ensignenterprises.runner.groups.GroupRow
import com.ensignenterprises.runner.groups.JoinRow
import com.ensignenterprises.runner.groups.LockedRow
import com.ensignenterprises.runner.groups.YourNameEditor
import com.ensignenterprises.runner.groups.YourNameRow
import com.ensignenterprises.runner.ui.Glyph
import com.ensignenterprises.runner.ui.GoldButton
import com.ensignenterprises.runner.ui.Warm
import com.ensignenterprises.runner.ui.currentFormat
import com.ensignenterprises.runner.ui.icon
import com.ensignenterprises.runner.ui.label
import java.util.UUID

/** Past runs or hikes, and the button that starts another. */
@Composable
fun HomeScreen(
    runs: List<SavedRun>?, groups: GroupsView, onStart: (Activity) -> Unit, onOpen: (String) -> Unit, onGroup: (UUID, Activity) -> Unit,
    onJoin: () -> Unit, onFriends: () -> Unit,
) {
    var activity by rememberSaveable { mutableStateOf(Activity.RUN) }
    var editingName by remember { mutableStateOf(false) }
    val groupName = groups.commonName
    if (editingName) YourNameEditor(groupName.orEmpty()) { editingName = false }
    val format = remember { currentFormat() }
    val shown = runs?.filter { it.activity == activity }
    val edges = WindowInsets.safeDrawing.asPaddingValues()
    val direction = LocalLayoutDirection.current
    Box(Modifier.fillMaxSize()) {
        if (shown?.isEmpty() == true) Glyph(activity.icon, Modifier.align(Alignment.Center), 64.dp, Warm.lineStrong)
        LazyColumn(
            Modifier.fillMaxSize(),
            contentPadding = PaddingValues(
                start = edges.calculateStartPadding(direction) + 8.dp, end = edges.calculateEndPadding(direction) + 8.dp,
                top = edges.calculateTopPadding() + 8.dp, bottom = edges.calculateBottomPadding() + 104.dp,
            ),
        ) {
            if (groups.isLoaded) {
                items(groups.groups, key = { it.id }) { group ->
                    GroupRow(group, activity, groups) { onGroup(group.id, activity) }
                }
                // Also with a group already. Someone can be in several, or need a new invite.
                item(key = "join") { JoinRow(onJoin) }
                item(key = "name") { YourNameRow(groupName ?: "Varies by group") { editingName = true } }
                if (groups.friends.isNotEmpty()) item(key = "friends") { FriendsRow(groups.friends, onFriends) }
            } else if (groups.isLocked) {
                item(key = "locked") { LockedRow() }
            }
            items(shown.orEmpty(), key = { it.id }) { run -> RunRow(run, format) { onOpen(run.id) } }
        }
        Row(
            Modifier.align(Alignment.BottomCenter).padding(bottom = edges.calculateBottomPadding() + 12.dp),
            Arrangement.spacedBy(12.dp), Alignment.CenterVertically,
        ) {
            Row(
                Modifier.clip(CircleShape).background(Warm.surface).border(1.dp, Warm.lineStrong, CircleShape).padding(6.dp).selectableGroup(),
                Arrangement.spacedBy(4.dp),
            ) {
                Destination(Activity.RUN, "Running", activity) { activity = it }
                Destination(Activity.HIKE, "Hiking", activity) { activity = it }
            }
            GoldButton(R.drawable.ic_play, if (activity == Activity.RUN) "Start run" else "Start hike", Modifier.size(64.dp), CircleShape) {
                onStart(activity)
            }
        }
    }
}

@Composable
private fun Destination(activity: Activity, name: String, current: Activity, onSelect: (Activity) -> Unit) {
    val isOn = activity == current
    val color = if (isOn) Warm.ink else Warm.muted
    Column(
        Modifier.clip(CircleShape).background(if (isOn) Warm.line else Color.Transparent)
            .selectable(isOn, role = Role.Tab) { onSelect(activity) }.widthIn(min = 92.dp).heightIn(min = 52.dp).padding(horizontal = 12.dp),
        Arrangement.Center, Alignment.CenterHorizontally,
    ) {
        Glyph(activity.icon, color = color)
        Text(name, color = color, fontSize = 12.sp, lineHeight = 16.sp, maxLines = 1)
    }
}

@Composable
private fun RunRow(run: SavedRun, format: RunFormat, onClick: () -> Unit) {
    Row(
        Modifier.fillMaxWidth().clip(RoundedCornerShape(10.dp)).clickable(role = Role.Button, onClick = onClick)
            .heightIn(min = 64.dp).padding(horizontal = 12.dp, vertical = 8.dp),
        Arrangement.SpaceBetween, Alignment.CenterVertically,
    ) {
        Column(Modifier.weight(1f)) {
            Text(format.distance(run.distance), style = Warm.serif, fontSize = 18.sp, lineHeight = 24.sp)
            Text(run.startedAt.label(), color = Warm.muted, style = Warm.figure)
        }
        Column(horizontalAlignment = Alignment.End) {
            Text(format.duration(run.time), style = Warm.figure, textAlign = TextAlign.End)
            val pace = if (run.time > 0) format.pace(run.distance / run.time) else null
            Text(pace ?: "–", color = Warm.muted, style = Warm.figure)
        }
    }
}
