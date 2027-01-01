package com.ensignenterprises.runner.groups

import android.content.Intent
import android.widget.Toast
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ColumnScope
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.text.TextRange
import androidx.compose.ui.text.input.TextFieldValue
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.LocalLifecycleOwner
import androidx.lifecycle.repeatOnLifecycle
import com.ensignenterprises.runner.R
import com.ensignenterprises.runner.core.groups.GroupState
import com.ensignenterprises.runner.core.groups.GroupsModel
import com.ensignenterprises.runner.core.groups.GroupsView
import com.ensignenterprises.runner.runner
import com.ensignenterprises.runner.ui.Figure
import com.ensignenterprises.runner.ui.Glyph
import com.ensignenterprises.runner.ui.GoldButton
import com.ensignenterprises.runner.ui.Problem
import com.ensignenterprises.runner.ui.RoundButton
import com.ensignenterprises.runner.ui.Warm
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import java.util.UUID

/** Who is in a group, who waits, and how to bring someone. */
@Composable
fun PeopleScreen(id: UUID, groups: GroupsModel, view: GroupsView, onBack: () -> Unit, onLeft: () -> Unit) {
    val group = view.group(id)
    val app = LocalContext.current.runner
    val lifecycle = LocalLifecycleOwner.current.lifecycle
    LaunchedEffect(id, group?.isHost) {
        // Someone who uses the host's invite should show while the host still looks here.
        if (group?.isHost == true) {
            lifecycle.repeatOnLifecycle(Lifecycle.State.STARTED) {
                while (true) {
                    groups.look(id)
                    delay(5000)
                }
            }
        }
    }
    // They were seen, once this page closes.
    DisposableEffect(id) { onDispose { app.scope.launch { groups.change(id) { it.seen() } } } }
    GroupPage(onBack) {
        if (group != null) People(group, groups, view, onLeft) else if (view.isLoaded) Problem(R.drawable.ic_users, "Not there anymore")
    }
}

@Composable
private fun ColumnScope.People(group: GroupState, groups: GroupsModel, view: GroupsView, onLeft: () -> Unit) {
    val scope = rememberCoroutineScope()
    var isLeaving by remember { mutableStateOf(false) }
    var isRenaming by remember { mutableStateOf(false) }
    var isRenamingMe by remember { mutableStateOf(false) }
    var removing by remember { mutableStateOf<GroupState.Member?>(null) }

    Row(verticalAlignment = Alignment.CenterVertically) {
        Title(group.title, Modifier.weight(1f))
        if (group.isHost) RoundButton(R.drawable.ic_pencil, "Rename") { isRenaming = true }
    }
    ProblemLine(view.problems[group.id])
    if (group.isHost) Invite(Modifier.align(Alignment.CenterHorizontally).padding(vertical = 16.dp)) { groups.invite(group.id) }
    for (person in view.waiting[group.id].orEmpty()) {
        PersonRow(person.name) {
            RoundButton(R.drawable.ic_x, "Turn away ${person.name}") { scope.launch { groups.remove(person.id, group.id) } }
            RoundButton(R.drawable.ic_check, "Let ${person.name} in") { scope.launch { groups.approve(person.id, group.id) } }
        }
    }
    SectionWord(R.drawable.ic_users, "${group.members.size}")
    for (member in group.members) {
        val isMe = member.id == group.me
        PersonRow(if (isMe) group.myName else member.name, isMe, member.isNew) {
            if (member.isHost) Figure(R.drawable.ic_server, "Role", "Host")
            if (isMe) RoundButton(R.drawable.ic_pencil, "Change your name") { isRenamingMe = true }
            if (group.isHost && !isMe) RoundButton(R.drawable.ic_x, "Remove ${member.name}") { removing = member }
        }
    }
    Row(
        Modifier.fillMaxWidth().clickable(role = Role.Button) { isLeaving = true }.heightIn(min = 52.dp),
        Arrangement.spacedBy(12.dp), Alignment.CenterVertically,
    ) {
        Glyph(R.drawable.ic_log_out, color = Warm.muted)
        Text(if (group.isHost) "Forget group" else "Leave group", color = Warm.muted)
    }

    if (isLeaving) {
        val question = if (group.isHost) "Forget the group on this phone? Its server keeps running." else "Leave the group? What the others have of you stays with them."
        Ask(question, if (group.isHost) "Forget" else "Leave", onNo = { isLeaving = false }) {
            scope.launch {
                if (groups.leave(group.id)) onLeft()
            }
        }
    }
    removing?.let { member -> Ask("Remove ${member.name}?", "Remove", onNo = { removing = null }) { scope.launch { groups.remove(member.id, group.id) } } }
    if (isRenamingMe) YourNameEditor(group.myName) { isRenamingMe = false }
    if (isRenaming) Rename(group.name, "Name of the group", onDone = { isRenaming = false }) { scope.launch { groups.rename(group.id, it) } }
}

