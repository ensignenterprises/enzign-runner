package com.ensignenterprises.runner.groups

import androidx.annotation.DrawableRes
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ColumnScope
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.RowScope
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.safeDrawingPadding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.ensignenterprises.runner.R
import com.ensignenterprises.runner.core.friends.SharedOuting
import com.ensignenterprises.runner.core.groups.GroupProblem
import com.ensignenterprises.runner.core.groups.GroupState
import com.ensignenterprises.runner.core.groups.GroupsView
import com.ensignenterprises.runner.core.groups.Leaderboard
import com.ensignenterprises.runner.core.recording.Activity
import com.ensignenterprises.runner.ui.Figure
import com.ensignenterprises.runner.ui.Glyph
import com.ensignenterprises.runner.ui.RoundButton
import com.ensignenterprises.runner.ui.Warm
import java.time.LocalDate

/** The name comes with the first look at the group. */
val GroupState.title get() = name.ifEmpty { "Group" }

val GroupProblem.text
    get() = when (this) {
        GroupProblem.UNREACHABLE -> "Can't reach the group"
        GroupProblem.REMOVED -> "Not in the group anymore"
        GroupProblem.REFUSED -> "Not possible right now"
        GroupProblem.USED_INVITE -> "This invite was used or is too old"
        GroupProblem.FULL -> "The group is full"
        GroupProblem.BROKEN -> "Something is wrong with the group"
        GroupProblem.STORAGE -> "Can't save on this phone"
    }

/**
 * The owner's own count is like everybody else's: only what somebody here has, and
 * with the numbers they have.
 */
fun GroupState.board(sent: Collection<SharedOuting>, activity: Activity, kind: Leaderboard.Kind, span: Leaderboard.Span) =
    Leaderboard(outings + shared(sent), members.map { it.id }, activity, kind, span)

/** The first letter of someone's name. The owner's is filled. */
@Composable
fun Avatar(name: String, isMe: Boolean = false, size: Dp = 32.dp) {
    val letter = if (name.isEmpty()) "?" else String(Character.toChars(name.codePointAt(0))).uppercase()
    Box(
        Modifier.size(size).clip(CircleShape).background(if (isMe) Warm.ink else Warm.paper).border(1.5.dp, Warm.ink, CircleShape)
            .clearAndSetSemantics {},
        contentAlignment = Alignment.Center,
    ) { Text(letter, color = if (isMe) Warm.paper else Warm.ink, fontSize = (size.value * 0.45f).sp, lineHeight = size.value.sp) }
}

/** A page with a way back and its own buttons above it. What is at the bottom stays in reach. */
@Composable
fun GroupPage(
    onBack: () -> Unit, actions: @Composable RowScope.() -> Unit = {}, bottom: @Composable () -> Unit = {}, content: @Composable ColumnScope.() -> Unit,
) {
    Column(Modifier.fillMaxSize().safeDrawingPadding(), horizontalAlignment = Alignment.CenterHorizontally) {
        PageBar(onBack, actions)
        Column(
            Modifier.weight(1f).widthIn(max = 640.dp).fillMaxWidth().verticalScroll(rememberScrollState()).padding(horizontal = 20.dp, vertical = 8.dp),
            content = content,
        )
        bottom()
    }
}

@Composable
fun PageBar(onBack: () -> Unit, actions: @Composable RowScope.() -> Unit = {}) =
    Row(Modifier.fillMaxWidth().padding(12.dp), Arrangement.SpaceBetween) {
        RoundButton(R.drawable.ic_arrow_left, "Back", onClick = onBack)
        Row(horizontalArrangement = Arrangement.spacedBy(8.dp), content = actions)
    }

@Composable
fun Title(text: String, modifier: Modifier = Modifier) =
    Text(text, modifier.semantics { heading() }, style = Warm.serif, fontSize = 32.sp, lineHeight = 38.sp)

/** What the list below it is about. */
@Composable
fun SectionWord(@DrawableRes icon: Int, word: String, modifier: Modifier = Modifier) =
    Row(modifier.heightIn(min = 40.dp).semantics(mergeDescendants = true) { heading() }, Arrangement.spacedBy(8.dp), Alignment.CenterVertically) {
        Glyph(icon, size = 18.dp, color = Warm.muted)
        Text(word, color = Warm.muted, style = Warm.figure)
    }

@Composable
fun ProblemLine(problem: GroupProblem?) {
    if (problem != null) Figure(R.drawable.ic_triangle_alert, "Problem", problem.text, Modifier.padding(vertical = 8.dp))
}

