package com.ensignenterprises.runner.record

import android.Manifest.permission.ACCESS_COARSE_LOCATION
import android.Manifest.permission.ACCESS_FINE_LOCATION
import android.Manifest.permission.POST_NOTIFICATIONS
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.provider.Settings
import androidx.activity.compose.BackHandler
import androidx.activity.compose.LocalActivity
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.safeDrawingPadding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.input.pointer.PointerEventPass
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.ensignenterprises.runner.R
import com.ensignenterprises.runner.core.format.RunFormat
import com.ensignenterprises.runner.core.recording.Activity
import com.ensignenterprises.runner.core.recording.LocationAccess
import com.ensignenterprises.runner.core.recording.RecordModel
import com.ensignenterprises.runner.core.recording.RecordState
import com.ensignenterprises.runner.ui.BigDistance
import com.ensignenterprises.runner.ui.Choice
import com.ensignenterprises.runner.ui.Choices
import com.ensignenterprises.runner.ui.DiscardButton
import com.ensignenterprises.runner.ui.Figure
import com.ensignenterprises.runner.ui.Glyph
import com.ensignenterprises.runner.ui.GoldButton
import com.ensignenterprises.runner.ui.HoldButton
import com.ensignenterprises.runner.ui.MapAnd
import com.ensignenterprises.runner.ui.Problem
import com.ensignenterprises.runner.ui.RoundButton
import com.ensignenterprises.runner.ui.RunMap
import com.ensignenterprises.runner.ui.Warm
import com.ensignenterprises.runner.ui.currentFormat

/** Recording, from getting ready to saving. */
@Composable
fun RecordScreen(model: RecordModel, state: RecordState) {
    val format = remember { currentFormat() }
    when (state.phase) {
        RecordState.Phase.READY -> ReadyScreen(model, state, format)
        RecordState.Phase.LIVE -> LiveScreen(model, state, format)
        RecordState.Phase.INTERRUPTED, RecordState.Phase.FULL -> UnsavedScreen(model, state, format)
        RecordState.Phase.CLOSED -> Unit
    }
}

@Composable
private fun ReadyScreen(model: RecordModel, state: RecordState, format: RunFormat) {
    BackHandler { model.close() }
    MapAnd({
        ReadyMap(model, state)
        Row(Modifier.fillMaxWidth().statusBarsPadding().padding(12.dp), Arrangement.SpaceBetween, Alignment.CenterVertically) {
            RoundButton(R.drawable.ic_x, "Close") { model.close() }
            val fix = state.fix
            if (state.access == LocationAccess.ALLOWED && fix != null && fix.accuracy >= 0) {
                Figure(
                    if (fix.isUsable) R.drawable.ic_locate else R.drawable.ic_triangle_alert, "GPS accuracy", "±${format.height(fix.accuracy)}",
                    Modifier.background(Warm.paper, RoundedCornerShape(8.dp)).padding(horizontal = 12.dp, vertical = 7.dp),
                )
            }
        }
    }) { modifier ->
        Column(modifier.navigationBarsPadding().padding(20.dp), Arrangement.spacedBy(28.dp), Alignment.CenterHorizontally) {
            Choices(
                listOf(Choice(R.drawable.ic_route, "Run"), Choice(R.drawable.ic_footprints, "Hike")), state.activity.ordinal,
            ) { model.choose(Activity.entries[it]) }
            state.problem?.let { Figure(R.drawable.ic_triangle_alert, "Problem", it.text) }
            Box(Modifier.height(88.dp), Alignment.Center) {
                val left = state.countdown
                if (left == null) {
                    GoldButton(R.drawable.ic_play, "Start", Modifier.size(96.dp, 72.dp), isEnabled = state.canStart) { model.start() }
                } else {
                    Text("$left", Modifier.semantics { contentDescription = "Starting in $left" }, style = Warm.serif, fontSize = 64.sp)
                }
            }
        }
    }
}

private class LocationQuestion(val wasRefused: Boolean, val ask: () -> Unit)

