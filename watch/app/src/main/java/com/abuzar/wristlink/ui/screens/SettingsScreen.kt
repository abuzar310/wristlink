package com.abuzar.wristlink.ui.screens

import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.runtime.Composable
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateMapOf
import androidx.compose.runtime.remember
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import com.abuzar.wristlink.BuildConfig
import com.abuzar.wristlink.R
import com.abuzar.wristlink.ancs.AncsConstants
import com.abuzar.wristlink.call.WatchCalls
import com.abuzar.wristlink.notification.NotificationIcons
import com.abuzar.wristlink.settings.SettingsManager
import com.abuzar.wristlink.ui.components.Footnote
import com.abuzar.wristlink.ui.components.ListRow
import com.abuzar.wristlink.ui.components.ScreenTitle
import com.abuzar.wristlink.ui.components.SectionLabel
import com.abuzar.wristlink.ui.components.SwitchRow
import com.abuzar.wristlink.ui.components.WatchList
import com.abuzar.wristlink.ui.theme.Sys

@Composable
fun SettingsScreen(settings: SettingsManager, onCapabilities: () -> Unit = {}) {
    val vibration by settings.vibrationEnabled.collectAsState()
    val respectDnd by settings.respectDnd.collectAsState()
    val showPreExisting by settings.showPreExisting.collectAsState()
    val showSilent by settings.showSilent.collectAsState()
    val showPhoneInfo by settings.showPhoneInfo.collectAsState()
    val callsOnWatch by settings.callsOnWatch.collectAsState()
    val phoneBatteryAlert by settings.phoneBatteryAlert.collectAsState()

    val kinds = remember { mutableStateMapOf<Byte, Boolean>().apply { putAll(settings.getAllCategoryFilters()) } }
    val context = LocalContext.current
    // Turning "Answer calls on watch" on needs the phone permissions first
    val callPermissionLauncher = rememberLauncherForActivityResult(
        ActivityResultContracts.RequestMultiplePermissions()
    ) { results -> settings.setCallsOnWatch(results.values.all { it }) }
    WatchList {
        item { ScreenTitle("Settings") }

        item {
            SwitchRow("Vibration", vibration, { settings.setVibrationEnabled(it) }, "Calls always vibrate")
        }
        item {
            SwitchRow("Respect Do Not Disturb", respectDnd, { settings.setRespectDnd(it) })
        }
        item {
            SwitchRow("iPhone battery alert", phoneBatteryAlert, { settings.setPhoneBatteryAlert(it) }, "Below 20%")
        }

        item { SectionLabel("Calls") }
        item {
            SwitchRow(
                title = "Answer on watch",
                checked = callsOnWatch && WatchCalls.hasPermissions(context),
                onCheckedChange = { enable ->
                    if (enable && !WatchCalls.hasPermissions(context)) {
                        callPermissionLauncher.launch(WatchCalls.PERMISSIONS)
                    } else {
                        settings.setCallsOnWatch(enable)
                    }
                }
            )
        }
        if (callsOnWatch) {
            item { Footnote("To talk on the watch, tap it once in Settings, Bluetooth, on your iPhone.") }
        }

        item { SectionLabel("Notifications") }
        item {
            SwitchRow("Show earlier ones", showPreExisting, { settings.setShowPreExisting(it) }, "From before the watch connected")
        }
        item { SwitchRow("Show silent ones", showSilent, { settings.setShowSilent(it) }) }

        item { SectionLabel("Show these kinds") }
        for (kind in KINDS) {
            item {
                SwitchRow(
                    title = kind.name,
                    checked = kinds[kind.id] ?: true,
                    onCheckedChange = {
                        kinds[kind.id] = it
                        settings.setCategoryEnabled(kind.id, it)
                    },
                    icon = NotificationIcons.iconForCategory(kind.id),
                    tint = kind.color
                )
            }
        }

        item { SectionLabel("Tile") }
        item { SwitchRow("iPhone name and battery", showPhoneInfo, { settings.setShowPhoneInfo(it) }) }

        item { SectionLabel("About") }
        item {
            ListRow(
                "What this watch measures", "As the watch itself says", icon = R.drawable.ic_notif_health, tint = Sys.Teal,
                onClick = onCapabilities
            )
        }
        item {
            Footnote(
                "WristLink ${BuildConfig.VERSION_NAME}. Based on WatchBridge and other open-source projects (MIT licence)."
            )
        }
    }
}

private class Kind(val id: Byte, val name: String, val color: Color)

private val KINDS = listOf(
    Kind(AncsConstants.CATEGORY_INCOMING_CALL, "Incoming calls", Sys.Green),
    Kind(AncsConstants.CATEGORY_MISSED_CALL, "Missed calls", Sys.Red),
    Kind(AncsConstants.CATEGORY_VOICEMAIL, "Voicemail", Sys.Gray),
    Kind(AncsConstants.CATEGORY_SOCIAL, "Social", Sys.Green),
    Kind(AncsConstants.CATEGORY_SCHEDULE, "Schedule", Sys.Red),
    Kind(AncsConstants.CATEGORY_EMAIL, "Email", Sys.Blue),
    Kind(AncsConstants.CATEGORY_NEWS, "News", Sys.Pink),
    Kind(AncsConstants.CATEGORY_HEALTH_AND_FITNESS, "Health and fitness", Sys.Pink),
    Kind(AncsConstants.CATEGORY_BUSINESS_AND_FINANCE, "Business and finance", Sys.Indigo),
    Kind(AncsConstants.CATEGORY_LOCATION, "Location", Sys.Teal),
    Kind(AncsConstants.CATEGORY_ENTERTAINMENT, "Entertainment", Sys.Purple),
    Kind(AncsConstants.CATEGORY_OTHER, "Other", Sys.Gray)
)
