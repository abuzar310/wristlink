package com.abuzar.wristlink.ui.screens

import android.text.format.DateUtils
import androidx.annotation.DrawableRes
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.ExperimentalFoundationApi
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableDoubleStateOf
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.wear.compose.material.Icon
import androidx.wear.compose.material.MaterialTheme
import androidx.wear.compose.material.Text
import com.abuzar.wristlink.R
import com.abuzar.wristlink.health.HeartAlert
import com.abuzar.wristlink.ui.components.CapsuleButton
import com.abuzar.wristlink.ui.components.Footnote
import com.abuzar.wristlink.ui.components.ListRow
import com.abuzar.wristlink.ui.components.ProgressRing
import com.abuzar.wristlink.ui.components.RoundIconButton
import com.abuzar.wristlink.ui.components.ScreenTitle
import com.abuzar.wristlink.ui.components.SectionLabel
import com.abuzar.wristlink.ui.components.SwitchRow
import com.abuzar.wristlink.ui.components.ValueRow
import com.abuzar.wristlink.ui.components.WatchList
import com.abuzar.wristlink.ui.theme.Sys
import com.abuzar.wristlink.workout.Effort
import com.abuzar.wristlink.workout.Exercise
import com.abuzar.wristlink.workout.Muscle
import com.abuzar.wristlink.workout.Plan
import com.abuzar.wristlink.workout.Workout
import com.abuzar.wristlink.workout.WorkoutKind
import com.abuzar.wristlink.workout.WorkoutSet
import com.abuzar.wristlink.workout.WorkoutState
import com.abuzar.wristlink.workout.WorkoutStore
import com.abuzar.wristlink.workout.formatDuration
import com.abuzar.wristlink.workout.formatKg

private val ZONE_COLORS = listOf(Sys.Teal, Sys.Green, Sys.Yellow, Sys.Orange, Sys.Red)

data class Today(
    val steps: Int?, val stepsGoal: Int, val calories: Int?, val caloriesGoal: Int, val effort: Double,
    /** From the iPhone, in percent. */
    val recovery: Int? = null
)

/** Today's goals on top, and what can be started below: the plans from the iPhone app first. */
@Composable
fun WorkoutMenu(
    today: Today,
    problem: String? = null,
    plans: List<Plan> = emptyList(),
    /** The heart rate limits in a few words, such as "Above 120". */
    heart: String? = null,
    /** Whether the heart rate is offered to gym machines: "On" or "Off". */
    machines: String? = null,
    onStart: (WorkoutKind) -> Unit = {},
    onPlan: (Plan) -> Unit = {},
    onHistory: () -> Unit = {},
    onGoals: () -> Unit = {},
    onHeart: () -> Unit = {},
    onMachines: () -> Unit = {}
) {
    WatchList {
        item { ScreenTitle("Workout") }
        if (problem != null) item { Footnote(problem, centered = true) }
        item {
            Row(horizontalArrangement = Arrangement.spacedBy(6.dp), modifier = Modifier.padding(vertical = 4.dp)) {
                Gauge("Steps", today.steps?.toString() ?: "--", share(today.steps, today.stepsGoal), Sys.Green)
                Gauge("Calories", today.calories?.toString() ?: "--", share(today.calories, today.caloriesGoal), Sys.Pink)
                Gauge("Effort", "%.1f".format(today.effort), (today.effort / Effort.MAX).toFloat(), Sys.Blue)
            }
        }
        today.recovery?.let {
            val (color, advice) = when {
                it >= 67 -> Sys.Green to "Ready for a hard day"
                it >= 34 -> Sys.Orange to "Keep it moderate"
                else -> Sys.Red to "Take it easy"
            }
            item { ListRow("Recovery $it%", "$advice. ${Effort.target(it).text}.", icon = R.drawable.ic_notif_health, tint = color) }
        }
        if (plans.isNotEmpty()) {
            item { SectionLabel("Your plans") }
            for (plan in plans) {
                item { ListRow(plan.title, plan.summary, icon = R.drawable.ic_check, tint = Sys.Indigo, onClick = { onPlan(plan) }) }
            }
            item { SectionLabel("Without a plan") }
        }
        for (kind in WorkoutKind.entries) {
            item { ListRow(kind.title, icon = R.drawable.ic_workout, tint = Sys.Green, onClick = { onStart(kind) }) }
        }
        item { ListRow("History", icon = R.drawable.ic_timer, tint = Sys.Orange, onClick = onHistory) }
        item { ListRow("Age and goals", icon = R.drawable.ic_settings, tint = Sys.Gray, onClick = onGoals) }
        item { ListRow("Heart alerts", heart, icon = R.drawable.ic_notif_health, tint = Sys.Red, onClick = onHeart) }
        item { ListRow("Heart rate to machines", machines, icon = R.drawable.ic_bluetooth, tint = Sys.Blue, onClick = onMachines) }
        item { Footnote("Effort is the whole day's: workouts, and what your heart does outside them. That part, steps and calories need Health sync. Calories include what your body burns at rest. Recovery comes from the iPhone app, and the effort to aim for goes by it.") }
        item { Footnote("When you note a set, hold − or + to change the weight by 10 kg, and hold Save to pick another rest for that exercise.") }
        if (plans.isEmpty()) item { Footnote("Plans you make in the iPhone app show up here, and lead you through a workout set by set.") }
    }
}

