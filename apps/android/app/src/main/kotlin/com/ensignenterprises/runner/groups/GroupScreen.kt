package com.ensignenterprises.runner.groups

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.safeDrawingPadding
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.Text
import androidx.compose.material3.pulltorefresh.PullToRefreshBox
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.LocalLifecycleOwner
import androidx.lifecycle.repeatOnLifecycle
import com.ensignenterprises.runner.R
import com.ensignenterprises.runner.core.format.RunFormat
import com.ensignenterprises.runner.core.friends.SharedOuting
import com.ensignenterprises.runner.core.groups.GroupState
import com.ensignenterprises.runner.core.groups.GroupsModel
import com.ensignenterprises.runner.core.groups.GroupsView
import com.ensignenterprises.runner.core.groups.Leaderboard
import com.ensignenterprises.runner.core.recording.Activity
import com.ensignenterprises.runner.ui.Choice
import com.ensignenterprises.runner.ui.Choices
import com.ensignenterprises.runner.ui.Glyph
import com.ensignenterprises.runner.ui.Problem
import com.ensignenterprises.runner.ui.RoundButton
import com.ensignenterprises.runner.ui.Warm
import com.ensignenterprises.runner.ui.currentFormat
import com.ensignenterprises.runner.ui.icon
import com.ensignenterprises.runner.ui.label
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import java.time.LocalDate
import java.time.format.TextStyle
import java.util.Locale
import java.util.UUID

