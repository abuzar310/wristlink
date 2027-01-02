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
import com.abuzar.wristlink.ui.screens.ExercisePicker
import com.abuzar.wristlink.ui.screens.HeartAlertScreen
import com.abuzar.wristlink.ui.screens.HeartRateOutScreen
import com.abuzar.wristlink.ui.screens.HistoryScreen
import com.abuzar.wristlink.ui.screens.PlanPreview
import com.abuzar.wristlink.ui.screens.SetScreen
import com.abuzar.wristlink.ui.screens.Today
import com.abuzar.wristlink.ui.screens.WorkoutMenu
import com.abuzar.wristlink.ui.screens.WorkoutSummary
import com.abuzar.wristlink.ui.theme.WristLinkTheme
import com.abuzar.wristlink.workout.Effort
import com.abuzar.wristlink.workout.Exercise
import com.abuzar.wristlink.workout.Plan
import com.abuzar.wristlink.workout.PlanCodec
import com.abuzar.wristlink.workout.PlanItem
import com.abuzar.wristlink.workout.Workout
import com.abuzar.wristlink.workout.WorkoutKind
import com.abuzar.wristlink.workout.WorkoutSet
import com.abuzar.wristlink.workout.WorkoutState
import com.abuzar.wristlink.workout.WorkoutStore

/** The screens that need an iPhone, with made-up content for pictures. Not in the released app. */
class DemoActivity : ComponentActivity() {

    private var screen by mutableStateOf("home")

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        show(intent.getStringExtra("screen") ?: screen)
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
                    "workout-target" -> ActiveWorkoutScreen(
                        sampleWorkout.copy(load = 172.0, target = Effort.target(74), targetReached = true), 2_934_000
                    )
                    "workout-set" -> SetScreen(5, Exercise.BENCH_PRESS, 10, 62.5, 90)
                    "workout-set-body" -> SetScreen(1, Exercise.ROMANIAN_DEADLIFT, 12, 0.0, 90)
                    "workout-exercise" -> ExercisePicker(listOf(Exercise.BENCH_PRESS, Exercise.LAT_PULLDOWN))
                    "workout-summary" -> WorkoutSummary(sampleResult)
                    "workout-menu-plans" -> WorkoutMenu(Today(6240, 8000, 1480, 2200, 11.4, 74), plans = samplePlans)
                    "workout-plan" -> ActiveWorkoutScreen(sampleWorkout.copy(plan = samplePlans[0], sets = sampleSets.take(2)), 1_934_000)
                    "workout-plan-rest" -> ActiveWorkoutScreen(
                        sampleWorkout.copy(plan = samplePlans[0], sets = sampleSets.take(2), heartRate = 121), 1_990_000, restMs = 72_000
                    )
                    // The longest name there is, and a plan with nothing left
                    "workout-plan-long" -> ActiveWorkoutScreen(sampleWorkout.copy(plan = samplePlans[2], sets = emptyList()), 64_000)
                    "workout-plan-done" -> ActiveWorkoutScreen(
                        sampleWorkout.copy(plan = Plan("Short", listOf(PlanItem(Exercise.BENCH_PRESS, 4, 10, 60.0)))), 2_934_000
                    )
                    "workout-plan-set" -> SetScreen(3, Exercise.BENCH_PRESS, 10, 62.5, 90, planned = "set 3/4")
                    "workout-summary-plan" -> WorkoutSummary(sampleResult, samplePlans[0])
                    // A plan before it is started, a weight to try, a set that beat every one before, and the heart limits
                    "workout-plan-preview" -> PlanPreview(samplePlans[0])
                    "workout-set-try" -> SetScreen(1, Exercise.BENCH_PRESS, 10, 62.5, 120, planned = "set 1/4", tryKg = 65.0)
                    "workout-best" -> ActiveWorkoutScreen(
                        sampleWorkout.copy(heartRate = 121, newBest = sampleSets[3]), 1_990_000, restMs = 72_000
                    )
                    "workout-summary-best" -> WorkoutSummary(sampleResult, bests = listOf(sampleSets[3]))
                    "heart-alerts" -> HeartAlertScreen(WorkoutStore(this))
                    "heart-rate-out" -> HeartRateOutScreen(WorkoutStore(this))
                    "workout-history" -> HistoryScreen(listOf(sampleResult, sampleResult.copy(kind = WorkoutKind.TREADMILL, sets = emptyList())))
                    "camera" -> CameraRemoteContent("Open Camera on iPhone", Color.White, true, 0, 3)
                    "timer" -> RunningTimer("1:05", 0.72f)
                    "connecting" -> PairingContent(State.CONNECTING, null)
                    "paired" -> PairingContent(State.READY, "Galaxy Watch8")
                    else -> HomeContent(State.READY, true, 3, "Sample Song")
                }
            }
        }
    }

    private val sampleSets = listOf(
        WorkoutSet(12, Exercise.BENCH_PRESS, 60.0), WorkoutSet(10, Exercise.BENCH_PRESS, 62.5),
        WorkoutSet(10, Exercise.BENCH_PRESS, 62.5), WorkoutSet(8, Exercise.BENCH_PRESS, 65.0),
        WorkoutSet(12, Exercise.LAT_PULLDOWN, 45.0), WorkoutSet(10, Exercise.LAT_PULLDOWN, 50.0),
        WorkoutSet(15, Exercise.PUSH_UP)
    )
    private val samplePlans = listOf(
        Plan(
            "Push day",
            listOf(
                PlanItem(Exercise.BENCH_PRESS, 4, 10, 62.5), PlanItem(Exercise.INCLINE_PRESS, 3, 12, 42.5),
                PlanItem(Exercise.LATERAL_RAISE, 3, 15, 7.5), PlanItem(Exercise.PUSH_UP, 3, 15)
            )
        ),
        Plan(
            "Pull day",
            listOf(PlanItem(Exercise.PULL_UP, 4, 8), PlanItem(Exercise.BARBELL_ROW, 4, 10, 50.0), PlanItem(Exercise.BICEPS_CURL, 3, 12, 12.5))
        ),
        Plan("Legs", listOf(PlanItem(Exercise.ROMANIAN_DEADLIFT, 3, 10, 60.0), PlanItem(Exercise.SQUAT, 5, 5, 80.0)))
    )
    private val sampleWorkout = WorkoutState(
        WorkoutState.Phase.ACTIVE, WorkoutKind.STRENGTH, heartRate = 146, calories = 212.0, load = 96.0,
        // The day had 48 minutes in the lowest zone before it
        sets = sampleSets.take(4), loadBefore = 48.0, target = Effort.target(74)
    )
    private val sampleResult = Workout(
        WorkoutKind.STRENGTH, System.currentTimeMillis() - 3_000_000, System.currentTimeMillis(), 2_885_000, 318.0, 128, 171,
        listOf(420_000L, 780_000L, 960_000L, 480_000L, 90_000L), 118.0, sampleSets
    )

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        show(intent.getStringExtra("screen") ?: "home")
    }

    private fun show(name: String) {
        // Puts plans where the iPhone app's would be, for trying the real workout screens with them
        if (name == "plans-live") WorkoutStore(this).setPlans(PlanCodec.encode(samplePlans))
        screen = name
    }
}