private fun share(value: Int?, goal: Int): Float = if (value == null || goal <= 0) 0f else value.toFloat() / goal

@Composable
private fun Gauge(label: String, value: String, progress: Float, color: Color) {
    Column(horizontalAlignment = Alignment.CenterHorizontally) {
        Box(Modifier.size(58.dp), contentAlignment = Alignment.Center) {
            ProgressRing(progress, color, 6.dp, Modifier.fillMaxSize())
            Text(value, style = MaterialTheme.typography.caption1)
        }
        Text(label, style = MaterialTheme.typography.caption3, color = Sys.Secondary)
    }
}

/** The heart rate in the middle, its zone around the edge. */
@Composable
fun ActiveWorkoutScreen(
    state: WorkoutState,
    elapsedMs: Long,
    restMs: Long = 0,
    onPause: () -> Unit = {},
    onResume: () -> Unit = {},
    onEnd: () -> Unit = {},
    onSet: () -> Unit = {},
    onSkipRest: () -> Unit = {}
) {
    val paused = state.phase == WorkoutState.Phase.PAUSED
    val color = if (state.zone > 0) ZONE_COLORS[state.zone - 1] else Color.White
    Box(Modifier.fillMaxSize().background(Color.Black)) {
        ZoneRing(state.zone, Modifier.fillMaxSize().padding(4.dp))
        Column(
            Modifier.fillMaxSize().padding(top = 24.dp),
            horizontalAlignment = Alignment.CenterHorizontally
        ) {
            val digits = MaterialTheme.typography.title3.copy(fontFeatureSettings = "tnum")
            Text(formatDuration(elapsedMs), style = digits, color = Sys.Yellow)
            Text(
                state.heartRate?.toString() ?: "--",
                style = MaterialTheme.typography.display1.copy(fontFeatureSettings = "tnum"),
                color = color
            )
            // A set that beat every one before it is said while its rest runs
            val best = state.newBest?.takeIf { restMs > 0 && !paused }
            Text(
                when {
                    paused -> "Paused"
                    state.phase == WorkoutState.Phase.STARTING -> "Starting…"
                    best != null -> "New best · ${best.text}"
                    state.zone > 0 -> "Zone ${state.zone} · ${Effort.ZONE_NAMES[state.zone - 1]}"
                    else -> "BPM"
                },
                style = MaterialTheme.typography.caption1.copy(fontFeatureSettings = "tnum"),
                color = if (best != null) Sys.Yellow else Sys.Secondary,
                maxLines = 1
            )
            val target = state.target
            val plan = state.plan
            // With a target it's the whole day's effort, which is what the target is for
            val burned = if (target == null) "${state.calories?.toInt() ?: "--"} kcal · Effort %.1f".format(Effort.score(state.load))
            else "${state.calories?.toInt() ?: "--"} kcal · Effort %.1f/%d".format(state.dayEffort, target.tellAt.toInt())
            val burnedColor = when {
                target == null || !state.targetReached -> Color.White
                target.from > 0 -> Sys.Green
                else -> Sys.Orange
            }
            if (plan != null) {
                // The plan's next set keeps this line, working or resting; the calories go one down
                val next = plan.next(state.sets)
                Text(
                    next?.text ?: "Plan done · ${state.sets.size} sets",
                    style = MaterialTheme.typography.caption1.copy(fontFeatureSettings = "tnum"),
                    color = if (next != null) Sys.Green else Sys.Secondary,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                    modifier = Modifier.padding(start = 22.dp, top = 2.dp, end = 22.dp)
                )
            } else {
                Text(burned, style = MaterialTheme.typography.caption1, color = burnedColor, modifier = Modifier.padding(top = 2.dp))
            }
            if (restMs > 0) {
                Text(
                    "Rest ${formatDuration(restMs + 999)} · Skip",
                    style = MaterialTheme.typography.caption1.copy(fontFeatureSettings = "tnum"),
                    color = Sys.Orange,
                    modifier = Modifier.clip(CircleShape).clickable(onClick = onSkipRest).padding(horizontal = 10.dp, vertical = 2.dp)
                )
            } else if (plan != null) {
                Text(burned, style = MaterialTheme.typography.caption1, color = burnedColor, modifier = Modifier.padding(vertical = 2.dp))
            } else if (state.kind.hasSets) {
                Text(
                    when (state.sets.size) {
                        0 -> "No sets yet"
                        1 -> "1 set · ${state.sets[0].reps} reps"
                        else -> "${state.sets.size} sets · ${state.sets.sumOf { it.reps }} reps"
                    },
                    style = MaterialTheme.typography.caption1,
                    color = Sys.Secondary,
                    modifier = Modifier.padding(vertical = 2.dp)
                )
            }
        }
        Row(
            horizontalArrangement = Arrangement.spacedBy(14.dp),
            modifier = Modifier.align(Alignment.BottomCenter).padding(bottom = 18.dp)
        ) {
            if (paused) {
                RoundIconButton(R.drawable.ic_close, "End workout", onEnd, 50.dp, Sys.Red)
                RoundIconButton(R.drawable.ic_play, "Resume", onResume, 50.dp, Sys.Green)
            } else {
                val running = state.phase == WorkoutState.Phase.ACTIVE
                RoundIconButton(R.drawable.ic_pause, "Pause", onPause, 50.dp, Sys.PlatterHigh, enabled = running)
                if (state.kind.hasSets) RoundIconButton(R.drawable.ic_add, "Set done", onSet, 50.dp, Sys.Green, enabled = running)
            }
        }
    }
}