@Composable
fun YourNameEditor(current: String, onDone: () -> Unit) {
    val app = LocalContext.current.runner
    Rename(current, "Your name", "In all your groups, and on what you send to friends", onDone) { name ->
        // Outlives this page, or going back right away could lose it.
        app.scope.launch { if (!app.groups.callMe(name)) Toast.makeText(app, "Can't save this name", Toast.LENGTH_LONG).show() }
    }
}

/** Makes a link that works once, and hands it to the app it is sent with. */
@Composable
private fun Invite(modifier: Modifier, make: suspend () -> String?) {
    val scope = rememberCoroutineScope()
    val context = LocalContext.current
    var isInviting by remember { mutableStateOf(false) }
    Box(modifier, contentAlignment = Alignment.Center) {
        GoldButton(R.drawable.ic_user_plus, "Invite", Modifier.size(64.dp), CircleShape, isEnabled = !isInviting) {
            scope.launch {
                isInviting = true
                val link = make()
                isInviting = false
                if (link == null) return@launch
                val send = Intent(Intent.ACTION_SEND).setType("text/plain")
                    .putExtra(Intent.EXTRA_TEXT, "Join my group in Enzign Runner within an hour. Copy this, and paste it under Join a group. On iPhone, that is the person with a plus under Friends.\n$link")
                context.startActivity(Intent.createChooser(send, null))
            }
        }
        if (isInviting) CircularProgressIndicator(Modifier.size(64.dp).padding(2.dp), Warm.ink)
    }
}

@Composable
private fun PersonRow(name: String, isMe: Boolean = false, isNew: Boolean = false, actions: @Composable () -> Unit) {
    Row(Modifier.fillMaxWidth().heightIn(min = 56.dp), Arrangement.spacedBy(12.dp), Alignment.CenterVertically) {
        Avatar(name, isMe)
        Row(Modifier.weight(1f), Arrangement.spacedBy(12.dp), Alignment.CenterVertically) {
            Text(name, Modifier.weight(1f, fill = false), maxLines = 1, overflow = TextOverflow.Ellipsis)
            if (isMe) Text("You", color = Warm.muted, fontSize = 13.sp)
        }
        if (isNew) Text("New", color = Warm.muted, fontSize = 13.sp)
        actions()
    }
}

@Composable
private fun Rename(old: String, title: String, note: String? = null, onDone: () -> Unit, onName: (String) -> Unit) {
    // All of it is chosen, so typing takes its place.
    var name by remember { mutableStateOf(TextFieldValue(old, TextRange(0, old.length))) }
    val focus = remember { FocusRequester() }
    LaunchedEffect(Unit) { focus.requestFocus() }
    AlertDialog(
        onDismissRequest = onDone,
        title = { Text(title, style = Warm.serif.copy(fontSize = 22.sp, lineHeight = 28.sp)) },
        text = {
            Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
                OutlinedTextField(name, { name = it }, Modifier.focusRequester(focus), singleLine = true)
                note?.let { Text(it, color = Warm.muted) }
            }
        },
        confirmButton = {
            TextButton(enabled = name.text.isNotBlank(), onClick = {
                onDone()
                onName(name.text)
            }) { Text("OK") }
        },
        dismissButton = { TextButton(onClick = onDone) { Text("Cancel") } },
        containerColor = Warm.surface,
    )
}
