package com.ensignenterprises.runner

import android.content.ContentResolver
import android.content.Intent
import android.net.Uri
import android.os.Bundle
import android.widget.Toast
import androidx.activity.ComponentActivity
import androidx.activity.SystemBarStyle
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.compose.material3.Surface
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.produceState
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.platform.LocalContext
import androidx.core.content.IntentCompat
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.LocalLifecycleOwner
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import androidx.lifecycle.lifecycleScope
import androidx.lifecycle.repeatOnLifecycle
import androidx.navigation.compose.NavHost
import androidx.navigation.compose.composable
import androidx.navigation.compose.rememberNavController
import com.ensignenterprises.runner.core.groups.GroupsModel
import com.ensignenterprises.runner.core.recording.Activity
import com.ensignenterprises.runner.core.recording.RecordState
import com.ensignenterprises.runner.core.recording.SavedRun
import com.ensignenterprises.runner.friends.SendScreen
import com.ensignenterprises.runner.friends.readShared
import com.ensignenterprises.runner.friends.text
import com.ensignenterprises.runner.groups.groupPages
import com.ensignenterprises.runner.record.RecordScreen
import com.ensignenterprises.runner.run.RunScreen
import com.ensignenterprises.runner.ui.RunnerTheme
import com.ensignenterprises.runner.ui.Warm
import com.ensignenterprises.runner.welcome.WelcomeScreen
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import java.util.UUID

class MainActivity : ComponentActivity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        // Not again when Android brings the screen back.
        if (savedInstanceState == null) open(intent)
        val bars = SystemBarStyle.dark(android.graphics.Color.TRANSPARENT)
        enableEdgeToEdge(bars, bars)
        setContent {
            RunnerTheme { Surface(color = Warm.paper, contentColor = Warm.ink) { Screens() } }
        }
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        open(intent)
    }

    private fun open(intent: Intent) {
        val link = when (intent.action) {
            Intent.ACTION_VIEW -> intent.data
            Intent.ACTION_SEND -> IntentCompat.getParcelableExtra(intent, Intent.EXTRA_STREAM, Uri::class.java)
            else -> null
        } ?: return
        if (link.scheme == "enzign-runner") runner.invite.value = link.toString()
        // Only from other apps. A path could be to this app's own files.
        if (link.scheme == ContentResolver.SCHEME_CONTENT) lifecycleScope.launch { add(link) }
    }

    private suspend fun add(file: Uri) {
        val (key, problem) = readShared(file)?.let { runner.groups.open(it) } ?: (null to GroupsModel.FileProblem.UNREADABLE)
        if (key != null) runner.opened.value = key
        if (problem != null) Toast.makeText(this, problem.text, Toast.LENGTH_LONG).show()
    }

    override fun onResume() {
        super.onResume()
        // Someone may come back from the settings.
        runner.record.accessChanged()
    }
}

@Composable
private fun Screens() {
    val app = LocalContext.current.runner
    val state by app.record.state.collectAsStateWithLifecycle()
    val pages = rememberNavController()
    var changes by remember { mutableIntStateOf(0) }
    // Null until they are read, so the list doesn't look empty for a moment.
    val runs by produceState<List<SavedRun>?>(null, changes) { value = withContext(Dispatchers.IO) { app.shelf.finished() } }

    LaunchedEffect(Unit) {
        app.record.wake()
    }

    val groups by app.groups.view.collectAsStateWithLifecycle()
    val isRecording = state.phase != RecordState.Phase.CLOSED
    val lifecycle = LocalLifecycleOwner.current.lifecycle
    LaunchedEffect(changes, isRecording) {
        // During a run the groups are out of sight, and asking costs battery.
        if (!isRecording) lifecycle.repeatOnLifecycle(Lifecycle.State.STARTED) { app.groups.syncAll() }
    }

    // A run that was cut off comes first, so that nobody loses it over new terms.
    if (isRecording) return RecordScreen(app.record, state)
    val isAgreed by app.terms.isAgreed.collectAsStateWithLifecycle()
    if (!isAgreed) return WelcomeScreen { app.terms.agree() }
    NavHost(pages, startDestination = "home") {
        composable("home") { 
            HomeScreen(
                runs, groups, onStart = app.record::open, onOpen = { pages.navigate("run/$it") { launchSingleTop = true } },
                onGroup = { id, activity -> pages.navigate("group/$id/$activity") { launchSingleTop = true } },
                onJoin = { pages.navigate("join") { launchSingleTop = true } }, onFriends = { pages.navigate("friends") { launchSingleTop = true } },
            )
        }
        groupPages(pages, app.groups, app.invite)
        composable("run/{id}") { entry ->
            val id = UUID.fromString(entry.arguments?.getString("id"))
            RunScreen(id, app.shelf, onBack = { pages.popBackStack("home", inclusive = false) }, onSend = { pages.navigate("send/$id") { launchSingleTop = true } }) {
                changes += 1
                pages.popBackStack("home", inclusive = false)
            }
        }
        composable("send/{id}") { entry ->
            // Null for a moment after the app was closed, while the list is read.
            val all = runs ?: return@composable
            SendScreen(all.firstOrNull { it.id == entry.arguments?.getString("id") }, app.groups, groups) { pages.popBackStack() }
        }
    }
    val invite by app.invite.collectAsStateWithLifecycle()
    LaunchedEffect(invite) {
        if (invite != null) pages.navigate("join") { popUpTo("home") }
    }
    val opened by app.opened.collectAsStateWithLifecycle()
    LaunchedEffect(opened) {
        val key = opened ?: return@LaunchedEffect
        pages.navigate("friend/${key.person}/${key.outing}") { popUpTo("home") }
        app.opened.value = null
    }
    val joined by app.groups.joined.collectAsStateWithLifecycle()
    LaunchedEffect(joined) {
        val id = joined ?: return@LaunchedEffect
        pages.navigate("group/$id/${Activity.RUN}") { popUpTo("home") }
        app.groups.openedJoined()
    }
    // After the pages above exist. A run finished from a cold start would have nowhere to open.
    val finished by app.record.finished.collectAsStateWithLifecycle()
    LaunchedEffect(finished) {
        val id = finished ?: return@LaunchedEffect
        changes += 1
        pages.navigate("run/$id") { launchSingleTop = true }
        app.record.openedFinished()
    }
}
