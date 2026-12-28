package com.abuzar.wristlink.ui

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.annotation.DrawableRes
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.RowScope
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.wear.compose.material.MaterialTheme
import androidx.wear.compose.material.Text
import com.abuzar.wristlink.R
import com.abuzar.wristlink.ancs.AncsConstants
import com.abuzar.wristlink.call.WatchCalls
import com.abuzar.wristlink.ui.components.Ripple
import com.abuzar.wristlink.ui.components.RoundIconButton
import com.abuzar.wristlink.ui.theme.Sys
import com.abuzar.wristlink.ui.theme.WristLinkTheme

class IncomingCallActivity : ComponentActivity() {

    private var callUid: Int = -1
    private var callerName: String = "Unknown Caller"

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
                IncomingCallScreen(
                    callerName = callerName,
                    onAccept = {
                        // Talk on the watch when it's the phone's hands-free device,
                        // otherwise answer on the phone
                        if (WatchCalls.answer(this)) finish() else performAction(AncsConstants.ACTION_POSITIVE)
                    },
                    onDecline = { performAction(AncsConstants.ACTION_NEGATIVE) }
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
        callerName = intent.getStringExtra("caller_name") ?: "Unknown Caller"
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
fun IncomingCallScreen(callerName: String, onAccept: () -> Unit, onDecline: () -> Unit) {
    CallLayout(callerName, detail = { Text("iPhone", style = MaterialTheme.typography.body2, color = Sys.Secondary) }) {
        Box(Modifier.size(88.dp), contentAlignment = Alignment.Center) {
            CallButton(R.drawable.ic_call_decline, "Decline", Sys.Red, onDecline)
        }
        Ripple(Sys.Green, 0.7f, Modifier.size(88.dp)) {
            CallButton(R.drawable.ic_call_accept, "Accept", Sys.Green, onAccept)
        }
    }
}

/** Who is calling on top, the buttons below. */
@Composable
fun CallLayout(callerName: String, detail: @Composable () -> Unit, buttons: @Composable RowScope.() -> Unit) {
    Column(
        modifier = Modifier.fillMaxSize().padding(top = 34.dp, bottom = 8.dp, start = 20.dp, end = 20.dp),
        horizontalAlignment = Alignment.CenterHorizontally,
        verticalArrangement = Arrangement.SpaceBetween
    ) {
        Column(horizontalAlignment = Alignment.CenterHorizontally) {
            Text(
                callerName,
                style = MaterialTheme.typography.title1,
                textAlign = TextAlign.Center,
                maxLines = 2,
                overflow = TextOverflow.Ellipsis
            )
            detail()
        }
        Row(
            verticalAlignment = Alignment.CenterVertically,
            content = buttons
        )
    }
}

@Composable
fun CallButton(@DrawableRes icon: Int, label: String, color: Color, onClick: () -> Unit) =
    RoundIconButton(icon, label, onClick, size = 62.dp, color = color)
