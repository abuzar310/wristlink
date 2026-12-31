package com.abuzar.wristlink.ui.screens

import android.text.format.DateUtils
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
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
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.wear.compose.material.MaterialTheme
import androidx.wear.compose.material.Text
import com.abuzar.wristlink.R
import com.abuzar.wristlink.ui.components.CapsuleButton
import com.abuzar.wristlink.ui.components.Footnote
import com.abuzar.wristlink.ui.components.ListRow
import com.abuzar.wristlink.ui.components.ProgressRing
import com.abuzar.wristlink.ui.components.RoundIconButton
import com.abuzar.wristlink.ui.components.ScreenTitle
import com.abuzar.wristlink.ui.components.SectionLabel
import com.abuzar.wristlink.ui.components.ValueRow
import com.abuzar.wristlink.ui.components.WatchList
import com.abuzar.wristlink.ui.theme.Sys
import com.abuzar.wristlink.workout.Effort
import com.abuzar.wristlink.workout.Workout
import com.abuzar.wristlink.workout.WorkoutKind
import com.abuzar.wristlink.workout.WorkoutState
import com.abuzar.wristlink.workout.WorkoutStore
import com.abuzar.wristlink.workout.formatDuration

private val ZONE_COLORS = listOf(Sys.Teal, Sys.Green, Sys.Yellow, Sys.Orange, Sys.Red)

data class Today(
    val steps: Int?, val stepsGoal: Int, val calories: Int?, val caloriesGoal: Int, val effort: Double,
    /** From the iPhone, in percent. */
    val recovery: Int? = null
)

/** Today's goals on top, and what can be started below. */
@Composable
fun WorkoutMenu(
    today: Today,
    problem: String? = null,
    onStart: (WorkoutKind) -> Unit = {},
    onHistory: () -> Unit = {},
    onGoals: () -> Unit = {}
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
            item { ListRow("Recovery $it%", advice, icon = R.drawable.ic_notif_health, tint = color) }
        }
        for (kind in WorkoutKind.entries) {
            item { ListRow(kind.title, icon = R.drawable.ic_workout, tint = Sys.Green, onClick = { onStart(kind) }) }
        }
        item { ListRow("History", icon = R.drawable.ic_timer, tint = Sys.Orange, onClick = onHistory) }
        item { ListRow("Age and goals", icon = R.drawable.ic_settings, tint = Sys.Gray, onClick = onGoals) }
        item { Footnote("Steps and calories need Health sync. Calories include what your body burns at rest. Recovery comes from the iPhone app.") }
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
            Text(
                when {
                    paused -> "Paused"
                    state.phase == WorkoutState.Phase.STARTING -> "Starting…"
                    state.zone > 0 -> "Zone ${state.zone} · ${Effort.ZONE_NAMES[state.zone - 1]}"
                    else -> "BPM"
                },
                style = MaterialTheme.typography.caption1,
                color = Sys.Secondary
            )
            Text(
                "${state.calories?.toInt() ?: "--"} kcal · Effort %.1f".format(Effort.score(state.load)),
                style = MaterialTheme.typography.caption1,
                modifier = Modifier.padding(top = 2.dp)
            )
            if (restMs > 0) {
                Text(
                    "Rest ${formatDuration(restMs + 999)} · Skip",
                    style = MaterialTheme.typography.caption1.copy(fontFeatureSettings = "tnum"),
                    color = Sys.Orange,
                    modifier = Modifier.clip(CircleShape).clickable(onClick = onSkipRest).padding(horizontal = 10.dp, vertical = 2.dp)
                )
            } else if (state.kind.hasSets) {
                Text(
                    when (state.reps.size) {
                        0 -> "No sets yet"
                        1 -> "1 set · ${state.reps.sum()} reps"
                        else -> "${state.reps.size} sets · ${state.reps.sum()} reps"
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

/** How many reps the set had. Saving it starts the rest. */
@Composable
fun SetScreen(number: Int, firstReps: Int, restSeconds: Int, onSave: (Int) -> Unit = {}, onCancel: () -> Unit = {}) {
    var reps by remember { mutableIntStateOf(firstReps) }
    Column(
        Modifier.fillMaxSize().background(Color.Black).padding(horizontal = 22.dp),
        horizontalAlignment = Alignment.CenterHorizontally,
        verticalArrangement = Arrangement.spacedBy(6.dp, Alignment.CenterVertically)
    ) {
        Text("Set $number", style = MaterialTheme.typography.title3, color = Sys.Secondary)
        Row(verticalAlignment = Alignment.CenterVertically) {
            RoundIconButton(R.drawable.ic_remove, "One rep less", { if (reps > 1) reps-- }, 48.dp)
            Column(Modifier.weight(1f), horizontalAlignment = Alignment.CenterHorizontally) {
                Text("$reps", style = MaterialTheme.typography.display2)
                Text("reps", style = MaterialTheme.typography.caption2, color = Sys.Secondary)
            }
            RoundIconButton(R.drawable.ic_add, "One rep more", { if (reps < 100) reps++ }, 48.dp)
        }
        CapsuleButton("Save, rest ${formatDuration(restSeconds * 1000L)}", { onSave(reps) }, color = Sys.Green)
        Text(
            "Cancel",
            style = MaterialTheme.typography.button,
            color = Sys.Secondary,
            modifier = Modifier.clip(CircleShape).clickable(onClick = onCancel).padding(horizontal = 18.dp, vertical = 6.dp)
        )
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

@Composable
fun WorkoutSummary(workout: Workout, onDone: () -> Unit = {}) {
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
        item { ValueRow("Time", formatDuration(workout.durationMs)) }
        workout.calories?.let { item { ValueRow("Calories", "${it.toInt()} kcal") } }
        workout.averageHeartRate?.let { item { ValueRow("Average heart rate", "$it") } }
        workout.maxHeartRate?.let { item { ValueRow("Highest", "$it") } }
        if (workout.reps.isNotEmpty()) {
            item { ValueRow("Sets", "${workout.reps.size}") }
            item { ValueRow("Reps", workout.reps.joinToString(", ")) }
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
                        if (w.reps.isEmpty()) null else "${w.reps.size} sets",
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
