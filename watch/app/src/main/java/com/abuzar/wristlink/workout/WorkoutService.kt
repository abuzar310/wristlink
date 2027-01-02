package com.abuzar.wristlink.workout

import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.os.IBinder
import android.os.SystemClock
import android.os.VibrationEffect
import android.os.VibratorManager
import android.util.Log
import androidx.core.app.NotificationCompat
import androidx.health.services.client.ExerciseUpdateCallback
import androidx.health.services.client.HealthServices
import androidx.health.services.client.data.Availability
import androidx.health.services.client.data.BatchingMode
import androidx.health.services.client.data.DataPointContainer
import androidx.health.services.client.data.DataType
import androidx.health.services.client.data.DataTypeAvailability
import androidx.health.services.client.data.ExerciseConfig
import androidx.health.services.client.data.ExerciseLapSummary
import androidx.health.services.client.data.ExerciseState
import androidx.health.services.client.data.ExerciseTrackedStatus
import androidx.health.services.client.data.ExerciseUpdate
import androidx.wear.ongoing.OngoingActivity
import androidx.wear.ongoing.Status
import com.abuzar.wristlink.R
import com.abuzar.wristlink.ble.HeartRateBroadcast
import com.abuzar.wristlink.tile.TodayTileService
import com.abuzar.wristlink.timer.RestTimer
import com.abuzar.wristlink.ui.WorkoutActivity
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.guava.await
import kotlinx.coroutines.launch
import java.time.Instant

/** The workout being recorded. */
data class WorkoutState(
    val phase: Phase = Phase.NONE,
    val kind: WorkoutKind = WorkoutKind.STRENGTH,
    val startMs: Long = 0,
    /** Now, or null while the watch can't read it. */
    val heartRate: Int? = null,
    val averageHeartRate: Int? = null,
    val maxHeartRate: Int? = null,
    val calories: Double? = null,
    val zoneMs: List<Long> = List(5) { 0L },
    val load: Double = 0.0,
    val sets: List<WorkoutSet> = emptyList(),
    /** The last set, if it beat every set of its exercise before it. Shown while its rest runs. */
    val newBest: WorkoutSet? = null,
    /** What the workout follows, if it was started from a plan. */
    val plan: Plan? = null,
    /** Today's load before this workout, from earlier ones and the rest of the day: the target is for the whole day. */
    val loadBefore: Double = 0.0,
    /** From today's recovery, or null while the iPhone app hasn't sent one. */
    val target: Effort.Target? = null,
    val targetReached: Boolean = false,
    /** Time without pauses up to [checkpointMs]; since then the clock runs if the workout does. */
    val activeMs: Long = 0,
    val checkpointMs: Long = 0,
    /** The highest heart rate for the user's age, which the zones are shares of. */
    val limit: Int = 195,
    val problem: String? = null
) {
    enum class Phase { NONE, STARTING, ACTIVE, PAUSED }

    val zone: Int get() = heartRate?.let { Effort.zone(it, limit) } ?: 0

    /** Today's effort so far, with this workout. */
    val dayEffort: Double get() = Effort.score(loadBefore + load)

    fun elapsedMs(now: Long): Long =
        activeMs + if (phase == Phase.ACTIVE && checkpointMs > 0) (now - checkpointMs).coerceAtLeast(0) else 0
}

/**
 * Records a workout with Wear OS's Health Services, which reads the sensors and saves its readings
 * up while the screen is off. It goes on with the screen off or another app open, until it's ended.
 */
class WorkoutService : Service() {