/** Who did the most, and what everybody did lately. */
@Composable
fun GroupScreen(
    id: UUID, first: Activity, groups: GroupsModel, view: GroupsView, onBack: () -> Unit, onPeople: () -> Unit, onShare: () -> Unit,
    onMember: (UUID, Activity) -> Unit, onOpen: (SharedOuting) -> Unit,
) {
    val group = view.group(id)
    val isIn = group?.isIn == true
    val lifecycle = LocalLifecycleOwner.current.lifecycle
    LaunchedEffect(id, isIn) {
        lifecycle.repeatOnLifecycle(Lifecycle.State.STARTED) {
            groups.sync(id)
            // Asks again now and then, so the page changes when the host says yes.
            while (!isIn) {
                delay(10_000)
                groups.sync(id)
            }
        }
    }
    Column(Modifier.fillMaxSize().safeDrawingPadding(), horizontalAlignment = Alignment.CenterHorizontally) {
        PageBar(onBack) {
            if (group == null) return@PageBar
            if (isIn) RoundButton(R.drawable.ic_sliders_horizontal, "What I share", onClick = onShare)
            RoundButton(if (group.isHost) R.drawable.ic_user_plus else R.drawable.ic_users, "People", onClick = onPeople)
        }
        when {
            group == null -> if (view.isLoaded) Problem(R.drawable.ic_users, "Not there anymore")
            !isIn -> Problem(R.drawable.ic_hourglass, view.problems[id]?.text ?: "Waiting for the host")
            else -> Page(group, first, groups, view, onPeople, onMember, onOpen)
        }
    }
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun Page(
    group: GroupState, first: Activity, groups: GroupsModel, view: GroupsView, onPeople: () -> Unit,
    onMember: (UUID, Activity) -> Unit, onOpen: (SharedOuting) -> Unit,
) {
    val format = remember { currentFormat() }
    val scope = rememberCoroutineScope()
    var isRefreshing by remember { mutableStateOf(false) }
    var activity by rememberSaveable { mutableStateOf(first) }
    var kind by rememberSaveable { mutableStateOf(Leaderboard.Kind.DISTANCE) }
    var period by rememberSaveable { mutableIntStateOf(0) }
    val today = LocalDate.now()
    val span = listOf(Leaderboard.Span.month(today), Leaderboard.Span.year(today), Leaderboard.Span.ALL)[period]
    val places = remember(group, view.sent, activity, kind, period, today) { group.board(view.sent, activity, kind, span).places }
    val recent = remember(group, activity) { group.outings.filter { it.activity == activity }.take(40) }
    PullToRefreshBox(
        isRefreshing,
        onRefresh = {
            scope.launch {
                isRefreshing = true
                groups.sync(group.id)
                isRefreshing = false
            }
        },
        Modifier.widthIn(max = 640.dp).fillMaxSize(),
    ) {
        LazyColumn(Modifier.fillMaxSize(), contentPadding = PaddingValues(20.dp, 8.dp, 20.dp, 24.dp)) {
            item {
                Title(group.title)
                ProblemLine(view.problems[group.id])
                News(group, view, onPeople)
                Choices(listOf(Choice(Activity.RUN.icon, "Runs"), Choice(Activity.HIKE.icon, "Hikes")), activity.ordinal, Modifier.padding(top = 12.dp)) {
                    activity = Activity.entries[it]
                }
                Choices(
                    listOf(Choice(R.drawable.ic_move_right, "Distance"), Choice(R.drawable.ic_mountain, "Climb")), kind.ordinal, Modifier.padding(top = 8.dp),
                ) { kind = Leaderboard.Kind.entries[it] }
                Choices(listOf("Month", "Year", "All").map { Choice(null, it) }, period, Modifier.padding(top = 8.dp)) { period = it }
                val month = today.month.getDisplayName(TextStyle.FULL, Locale.ENGLISH)
                SectionWord(R.drawable.ic_trophy, listOf(month, "${today.year}", "All")[period], Modifier.padding(top = 8.dp))
            }
            items(places, key = { "place ${it.id}" }) { place ->
                val isMe = place.id == group.me
                val amount = if (kind == Leaderboard.Kind.DISTANCE) format.total(place.amount) else format.height(place.amount)
                RankRow(place, group.member(place.id)?.name.orEmpty(), isMe, amount) { onMember(place.id, activity) }
            }
            item { SectionWord(R.drawable.ic_history, "Recent", Modifier.padding(top = 12.dp)) }
            if (recent.isEmpty()) {
                item {
                    Column(Modifier.fillMaxWidth().padding(24.dp), Arrangement.spacedBy(8.dp), Alignment.CenterHorizontally) {
                        Glyph(activity.icon, size = 48.dp, color = Warm.lineStrong)
                        Text("Nothing yet", color = Warm.muted)
                    }
                }
            }
            items(recent, key = { "${it.key}" }) { outing -> OutingRow(outing, format) { onOpen(outing) } }
        }
    }
}

/**
 * Who came, because they get what is shared with the group. The host also sees who
 * waits.
 */
@Composable
private fun News(group: GroupState, view: GroupsView, onPeople: () -> Unit) {
    val waiting = view.waiting[group.id].orEmpty()
    val new = group.members.filter { it.isNew }
    val (names, text) = when {
        waiting.isNotEmpty() -> waiting.map { it.name }.let { it to "${it.joinToString()} ${if (it.size == 1) "wants" else "want"} to join" }
        new.isNotEmpty() -> new.map { it.name }.let { it to "New: ${it.joinToString()}" }
        else -> return
    }
    Row(
        Modifier.padding(top = 8.dp).fillMaxWidth().clip(RoundedCornerShape(12.dp)).background(Warm.surface)
            .clickable(role = Role.Button, onClick = onPeople).heightIn(min = 52.dp).padding(12.dp),
        Arrangement.spacedBy(10.dp), Alignment.CenterVertically,
    ) {
        Row(horizontalArrangement = Arrangement.spacedBy((-6).dp)) { for (name in names.take(4)) Avatar(name, size = 24.dp) }
        Text(text, Modifier.weight(1f), maxLines = 2, overflow = TextOverflow.Ellipsis)
        Glyph(R.drawable.ic_chevron_right, size = 16.dp, color = Warm.muted)
    }
}

@Composable
private fun RankRow(place: Leaderboard.Place, called: String, isMe: Boolean, amount: String, onClick: () -> Unit) {
    val name = if (isMe) "You" else called
    Row(
        Modifier.fillMaxWidth().clip(RoundedCornerShape(10.dp)).background(if (isMe) Warm.surface else Color.Transparent)
            .clickable(role = Role.Button, onClick = onClick)
            .clearAndSetSemantics { contentDescription = "${place.rank}, $name, $amount" }.padding(horizontal = 8.dp, vertical = 10.dp),
        Arrangement.spacedBy(12.dp), Alignment.CenterVertically,
    ) {
        Text("${place.rank}", Modifier.widthIn(min = 16.dp), Warm.muted, style = Warm.figure)
        Avatar(called, isMe)
        Column(Modifier.weight(1f), Arrangement.spacedBy(6.dp)) {
            Row(horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                Text(name, Modifier.weight(1f), maxLines = 1, overflow = TextOverflow.Ellipsis)
                Text(amount, style = Warm.figure)
            }
            Meter(place.share)
        }
    }
}

/** Such as "6.13 mi", or how long it took without a distance. */
fun SharedOuting.title(format: RunFormat) = trail?.name ?: meters?.let(format::distance) ?: format.duration(seconds)

/** One run or hike of someone. It says with an icon whether a map came with it, and never loads one. */
@Composable
fun OutingRow(outing: SharedOuting, format: RunFormat, onClick: () -> Unit) {
    Row(
        Modifier.fillMaxWidth().clip(RoundedCornerShape(10.dp)).clickable(role = Role.Button, onClick = onClick).heightIn(min = 64.dp)
            .padding(vertical = 8.dp),
        Arrangement.spacedBy(12.dp), Alignment.CenterVertically,
    ) {
        Box(Modifier.clip(RoundedCornerShape(10.dp)).background(Warm.surface).padding(12.dp)) {
            Glyph(if (outing.hasMap) outing.activity.icon else R.drawable.ic_clock, color = Warm.muted)
        }
        Column(Modifier.weight(1f), Arrangement.spacedBy(4.dp)) {
            Text(outing.title(format), style = Warm.serif, fontSize = 18.sp, lineHeight = 24.sp, maxLines = 1, overflow = TextOverflow.Ellipsis)
            Row(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.CenterVertically) {
                Avatar(outing.by.name, size = 20.dp)
                Text("${outing.by.name}, ${outing.date?.label().orEmpty()}", color = Warm.muted, style = Warm.figure, maxLines = 1, overflow = TextOverflow.Ellipsis)
            }
        }
        Text(format.duration(outing.seconds), style = Warm.figure)
    }
}
