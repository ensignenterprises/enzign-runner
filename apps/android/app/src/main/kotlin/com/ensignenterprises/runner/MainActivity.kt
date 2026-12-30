package com.ensignenterprises.runner

import android.content.Intent
import android.os.Bundle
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
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.LocalLifecycleOwner
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import androidx.lifecycle.repeatOnLifecycle
import androidx.navigation.compose.NavHost
import androidx.navigation.compose.composable
import androidx.navigation.compose.rememberNavController
import com.ensignenterprises.runner.core.recording.Activity
import com.ensignenterprises.runner.core.recording.RecordState
import com.ensignenterprises.runner.core.recording.SavedRun
import com.ensignenterprises.runner.groups.groupPages
import com.ensignenterprises.runner.record.RecordScreen
import com.ensignenterprises.runner.run.RunScreen
import com.ensignenterprises.runner.ui.RunnerTheme
import com.ensignenterprises.runner.ui.Warm
import kotlinx.coroutines.Dispatchers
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
        if (intent.action == Intent.ACTION_VIEW) runner.invite.value = intent.dataString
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

    if (isRecording) return RecordScreen(app.record, state)
    NavHost(pages, startDestination = "home") {
        composable("home") { 
            HomeScreen(
                runs, groups, onStart = app.record::open, onOpen = { pages.navigate("run/$it") { launchSingleTop = true } },
                onGroup = { id, activity -> pages.navigate("group/$id/$activity") { launchSingleTop = true } },
                onJoin = { pages.navigate("join") { launchSingleTop = true } },
            )
        }
        groupPages(pages, app.groups, app.invite)
        composable("run/{id}") { entry ->
            val id = UUID.fromString(entry.arguments?.getString("id"))
            RunScreen(id, app.shelf, onBack = { pages.popBackStack("home", inclusive = false) }) {
                changes += 1
                pages.popBackStack("home", inclusive = false)
            }
        }
    }
    val invite by app.invite.collectAsStateWithLifecycle()
    LaunchedEffect(invite) {
        if (invite != null) pages.navigate("join") { popUpTo("home") }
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