/** Android's question about location, or the settings after it stops asking. */
@Composable
private fun rememberLocationQuestion(model: RecordModel, onAnswer: () -> Unit = {}): LocationQuestion {
    val context = LocalContext.current
    val activity = LocalActivity.current
    var wasRefused by rememberSaveable { mutableStateOf(false) }
    val location = rememberLauncherForActivityResult(ActivityResultContracts.RequestMultiplePermissions()) { answers ->
        // Android stops showing the question after two refusals.
        wasRefused = answers[ACCESS_FINE_LOCATION] != true && activity?.shouldShowRequestPermissionRationale(ACCESS_FINE_LOCATION) != true
        model.accessChanged()
        onAnswer()
    }
    return LocationQuestion(wasRefused) {
        if (wasRefused) context.openAppSettings() else location.launch(arrayOf(ACCESS_FINE_LOCATION, ACCESS_COARSE_LOCATION))
    }
}

/** The map, or what is missing before it can show where the phone is. */
@Composable
private fun ReadyMap(model: RecordModel, state: RecordState) {
    val context = LocalContext.current
    val question = rememberLocationQuestion(model)
    var hasAsked by rememberSaveable { mutableStateOf(false) }
    val notifications = rememberLauncherForActivityResult(ActivityResultContracts.RequestPermission()) {}
    val lacksPermission = !state.access.hasPermission
    LaunchedEffect(lacksPermission) {
        if (hasAsked) return@LaunchedEffect
        if (lacksPermission) {
            question.ask()
        } else if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            // The run is recorded without it too, but then the locked phone doesn't show it.
            hasAsked = true
            notifications.launch(POST_NOTIFICATIONS)
        }
    }

    val fix = state.fix
    when {
        lacksPermission -> Problem(
            R.drawable.ic_locate, if (state.access == LocationAccess.DENIED) "Location is off" else "Precise location is off",
            action = if (question.wasRefused) "Open settings" else "Allow", onAction = question.ask,
        )
        state.access == LocationAccess.OFF -> Problem(R.drawable.ic_locate, "Location is off", action = "Open settings") {
            context.startActivity(Intent(Settings.ACTION_LOCATION_SOURCE_SETTINGS))
        }
        // Until there is a position, the map would show the whole world.
        fix == null -> Box(Modifier.fillMaxSize(), Alignment.Center) {
            CircularProgressIndicator(Modifier.semantics { contentDescription = "Looking for GPS" }, Warm.muted)
        }
        else -> RunMap(emptyList(), Modifier.fillMaxSize(), me = fix.latitude to fix.longitude, isFollowing = true)
    }
}

private fun Context.openAppSettings() =
    startActivity(Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, Uri.fromParts("package", packageName, null)))

