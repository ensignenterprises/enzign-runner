package com.ensignenterprises.runner.groups

import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.OutlinedTextFieldDefaults
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalClipboard
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalFocusManager
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.input.KeyboardCapitalization
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import com.ensignenterprises.runner.R
import com.ensignenterprises.runner.core.friends.cleaned
import com.ensignenterprises.runner.core.groups.GroupException
import com.ensignenterprises.runner.core.groups.GroupInvite
import com.ensignenterprises.runner.core.groups.GroupsModel
import com.ensignenterprises.runner.core.groups.GroupsView
import com.ensignenterprises.runner.ui.Figure
import com.ensignenterprises.runner.ui.Glyph
import com.ensignenterprises.runner.ui.GoldButton
import com.ensignenterprises.runner.ui.NoteLine
import com.ensignenterprises.runner.ui.Warm
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.launch

/** Uses an invite, from a link that was opened or copied. */
@Composable
fun JoinScreen(groups: GroupsModel, view: GroupsView, opened: MutableStateFlow<String?>, onBack: () -> Unit) {
    // Not saved for later: whoever has it can use it.
    var invite by remember { mutableStateOf<GroupInvite?>(null) }
    var name by rememberSaveable { mutableStateOf<String?>(null) }
    var problem by remember { mutableStateOf<String?>(null) }
    val scope = rememberCoroutineScope()
    val clipboard = LocalClipboard.current
    val context = LocalContext.current
    val focus = LocalFocusManager.current
    val called = name ?: view.name

    fun use(text: String) {
        invite = GroupInvite.find(text)
        problem = if (invite == null) "This isn't an invite" else null
    }

    fun join() {
        val link = invite ?: return
        if (view.isJoining || cleaned(called) == null) return
        problem = null
        focus.clearFocus()
        scope.launch {
            try {
                // The group's page opens by itself, also when this one is gone by then.
                groups.join(link, called)
            } catch (failed: GroupException) {
                problem = failed.problem.text
            }
        }
    }

    LaunchedEffect(Unit) {
        opened.collect { link ->
            if (link == null) return@collect
            use(link)
            opened.value = null
        }
    }
    GroupPage(onBack, bottom = {
        Column(Modifier.padding(horizontal = 20.dp, vertical = 12.dp), Arrangement.spacedBy(12.dp), Alignment.CenterHorizontally) {
            problem?.let { Figure(R.drawable.ic_triangle_alert, "Problem", it) }
            Box(contentAlignment = Alignment.Center) {
                GoldButton(
                    R.drawable.ic_check, "Join", Modifier.size(64.dp), CircleShape,
                    isEnabled = invite != null && cleaned(called) != null && !view.isJoining, onClick = ::join,
                )
                if (view.isJoining) CircularProgressIndicator(Modifier.size(64.dp).padding(2.dp), Warm.ink)
            }
        }
    }) {
        Column(Modifier.fillMaxWidth(), Arrangement.spacedBy(24.dp), Alignment.CenterHorizontally) {
            // Large text needs the room.
            if (LocalDensity.current.fontScale < 1.5f) Glyph(R.drawable.ic_users, size = 64.dp, color = Warm.muted)
            if (invite == null) {
                Text("Copy the invite you got, then paste it here", color = Warm.muted, textAlign = TextAlign.Center)
                TextButton(
                    onClick = {
                        scope.launch {
                            val copied = clipboard.getClipEntry()?.clipData?.takeIf { it.itemCount > 0 }
                            use(copied?.getItemAt(0)?.coerceToText(context)?.toString().orEmpty())
                        }
                    },
                    border = BorderStroke(1.dp, Warm.lineStrong),
                ) {
                    Row(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.CenterVertically) {
                        Glyph(R.drawable.ic_clipboard_paste, size = 18.dp)
                        Text("Paste")
                    }
                }
            }
            OutlinedTextField(
                called, { name = it }, Modifier.fillMaxWidth(), label = { Text("Your name") }, singleLine = true, shape = RoundedCornerShape(12.dp),
                keyboardOptions = KeyboardOptions(capitalization = KeyboardCapitalization.Words, imeAction = ImeAction.Done),
                keyboardActions = KeyboardActions { focus.clearFocus() },
                colors = OutlinedTextFieldDefaults.colors(unfocusedBorderColor = Warm.lineStrong, focusedBorderColor = Warm.muted),
            )
            Notice()
        }
    }
}

/**
 * Joining starts the sharing. It says what `GroupState.Choice` begins with. Someone who
 * comes back keeps what they chose before, so nothing here may promise that a map is off.
 */
@Composable
private fun Notice() = Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
    // The whole first day counts, also what was before joining.
    NoteLine(R.drawable.ic_send, "Runs and hikes from today on go to this group automatically")
    NoteLine(R.drawable.ic_map, "Results, and a run's map only if you turn it on")
    NoteLine(R.drawable.ic_heart_pulse, "No heart rate")
    NoteLine(R.drawable.ic_sliders_horizontal, "Change it or turn it off in What I share")
    NoteLine(R.drawable.ic_history, "Back again? Your old choices stay")
}
