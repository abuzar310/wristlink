package com.abuzar.wristlink.ui.screens

import android.Manifest
import android.text.format.DateUtils
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.runtime.Composable
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.LifecycleResumeEffect
import androidx.wear.compose.foundation.lazy.AutoCenteringParams
import androidx.wear.compose.foundation.lazy.ScalingLazyColumn
import androidx.wear.compose.foundation.lazy.rememberScalingLazyListState
import androidx.wear.compose.material.Chip
import androidx.wear.compose.material.ChipDefaults
import androidx.wear.compose.material.Icon
import androidx.wear.compose.material.MaterialTheme
import androidx.wear.compose.material.Text
import androidx.wear.compose.material.ToggleChip
import androidx.wear.compose.material.ToggleChipDefaults
import com.abuzar.wristlink.health.HealthDb
import com.abuzar.wristlink.health.HealthRecorder
import com.abuzar.wristlink.service.WristLinkService
import com.abuzar.wristlink.settings.SettingsManager
import com.abuzar.wristlink.ui.components.WristLinkScaffold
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

    val listState = rememberScalingLazyListState()
    WristLinkScaffold(listState = listState) {
        ScalingLazyColumn(
            modifier = Modifier.fillMaxSize(),
            state = listState,
            horizontalAlignment = Alignment.CenterHorizontally,
            contentPadding = PaddingValues(top = 28.dp, start = 10.dp, end = 10.dp, bottom = 48.dp),
            autoCentering = AutoCenteringParams()
        ) {
            item {
                Text(
                    text = "Health sync",
                    style = MaterialTheme.typography.title3,
                    color = MaterialTheme.colors.primary,
                    modifier = Modifier.padding(bottom = 4.dp)
                )
            }
            item {
                ToggleChip(
                    checked = enabled,
                    onCheckedChange = {
                        settings.setHealthSync(it)
                        onChanged()
                    },
                    label = { Text("Send to iPhone") },
                    toggleControl = {
                        Icon(
                            imageVector = ToggleChipDefaults.switchIcon(checked = enabled),
                            contentDescription = if (enabled) "On" else "Off"
                        )
                    },
                    modifier = Modifier.fillMaxWidth()
                )
            }
            if (enabled && !(heart && activity && background)) {
                item {
                    Chip(
                        onClick = onAllow,
                        label = { Text("Allow sensors") },
                        secondaryLabel = {
                            Text(
                                when {
                                    !heart && !activity -> "Heart rate and steps are off"
                                    !heart -> "Heart rate is off"
                                    !activity -> "Steps are off"
                                    else -> "Choose \"All the time\""
                                },
                                maxLines = 2
                            )
                        },
                        colors = ChipDefaults.primaryChipColors(),
                        modifier = Modifier.fillMaxWidth()
                    )
                }
            }
            item {
                Text(
                    text = buildString {
                        append(if (appConnected) "iPhone app connected" else "iPhone app not connected")
                        append("\n")
                        append(if (pending == 0) "Nothing waiting" else "$pending readings waiting")
                        if (lastSync > 0) {
                            append("\nLast sync ")
                            append(
                                DateUtils.getRelativeTimeSpanString(
                                    lastSync, System.currentTimeMillis(), DateUtils.MINUTE_IN_MILLIS
                                )
                            )
                        }
                    },
                    style = MaterialTheme.typography.caption2,
                    color = MaterialTheme.colors.onSurfaceVariant,
                    textAlign = TextAlign.Center,
                    modifier = Modifier.padding(top = 6.dp)
                )
            }
        }
    }
}
