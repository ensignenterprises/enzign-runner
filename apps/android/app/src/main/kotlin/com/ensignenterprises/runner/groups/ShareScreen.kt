package com.ensignenterprises.runner.groups

import androidx.annotation.DrawableRes
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.selection.selectableGroup
import androidx.compose.foundation.selection.toggleable
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material3.Switch
import androidx.compose.material3.SwitchDefaults
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.ensignenterprises.runner.R
import com.ensignenterprises.runner.core.friends.ShareChoice
import com.ensignenterprises.runner.core.friends.SharedOuting
import com.ensignenterprises.runner.core.groups.GroupState
import com.ensignenterprises.runner.core.groups.GroupsModel
import com.ensignenterprises.runner.core.groups.GroupsView
import com.ensignenterprises.runner.core.recording.Activity
import com.ensignenterprises.runner.runner
import com.ensignenterprises.runner.ui.Glyph
import com.ensignenterprises.runner.ui.Problem
import com.ensignenterprises.runner.ui.Warm
import com.ensignenterprises.runner.ui.icon
import com.ensignenterprises.runner.ui.label
import kotlinx.coroutines.launch
import java.util.UUID

/** What a group gets, and what single people in it get instead. */
@Composable
fun ShareScreen(id: UUID, groups: GroupsModel, view: GroupsView, onBack: () -> Unit) {
    val group = view.group(id)
    val app = LocalContext.current.runner
    // Not after every switch, because someone may change several.
    DisposableEffect(id) { onDispose { app.scope.launch { groups.sync(id) } } }
    GroupPage(onBack) {
        if (group == null) {
            if (view.isLoaded) Problem(R.drawable.ic_users, "Not there anymore")
            return@GroupPage
        }
        // Outlives this page, or going back right away could lose the last switch.
        Sharing(group) { edit -> app.scope.launch { groups.change(id, edit) } }
    }
}

@Composable
private fun Sharing(group: GroupState, change: ((GroupState) -> GroupState) -> Unit) {
    /** Null for everybody. */
    var chosen by remember { mutableStateOf<UUID?>(null) }
    val person = group.others.firstOrNull { it.id == chosen }?.id
    val choice = person?.let(group::choice) ?: group.choice

    Title("What I share")
    Row(
        Modifier.padding(vertical = 16.dp).horizontalScroll(rememberScrollState()).selectableGroup(), Arrangement.spacedBy(16.dp), Alignment.Top,
    ) {
        Receiver("Group", person == null, isOwn = false, onClick = { chosen = null }) { Glyph(R.drawable.ic_users, size = 22.dp, color = it) }
        for (member in group.others) {
            Receiver(member.name, person == member.id, member.id in group.ownChoices, onClick = { chosen = member.id }) {
                Text(String(Character.toChars(member.name.codePointAt(0))).uppercase(), color = it, fontSize = 20.sp)
            }
        }
    }
    fun choose(activity: Activity, edit: (ShareChoice?) -> ShareChoice?) = change { state ->
        val old = person?.let(state::choice) ?: state.choice
        val new = old.with(activity, edit(old[activity]))
        if (person == null) state.copy(choice = new) else state.choosing(new, person)
    }
    Row(verticalAlignment = Alignment.CenterVertically) {
        Box(Modifier.weight(1f))
        for (activity in ACTIVITIES) {
            Column(Modifier.width(72.dp).clearAndSetSemantics {}, horizontalAlignment = Alignment.CenterHorizontally) {
                Glyph(activity.icon, color = Warm.muted)
                Text(activity.many, color = Warm.muted, fontSize = 13.sp)
            }
        }
    }
    Line(R.drawable.ic_clock, "Time", choice, { true }, { it != null }) { activity, isOn -> choose(activity) { if (isOn) it ?: ShareChoice() else null } }
    // A hike shows its trail and never the recording, and this app doesn't know trails yet.
    Line(R.drawable.ic_map, "Map", choice, { it == Activity.RUN }, { it?.map == true }) { activity, isOn ->
        choose(activity) { (it ?: ShareChoice()).withMap(isOn) }
    }
    Line(R.drawable.ic_play, "Flyover", choice, { it == Activity.RUN }, { it?.flyover == true }) { activity, isOn ->
        choose(activity) { (it ?: ShareChoice()).withFlyover(isOn) }
    }
    if (person != null && person in group.ownChoices) {
        TextButton(onClick = { change { it.choosing(null, person) } }) {
            Row(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.CenterVertically) {
                Glyph(R.drawable.ic_undo_2, size = 18.dp)
                Text("Same as group")
            }
        }
    }
    Note(R.drawable.ic_eye_off, "Start and finish", "Always hidden on a map")
    SharedOuting.date(group.since)?.let { Note(R.drawable.ic_calendar, "Since", it.label()) }
}