    companion object {
        private const val TAG = "WorkoutService"
        private const val CHANNEL = "workout"
        private const val NOTIFICATION_ID = 5
        private const val ACTION_START = "start"
        private const val ACTION_PAUSE = "pause"
        private const val ACTION_RESUME = "resume"
        private const val ACTION_END = "end"
        private const val EXTRA_KIND = "kind"

        /** Anything shorter was a slip of the finger and isn't kept. */
        private const val MIN_WORKOUT_MS = 20_000L
        private const val END_WAIT_MS = 4_000L

        /** Under this name gym machines are listed as wanting the heart rate as it comes. */
        private const val MACHINES = "machines"

        private val _state = MutableStateFlow(WorkoutState())
        val state: StateFlow<WorkoutState> = _state.asStateFlow()

        /** The workout that just ended, for its summary. */
        val finished = MutableStateFlow<Workout?>(null)

        /**
         * Who wants the heart rate as it comes, such as the iPhone app's live screen. With the screen
         * off Wear OS saves a workout's readings up for minutes. While someone is listed here it is
         * asked to hand them over every few seconds instead, which costs battery.
         */
        private val listeners = MutableStateFlow<Set<String>>(emptySet())

        fun setLive(who: String, on: Boolean) = listeners.update { if (on) it + who else it - who }

        /** The plan that workout followed. Set before [finished] is. */
        @Volatile
        var finishedPlan: Plan? = null
            private set

        fun start(context: Context, kind: WorkoutKind, plan: Plan? = null) {
            if (_state.value.phase != WorkoutState.Phase.NONE) return
            val followed = plan.takeIf { kind.hasSets }
            // Kept aside for the whole workout: the service reads it when it starts, and again if Wear OS stops the app
            WorkoutStore(context).activePlan = followed
            _state.value = WorkoutState(WorkoutState.Phase.STARTING, kind, plan = followed)
            context.startForegroundService(intent(context, ACTION_START).putExtra(EXTRA_KIND, kind.name))
        }

        fun pause(context: Context) = send(context, ACTION_PAUSE)
        fun resume(context: Context) = send(context, ACTION_RESUME)
        fun end(context: Context) = send(context, ACTION_END)

        /** Notes a set and starts the rest timer: the rest picked for its exercise, or the usual one. */
        fun addSet(context: Context, set: WorkoutSet) {
            val s = _state.value
            if (s.phase == WorkoutState.Phase.NONE) return
            val store = WorkoutStore(context)
            // Against the workouts before this one, and the sets of this one so far
            val best = runCatching { Progress.isNewBest(set, store.workouts().flatMap { it.sets }, s.sets) }.getOrDefault(false)
            _state.value = s.copy(sets = s.sets + set, newBest = set.takeIf { best })
            store.noteSet(set)
            store.draft = _state.value.toWorkout()
            RestTimer.start(context, store.restSeconds(set.exercise) ?: RestTimer.lastDurationSeconds(context), remember = false)
            if (best) {
                // Two quick taps, unlike the end of a rest or the day's target
                runCatching {
                    context.getSystemService(VibratorManager::class.java).defaultVibrator
                        .vibrate(VibrationEffect.createWaveform(longArrayOf(0, 70, 90, 70), -1))
                }
            }
        }

        /** Another app, such as Samsung Health, is recording; starting here would end that. */
        suspend fun otherAppIsRecording(context: Context): Boolean = runCatching {
            HealthServices.getClient(context).exerciseClient.getCurrentExerciseInfoAsync().await()
                .exerciseTrackedStatus == ExerciseTrackedStatus.OTHER_APP_IN_PROGRESS
        }.getOrDefault(false)

        private fun intent(context: Context, action: String) =
            Intent(context, WorkoutService::class.java).setAction(action)

        private fun send(context: Context, action: String) {
            if (_state.value.phase != WorkoutState.Phase.NONE) context.startService(intent(context, action))
        }

        private fun WorkoutState.toWorkout() = Workout(
            kind, startMs,
            // Without a checkpoint it was picked up from a draft, and ended some time ago
            if (checkpointMs > 0) System.currentTimeMillis() else startMs + activeMs,
            elapsedMs(System.currentTimeMillis()), calories, averageHeartRate, maxHeartRate,
            zoneMs, load, sets
        )
    }

    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)
    private val client by lazy { HealthServices.getClient(this).exerciseClient }
    private val store by lazy { WorkoutStore(this) }
    private var lastReadingMs = 0L
    private var draftSavedMs = 0L
    private var listening: Job? = null
    private var oftener = false
    private var broadcast: HeartRateBroadcast? = null

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        when (intent?.action) {
            ACTION_START -> {
                val kind = WorkoutKind.valueOf(intent?.getStringExtra(EXTRA_KIND) ?: WorkoutKind.OTHER.name)
                if (goForeground(kind)) scope.launch { begin(kind) }
            }
            ACTION_PAUSE -> tell("pause") { client.pauseExerciseAsync().await() }
            ACTION_RESUME -> tell("resume") { client.resumeExerciseAsync().await() }
            ACTION_END -> scope.launch {
                // Its last readings come first, then the update that it ended
                runCatching { client.endExerciseAsync().await() }
                    .onSuccess { delay(END_WAIT_MS) }
                    .onFailure { Log.w(TAG, "Couldn't end the workout normally", it) }
                finish() // Does nothing if that update came
            }
            null -> scope.launch { pickUp() }
        }
        return START_STICKY
    }

    private fun tell(what: String, block: suspend () -> Unit) {
        scope.launch { runCatching { block() }.onFailure { Log.w(TAG, "Couldn't $what the workout", it) } }
    }

    private suspend fun begin(kind: WorkoutKind) {
        try {
            val capabilities = client.getCapabilitiesAsync().await()
            val type = kind.exercise.takeIf { it in capabilities.supportedExerciseTypes } ?: WorkoutKind.OTHER.exercise
            val wanted = setOf<DataType<*, *>>(
                DataType.HEART_RATE_BPM, DataType.HEART_RATE_BPM_STATS, DataType.CALORIES_TOTAL
            )
            val types = wanted.intersect(capabilities.getExerciseTypeCapabilities(type).supportedDataTypes)
            _state.value = withTarget(
                WorkoutState(
                    WorkoutState.Phase.STARTING, kind, System.currentTimeMillis(), plan = store.activePlan,
                    limit = Effort.maxHeartRate(store.age)
                )
            )
            client.setUpdateCallback(callback)
            client.startExerciseAsync(
                ExerciseConfig(type, types, isAutoPauseAndResumeEnabled = false, isGpsEnabled = false)
            ).await()
            Log.i(TAG, "Recording ${type.name} with ${types.map { it.name }}")
            store.draft = _state.value.toWorkout()
            followListeners()
            offerHeartRate()
        } catch (e: Exception) {
            Log.e(TAG, "Couldn't start the workout", e)
            stop("The watch couldn't start the workout")
        }
    }

    /** Wear OS stopped the app during a workout and has started it again. */
    private suspend fun pickUp() {
        val draft = store.draft
        if (draft == null || !goForeground(draft.kind)) {
            stopSelf()
            return
        }
        _state.value = withTarget(
            WorkoutState(
                WorkoutState.Phase.STARTING, draft.kind, draft.startMs, null, draft.averageHeartRate, draft.maxHeartRate,
                draft.calories, draft.zoneMs, draft.load, draft.sets, plan = store.activePlan, activeMs = draft.durationMs,
                limit = Effort.maxHeartRate(store.age)
            )
        )
        val ours = runCatching { client.getCurrentExerciseInfoAsync().await().exerciseTrackedStatus }.getOrNull() ==
            ExerciseTrackedStatus.OWNED_EXERCISE_IN_PROGRESS
        if (ours) {
            client.setUpdateCallback(callback)
            // The app was stopped in the middle: the pace it had asked for may still hold
            followListeners(unsure = true)
            offerHeartRate()
        } else {
            finish()
        }
    }

    /**
     * From now until the workout ends, the heart rate comes oftener while someone wants it live. A new
     * workout starts at the usual pace. With [unsure] the pace is set once whatever it is thought to be.
     */
    private fun followListeners(unsure: Boolean = false) {
        listening?.cancel()
        oftener = false
        listening = scope.launch {
            var force = unsure
            listeners.collect {
                pace(it.isNotEmpty(), force)
                force = false
            }
        }
    }

    /**
     * For this workout the heart rate is offered to gym machines, if the user turned that on. A
     * machine wants a value every second, so it counts as a listener for as long as the workout runs.
     */
    private fun offerHeartRate() {
        if (broadcast != null || !store.heartRateOut) return
        runCatching {
            val sender = HeartRateBroadcast(this)
            if (!sender.start()) return
            broadcast = sender
            setLive(MACHINES, true)
            scope.launch { state.collect { sender.heartRate = it.heartRate } }
        }.onFailure { Log.w(TAG, "Couldn't offer the heart rate to machines", it) }
    }

    private suspend fun pace(often: Boolean, force: Boolean = false) {
        if ((often == oftener && !force) || _state.value.phase == WorkoutState.Phase.NONE) return
        runCatching {
            val mode = BatchingMode.HEART_RATE_5_SECONDS
            if (often && mode !in client.getCapabilitiesAsync().await().supportedBatchingModeOverrides) {
                Log.i(TAG, "This watch keeps its own pace for the heart rate")
                return
            }
            client.overrideBatchingModesForActiveExerciseAsync(if (often) setOf(mode) else emptySet()).await()
            oftener = often
            Log.i(TAG, if (often) "Heart rate every few seconds, for a listener" else "Heart rate at the usual pace again")
        }.onFailure { Log.w(TAG, "Couldn't change how often the heart rate comes", it) }
    }

    private val callback = object : ExerciseUpdateCallback {
        override fun onRegistered() = Unit

        override fun onRegistrationFailed(throwable: Throwable) {
            Log.e(TAG, "Wear OS sends no workout updates", throwable)
        }

        override fun onExerciseUpdateReceived(update: ExerciseUpdate) {
            if (_state.value.phase == WorkoutState.Phase.NONE) return
            addReadings(update.latestMetrics)
            val now = update.exerciseStateInfo.state
            update.activeDurationCheckpoint?.let {
                _state.value = _state.value.copy(
                    activeMs = it.activeDuration.toMillis(), checkpointMs = it.time.toEpochMilli()
                )
            }
            when {
                now.isEnded -> {
                    Log.i(TAG, "Ended, reason ${update.exerciseStateInfo.endReason}")
                    finish()
                    return
                }
                now.isPaused -> _state.value = _state.value.copy(phase = WorkoutState.Phase.PAUSED, heartRate = null)
                now == ExerciseState.ACTIVE ->
                    _state.value = _state.value.copy(phase = WorkoutState.Phase.ACTIVE)
            }
            val time = SystemClock.elapsedRealtime()
            if (time - draftSavedMs > 30_000) {
                draftSavedMs = time
                store.draft = _state.value.toWorkout()
            }
        }

        override fun onLapSummaryReceived(lapSummary: ExerciseLapSummary) = Unit

        override fun onAvailabilityChanged(dataType: DataType<*, *>, availability: Availability) {
            if (dataType == DataType.HEART_RATE_BPM && availability != DataTypeAvailability.AVAILABLE) {
                _state.value = _state.value.copy(heartRate = null)
            }
        }
    }

    /** Adds what the day asks for. If that was passed before this workout, there is nothing left to tell. */
    private fun withTarget(state: WorkoutState): WorkoutState {
        val before = store.loadToday()
        val target = store.recoveryToday()?.let(Effort::target)
        val reached = target != null && Effort.score(before + state.load) >= target.tellAt
        return state.copy(loadBefore = before, target = target, targetReached = reached)
    }

    private fun addReadings(metrics: DataPointContainer) {
        var s = _state.value
        val boot = Instant.ofEpochMilli(System.currentTimeMillis() - SystemClock.elapsedRealtime())
        val zones = s.zoneMs.toMutableList()
        for (p in metrics.getData(DataType.HEART_RATE_BPM).sortedBy { it.timeDurationFromBoot }) {
            val rate = p.value.toInt()
            if (rate <= 0) continue
            val at = p.getTimeInstant(boot).toEpochMilli()
            val zone = Effort.zone(rate, s.limit)
            if (lastReadingMs > 0 && zone > 0 && s.phase == WorkoutState.Phase.ACTIVE) {
                val lasted = (at - lastReadingMs).coerceIn(0, Effort.MAX_GAP_MS)
                zones[zone - 1] += lasted
                s = s.copy(load = s.load + Effort.load(zone, lasted))
            }
            lastReadingMs = at
            s = s.copy(heartRate = rate, maxHeartRate = maxOf(rate, s.maxHeartRate ?: 0))
        }
        metrics.getData(DataType.HEART_RATE_BPM_STATS)?.let { if (it.average > 0) s = s.copy(averageHeartRate = it.average.toInt()) }
        metrics.getData(DataType.CALORIES_TOTAL)?.let { s = s.copy(calories = it.total) }
        val target = s.target
        if (target != null && !s.targetReached && s.dayEffort >= target.tellAt) {
            s = s.copy(targetReached = true)
            // Three short and a long one, so it isn't taken for the end of a rest
            runCatching {
                getSystemService(VibratorManager::class.java).defaultVibrator
                    .vibrate(VibrationEffect.createWaveform(longArrayOf(0, 150, 100, 150, 100, 150, 100, 500), -1))
            }
        }
        _state.value = s.copy(zoneMs = zones)
    }

    private fun finish() {
        if (_state.value.phase == WorkoutState.Phase.NONE) return
        val workout = _state.value.toWorkout()
        if (workout.durationMs >= MIN_WORKOUT_MS) {
            store.add(workout)
            runCatching { store.queueForPhone(this) }.onFailure { Log.w(TAG, "Not in line for the iPhone yet", it) }
            finishedPlan = _state.value.plan
            finished.value = workout
            TodayTileService.requestUpdate(this)
        }
        if (workout.kind.hasSets) RestTimer.cancel(this)
        stop(null)
    }

    private fun stop(problem: String?) {
        // The workout is over, and the pace its heart rate came at went with it: there is nothing to set back
        listening?.cancel()
        listening = null
        oftener = false
        broadcast?.let {
            runCatching { it.stop() }
            setLive(MACHINES, false)
        }
        broadcast = null
        store.draft = null
        store.activePlan = null
        _state.value = WorkoutState(problem = problem)
        runCatching { client.clearUpdateCallbackAsync(callback) }
        stopForeground(STOP_FOREGROUND_REMOVE)
        stopSelf()
    }

    private fun goForeground(kind: WorkoutKind): Boolean = try {
        startForeground(NOTIFICATION_ID, notification(kind), ServiceInfo.FOREGROUND_SERVICE_TYPE_HEALTH)
        true
    } catch (e: Exception) {
        Log.e(TAG, "Wear OS didn't allow the workout service", e)
        stop("The watch didn't allow the workout")
        false
    }

    /** Also the icon on the watch face that leads back to the workout. */
    private fun notification(kind: WorkoutKind): android.app.Notification {
        getSystemService(NotificationManager::class.java).createNotificationChannel(
            NotificationChannel(CHANNEL, "Workout", NotificationManager.IMPORTANCE_LOW)
        )
        val open = PendingIntent.getActivity(
            this, NOTIFICATION_ID, Intent(this, WorkoutActivity::class.java),
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )
        val builder = NotificationCompat.Builder(this, CHANNEL)
            .setSmallIcon(R.drawable.ic_workout)
            .setContentTitle(kind.title)
            .setContentText("Workout in progress")
            .setContentIntent(open)
            .setOngoing(true)
            .setCategory(NotificationCompat.CATEGORY_WORKOUT)
        OngoingActivity.Builder(this, NOTIFICATION_ID, builder)
            .setStaticIcon(R.drawable.ic_workout)
            .setTouchIntent(open)
            .setStatus(Status.forPart(Status.TextPart(kind.title)))
            .build()
            .apply(this)
        return builder.build()
    }

    override fun onDestroy() {
        scope.cancel()
        super.onDestroy()
    }
}
