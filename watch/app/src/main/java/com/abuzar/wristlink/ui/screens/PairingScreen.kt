package com.abuzar.wristlink.ui.screens

import android.annotation.SuppressLint
import android.bluetooth.BluetoothDevice
import android.bluetooth.BluetoothManager
import android.content.Context
import android.content.Intent
import android.provider.Settings
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.unit.dp
import com.abuzar.wristlink.R
import com.abuzar.wristlink.ble.ConnectionStateMachine.State
import com.abuzar.wristlink.call.WatchCalls
import com.abuzar.wristlink.service.WristLinkService
import com.abuzar.wristlink.ui.components.CapsuleButton
import com.abuzar.wristlink.ui.components.Footnote
import com.abuzar.wristlink.ui.components.IconBadge
import com.abuzar.wristlink.ui.components.ListRow
import com.abuzar.wristlink.ui.components.Ripple
import com.abuzar.wristlink.ui.components.ScreenTitle
import com.abuzar.wristlink.ui.components.SectionLabel
import com.abuzar.wristlink.ui.components.Spinner
import com.abuzar.wristlink.ui.components.WatchList
import com.abuzar.wristlink.ui.components.rememberWatchListState
import com.abuzar.wristlink.ui.theme.Sys
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableStateFlow

@SuppressLint("MissingPermission")
@Composable
fun PairingScreen(
    onStartAdvertising: () -> Unit,
    onDeviceSelected: (BluetoothDevice) -> Unit,
    onConnected: () -> Unit
) {
    val context = LocalContext.current
    val adapter = (context.getSystemService(Context.BLUETOOTH_SERVICE) as BluetoothManager).adapter
    val noState = remember { MutableStateFlow(State.IDLE) }
    val state by (WristLinkService.stateMachine?.state ?: noState).collectAsState()

    // With "Answer calls on watch" on, pairing ends with one more step: making the watch the
    // phone's call audio. Often that link comes up with the pairing; this covers when it doesn't.
    var showCallStep by remember { mutableStateOf(false) }
    LaunchedEffect(state) {
        if (state == State.READY) {
            delay(500)
            if (WatchCalls.isEnabled(context)) showCallStep = true else onConnected()
        }
    }

    PairingContent(
        state = state,
        callStepFor = if (showCallStep) adapter?.name ?: "this watch" else null,
        pairedBefore = adapter?.bondedDevices?.map { (it.name ?: "Phone") to it } ?: emptyList(),
        onStart = onStartAdvertising,
        onCancel = {
            val advertiser = WristLinkService.advertiser
            val machine = WristLinkService.stateMachine
            if (advertiser != null && machine != null) machine.stopAdvertising(advertiser)
        },
        onDevice = onDeviceSelected,
        onDone = onConnected,
        onBluetoothSettings = {
            runCatching { context.startActivity(Intent(Settings.ACTION_BLUETOOTH_SETTINGS).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)) }
        }
    )
}

@Composable
fun PairingContent(
    state: State,
    callStepFor: String?,
    pairedBefore: List<Pair<String, BluetoothDevice>> = emptyList(),
    onStart: () -> Unit = {},
    onCancel: () -> Unit = {},
    onDevice: (BluetoothDevice) -> Unit = {},
    onDone: () -> Unit = {},
    onBluetoothSettings: () -> Unit = {}
) {
    val list = rememberWatchListState()
    // Each step is a new screen to the eye, so it starts at the top
    LaunchedEffect(state, callStepFor) { list.scrollToItem(0) }

    WatchList(state = list) {
        when {
            callStepFor != null -> {
                item { Centered { IconBadge(R.drawable.ic_check, Sys.Green, 48.dp) } }
                item { ScreenTitle("Paired") }
                item {
                    Footnote(
                        // The phone lists the watch once, under the name it was paired with; that
                        // one entry also carries the call audio
                        "For calls: on your iPhone, open Settings, Bluetooth. If WristLink or $callStepFor says Not Connected, tap it.",
                        centered = true
                    )
                }
                item { CapsuleButton("Done", onDone) }
            }

            state == State.ADVERTISING -> {
                item {
                    Centered {
                        Ripple(Sys.Blue, 0.44f, Modifier.size(86.dp)) { IconBadge(R.drawable.ic_phone, Sys.Blue, 38.dp) }
                    }
                }
                item { ScreenTitle("Ready to Pair") }
                item { Footnote("On your iPhone, open WristLink and tap Connect watch.", centered = true) }
                item { CapsuleButton("Cancel", onCancel, color = Sys.Platter) }
                item { Footnote("No iPhone app? Open Settings, Bluetooth, and tap WristLink.", centered = true) }
            }

            state == State.CONNECTING || state == State.CONNECTED -> {
                item { Centered { Spinner(44.dp) } }
                item { ScreenTitle("Connecting") }
                item { Footnote("If your iPhone asks, tap Pair, then Allow.", centered = true) }
            }

            else -> {
                item { ScreenTitle("Connect iPhone") }
                item { Footnote("Keep your iPhone close by.", centered = true) }
                item { CapsuleButton("Start Pairing", onStart) }
                if (pairedBefore.isNotEmpty()) {
                    item { SectionLabel("Paired before") }
                    items(pairedBefore.size) { i ->
                        val (name, device) = pairedBefore[i]
                        ListRow(name, icon = R.drawable.ic_phone, tint = Sys.Blue, onClick = { onDevice(device) })
                    }
                    // The watch can't forget a phone by itself, and an iPhone that has forgotten the
                    // watch can't pair again while the watch still remembers it. Forgetting the watch in
                    // the iPhone app alone doesn't do that: the pairing stays, and Reconnect is enough.
                    item {
                        Footnote(
                            "Only if this watch was removed in the iPhone's Bluetooth settings: unpair the iPhone here too, in the watch's Bluetooth settings. Then Start Pairing.",
                            centered = true
                        )
                    }
                    item { CapsuleButton("Bluetooth settings", onBluetoothSettings, color = Sys.Platter) }
                }
            }
        }
    }
}

@Composable
private fun Centered(content: @Composable () -> Unit) {
    Box(Modifier.fillMaxWidth().padding(vertical = 4.dp), contentAlignment = Alignment.Center) { content() }
}