/** Five arcs from the lower left over the top to the lower right; the current zone is bright. */
@Composable
private fun ZoneRing(zone: Int, modifier: Modifier) {
    Canvas(modifier) {
        val stroke = 7.dp.toPx()
        val box = Size(size.width - stroke, size.height - stroke)
        for (i in 0 until 5) {
            drawArc(
                ZONE_COLORS[i].copy(alpha = if (zone == i + 1) 1f else 0.25f),
                startAngle = 142f + i * 52f, sweepAngle = 44f, useCenter = false,
                topLeft = Offset(stroke / 2, stroke / 2), size = box, style = Stroke(stroke, cap = StrokeCap.Round)
            )
        }
    }
}

private const val KG_STEP = 2.5
private const val KG_JUMP = 10.0
private const val KG_MAX = 500.0

/**
 * What the set was: the exercise on top, then its weight and its reps. Saving it starts the rest.
 * Everything is on one screen, sized to stay clear of the round edge, so a set takes no scrolling.
 * Holding a weight button moves it by 10 kg, and holding the save button picks another rest.
 */
@OptIn(ExperimentalFoundationApi::class)
@Composable
fun SetScreen(
    number: Int,
    exercise: Exercise?,
    firstReps: Int,
    firstKg: Double,
    restSeconds: Int,
    /** Where a plan is with this exercise, such as "set 2/4", instead of the workout's count of sets. */
    planned: String? = null,
    /** A weight to try ([com.abuzar.wristlink.workout.Progress]). It is said for as long as the weight shown is less. */
    tryKg: Double? = null,
    onExercise: () -> Unit = {},
    /** Holding the save button asks for the next rest there is. */
    onRest: (() -> Unit)? = null,
    onSave: (WorkoutSet) -> Unit = {},
    onCancel: () -> Unit = {}
) {
    // Another exercise brings the weight it was last done with, or what the plan says
    var reps by remember(exercise, firstReps) { mutableIntStateOf(firstReps) }
    var kg by remember(exercise, firstKg) { mutableDoubleStateOf(firstKg) }
    Column(
        Modifier.fillMaxSize().background(Color.Black).padding(top = 16.dp, bottom = 8.dp),
        horizontalAlignment = Alignment.CenterHorizontally,
        verticalArrangement = Arrangement.spacedBy(3.dp, Alignment.CenterVertically)
    ) {
        Text(
            "${exercise?.title ?: "Pick exercise"} ›",
            style = MaterialTheme.typography.caption1,
            color = Sys.Green,
            maxLines = 1,
            overflow = TextOverflow.Ellipsis,
            modifier = Modifier.widthIn(max = 150.dp).clip(CircleShape)
                .clickable(onClickLabel = "Change exercise", role = Role.Button, onClick = onExercise)
                .padding(horizontal = 10.dp, vertical = 3.dp)
        )
        val trying = tryKg?.takeIf { it > kg }
        StepRow(
            value = if (kg > 0) formatKg(kg) else "Body",
            unit = when {
                trying != null -> "kg · try ${formatKg(trying)}"
                kg > 0 -> "kg"
                else -> "weight"
            },
            unitColor = if (trying != null) Sys.Green else Sys.Secondary, width = 180.dp,
            lessLabel = "Less weight", moreLabel = "More weight",
            onLess = { kg = (kg - KG_STEP).coerceAtLeast(0.0) }, onMore = { kg = (kg + KG_STEP).coerceAtMost(KG_MAX) },
            onLessHold = { kg = (kg - KG_JUMP).coerceAtLeast(0.0) }, onMoreHold = { kg = (kg + KG_JUMP).coerceAtMost(KG_MAX) }
        )
        StepRow(
            value = "$reps", unit = "reps · ${planned ?: "set $number"}", width = 180.dp,
            lessLabel = "One rep less", moreLabel = "One rep more",
            onLess = { if (reps > 1) reps-- }, onMore = { if (reps < 100) reps++ }
        )
        Box(
            Modifier.width(150.dp).height(40.dp).clip(CircleShape).background(Sys.Green)
                .combinedClickable(
                    role = Role.Button, onLongClickLabel = "Another rest", onLongClick = onRest,
                    onClick = { onSave(WorkoutSet(reps, exercise, kg)) }
                ),
            contentAlignment = Alignment.Center
        ) {
            Text("Save, rest ${formatDuration(restSeconds * 1000L)}", style = MaterialTheme.typography.button, maxLines = 1)
        }
        Text(
            "Cancel",
            style = MaterialTheme.typography.button,
            color = Sys.Secondary,
            modifier = Modifier.clip(CircleShape).clickable(role = Role.Button, onClick = onCancel).padding(horizontal = 18.dp, vertical = 3.dp)
        )
    }
}

