package com.ensignenterprises.runner.record

import android.annotation.SuppressLint
import android.app.Notification
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Intent
import android.content.pm.ServiceInfo
import android.os.IBinder
import android.os.PowerManager
import androidx.core.app.NotificationChannelCompat
import androidx.core.app.NotificationCompat
import androidx.core.app.NotificationManagerCompat
import androidx.core.app.ServiceCompat
import com.ensignenterprises.runner.MainActivity
import com.ensignenterprises.runner.R
import com.ensignenterprises.runner.core.recording.RecordState
import com.ensignenterprises.runner.runner
import com.ensignenterprises.runner.ui.currentFormat
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.flow.combine
import kotlinx.coroutines.flow.distinctUntilChanged
import kotlinx.coroutines.launch

/**
 * Keeps the app recording while the phone is locked or shows something else.
 * Android allows that only with a notification, which shows the run.
 */
class RecordingService : Service() {
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)
    private var wakeLock: PowerManager.WakeLock? = null
    private var isStarted = false
    private var isDone = false

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        when (intent?.action) {
            PAUSE -> runner.record.pause()
            RESUME -> runner.record.resume()
        }
        if (!isStarted) begin()
        // After a crash the run waits in the app. Nobody knows what happened meanwhile.
        return START_NOT_STICKY
    }

    private fun begin() {
        NotificationManagerCompat.from(this).createNotificationChannel(
            NotificationChannelCompat.Builder(CHANNEL, NotificationManagerCompat.IMPORTANCE_LOW).setName("Recording").build(),
        )
        try {
            ServiceCompat.startForeground(
                this, ID, notification(Shown(runner.record.state.value)), ServiceInfo.FOREGROUND_SERVICE_TYPE_LOCATION,
            )
        } catch (_: SecurityException) {
            // Location was taken away in the same moment.
            return fail()
        } catch (_: IllegalStateException) {
            return fail()
        }
        isStarted = true
        // GPS wakes the phone by itself, but the barometer doesn't.
        wakeLock = getSystemService(PowerManager::class.java).newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "runner:recording").apply {
            // The longest day out. It is released when the recording ends.
            acquire(24 * 60 * 60 * 1000L)
        }
        scope.launch {
            runner.sensors.keepsRunning.combine(runner.record.state) { keeps, state -> Shown(state).takeIf { keeps } }
                .distinctUntilChanged()
                .collect { if (it == null) end() else update(it) }
        }
    }

    private fun end() {
        isDone = true
        stopSelf()
    }

    private fun fail() {
        runner.sensors.lostService()
        end()
    }

    override fun onDestroy() {
        scope.cancel()
        // Android ended it, not the app.
        if (!isDone) runner.sensors.lostService()
        wakeLock?.takeIf { it.isHeld }?.release()
        super.onDestroy()
    }

    /** Only what the notification says, so it isn't sent again without a reason. */
    private data class Shown(
        val isLive: Boolean, val isPaused: Boolean, val distance: String, val pace: String?, val climb: String?, val start: Long,
        val time: String, val problem: RecordState.Problem?,
    ) {
        constructor(state: RecordState) : this(
            isLive = state.phase == RecordState.Phase.LIVE,
            isPaused = state.isPaused,
            distance = currentFormat().distance(state.distance),
            pace = if (state.time > 0) currentFormat().pace(state.distance / state.time) else null,
            climb = state.climb?.let(currentFormat()::height),
            // When the clock in the notification was at zero. Android counts from there by itself.
            start = Math.round((System.currentTimeMillis() - state.time * 1000) / 2000) * 2000,
            time = if (state.isPaused) currentFormat().duration(state.time) else "",
            problem = state.problem,
        )
    }

    // Without the permission it doesn't show, and the recording still works.
    @SuppressLint("MissingPermission")
    private fun update(shown: Shown) {
        if (NotificationManagerCompat.from(this).areNotificationsEnabled()) {
            getSystemService(NotificationManager::class.java).notify(ID, notification(shown))
        }
    }

    private fun notification(shown: Shown): Notification {
        val open = PendingIntent.getActivity(this, 0, Intent(this, MainActivity::class.java), PendingIntent.FLAG_IMMUTABLE)
        val builder = NotificationCompat.Builder(this, CHANNEL)
            .setSmallIcon(R.drawable.ic_route)
            .setContentIntent(open)
            .setOngoing(true)
            .setOnlyAlertOnce(true)
            .setCategory(NotificationCompat.CATEGORY_WORKOUT)
            .setForegroundServiceBehavior(NotificationCompat.FOREGROUND_SERVICE_IMMEDIATE)
            // It has no place in it, so it can show on the locked phone.
            .setVisibility(NotificationCompat.VISIBILITY_PUBLIC)
        if (!shown.isLive) return builder.setContentTitle(getString(R.string.app_name)).setShowWhen(false).build()

        builder.setContentTitle(shown.distance)
            .setContentText(shown.problem?.text ?: listOfNotNull(shown.time.ifEmpty { null }, shown.pace, shown.climb).joinToString("   "))
            .setShowWhen(!shown.isPaused)
            .setUsesChronometer(!shown.isPaused)
            .setWhen(shown.start)
            // Android 16 and newer also show it in the status bar.
            .setRequestPromotedOngoing(true)
            .setShortCriticalText(shown.distance)
        if (shown.isPaused) builder.addAction(action(R.drawable.ic_play, "Resume", RESUME)) else builder.addAction(action(R.drawable.ic_pause, "Pause", PAUSE))
        return builder.addAction(NotificationCompat.Action(R.drawable.ic_route, "Open", open)).build()
    }

    private fun action(icon: Int, name: String, action: String): NotificationCompat.Action {
        val intent = Intent(this, RecordingService::class.java).setAction(action)
        return NotificationCompat.Action(icon, name, PendingIntent.getService(this, 0, intent, PendingIntent.FLAG_IMMUTABLE))
    }

    private companion object {
        const val ID = 1
        const val CHANNEL = "recording"
        const val PAUSE = "pause"
        const val RESUME = "resume"
    }
}

val RecordState.Problem.text
    get() = when (this) {
        RecordState.Problem.STORAGE -> "Storage full"
        RecordState.Problem.LOCATION -> "Location is off"
        RecordState.Problem.GPS -> "No GPS"
        RecordState.Problem.BACKGROUND -> "Keep the app open"
    }
