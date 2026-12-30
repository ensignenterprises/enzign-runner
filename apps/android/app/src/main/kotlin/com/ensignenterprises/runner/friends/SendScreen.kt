package com.ensignenterprises.runner.friends

import android.content.Context
import android.content.Intent
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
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
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalFocusManager
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.input.KeyboardCapitalization
import androidx.compose.ui.unit.dp
import androidx.core.content.FileProvider
import com.ensignenterprises.runner.R
import com.ensignenterprises.runner.core.format.RunFormat
import com.ensignenterprises.runner.core.friends.ShareChoice
import com.ensignenterprises.runner.core.friends.SharedOuting
import com.ensignenterprises.runner.core.friends.cleaned
import com.ensignenterprises.runner.core.groups.GroupsModel
import com.ensignenterprises.runner.core.groups.GroupsView
import com.ensignenterprises.runner.core.recording.SavedRun
import com.ensignenterprises.runner.groups.GroupPage
import com.ensignenterprises.runner.groups.Note
import com.ensignenterprises.runner.groups.ShareRow
import com.ensignenterprises.runner.groups.Title
import com.ensignenterprises.runner.groups.title
import com.ensignenterprises.runner.ui.Figure
import com.ensignenterprises.runner.ui.GoldButton
import com.ensignenterprises.runner.ui.Problem
import com.ensignenterprises.runner.ui.Warm
import com.ensignenterprises.runner.ui.currentFormat
import com.ensignenterprises.runner.ui.label
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import java.io.File
import java.io.IOException
import java.util.UUID

/** Chooses what a friend sees of a run, and shows exactly that. */
@Composable
fun SendScreen(run: SavedRun?, groups: GroupsModel, view: GroupsView, onBack: () -> Unit) = GroupPage(onBack) {
    if (run == null) return@GroupPage Problem(R.drawable.ic_triangle_alert, "Can't open this run")
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    val focus = LocalFocusManager.current
    val format = remember { currentFormat() }
    var choice by remember { mutableStateOf<ShareChoice?>(null) }
    var parcel by remember { mutableStateOf<GroupsModel.Parcel?>(null) }
    var name by rememberSaveable { mutableStateOf<String?>(null) }
    var problem by remember { mutableStateOf<String?>(null) }
    var isSending by remember { mutableStateOf(false) }
    val called = name ?: view.name
    LaunchedEffect(run.id, choice, view.sent.size) {
        val wanted = choice ?: run { if (groups.load()) groups.lastChoice(run.activity).also { choice = it } else ShareChoice() }
        parcel = groups.parcel(run, wanted)
        problem = if (parcel == null) "This run can't be sent" else null
    }

    fun send() {
        // Never what the switches said a moment ago: the first version that goes out is for good.
        val ready = parcel?.takeIf { it.choice == choice } ?: return
        focus.clearFocus()
        isSending = true
        scope.launch {
            val file = groups.file(ready, called)
            problem = when {
                file == null -> "Try again"
                !context.send(file, "${called.trim()} ${ready.outing.title(format)}") -> "Can't save on this phone"
                else -> null
            }
            isSending = false
        }
    }

    Title("Send to a friend")
    Column(Modifier.fillMaxWidth().padding(top = 16.dp), Arrangement.spacedBy(16.dp)) {
        val made = parcel
        if (made != null) Ticket(made.outing, format)
        OutlinedTextField(
            called, { name = it }, Modifier.fillMaxWidth(), label = { Text("Your name") }, singleLine = true, shape = RoundedCornerShape(12.dp),
            keyboardOptions = KeyboardOptions(capitalization = KeyboardCapitalization.Words, imeAction = ImeAction.Done),
            keyboardActions = KeyboardActions { focus.clearFocus() },
            colors = OutlinedTextFieldDefaults.colors(unfocusedBorderColor = Warm.lineStrong, focusedBorderColor = Warm.muted),
        )
        val shown = choice
        if (made != null && shown != null) {
            Column {
                if (made.isMapLocked) {
                    Note(R.drawable.ic_lock, "Map", "Sent without")
                } else if (made.canShowMap) {
                    ShareRow(R.drawable.ic_map, "Map", shown.map) { choice = shown.withMap(it) }
                    ShareRow(R.drawable.ic_play, "Flyover", shown.flyover) { choice = shown.withFlyover(it) }
                }
                if (made.hidden >= 50) Note(R.drawable.ic_eye_off, "Start and finish", "${format.distance(made.hidden)} hidden")
            }
        }
        problem?.let { Figure(R.drawable.ic_triangle_alert, "Problem", it) }
        Box(Modifier.align(Alignment.CenterHorizontally), Alignment.Center) {
            GoldButton(
                R.drawable.ic_send, "Send", Modifier.size(64.dp), CircleShape, isEnabled = parcel?.choice == choice && choice != null && cleaned(called) != null && !isSending,
                onClick = ::send,
            )
            if (isSending) CircularProgressIndicator(Modifier.size(64.dp).padding(2.dp), Warm.ink)
        }
    }
}

/** The numbers as a friend gets them. */
@OptIn(ExperimentalLayoutApi::class)
@Composable
private fun Ticket(outing: SharedOuting, format: RunFormat) = Column(
    Modifier.fillMaxWidth().background(Warm.surface, RoundedCornerShape(16.dp)).padding(18.dp), Arrangement.spacedBy(12.dp),
) {
    if (outing.map.isNotEmpty()) Outline(outing.map, Modifier.fillMaxWidth().height(150.dp))
    Title(outing.title(format))
    FlowRow(horizontalArrangement = Arrangement.spacedBy(20.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
        outing.date?.let { Figure(R.drawable.ic_calendar, "Day", it.label()) }
        Figure(R.drawable.ic_clock, "Time", format.duration(outing.seconds))
        outing.climb?.let { Figure(R.drawable.ic_mountain, "Climbed", format.height(it)) }
    }
}

/** What Android and the iPhone app call a file with a run. */
private const val TYPE = "application/vnd.ensignenterprises.runner+json"

/** Hands a file to the app it is sent with. False when it can't be saved. */
private suspend fun Context.send(text: String, name: String): Boolean {
    val file = try {
        withContext(Dispatchers.IO) {
            val all = File(cacheDir, "sending")
            // Whoever got one has read it by now.
            all.listFiles()?.filter { it.lastModified() < System.currentTimeMillis() - 86_400_000 }?.forEach { it.deleteRecursively() }
            // Each has a place of its own, because an app that got one may open that link again.
            val folder = File(all, "${UUID.randomUUID()}")
            if (!folder.mkdirs()) throw IOException("Can't make the folder")
            // Some letters can't be in the name of a file.
            File(folder, "${name.replace(Regex("[^\\p{L}\\p{N} .,'-]"), " ").take(80).trim()}.enzignrun").apply { writeText(text) }
        }
    } catch (_: IOException) {
        return false
    }
    val link = FileProvider.getUriForFile(this, "$packageName.files", file)
    val intent = Intent(Intent.ACTION_SEND).setType(TYPE).putExtra(Intent.EXTRA_STREAM, link).addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
    startActivity(Intent.createChooser(intent, null))
    return true
}
