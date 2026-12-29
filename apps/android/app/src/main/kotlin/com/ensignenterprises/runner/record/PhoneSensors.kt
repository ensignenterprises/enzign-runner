package com.ensignenterprises.runner.record

import android.Manifest.permission.ACCESS_COARSE_LOCATION
import android.Manifest.permission.ACCESS_FINE_LOCATION
import android.annotation.SuppressLint
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager.PERMISSION_GRANTED
import android.hardware.Sensor
import android.hardware.SensorEvent
import android.hardware.SensorEventListener
import android.hardware.SensorManager
import android.location.Location
import android.location.LocationListener
import android.location.LocationManager
import android.os.Bundle
import android.os.Looper
import android.os.SystemClock
import androidx.core.content.ContextCompat
import androidx.core.location.LocationCompat
import androidx.core.location.LocationManagerCompat
import androidx.core.location.altitude.AltitudeConverterCompat
import com.ensignenterprises.runner.core.recording.Fix
import com.ensignenterprises.runner.core.recording.LocationAccess
import com.ensignenterprises.runner.core.recording.RunSensors
import com.ensignenterprises.runner.runner
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import java.io.IOException
import java.time.Instant

/**
 * The phone's own GPS and barometer. It asks GPS directly and not Google's
 * location service, so it works on phones without Google too.
 */
class PhoneSensors(private val context: Context) : RunSensors {
    private val locations = context.getSystemService(LocationManager::class.java)
    private val sensors = context.getSystemService(SensorManager::class.java)
    private var isListening = false
    private var pressure: PressureListener? = null

    private val _keepsRunning = MutableStateFlow(false)

    /** Whether the service that records with the screen locked should be up. */
    val keepsRunning = _keepsRunning.asStateFlow()

    override var onFix: (Fix) -> Unit = {}
    override var onHeight: (Double) -> Unit = {}
    override var onNotKept: () -> Unit = {}

    /** The clock when recording began, and how long the phone had been on then. */
    private var clockStart = Instant.now()
    private var ticksStart = SystemClock.elapsedRealtimeNanos()

    override val now: Instant get() = at(SystemClock.elapsedRealtimeNanos())

    private fun at(ticks: Long): Instant = clockStart.plusNanos(ticks - ticksStart)

    override val access: LocationAccess
        get() {
            fun has(permission: String) = ContextCompat.checkSelfPermission(context, permission) == PERMISSION_GRANTED
            return when {
                !has(ACCESS_FINE_LOCATION) -> if (has(ACCESS_COARSE_LOCATION)) LocationAccess.APPROXIMATE else LocationAccess.DENIED
                !LocationManagerCompat.isLocationEnabled(locations) -> LocationAccess.OFF
                else -> LocationAccess.ALLOWED
            }
        }

    @SuppressLint("MissingPermission") // `access` checks it.
    override fun start() {
        if (isListening || !access.hasPermission) return
        if (LocationManager.GPS_PROVIDER !in locations.allProviders) return
        // Going on after location was switched back on must not move the clock.
        if (pressure == null) {
            clockStart = Instant.now()
            ticksStart = SystemClock.elapsedRealtimeNanos()
        }
        isListening = true
        locations.requestLocationUpdates(LocationManager.GPS_PROVIDER, 1000, 0f, listener, Looper.getMainLooper())
        if (pressure != null) return
        pressure = PressureListener { onHeight(it) }.also { listener ->
            sensors.getDefaultSensor(Sensor.TYPE_PRESSURE)?.let { sensors.registerListener(listener, it, 200_000) }
        }
    }

    override fun keepRunning(): Boolean {
        _keepsRunning.value = true
        return try {
            ContextCompat.startForegroundService(context, Intent(context, RecordingService::class.java))
            true
        } catch (_: IllegalStateException) {
            // Android refuses when the app isn't open.
            _keepsRunning.value = false
            false
        }
    }

    /** The service couldn't start, or Android ended it. */
    fun lostService() {
        if (!_keepsRunning.value) return
        _keepsRunning.value = false
        onNotKept()
    }

    override fun stop() {
        isListening = false
        locations.removeUpdates(listener)
        pressure?.let(sensors::unregisterListener)
        pressure = null
        // The service stops itself. Stopping it from here could come before it
        // has shown its notification, and Android ends an app that does that.
        _keepsRunning.value = false
        seaLevel = null
        lookup?.cancel()
        lookup = null
    }

    private val listener = object : LocationListener {
        override fun onLocationChanged(place: Location) {
            val level = seaLevel
            if (level == null && place.hasAltitude()) findSeaLevel(place)
            onFix(
                Fix(
                    // Not `place.time`, which jumps when the phone's clock is changed.
                    at = at(place.elapsedRealtimeNanos),
                    latitude = place.latitude,
                    longitude = place.longitude,
                    altitude = if (place.hasAltitude()) place.altitude + (level ?: 0.0) else 0.0,
                    accuracy = if (place.hasAccuracy()) place.accuracy.toDouble() else -1.0,
                    altitudeAccuracy = if (place.hasAltitude() && place.hasVerticalAccuracy() && level != null) {
                        place.verticalAccuracyMeters.toDouble()
                    } else {
                        -1.0
                    },
                ),
            )
        }

        // Location was switched off or on for the whole phone.
        override fun onProviderDisabled(provider: String) = context.runner.record.accessChanged()

        override fun onProviderEnabled(provider: String) = context.runner.record.accessChanged()

        @Deprecated("Android 10 still calls this, and crashes without it")
        override fun onStatusChanged(provider: String?, status: Int, extras: Bundle?) = Unit
    }

    // Android gives heights above a smooth model of the Earth, which is up to
    // 100 m away from sea level. The difference hardly changes within a run, and
    // using one value for all of it can't look like a hill.

    private var seaLevel: Double? = null
    private var lookup: Job? = null

    private fun findSeaLevel(place: Location) {
        if (lookup?.isActive == true) return
        lookup = context.runner.scope.launch {
            val copy = Location(place)
            val found = withContext(Dispatchers.IO) {
                try {
                    AltitudeConverterCompat.addMslAltitudeToLocation(context, copy)
                    true
                } catch (_: IOException) {
                    false
                } catch (_: IllegalArgumentException) {
                    false
                }
            }
            if (found && isListening) seaLevel = LocationCompat.getMslAltitudeMeters(copy) - place.altitude
        }
    }
}

/** Turns air pressure into meters since the start, averaged over each second. */
private class PressureListener(private val onHeight: (Double) -> Unit) : SensorEventListener {
    private var ground: Float? = null
    private var sum = 0.0
    private var count = 0
    private var since = 0L

    override fun onSensorChanged(event: SensorEvent) {
        val meters = SensorManager.getAltitude(SensorManager.PRESSURE_STANDARD_ATMOSPHERE, event.values[0])
        val ground = ground ?: meters.also { ground = it }
        if (count == 0) since = event.timestamp
        sum += meters - ground
        count += 1
        if (event.timestamp - since < 900_000_000) return
        onHeight(sum / count)
        sum = 0.0
        count = 0
    }

    override fun onAccuracyChanged(sensor: Sensor?, accuracy: Int) = Unit
}