/** A value between a button for less and one for more. Holding a button takes the bigger step, if there is one. */
@Composable
private fun StepRow(
    value: String,
    unit: String,
    width: Dp,
    lessLabel: String,
    moreLabel: String,
    onLess: () -> Unit,
    onMore: () -> Unit,
    onLessHold: (() -> Unit)? = null,
    onMoreHold: (() -> Unit)? = null,
    unitColor: Color = Sys.Secondary
) {
    Row(Modifier.width(width), verticalAlignment = Alignment.CenterVertically) {
        HoldButton(R.drawable.ic_remove, lessLabel, onLess, onLessHold)
        Column(Modifier.weight(1f), horizontalAlignment = Alignment.CenterHorizontally) {
            Text(value, style = MaterialTheme.typography.title1.copy(fontFeatureSettings = "tnum"), maxLines = 1)
            Text(unit, style = MaterialTheme.typography.caption3, color = unitColor, maxLines = 1)
        }
        HoldButton(R.drawable.ic_add, moreLabel, onMore, onMoreHold)
    }
}

@OptIn(ExperimentalFoundationApi::class)
@Composable
private fun HoldButton(@DrawableRes icon: Int, label: String, onClick: () -> Unit, onHold: (() -> Unit)?) {
    Box(
        Modifier.size(42.dp).clip(CircleShape).background(Sys.Platter)
            .combinedClickable(role = Role.Button, onLongClick = onHold, onClick = onClick)
            .semantics { contentDescription = label },
        contentAlignment = Alignment.Center
    ) {
        Icon(painterResource(icon), contentDescription = null, tint = Color.White, modifier = Modifier.size(21.dp))
    }
}

