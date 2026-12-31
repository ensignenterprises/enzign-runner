package com.ensignenterprises.runner

import android.app.Application
import android.content.Context
import com.ensignenterprises.runner.core.friends.SharedOuting
import com.ensignenterprises.runner.core.groups.GroupsModel
import com.ensignenterprises.runner.core.recording.RecordModel
import com.ensignenterprises.runner.core.recording.RecordingShelf
import com.ensignenterprises.runner.core.terms.TermsKeeper
import com.ensignenterprises.runner.groups.PhoneSecrets
import com.ensignenterprises.runner.groups.TunnelDoor
import com.ensignenterprises.runner.record.PhoneSensors
import com.ensignenterprises.runner.welcome.Legal
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.flow.MutableStateFlow
import java.io.File

/** Holds what must outlive the screens: a recording goes on after they are closed. */
class RunnerApp : Application() {
    val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)
    val shelf by lazy { RecordingShelf(File(filesDir, "runs")) }
    val sensors by lazy { PhoneSensors(this) }
    val record by lazy { RecordModel(sensors, shelf, scope, Dispatchers.IO) }
    val groups by lazy {
        GroupsModel(File(filesDir, "groups"), TunnelDoor, PhoneSecrets(File(noBackupFilesDir, "secrets")), shelf, scope, Dispatchers.IO)
    }

    /** Android never copies this folder to another phone. */
    val terms by lazy { TermsKeeper(File(noBackupFilesDir, "terms.json"), Legal.TERMS_VERSION) }

    /** An invite that was opened, until its page shows. */
    val invite = MutableStateFlow<String?>(null)

    /** A run or hike from a friend that was opened, until its page shows. */
    val opened = MutableStateFlow<SharedOuting.Key?>(null)
}

val Context.runner get() = applicationContext as RunnerApp
