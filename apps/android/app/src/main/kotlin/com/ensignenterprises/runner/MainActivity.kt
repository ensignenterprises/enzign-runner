package com.ensignenterprises.runner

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
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import androidx.navigation.compose.NavHost
import androidx.navigation.compose.composable
import androidx.navigation.compose.rememberNavController
import com.ensignenterprises.runner.core.recording.RecordState
import com.ensignenterprises.runner.core.recording.SavedRun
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
        val bars = SystemBarStyle.dark(android.graphics.Color.TRANSPARENT)
        enableEdgeToEdge(bars, bars)
        setContent {
            RunnerTheme { Surface(color = Warm.paper, contentColor = Warm.ink) { Screens() } }
        }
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

    if (state.phase != RecordState.Phase.CLOSED) return RecordScreen(app.record, state)
    NavHost(pages, startDestination = "home") {
        composable("home") { HomeScreen(runs, onStart = app.record::open, onOpen = { pages.navigate("run/$it") { launchSingleTop = true } }) }
        composable("run/{id}") { entry ->
            val id = UUID.fromString(entry.arguments?.getString("id"))
            RunScreen(id, app.shelf, onBack = { pages.popBackStack("home", inclusive = false) }) {
                changes += 1
                pages.popBackStack("home", inclusive = false)
            }
        }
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
