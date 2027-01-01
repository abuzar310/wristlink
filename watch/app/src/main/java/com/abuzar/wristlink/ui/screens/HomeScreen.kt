package com.abuzar.wristlink.ui.screens

import android.content.Intent
import androidx.compose.animation.core.RepeatMode
import androidx.compose.animation.core.animateFloat
import androidx.compose.animation.core.infiniteRepeatable
import androidx.compose.animation.core.rememberInfiniteTransition
import androidx.compose.animation.core.tween
import androidx.compose.runtime.Composable
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.remember
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import com.abuzar.wristlink.R
import com.abuzar.wristlink.ams.AmsMediaManager
import com.abuzar.wristlink.ble.BondManager
import com.abuzar.wristlink.ble.ConnectionStateMachine.State
import com.abuzar.wristlink.service.WristLinkService
import com.abuzar.wristlink.ui.WorkoutActivity
import com.abuzar.wristlink.ui.components.CapsuleButton
import com.abuzar.wristlink.ui.components.ListRow
import com.abuzar.wristlink.ui.components.ScreenTitle
import com.abuzar.wristlink.ui.components.WatchList
import com.abuzar.wristlink.ui.theme.Sys
import kotlinx.coroutines.flow.MutableStateFlow

@Composable
fun HomeScreen(
    onNavigateToPairing: () -> Unit,
    onNavigateToSettings: () -> Unit,
    onNavigateToMedia: () -> Unit,
    onNavigateToHealth: () -> Unit,
    onReconnect: () -> Unit,
    onTurnOnBluetooth: () -> Unit,
    onDisconnect: () -> Unit
) {
    val noMedia = remember { MutableStateFlow(AmsMediaManager.MediaState()) }
    val media by (WristLinkService.mediaManager?.state ?: noMedia).collectAsState()
    val noState = remember { MutableStateFlow(State.IDLE) }
    val state by (WristLinkService.stateMachine?.state ?: noState).collectAsState()

    // A phone paired before is reconnected directly; pairing is only for a first phone
    val context = LocalContext.current
    val paired = remember(state) { BondManager(context).hasPairedPhone() }

    HomeContent(
        state = state,
        paired = paired,
        notifications = WristLinkService.sessionManager?.getActiveUidCount() ?: 0,
        playing = media.title.ifEmpty { media.playerName },
        onConnect = if (paired) onReconnect else onNavigateToPairing,
        onReconnect = onReconnect,
        onPairAgain = onNavigateToPairing,
        onTurnOnBluetooth = onTurnOnBluetooth,
        onDisconnect = onDisconnect,
        onMedia = onNavigateToMedia,
        onHealth = onNavigateToHealth,
        onSettings = onNavigateToSettings,
        onWorkout = { context.startActivity(Intent(context, WorkoutActivity::class.java)) }
    )
}

@Composable
fun HomeContent(
    state: State,
    paired: Boolean,
    notifications: Int,
    playing: String,
    onConnect: () -> Unit = {},
    onReconnect: () -> Unit = {},
    onTurnOnBluetooth: () -> Unit = {},
    onDisconnect: () -> Unit = {},
    onMedia: () -> Unit = {},
    onHealth: () -> Unit = {},
    onSettings: () -> Unit = {},
    onWorkout: () -> Unit = {},
    onPairAgain: () -> Unit = {}
) {
    WatchList {
        item { ScreenTitle("WristLink") }
        item { PhoneCard(state, notifications) }
        when (state) {
            State.BLUETOOTH_OFF -> item { CapsuleButton("Turn on Bluetooth", onTurnOnBluetooth) }
            State.IDLE, State.FAILED -> item { CapsuleButton(if (paired) "Reconnect" else "Connect", onConnect) }
            State.DISCONNECTED, State.WAITING_TO_RECONNECT, State.WAITING_FOR_PHONE ->
                item { CapsuleButton("Reconnect", onReconnect) }
            // Always a way to start over, should "Connecting…" ever stay
            State.CONNECTING, State.CONNECTED, State.RECONNECTING -> {
                if (paired) item { CapsuleButton("Reconnect", onReconnect, color = Sys.Platter) }
            }
            else -> Unit
        }
        item {
            ListRow(
                title = "Now Playing",
                subtitle = playing.ifEmpty { null },
                icon = R.drawable.ic_music_note,
                tint = Sys.Pink,
                onClick = onMedia
            )
        }
        item { ListRow(title = "Workout", icon = R.drawable.ic_workout, tint = Sys.Green, onClick = onWorkout) }
        item { ListRow(title = "Health sync", icon = R.drawable.ic_notif_health, tint = Sys.Red, onClick = onHealth) }
        item { ListRow(title = "Settings", icon = R.drawable.ic_settings, tint = Sys.Gray, onClick = onSettings) }
        if (state == State.READY) {
            item { CapsuleButton("Disconnect", onDisconnect, color = Sys.Platter, textColor = Sys.Red) }
        } else if (paired && state != State.ADVERTISING && state != State.BLUETOOTH_OFF) {
            item {
                ListRow(
                    title = "Pair again",
                    subtitle = "Only if Reconnect doesn't bring it back",
                    icon = R.drawable.ic_phone,
                    tint = Sys.Gray,
                    onClick = onPairAgain
                )
            }
        }
    }
}

/** The iPhone and how the link is doing, tinted by its state. */
@Composable
private fun PhoneCard(state: State, notifications: Int) {
    val (status, color, busy) = when (state) {
        State.IDLE, State.FAILED -> Triple("Not connected", Sys.Gray, false)
        State.ADVERTISING -> Triple("Ready to pair", Sys.Blue, true)
        State.CONNECTING, State.CONNECTED, State.RECONNECTING -> Triple("Connecting…", Sys.Blue, true)
        State.READY -> Triple(
            when (notifications) {
                0 -> "Connected"
                1 -> "Connected · 1 notification"
                else -> "Connected · $notifications notifications"
            },
            Sys.Green, false
        )
        State.DISCONNECTED -> Triple("Disconnected", Sys.Red, false)
        State.WAITING_TO_RECONNECT, State.WAITING_FOR_PHONE -> Triple("Out of range", Sys.Orange, true)
        State.BLUETOOTH_OFF -> Triple("Bluetooth is off", Sys.Red, false)
    }
    val glow = if (busy) {
        rememberInfiniteTransition(label = "glow").animateFloat(
            0.18f, 0.5f, infiniteRepeatable(tween(900), RepeatMode.Reverse), label = "glow"
        ).value
    } else {
        0.38f
    }
    ListRow(
        title = "iPhone",
        subtitle = status,
        icon = R.drawable.ic_phone,
        tint = color,
        background = if (color == Sys.Gray) null
        else Brush.linearGradient(listOf(color.copy(alpha = glow), Color.Transparent))
    )
}