@Composable
private fun Receiver(name: String, isOn: Boolean, isOwn: Boolean, onClick: () -> Unit, picture: @Composable (Color) -> Unit) {
    val color = if (isOn) Warm.ink else Warm.muted
    Column(
        Modifier.widthIn(min = 60.dp, max = 96.dp).selectable(isOn, role = Role.RadioButton, onClick = onClick),
        Arrangement.spacedBy(6.dp), Alignment.CenterHorizontally,
    ) {
        Box(
            Modifier.size(48.dp).clip(CircleShape).background(if (isOn) Warm.ink else Color.Transparent)
                .border(1.5.dp, if (isOn) Warm.ink else Warm.lineStrong, CircleShape),
            contentAlignment = Alignment.Center,
        ) { picture(if (isOn) Warm.paper else Warm.muted) }
        Row(horizontalArrangement = Arrangement.spacedBy(4.dp), verticalAlignment = Alignment.CenterVertically) {
            Text(name, Modifier.weight(1f, fill = false), color, fontSize = 13.sp, maxLines = 1, overflow = TextOverflow.Ellipsis)
            if (isOwn) Glyph(R.drawable.ic_sliders_horizontal, size = 12.dp, color = color)
        }
    }
}

private val ACTIVITIES = listOf(Activity.HIKE, Activity.RUN)
private val Activity.many get() = if (this == Activity.HIKE) "Hikes" else "Runs"

/** One thing to share, with a switch for hikes and one for runs. */
@Composable
private fun Line(
    @DrawableRes icon: Int, name: String, choice: GroupState.Choice, has: (Activity) -> Boolean, isOn: (ShareChoice?) -> Boolean,
    onChange: (Activity, Boolean) -> Unit,
) = Row(Modifier.fillMaxWidth().heightIn(min = 56.dp), verticalAlignment = Alignment.CenterVertically) {
    Row(Modifier.weight(1f).clearAndSetSemantics {}, Arrangement.spacedBy(12.dp), Alignment.CenterVertically) {
        Glyph(icon, color = Warm.muted)
        Text(name, fontSize = 20.sp)
    }
    for (activity in ACTIVITIES) {
        Box(Modifier.width(72.dp), Alignment.Center) {
            if (has(activity)) {
                Switch(
                    isOn(choice[activity]), { onChange(activity, it) }, Modifier.semantics { contentDescription = "$name, ${activity.many.lowercase()}" }, colors = switchColors(),
                )
            } else {
                Text("–", Modifier.semantics { contentDescription = "$name, ${activity.many.lowercase()}, not yet" }, Warm.muted)
            }
        }
    }
}

@Composable
private fun switchColors() = SwitchDefaults.colors(
    checkedTrackColor = Warm.lineStrong, checkedThumbColor = Warm.ink, uncheckedTrackColor = Warm.paper, uncheckedThumbColor = Warm.lineStrong,
    uncheckedBorderColor = Warm.lineStrong,
)

@Composable
fun ShareRow(@DrawableRes icon: Int, name: String, isOn: Boolean, onChange: (Boolean) -> Unit) {
    Row(
        Modifier.fillMaxWidth().toggleable(isOn, role = Role.Switch, onValueChange = onChange).heightIn(min = 56.dp),
        Arrangement.spacedBy(12.dp), Alignment.CenterVertically,
    ) {
        Glyph(icon, color = Warm.muted)
        Text(name, Modifier.weight(1f), fontSize = 20.sp)
        Switch(isOn, onCheckedChange = null, colors = switchColors())
    }
}

@Composable
fun Note(@DrawableRes icon: Int, name: String, value: String) {
    Row(Modifier.fillMaxWidth().heightIn(min = 48.dp).semantics(mergeDescendants = true) {}, Arrangement.spacedBy(12.dp), Alignment.CenterVertically) {
        Glyph(icon, color = Warm.muted)
        Text(name, Modifier.weight(1f), Warm.muted)
        Text(value, color = Warm.muted)
    }
}
