package com.abuzar.wristlink.ui

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.wear.compose.material.MaterialTheme
import androidx.wear.compose.material.Text
import com.abuzar.wristlink.R
import com.abuzar.wristlink.ancs.AncsConstants
import com.abuzar.wristlink.ui.theme.Sys
import com.abuzar.wristlink.ui.theme.WristLinkTheme
import kotlinx.coroutines.delay

class OngoingCallActivity : ComponentActivity() {

    private var callUid: Int = -1
    private var callerName: String = "Active Call"

    private val callDismissedReceiver = object : BroadcastReceiver() {
        override fun onReceive(context: Context, intent: Intent) {
            finish()
        }
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        readExtras(intent)
        setContent {
            WristLinkTheme {
                OngoingCallScreen(
                    callerName = callerName,
                    onHangUp = { performAction(AncsConstants.ACTION_NEGATIVE) }
                )
            }
        }
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        readExtras(intent)
    }

    override fun onResume() {
        super.onResume()
        registerReceiver(
            callDismissedReceiver,
            IntentFilter("com.abuzar.wristlink.CALL_DISMISSED"),
            RECEIVER_NOT_EXPORTED
        )
    }

    override fun onPause() {
        super.onPause()
        unregisterReceiver(callDismissedReceiver)
    }

    private fun readExtras(intent: Intent) {
        callUid = intent.getIntExtra("call_uid", -1)
        callerName = intent.getStringExtra("caller_name") ?: "Active Call"
    }

    private fun performAction(actionId: Byte) {
        val intent = Intent("com.abuzar.wristlink.ACTION_PERFORM").apply {
            setPackage(packageName)
            putExtra("notification_uid", callUid)
            putExtra("action_id", actionId)
            putExtra("is_call", true)
        }
        sendBroadcast(intent)
        finish()
    }
}

@Composable
fun OngoingCallScreen(callerName: String, onHangUp: () -> Unit) {
    var elapsedSeconds by remember { mutableIntStateOf(0) }
    LaunchedEffect(Unit) {
        while (true) {
            delay(1000)
            elapsedSeconds++
        }
    }
    CallLayout(
        callerName,
        detail = {
            Text(
                "%d:%02d".format(elapsedSeconds / 60, elapsedSeconds % 60),
                // Digits of one width, so the time doesn't wobble
                style = MaterialTheme.typography.title3.copy(fontFeatureSettings = "tnum"),
                color = Sys.Green
            )
        }
    ) {
        CallButton(R.drawable.ic_call_decline, "Hang up", Sys.Red, onHangUp)
    }
}