/** The run in progress, readable at arm's length. */
@Composable
private fun LiveScreen(model: RecordModel, state: RecordState, format: RunFormat) {
    val activity = LocalActivity.current
    val haptics = LocalHapticFeedback.current
    var isFollowing by remember { mutableStateOf(true) }
    var isLocked by rememberSaveable { mutableStateOf(false) }
    // Back leaves the app, as with music. The recording goes on.
    BackHandler { if (!isLocked) activity?.moveTaskToBack(true) }

    Box {
        MapAnd({
            RunMap(
                state.trail, Modifier.fillMaxSize(), me = state.fix?.let { it.latitude to it.longitude },
                isFollowing = isFollowing, onMove = { isFollowing = false },
            )
            if (!isFollowing) {
                Box(Modifier.align(Alignment.BottomStart).padding(12.dp)) { RoundButton(R.drawable.ic_locate, "Follow") { isFollowing = true } }
            }
        }) { modifier ->
            Column(modifier.navigationBarsPadding().padding(20.dp), Arrangement.spacedBy(16.dp)) {
                BigDistance(state.distance, format, 104, color = if (state.isPaused) Warm.muted else Warm.ink)
                LiveFigures(state, format)
                state.problem?.let { Figure(R.drawable.ic_triangle_alert, "Problem", it.text) }
                Row(
                    Modifier.fillMaxWidth().padding(top = 12.dp), Arrangement.spacedBy(28.dp, Alignment.CenterHorizontally), Alignment.CenterVertically,
                ) {
                    if (state.isPaused) DiscardButton { model.discard() }
                    GoldButton(
                        if (state.isPaused) R.drawable.ic_play else R.drawable.ic_pause, if (state.isPaused) "Resume" else "Pause",
                        Modifier.size(96.dp, 72.dp),
                    ) {
                        haptics.performHapticFeedback(HapticFeedbackType.LongPress)
                        if (state.isPaused) model.resume() else model.pause()
                    }
                    if (state.isPaused) HoldButton(R.drawable.ic_flag, "Finish") { model.finish() }
                }
            }
        }
        // Swallows every touch before the screen below gets it.
        if (isLocked) {
            Box(
                Modifier.matchParentSize().pointerInput(Unit) {
                    awaitPointerEventScope { while (true) awaitPointerEvent(PointerEventPass.Main).changes.forEach { it.consume() } }
                },
            )
        }
        Box(Modifier.align(Alignment.TopEnd).safeDrawingPadding().padding(12.dp)) {
            if (isLocked) {
                HoldButton(R.drawable.ic_lock, "Unlock", 48.dp) { isLocked = false }
            } else {
                RoundButton(R.drawable.ic_lock_open, "Lock touch") { isLocked = true }
            }
        }
    }
}

@Composable
private fun LiveFigures(state: RecordState, format: RunFormat) {
    val style = Warm.figure.copy(fontSize = 19.sp, lineHeight = 26.sp)
    val climb = state.climb
    Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
        Row {
            Figure(R.drawable.ic_clock, "Time", format.duration(state.time), Modifier.weight(1f), style)
            Figure(R.drawable.ic_gauge, "Pace now", state.speed?.let(format::pace) ?: "–", Modifier.weight(1f), style)
        }
        Row {
            if (climb != null) Figure(R.drawable.ic_trending_up, "Climbed", format.height(climb), Modifier.weight(1f), style)
            val average = if (state.time > 0) format.pace(state.distance / state.time) else null
            Figure(R.drawable.ic_repeat, "Average pace", average ?: "–", Modifier.weight(1f), style)
        }
    }
}

/**
 * A run that needs a decision: the app was closed in the middle of it, or the
 * phone has no room for its end.
 */
@Composable
private fun UnsavedScreen(model: RecordModel, state: RecordState, format: RunFormat) {
    val question = rememberLocationQuestion(model) { model.resumeInterrupted() }
    Column(Modifier.fillMaxSize().safeDrawingPadding().padding(20.dp), Arrangement.SpaceBetween, Alignment.CenterHorizontally) {
        Column(Modifier.weight(1f), Arrangement.spacedBy(12.dp, Alignment.CenterVertically), Alignment.CenterHorizontally) {
            Glyph(R.drawable.ic_triangle_alert, size = 48.dp, color = Warm.muted)
            BigDistance(state.distance, format, 64)
            Figure(R.drawable.ic_clock, "Time", format.duration(state.time))
            state.problem?.let { Figure(R.drawable.ic_triangle_alert, "Problem", it.text) }
            if (!state.access.hasPermission) Figure(R.drawable.ic_locate, "Problem", RecordState.Problem.LOCATION.text)
        }
        Row(Modifier.padding(bottom = 16.dp), Arrangement.spacedBy(28.dp), Alignment.CenterVertically) {
            DiscardButton { model.discard() }
            val size = Modifier.size(96.dp, 72.dp)
            if (state.phase == RecordState.Phase.FULL) {
                GoldButton(R.drawable.ic_rotate_cw, "Try again", size) { model.save() }
            } else {
                GoldButton(R.drawable.ic_play, "Resume", size) {
                    if (state.access.hasPermission) model.resumeInterrupted() else question.ask()
                }
                RoundButton(R.drawable.ic_check, "Save", 56.dp) { model.finishInterrupted() }
            }
        }
    }
}
