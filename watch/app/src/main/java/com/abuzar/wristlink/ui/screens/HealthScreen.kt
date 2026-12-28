package com.abuzar.wristlink.ui.screens

import android.Manifest
import android.text.format.DateUtils
import androidx.compose.runtime.Composable
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.platform.LocalContext
import androidx.lifecycle.compose.LifecycleResumeEffect
import com.abuzar.wristlink.R
import com.abuzar.wristlink.health.HealthDb
import com.abuzar.wristlink.health.HealthRecorder
import com.abuzar.wristlink.service.WristLinkService
import com.abuzar.wristlink.settings.SettingsManager
import com.abuzar.wristlink.ui.components.Footnote
import com.abuzar.wristlink.ui.components.ListRow
import com.abuzar.wristlink.ui.components.ScreenTitle
import com.abuzar.wristlink.ui.components.SwitchRow
import com.abuzar.wristlink.ui.components.ValueRow
import com.abuzar.wristlink.ui.components.WatchList
import com.abuzar.wristlink.ui.theme.Sys
import kotlinx.coroutines.flow.MutableStateFlow

/** What the watch records for the iPhone app, and whether it's getting there. */
@Composable
fun HealthScreen(settings: SettingsManager, onAllow: () -> Unit, onChanged: () -> Unit) {
    val context = LocalContext.current
    val enabled by settings.healthSync.collectAsState()
    val pending by HealthDb.get(context).pending.collectAsState()
    val noSync = remember { MutableStateFlow(0L) }
    val noApp = remember { MutableStateFlow(false) }
    val lastSync by (WristLinkService.healthLink?.lastSync ?: noSync).collectAsState()
    val appConnected by (WristLinkService.healthLink?.appConnected ?: noApp).collectAsState()

    // Permissions change outside this screen; look again whenever it comes back
    var resumes by remember { mutableIntStateOf(0) }
    LifecycleResumeEffect(Unit) {
        resumes++
        onPauseOrDispose { }
    }
    val heart = remember(resumes) { HealthRecorder.has(context, Manifest.permission.BODY_SENSORS) }
    val activity = remember(resumes) { HealthRecorder.has(context, Manifest.permission.ACTIVITY_RECOGNITION) }
    val background = remember(resumes) { HealthRecorder.has(context, HealthRecorder.BACKGROUND_PERMISSION) }

    WatchList {
        item { ScreenTitle("Health sync") }
        item {
            SwitchRow(
                title = "Send to iPhone",
                checked = enabled,
                onCheckedChange = {
                    settings.setHealthSync(it)
                    onChanged()
                },
                icon = R.drawable.ic_notif_health,
                tint = Sys.Red
            )
        }
        if (enabled && !(heart && activity && background)) {
            item {
                ListRow(
                    title = "Allow sensors",
                    subtitle = when {
                        !heart && !activity -> "Heart rate and steps are off"
                        !heart -> "Heart rate is off"
                        !activity -> "Steps are off"
                        else -> "Choose \"All the time\""
                    },
                    titleColor = Sys.Blue,
                    onClick = onAllow
                )
            }
        }
        item {
            ValueRow(
                "iPhone app",
                if (appConnected) "Connected" else "Not connected",
                if (appConnected) Sys.Green else Sys.Secondary
            )
        }
        item { ValueRow("Waiting", if (pending == 0) "None" else "$pending") }
        if (lastSync > 0) {
            item {
                ValueRow(
                    "Last sync",
                    DateUtils.getRelativeTimeSpanString(
                        lastSync, System.currentTimeMillis(), DateUtils.MINUTE_IN_MILLIS, DateUtils.FORMAT_ABBREV_RELATIVE
                    ).toString()
                )
            }
        }
        item { Footnote("Heart rate, steps, distance, floors and sleep. They go only to your iPhone.") }
    }
}
