package com.ensignenterprises.runner

import android.app.Application
import android.content.Context
import com.ensignenterprises.runner.core.recording.RecordModel
import com.ensignenterprises.runner.core.recording.RecordingShelf
import com.ensignenterprises.runner.record.PhoneSensors
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import java.io.File

/** Holds what must outlive the screens: a recording goes on after they are closed. */
class RunnerApp : Application() {
    val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)
    val shelf by lazy { RecordingShelf(File(filesDir, "runs")) }
    val sensors by lazy { PhoneSensors(this) }
    val record by lazy { RecordModel(sensors, shelf, scope, Dispatchers.IO) }
}

val Context.runner get() = applicationContext as RunnerApp
