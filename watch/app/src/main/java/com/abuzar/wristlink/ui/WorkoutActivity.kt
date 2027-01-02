package com.abuzar.wristlink.ui

import android.Manifest
import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.compose.BackHandler
import androidx.activity.compose.setContent
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableLongStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.platform.LocalContext
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.LifecycleResumeEffect
import androidx.lifecycle.compose.LocalLifecycleOwner
import androidx.lifecycle.lifecycleScope
import androidx.lifecycle.repeatOnLifecycle
import androidx.wear.compose.navigation.SwipeDismissableNavHost
import androidx.wear.compose.navigation.composable
import androidx.wear.compose.navigation.rememberSwipeDismissableNavController
import com.abuzar.wristlink.health.HealthRecorder
import com.abuzar.wristlink.timer.RestTimer
import com.abuzar.wristlink.ui.screens.ActiveWorkoutScreen
import com.abuzar.wristlink.ui.screens.ExercisePicker
import com.abuzar.wristlink.ui.screens.GoalsScreen
import com.abuzar.wristlink.ui.screens.HeartAlertScreen
import com.abuzar.wristlink.ui.screens.HeartRateOutScreen
import com.abuzar.wristlink.ui.screens.HistoryScreen
import com.abuzar.wristlink.ui.screens.PlanPreview
import com.abuzar.wristlink.ui.screens.ReplaceWorkoutScreen
import com.abuzar.wristlink.ui.screens.SetScreen
import com.abuzar.wristlink.ui.screens.Today
import com.abuzar.wristlink.ui.screens.WorkoutMenu
import com.abuzar.wristlink.ui.screens.WorkoutSummary
import com.abuzar.wristlink.ui.theme.WristLinkTheme
import com.abuzar.wristlink.workout.Effort
import com.abuzar.wristlink.workout.Plan
import com.abuzar.wristlink.workout.Progress
import com.abuzar.wristlink.workout.WorkoutKind
import com.abuzar.wristlink.workout.WorkoutService
import com.abuzar.wristlink.workout.WorkoutState
import com.abuzar.wristlink.workout.WorkoutStore
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch

/** The "Workout" launcher icon. The screen may go off during a workout: the service records on. */
class WorkoutActivity : ComponentActivity() {

    /** What to start, and the plan to follow if one was picked. */
    private data class Wanted(val kind: WorkoutKind, val plan: Plan?)

    private var wanted: Wanted? = null

    /** Asks before it ends a workout that another app is recording. */
    private var replacing by mutableStateOf<Wanted?>(null)
    private var denied by mutableStateOf(false)

    private val permissions = registerForActivityResult(ActivityResultContracts.RequestMultiplePermissions()) {
        denied = !allowed()
        if (!denied) wanted?.let { begin(it.kind, it.plan) }
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        setContent {
            WristLinkTheme {
                val state by WorkoutService.state.collectAsState()
                val finished by WorkoutService.finished.collectAsState()
                val done = finished
                val replace = replacing
                when {
                    state.phase != WorkoutState.Phase.NONE -> Active(state)
                    done != null -> {
                        // What it beat is looked up once: every workout before this one
                        val bests = remember(done) {
                            runCatching {
                                Progress.newBests(done, WorkoutStore(this).workouts().filter { it.startMs != done.startMs })
                            }.getOrDefault(emptyList())
                        }
                        WorkoutSummary(done, WorkoutService.finishedPlan, bests) { WorkoutService.finished.value = null }
                    }
                    replace != null -> ReplaceWorkoutScreen(
                        onStart = {
                            replacing = null
                            WorkoutService.start(this, replace.kind, replace.plan)
                        },
                        onCancel = { replacing = null }
                    )
                    else -> Pages(if (denied) "Allow sensors to record a workout" else state.problem)
                }
            }
        }
    }

    private fun allowed() = HealthRecorder.has(this, Manifest.permission.BODY_SENSORS) &&
        HealthRecorder.has(this, Manifest.permission.ACTIVITY_RECOGNITION)

    private fun begin(kind: WorkoutKind, plan: Plan? = null) {
        val asked = Wanted(kind, plan)
        wanted = asked
        if (!allowed()) {
            permissions.launch(HealthRecorder.PERMISSIONS)
            return
        }
        lifecycleScope.launch {
            if (WorkoutService.otherAppIsRecording(this@WorkoutActivity)) replacing = asked
            else WorkoutService.start(this@WorkoutActivity, kind, plan)
        }
    }

