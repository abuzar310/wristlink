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
import com.abuzar.wristlink.ui.screens.ActiveWorkoutScreen
import com.abuzar.wristlink.ui.screens.HistoryScreen
import com.abuzar.wristlink.ui.screens.SetScreen
import com.abuzar.wristlink.ui.screens.Today
import com.abuzar.wristlink.ui.screens.WorkoutMenu
import com.abuzar.wristlink.ui.screens.WorkoutSummary
import com.abuzar.wristlink.ui.theme.WristLinkTheme
import com.abuzar.wristlink.workout.Workout
import com.abuzar.wristlink.workout.WorkoutKind
import com.abuzar.wristlink.workout.WorkoutState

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
                    "workout-menu" -> WorkoutMenu(Today(6240, 8000, 1480, 2200, 11.4, 74))
                    "workout" -> ActiveWorkoutScreen(sampleWorkout, 1_934_000)
                    "workout-rest" -> ActiveWorkoutScreen(sampleWorkout.copy(heartRate = 121), 1_990_000, restMs = 72_000)
                    "workout-paused" -> ActiveWorkoutScreen(
                        sampleWorkout.copy(phase = WorkoutState.Phase.PAUSED, heartRate = null), 1_990_000
                    )
                    "workout-set" -> SetScreen(5, 10, 90)
                    "workout-summary" -> WorkoutSummary(sampleResult)
                    "workout-history" -> HistoryScreen(listOf(sampleResult, sampleResult.copy(kind = WorkoutKind.TREADMILL, reps = emptyList())))
                    "camera" -> CameraRemoteContent("Open Camera on iPhone", Color.White, true, 0, 3)
                    "timer" -> RunningTimer("1:05", 0.72f)
                    "connecting" -> PairingContent(State.CONNECTING, null)
                    "paired" -> PairingContent(State.READY, "Galaxy Watch8")
                    else -> HomeContent(State.READY, true, 3, "Sample Song")
                }
            }
        }
    }

    private val sampleWorkout = WorkoutState(
        WorkoutState.Phase.ACTIVE, WorkoutKind.STRENGTH, heartRate = 146, calories = 212.0, load = 96.0,
        reps = listOf(12, 10, 10, 8)
    )
    private val sampleResult = Workout(
        WorkoutKind.STRENGTH, System.currentTimeMillis() - 3_000_000, System.currentTimeMillis(), 2_885_000, 318.0, 128, 171,
        listOf(420_000L, 780_000L, 960_000L, 480_000L, 90_000L), 118.0, listOf(12, 10, 10, 8, 12, 10)
    )

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        screen = intent.getStringExtra("screen") ?: "home"
    }
}
