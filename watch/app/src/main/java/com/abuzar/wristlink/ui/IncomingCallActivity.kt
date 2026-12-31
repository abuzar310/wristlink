package com.abuzar.wristlink.ui

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.os.Bundle
import android.os.VibrationAttributes
import android.os.VibrationEffect
import android.os.Vibrator
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.annotation.DrawableRes
import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.FastOutSlowInEasing
import androidx.compose.animation.core.LinearEasing
import androidx.compose.animation.core.RepeatMode
import androidx.compose.animation.core.animateFloat
import androidx.compose.animation.core.infiniteRepeatable
import androidx.compose.animation.core.keyframes
import androidx.compose.animation.core.rememberInfiniteTransition
import androidx.compose.animation.core.spring
import androidx.compose.animation.core.tween
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.RowScope
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.wear.compose.material.MaterialTheme
import androidx.wear.compose.material.Text
import com.abuzar.wristlink.R
import com.abuzar.wristlink.ancs.AncsConstants
import com.abuzar.wristlink.call.WatchCalls
import com.abuzar.wristlink.ui.components.RoundIconButton
import com.abuzar.wristlink.ui.theme.Sys
import com.abuzar.wristlink.ui.theme.WristLinkTheme

class IncomingCallActivity : ComponentActivity() {

    private companion object {
        /** Off, on, off, on, then a pause: two pulses, about every two seconds. */
        val RING_PATTERN = longArrayOf(0, 350, 150, 350, 1150)
    }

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

    /** Buzzes like a ringing phone for as long as the call screen is up. */
    override fun onStart() {
        super.onStart()
        getSystemService(Vibrator::class.java).vibrate(
            VibrationEffect.createWaveform(RING_PATTERN, 0),
            VibrationAttributes.createForUsage(VibrationAttributes.USAGE_RINGTONE)
        )
    }

    override fun onStop() {
        super.onStop()
        getSystemService(Vibrator::class.java).cancel()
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

/**
 * Rings spread from the caller's initials across the whole screen, the screen settles in with a
 * spring, and the answer button rocks like a ringing phone.
 */
@Composable
fun IncomingCallScreen(callerName: String, onAccept: () -> Unit, onDecline: () -> Unit) {
    val enter = remember { Animatable(0f) }
    LaunchedEffect(Unit) { enter.animateTo(1f, spring(dampingRatio = 0.72f, stiffness = 260f)) }

    val ringing = rememberInfiniteTransition(label = "ringing")
    val wave by ringing.animateFloat(0f, 1f, infiniteRepeatable(tween(3200, easing = LinearEasing)), label = "wave")
    val breath by ringing.animateFloat(
        1f, 1.06f, infiniteRepeatable(tween(1000, easing = FastOutSlowInEasing), RepeatMode.Reverse), label = "breath"
    )
    val rock by ringing.animateFloat(
        0f, 0f,
        infiniteRepeatable(
            keyframes {
                durationMillis = 2000
                0f at 0
                -14f at 90
                14f at 180
                -11f at 270
                11f at 360
                -6f at 450
                0f at 560
            }
        ),
        label = "rock"
    )

    Box(Modifier.fillMaxSize().background(Color.Black)) {
        Canvas(Modifier.fillMaxSize()) {
            val from = Offset(size.width / 2, size.height * 0.29f)
            val reach = size.height * 0.8f
            drawRect(Brush.radialGradient(listOf(Sys.Green.copy(alpha = 0.34f), Color.Transparent), from, reach * 0.75f))
            for (i in 0 until 4) {
                val t = (wave + i / 4f) % 1f
                drawCircle(
                    Sys.Green.copy(alpha = (1f - t) * (1f - t) * 0.55f),
                    radius = size.height * 0.13f + (reach - size.height * 0.13f) * t,
                    center = from,
                    style = Stroke(width = (3f - 2f * t).dp.toPx())
                )
            }
        }
        Column(
            modifier = Modifier
                .fillMaxSize()
                .padding(top = 34.dp, bottom = 14.dp)
                .graphicsLayer {
                    alpha = enter.value.coerceIn(0f, 1f)
                    scaleX = 0.8f + 0.2f * enter.value
                    scaleY = 0.8f + 0.2f * enter.value
                },
            horizontalAlignment = Alignment.CenterHorizontally,
            verticalArrangement = Arrangement.SpaceBetween
        ) {
            Column(horizontalAlignment = Alignment.CenterHorizontally) {
                Box(
                    modifier = Modifier
                        .size(56.dp)
                        .graphicsLayer {
                            scaleX = breath
                            scaleY = breath
                        }
                        .background(Brush.verticalGradient(listOf(Color(0xFF5BE584), Color(0xFF1FA544))), CircleShape),
                    contentAlignment = Alignment.Center
                ) {
                    Text(initials(callerName), style = MaterialTheme.typography.title1)
                }
                Text(
                    callerName,
                    style = MaterialTheme.typography.title2,
                    textAlign = TextAlign.Center,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                    modifier = Modifier.padding(start = 24.dp, top = 6.dp, end = 24.dp)
                )
                Text("Incoming call", style = MaterialTheme.typography.caption2, color = Sys.Secondary)
            }
            Row(horizontalArrangement = Arrangement.spacedBy(24.dp), verticalAlignment = Alignment.CenterVertically) {
                CallButton(R.drawable.ic_call_decline, "Decline", Sys.Red, onDecline)
                Box(Modifier.graphicsLayer { rotationZ = rock }) {
                    CallButton(R.drawable.ic_call_accept, "Accept", Sys.Green, onAccept)
                }
            }
        }
    }
}

/** "Ammi" is A, "Sample Caller" SC. A bare number has none, so it gets a hash. */
internal fun initials(name: String): String =
    name.split(' ').mapNotNull { word -> word.firstOrNull { it.isLetter() } }
        .let { if (it.size > 1) listOf(it.first(), it.last()) else it }
        .joinToString("").uppercase().ifEmpty { "#" }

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