/** From 0 to 1. */
@Composable
fun Meter(share: Double, modifier: Modifier = Modifier) =
    Box(modifier.fillMaxWidth().height(4.dp).clip(CircleShape).background(Warm.line)) {
        if (share > 0) Box(Modifier.fillMaxWidth(share.coerceIn(0.0, 1.0).toFloat()).height(4.dp).clip(CircleShape).background(Warm.muted))
    }

/** Asks before something that can't be undone. */
@Composable
fun Ask(question: String, yes: String, onNo: () -> Unit, onYes: () -> Unit) = AlertDialog(
    onDismissRequest = onNo,
    title = { Text(question, style = Warm.serif.copy(fontSize = 22.sp, lineHeight = 28.sp)) },
    confirmButton = {
        TextButton(onClick = {
            onNo()
            onYes()
        }) { Text(yes) }
    },
    dismissButton = { TextButton(onClick = onNo) { Text("Cancel") } },
    containerColor = Warm.surface,
)

@Composable
private fun OpenRow(name: String, onClick: () -> Unit, content: @Composable RowScope.() -> Unit) {
    val shape = RoundedCornerShape(12.dp)
    Row(
        Modifier.fillMaxWidth().padding(horizontal = 8.dp, vertical = 4.dp).clip(shape).border(1.dp, Warm.lineStrong, shape)
            .clickable(role = Role.Button, onClick = onClick).clearAndSetSemantics { contentDescription = name }
            .heightIn(min = 52.dp).padding(horizontal = 12.dp),
        Arrangement.spacedBy(12.dp), Alignment.CenterVertically, content,
    )
}

/** Opens a group from the first page, with the owner's rank this month. */
@Composable
fun GroupRow(group: GroupState, activity: Activity, groups: GroupsView, onClick: () -> Unit) {
    val rank = group.board(groups.sent, activity, Leaderboard.Kind.DISTANCE, Leaderboard.Span.month(LocalDate.now())).rank(group.me)
    val waiting = groups.waiting[group.id].orEmpty().size
    val state = when {
        !group.isIn -> "waiting for the host"
        groups.problems[group.id] != null -> "problem"
        waiting > 0 -> "$waiting waiting to join"
        rank != null -> "rank $rank of ${group.members.size} this month"
        else -> ""
    }
    OpenRow("${group.title}, $state", onClick) {
        Glyph(R.drawable.ic_users)
        Text(group.title, Modifier.weight(1f), style = Warm.serif, fontSize = 18.sp, maxLines = 1, overflow = TextOverflow.Ellipsis)
        Row(horizontalArrangement = Arrangement.spacedBy((-6).dp)) { for (member in group.others.take(3)) Avatar(member.name, size = 24.dp) }
        when {
            !group.isIn -> Glyph(R.drawable.ic_hourglass, size = 16.dp, color = Warm.muted)
            groups.problems[group.id] != null -> Glyph(R.drawable.ic_triangle_alert, size = 16.dp)
            waiting > 0 -> Figure(R.drawable.ic_user_plus, "Waiting", "$waiting")
            rank != null && group.others.isNotEmpty() -> Figure(R.drawable.ic_trophy, "Rank this month", "$rank/${group.members.size}")
        }
    }
}

@Composable
fun JoinRow(onClick: () -> Unit) = OpenRow("Join a group", onClick) {
    Glyph(R.drawable.ic_users)
    Text("Join a group", Modifier.weight(1f), style = Warm.serif, fontSize = 18.sp)
    Glyph(R.drawable.ic_chevron_right, size = 16.dp, color = Warm.muted)
}

@Composable
fun YourNameRow(name: String, onClick: () -> Unit) = OpenRow("Your name in groups $name".trimEnd(), onClick) {
    Glyph(R.drawable.ic_pencil)
    Column(Modifier.weight(1f).padding(vertical = 8.dp)) {
        Text("Your name in groups", style = Warm.serif, fontSize = 18.sp)
        if (name.isNotEmpty()) Text(name, color = Warm.muted, maxLines = 1, overflow = TextOverflow.Ellipsis)
    }
}

/** What friends sent as a file. */
@Composable
fun FriendsRow(outings: List<SharedOuting>, onClick: () -> Unit) = OpenRow("Friends", onClick) {
    Glyph(R.drawable.ic_send)
    Text("Friends", Modifier.weight(1f), style = Warm.serif, fontSize = 18.sp)
    Row(horizontalArrangement = Arrangement.spacedBy((-6).dp)) { for (one in outings.distinctBy { it.by.id }.take(3)) Avatar(one.by.name, size = 24.dp) }
}

/** The phone can't open its keys. It tries again each time the app opens. */
@Composable
fun LockedRow() = Figure(
    R.drawable.ic_triangle_alert, "Problem", "Groups can't be opened right now", Modifier.padding(horizontal = 12.dp, vertical = 16.dp),
)