    @Composable
    private fun Pages(problem: String?) {
        val nav = rememberSwipeDismissableNavController()
        val store = remember { WorkoutStore(this) }
        SwipeDismissableNavHost(navController = nav, startDestination = "menu") {
            composable("menu") {
                var resumes by remember { mutableIntStateOf(0) }
                LifecycleResumeEffect(Unit) {
                    resumes++
                    onPauseOrDispose { }
                }
                val today = remember(resumes) { today(store) }
                val plans = remember(resumes) { store.plans() }
                WorkoutMenu(
                    today, problem,
                    plans = plans,
                    heart = remember(resumes) { heartLimits(store) },
                    machines = remember(resumes) { if (store.heartRateOut) "On" else "Off" },
                    onStart = { begin(it) },
                    // A look at what the plan asks for comes first
                    onPlan = { nav.navigate("plan/${plans.indexOf(it)}") },
                    onHistory = { nav.navigate("history") },
                    onGoals = { nav.navigate("goals") },
                    onHeart = { nav.navigate("heart") },
                    onMachines = { nav.navigate("machines") }
                )
            }
            composable("plan/{index}") { entry ->
                val plan = remember { store.plans().getOrNull(entry.arguments?.getString("index")?.toIntOrNull() ?: -1) }
                if (plan != null) PlanPreview(plan) { begin(WorkoutKind.STRENGTH, plan) }
            }
            composable("history") { HistoryScreen(remember { store.workouts() }) }
            composable("goals") { GoalsScreen(store) }
            composable("heart") { HeartAlertScreen(store) }
            composable("machines") { HeartRateOutScreen(store) }
        }
    }

    /** "Above 120 · below 45", or "Off". */
    private fun heartLimits(store: WorkoutStore): String = listOfNotNull(
        store.heartHigh.takeIf { it > 0 }?.let { "above $it" }, store.heartLow.takeIf { it > 0 }?.let { "below $it" }
    ).joinToString(" · ").replaceFirstChar { it.uppercase() }.ifEmpty { "Off" }

    private fun today(store: WorkoutStore) = Today(
        store.stepsToday(), store.stepsGoal, store.caloriesToday(), store.caloriesGoal, Effort.score(store.loadToday()),
        store.recoveryToday()
    )

    @Composable
    private fun Active(state: WorkoutState) {
        val context = LocalContext.current
        val store = remember { WorkoutStore(context) }
        var addingSet by remember { mutableStateOf(false) }
        var picking by remember { mutableStateOf(false) }
        // The next set is of what the last one was, until another exercise is picked. A plan says what it is instead.
        var exercise by remember { mutableStateOf(state.sets.lastOrNull()?.exercise ?: store.recentExercises().firstOrNull()) }
        val next = state.plan?.next(state.sets)
        // What was done before, for the weight to try
        val history = remember { store.workouts() }
        val plans = remember { store.plans() }
        BackHandler(enabled = addingSet || picking) { if (picking) picking = false else addingSet = false }
        var now by remember { mutableLongStateOf(System.currentTimeMillis()) }
        var restMs by remember { mutableLongStateOf(RestTimer.remainingMs(context)) }
        val lifecycle = LocalLifecycleOwner.current.lifecycle
        // Only ticks while someone can see it
        LaunchedEffect(Unit) {
            lifecycle.repeatOnLifecycle(Lifecycle.State.RESUMED) {
                while (true) {
                    now = System.currentTimeMillis()
                    restMs = RestTimer.remainingMs(context)
                    delay(1000 - now % 1000)
                }
            }
        }
        if (picking) {
            ExercisePicker(remember { store.recentExercises() }) {
                exercise = it
                picking = false
            }
        } else if (addingSet) {
            // The plan's reps and weight, for as long as the set is of the exercise the plan asks for
            val planned = next?.takeIf { it.item.exercise == exercise }
            val of = exercise
            // The rest picked for this exercise, or the usual one
            var rest by remember(of) { mutableIntStateOf(store.restSeconds(of) ?: RestTimer.lastDurationSeconds(context)) }
            // More weight than the last time, if that went well. Once a set of it is done today, today's weight leads.
            val tryKg = remember(of, planned, state.sets.size) {
                of?.takeIf { e -> state.sets.none { it.exercise == e } }?.let { e ->
                    val goal = planned?.item?.reps ?: plans.firstNotNullOfOrNull { plan -> plan.items.firstOrNull { it.exercise == e } }?.reps
                    Progress.next(e, Progress.lastSets(e, history), goal)?.takeIf { it.heavier }?.kg
                }
            }
            SetScreen(
                number = state.sets.size + 1,
                exercise = of,
                firstReps = remember(planned) { planned?.item?.reps ?: store.lastReps },
                firstKg = remember(of, planned) { planned?.item?.kg?.takeIf { it > 0 } ?: store.lastKg(of) },
                planned = planned?.let { "set ${it.number}/${it.item.sets}" },
                tryKg = tryKg,
                restSeconds = rest,
                onExercise = { picking = true },
                onRest = of?.let { e ->
                    {
                        rest = RestTimer.nextPreset(rest)
                        store.setRestSeconds(e, rest)
                    }
                },
                onSave = { set ->
                    WorkoutService.addSet(context, set)
                    restMs = RestTimer.remainingMs(context)
                    addingSet = false
                },
                onCancel = { addingSet = false }
            )
        } else {
            ActiveWorkoutScreen(
                state = state,
                elapsedMs = state.elapsedMs(now),
                restMs = if (state.kind.hasSets) restMs else 0,
                onPause = { WorkoutService.pause(context) },
                onResume = { WorkoutService.resume(context) },
                onEnd = { WorkoutService.end(context) },
                onSet = {
                    next?.let { exercise = it.item.exercise }
                    addingSet = true
                },
                onSkipRest = {
                    RestTimer.cancel(context)
                    restMs = 0
                }
            )
        }
    }
}