/** The exercises by muscle, with the ones done lately on top. */
@Composable
fun ExercisePicker(recent: List<Exercise>, onPick: (Exercise) -> Unit = {}) {
    WatchList {
        item { ScreenTitle("Exercise") }
        if (recent.isNotEmpty()) {
            item { SectionLabel("Lately") }
            for (exercise in recent) item { ListRow(exercise.title, onClick = { onPick(exercise) }) }
        }
        for (muscle in Muscle.entries) {
            item { SectionLabel(muscle.title) }
            for (exercise in Exercise.entries.filter { it.muscle == muscle }) {
                item { ListRow(exercise.title, onClick = { onPick(exercise) }) }
            }
        }
    }
}

/** What a plan asks for, to look over before it is started. */
@Composable
fun PlanPreview(plan: Plan, onStart: () -> Unit = {}) {
    WatchList {
        item { ScreenTitle(plan.title) }
        item { CapsuleButton("Start", onStart, color = Sys.Green) }
        for (line in plan.items) {
            item { ListRow(line.exercise.title, line.text) }
        }
        item { Footnote("${plan.summary}. The watch leads you through it set by set. Another order is fine: it keeps count by exercise.") }
    }
}

/** The limits for a notice about the heart rate outside workouts. Off until one is picked. */
@Composable
fun HeartAlertScreen(store: WorkoutStore) {
    WatchList {
        item { ScreenTitle("Heart alerts") }
        item { Chooser("High, at rest", HeartAlert.HIGH_LIMITS, store.heartHigh) { store.heartHigh = it } }
        item { Chooser("Low", HeartAlert.LOW_LIMITS, store.heartLow) { store.heartLow = it } }
        item { Footnote("The watch taps you when your heart rate stays above the high limit for ten minutes while you aren't moving much, or below the low one for ten minutes. Never during a workout.") }
        item { Footnote("It needs Health sync, and can come some minutes late: Wear OS hands the readings over in batches. WristLink is not a medical device. If you feel unwell, don't wait for a notice.") }
    }
}

/** Whether the heart rate is offered to gym machines during workouts. Off until it is turned on here. */
@Composable
fun HeartRateOutScreen(store: WorkoutStore) {
    var on by remember { mutableStateOf(store.heartRateOut) }
    WatchList {
        item { ScreenTitle("To machines") }
        item {
            SwitchRow(
                "Send heart rate", on,
                {
                    on = it
                    store.heartRateOut = it
                },
                "During workouts"
            )
        }
        item { Footnote("During a workout the watch then offers your heart rate the way a chest strap does. On the treadmill, the bike or in another app, look for a heart rate sensor with this watch's name.") }
        item { Footnote("Anyone near can read your heart rate while such a workout runs. The watch also measures oftener, which uses more battery. It is new, and not yet tried with a real machine.") }
    }
}

