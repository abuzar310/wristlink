package com.abuzar.wristlink.demo

import android.content.Intent
import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.compose.ui.graphics.Color
import androidx.wear.compose.material.Scaffold
import androidx.wear.compose.material.TimeText
import com.abuzar.wristlink.ams.AmsMediaManager
import com.abuzar.wristlink.ble.ConnectionStateMachine.State
import com.abuzar.wristlink.ui.CameraRemoteContent
import com.abuzar.wristlink.ui.IncomingCallScreen
import com.abuzar.wristlink.ui.OngoingCallScreen
import com.abuzar.wristlink.ui.RunningTimer
import com.abuzar.wristlink.ui.screens.HomeContent
import com.abuzar.wristlink.ui.screens.NowPlayingContent
import com.abuzar.wristlink.ui.screens.OnboardingScreen
import com.abuzar.wristlink.ui.screens.PairingContent
import com.abuzar.wristlink.ui.theme.WristLinkTheme

/** The screens that need an iPhone, with made-up content for pictures. Not in the released app. */
class DemoActivity : ComponentActivity() {

    private var screen by mutableStateOf("home")

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        screen = intent.getStringExtra("screen") ?: screen
        setContent {
            WristLinkTheme {
                when (screen) {
                    "welcome" -> OnboardingScreen {}
                    "music" -> Scaffold(timeText = { TimeText() }) {
                        NowPlayingContent(
                            AmsMediaManager.MediaState(
                                available = true, playerName = "Music", isPlaying = true, volume = 0.6f,
                                title = "Sample Song", artist = "Sample Artist", durationSeconds = 200f
                            ),
                            progress = 0.35f
                        )
                    }
                    "call" -> IncomingCallScreen("Sample Caller", {}, {})
                    "talking" -> OngoingCallScreen("Sample Caller") {}
                    "camera" -> CameraRemoteContent("Open Camera on iPhone", Color.White, true, 0, 3)
                    "timer" -> RunningTimer("1:05", 0.72f)
                    "connecting" -> PairingContent(State.CONNECTING, null)
                    "paired" -> PairingContent(State.READY, "Galaxy Watch8")
                    else -> HomeContent(State.READY, true, 3, "Sample Song")
                }
            }
        }
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        screen = intent.getStringExtra("screen") ?: "home"
    }
}
