package com.abuzar.wristlink.ui

import android.os.Bundle
import android.view.WindowManager
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.padding
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableLongStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.unit.dp
import androidx.wear.compose.material.MaterialTheme
import androidx.wear.compose.material.Text
import com.abuzar.wristlink.R
import com.abuzar.wristlink.timer.RestTimer
import com.abuzar.wristlink.ui.components.CapsuleButton
import com.abuzar.wristlink.ui.components.ProgressRing
import com.abuzar.wristlink.ui.components.RoundButton
import com.abuzar.wristlink.ui.components.RoundIconButton
import com.abuzar.wristlink.ui.components.ScreenTitle
import com.abuzar.wristlink.ui.components.WatchList
import com.abuzar.wristlink.ui.theme.Sys
import com.abuzar.wristlink.ui.theme.WristLinkTheme
import kotlinx.coroutines.delay

/**
 * The "Rest Timer" launcher icon: a standalone between-sets timer. Preset durations,
 * a countdown ring, and a buzz that cuts through a workout when the rest is over
 * (the buzz itself comes from the alarm, so it fires even with this screen gone).
 */
class RestTimerActivity : ComponentActivity() {

    companion object {
        /** Start a timer of this many seconds immediately (used by the tile's presets). */
        const val EXTRA_DURATION_S = "duration_s"
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)

        val requested = intent.getIntExtra(EXTRA_DURATION_S, 0)
        if (requested > 0) RestTimer.start(this, requested)

        setContent {
            WristLinkTheme {
                RestTimerScreen(
                    onKeepScreenOn = { on ->
                        if (on) {
                            window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
                        } else {
                            window.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
                        }
                    }
                )
            }
        }
    }
}

@Composable
private fun RestTimerScreen(onKeepScreenOn: (Boolean) -> Unit) {
    val context = LocalContext.current

    var running by remember { mutableStateOf(RestTimer.isRunning(context)) }
    var remainingMs by remember { mutableLongStateOf(RestTimer.remainingMs(context)) }
    var totalMs by remember { mutableLongStateOf(remainingMs) }

    // Tick while running; the screen staying on is what makes the countdown glanceable
    LaunchedEffect(running) {
        onKeepScreenOn(running)
        while (running) {
            remainingMs = RestTimer.remainingMs(context)
            if (remainingMs <= 0) running = false
            delay(100)
        }
    }

    if (running) {
        RunningTimer(
            time = formatTime(remainingMs),
            progress = if (totalMs > 0) remainingMs.toFloat() / totalMs else 0f,
            onStop = {
                RestTimer.cancel(context)
                running = false
            },
            onMore = {
                RestTimer.extend(context, 15)
                totalMs += 15_000
                remainingMs = RestTimer.remainingMs(context)
            }
        )
    } else {
        val lastDuration = remember { RestTimer.lastDurationSeconds(context) }
        val start = { seconds: Int ->
            RestTimer.start(context, seconds)
            totalMs = seconds * 1000L
            remainingMs = totalMs
            running = true
        }

        WatchList {
            item { ScreenTitle("Rest Timer") }
            item { CapsuleButton("Repeat ${formatTime(lastDuration * 1000L)}", { start(lastDuration) }, color = Sys.Orange, textColor = Color.Black) }
            for (pair in RestTimer.PRESETS_S.toList().chunked(2)) {
                item {
                    Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                        for (seconds in pair) {
                            RoundButton(formatTime(seconds * 1000L), { start(seconds) }, 82.dp, Sys.Orange.copy(alpha = 0.22f)) {
                                Text(formatTime(seconds * 1000L), style = MaterialTheme.typography.title2, color = Sys.Orange)
                            }
                        }
                    }
                }
            }
        }
    }
}

@Composable
fun RunningTimer(time: String, progress: Float, onStop: () -> Unit = {}, onMore: () -> Unit = {}) {
    Box(modifier = Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
        ProgressRing(progress, Sys.Orange, 9.dp, Modifier.fillMaxSize().padding(5.dp))
        Text(time, style = MaterialTheme.typography.display1.copy(fontFeatureSettings = "tnum"), modifier = Modifier.padding(bottom = 34.dp))
        Row(
            horizontalArrangement = Arrangement.spacedBy(16.dp),
            modifier = Modifier.align(Alignment.BottomCenter).padding(bottom = 34.dp)
        ) {
            RoundIconButton(R.drawable.ic_close, "Stop", onStop, 50.dp)
            RoundButton("15 seconds more", onMore, 50.dp, Sys.Orange.copy(alpha = 0.25f)) {
                Text("+15", style = MaterialTheme.typography.button, color = Sys.Orange)
            }
        }
    }
}

/** 90500ms → "1:31" (rounded up, so the buzz lands at "0:00", not after a second of it). */
private fun formatTime(ms: Long): String {
    val totalSeconds = (ms + 999) / 1000
    return "%d:%02d".format(totalSeconds / 60, totalSeconds % 60)
}