/** One of a few values, with 0 shown as "Off". */
@Composable
private fun Chooser(label: String, options: List<Int>, first: Int, onChange: (Int) -> Unit) {
    var index by remember { mutableIntStateOf(options.indexOf(first).coerceAtLeast(0)) }
    fun move(by: Int) {
        index = (index + by).coerceIn(options.indices)
        onChange(options[index])
    }
    Row(Modifier.fillMaxWidth().padding(vertical = 3.dp), verticalAlignment = Alignment.CenterVertically) {
        RoundIconButton(R.drawable.ic_remove, "$label, lower", { move(-1) }, 44.dp)
        Column(Modifier.weight(1f), horizontalAlignment = Alignment.CenterHorizontally) {
            Text(if (options[index] == 0) "Off" else "${options[index]}", style = MaterialTheme.typography.title2)
            Text(label, style = MaterialTheme.typography.caption2, color = Sys.Secondary, textAlign = TextAlign.Center)
        }
        RoundIconButton(R.drawable.ic_add, "$label, higher", { move(1) }, 44.dp)
    }
}

@Composable
fun ReplaceWorkoutScreen(onStart: () -> Unit = {}, onCancel: () -> Unit = {}) {
    WatchList {
        item { ScreenTitle("Already recording") }
        item { Footnote("Another app is recording a workout. Starting here ends that one.", centered = true) }
        item { CapsuleButton("Start here", onStart, color = Sys.Green) }
        item { CapsuleButton("Cancel", onCancel, color = Sys.Platter) }
    }
}

/** [bests] are the sets that beat everything before this workout. */
@Composable
fun WorkoutSummary(workout: Workout, plan: Plan? = null, bests: List<WorkoutSet> = emptyList(), onDone: () -> Unit = {}) {
    WatchList {
        item { ScreenTitle(workout.kind.title) }
        item {
            Box(Modifier.size(96.dp), contentAlignment = Alignment.Center) {
                ProgressRing((workout.effort / Effort.MAX).toFloat(), Sys.Blue, 8.dp, Modifier.fillMaxSize())
                Column(horizontalAlignment = Alignment.CenterHorizontally) {
                    Text("%.1f".format(workout.effort), style = MaterialTheme.typography.display3)
                    Text("Effort", style = MaterialTheme.typography.caption3, color = Sys.Secondary)
                }
            }
        }
        if (plan != null) {
            val did = plan.setsDone(workout.sets)
            item {
                ListRow(
                    plan.title,
                    if (did >= plan.totalSets) "All ${plan.totalSets} planned sets done" else "$did of ${plan.totalSets} planned sets done",
                    icon = R.drawable.ic_check, tint = if (did >= plan.totalSets) Sys.Green else Sys.Indigo
                )
            }
        }
        for (best in bests) {
            item { ListRow("New best", "${best.exercise?.title ?: "Set"} · ${best.text}", icon = R.drawable.ic_check, tint = Sys.Yellow) }
        }
        item { ValueRow("Time", formatDuration(workout.durationMs)) }
        workout.calories?.let { item { ValueRow("Calories", "${it.toInt()} kcal") } }
        workout.averageHeartRate?.let { item { ValueRow("Average heart rate", "$it") } }
        workout.maxHeartRate?.let { item { ValueRow("Highest", "$it") } }
        if (workout.sets.isNotEmpty()) {
            item { SectionLabel(if (workout.sets.size == 1) "1 set" else "${workout.sets.size} sets") }
            for ((exercise, sets) in workout.setsByExercise()) {
                item { ListRow(exercise?.title ?: "Reps", sets.joinToString(", ") { it.text }) }
            }
        }
        if (workout.zoneMs.any { it > 0 }) {
            item { SectionLabel("Heart rate zones") }
            for (zone in 5 downTo 1) {
                item { ZoneRow(zone, workout.zoneMs[zone - 1], workout.zoneMs.max()) }
            }
        }
        item { CapsuleButton("Done", onDone) }
        item { Footnote("Effort goes from 0 to 21 and is an estimate from your heart rate and age.") }
    }
}

@Composable
private fun ZoneRow(zone: Int, ms: Long, longest: Long) {
    Column(Modifier.fillMaxWidth().padding(horizontal = 14.dp, vertical = 2.dp)) {
        Row {
            Text("$zone  ${Effort.ZONE_NAMES[zone - 1]}", style = MaterialTheme.typography.caption1, modifier = Modifier.weight(1f))
            Text(formatDuration(ms), style = MaterialTheme.typography.caption1, color = Sys.Secondary)
        }
        Canvas(Modifier.fillMaxWidth().padding(top = 5.dp, bottom = 3.dp)) {
            val stroke = 5.dp.toPx()
            val color = ZONE_COLORS[zone - 1]
            drawLine(color.copy(alpha = 0.22f), Offset(0f, 0f), Offset(size.width, 0f), stroke, StrokeCap.Round)
            if (ms > 0) drawLine(color, Offset(0f, 0f), Offset(size.width * ms / longest, 0f), stroke, StrokeCap.Round)
        }
    }
}

@Composable
fun HistoryScreen(workouts: List<Workout>) {
    val context = LocalContext.current
    val week = workouts.filter { it.startMs > System.currentTimeMillis() - DateUtils.WEEK_IN_MILLIS }
    WatchList {
        item { ScreenTitle("History") }
        if (workouts.isEmpty()) {
            item { Footnote("Your workouts will be listed here.", centered = true) }
        } else {
            item { ValueRow("Last 7 days", "${week.size} · ${week.sumOf { it.durationMs } / 60_000} min") }
        }
        for (w in workouts.take(30)) {
            item {
                ListRow(
                    title = w.kind.title,
                    subtitle = listOfNotNull(
                        DateUtils.formatDateTime(context, w.startMs, DateUtils.FORMAT_SHOW_DATE or DateUtils.FORMAT_ABBREV_ALL),
                        formatDuration(w.durationMs),
                        w.calories?.let { "${it.toInt()} kcal" },
                        if (w.sets.isEmpty()) null else "${w.sets.size} sets",
                        "effort %.1f".format(w.effort)
                    ).joinToString(" · ")
                )
            }
        }
    }
}

@Composable
fun GoalsScreen(store: WorkoutStore) {
    WatchList {
        item { ScreenTitle("Age and goals") }
        item { Stepper("Age", store.age, 1, 10..100) { store.age = it } }
        item { Stepper("Steps a day", store.stepsGoal, 500, 1000..50_000) { store.stepsGoal = it } }
        item { Stepper("Calories a day", store.caloriesGoal, 100, 1000..6000) { store.caloriesGoal = it } }
        item { Footnote("Your age sets the heart rate zones: 220 minus your age is taken as your highest heart rate.") }
    }
}

@Composable
private fun Stepper(label: String, first: Int, step: Int, range: IntRange, onChange: (Int) -> Unit) {
    var value by remember { mutableIntStateOf(first) }
    fun change(by: Int) {
        value = (value + by).coerceIn(range)
        onChange(value)
    }
    Row(Modifier.fillMaxWidth().padding(vertical = 3.dp), verticalAlignment = Alignment.CenterVertically) {
        RoundIconButton(R.drawable.ic_remove, "$label, less", { change(-step) }, 44.dp)
        Column(Modifier.weight(1f), horizontalAlignment = Alignment.CenterHorizontally) {
            Text("$value", style = MaterialTheme.typography.title2)
            Text(label, style = MaterialTheme.typography.caption2, color = Sys.Secondary, textAlign = TextAlign.Center)
        }
        RoundIconButton(R.drawable.ic_add, "$label, more", { change(step) }, 44.dp)
    }
}
