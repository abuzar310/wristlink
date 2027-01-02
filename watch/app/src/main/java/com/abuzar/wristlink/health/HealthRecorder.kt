package com.abuzar.wristlink.health

import android.Manifest
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.os.SystemClock
import android.util.Log
import androidx.core.app.NotificationCompat
import androidx.core.content.ContextCompat
import androidx.health.services.client.HealthServices
import androidx.health.services.client.PassiveListenerService
import androidx.health.services.client.data.DataPointContainer
import androidx.health.services.client.data.DataType
import androidx.health.services.client.data.IntervalDataPoint
import androidx.health.services.client.data.PassiveListenerConfig
import androidx.health.services.client.data.UserActivityInfo
import androidx.health.services.client.data.UserActivityState
import com.abuzar.wristlink.R
import com.abuzar.wristlink.tile.TodayTileService
import com.abuzar.wristlink.ui.WorkoutActivity
import com.abuzar.wristlink.workout.DayLoad
import com.abuzar.wristlink.workout.Effort
import com.abuzar.wristlink.workout.WorkoutStore
import kotlinx.coroutines.guava.await
import java.time.Instant
import java.time.LocalDate
import java.time.ZoneId

/**
 * Asks Wear OS to pass on the readings it takes anyway (heart rate, steps, distance, floors,
 * asleep or awake), so this costs almost no extra battery. Adapted from Tandem (MIT).
 *
 * Calories go to the iPhone app as the day's total only, and it keeps them out of Apple Health:
 * Wear OS counts the body's resting burn in, which would inflate the Move ring there.
 */
object HealthRecorder {

    private const val TAG = "HealthRecorder"

    /** Asked for together. The background one has to be asked for on its own, afterwards. */
    val PERMISSIONS = arrayOf(
        Manifest.permission.BODY_SENSORS,
        Manifest.permission.ACTIVITY_RECOGNITION
    )
    const val BACKGROUND_PERMISSION = Manifest.permission.BODY_SENSORS_BACKGROUND

    fun has(context: Context, permission: String): Boolean =
        ContextCompat.checkSelfPermission(context, permission) == PackageManager.PERMISSION_GRANTED

    fun hasAnyPermission(context: Context): Boolean = PERMISSIONS.any { has(context, it) }

    /** Start (or restart, e.g. after a reboot or a newly granted permission). Returns what is recorded. */
    suspend fun start(context: Context): Set<String> {
        val client = HealthServices.getClient(context).passiveMonitoringClient
        val capabilities = client.getCapabilitiesAsync().await()

        val wanted = buildSet<DataType<*, *>> {
            if (has(context, Manifest.permission.BODY_SENSORS)) add(DataType.HEART_RATE_BPM)
            if (has(context, Manifest.permission.ACTIVITY_RECOGNITION)) {
                add(DataType.STEPS)
                add(DataType.DISTANCE)
                add(DataType.FLOORS)
                // Today's totals, for the goals on the watch
                add(DataType.STEPS_DAILY)
                add(DataType.CALORIES_DAILY)
            }
        }
        val types = wanted.intersect(capabilities.supportedDataTypesPassiveMonitoring)
        val sleep = has(context, Manifest.permission.ACTIVITY_RECOGNITION) &&
            UserActivityState.USER_ACTIVITY_ASLEEP in capabilities.supportedUserActivityStates
        if (types.isEmpty() && !sleep) return emptySet()

        client.setPassiveListenerServiceAsync(
            HealthListenerService::class.java,
            PassiveListenerConfig.builder()
                .setDataTypes(types)
                .setShouldUserActivityInfoBeRequested(sleep)
                .build()
        ).await()
        val names = types.map { it.name }.toSet() + (if (sleep) setOf("Sleep") else emptySet())
        Log.i(TAG, "Recording $names")
        return names
    }

    suspend fun stop(context: Context) {
        HealthServices.getClient(context).passiveMonitoringClient.clearPassiveListenerServiceAsync().await()
    }
}

/** Woken by Wear OS with new readings, also while WristLink isn't open. */
class HealthListenerService : PassiveListenerService() {

    companion object {
        private const val TAG = "HealthListener"
        private const val PREFS = "wristlink_sleep"
        private const val KEY_ASLEEP_SINCE = "asleep_since"
        private const val MIN_SLEEP_MS = 10 * 60_000L
        private const val KEY_CALORIES_QUEUED = "calories_queued_at"

        /**
         * The day's calories go in line for the iPhone this often at most. They change with every
         * reading, and each one in line is something the iPhone comes to fetch, which costs battery
         * on both. So a day's last total can be a quarter of an hour short of midnight.
         */
        private const val CALORIES_EVERY_MS = 15 * 60_000L

        /** Wear OS may hand over two batches at once. */
        private val EFFORT_LOCK = Any()
        private val ALERT_LOCK = Any()

        private const val ALERT_CHANNEL = "heart_alert"
        private const val ALERT_TAG = "heart"
    }

    override fun onNewDataPointsReceived(dataPoints: DataPointContainer) {
        // Readings carry the time since the watch started
        val boot = Instant.ofEpochMilli(System.currentTimeMillis() - SystemClock.elapsedRealtime())

        fun interval(type: Byte, p: IntervalDataPoint<out Number>) = HealthRecord(
            type,
            p.getStartInstant(boot).toEpochMilli(),
            p.getEndInstant(boot).toEpochMilli(),
            p.value.toDouble()
        )

        val heartRates = dataPoints.getData(DataType.HEART_RATE_BPM).map { DayLoad.Reading(it.getTimeInstant(boot).toEpochMilli(), it.value) }
        val records = buildList {
            dataPoints.getData(DataType.STEPS).forEach { add(interval(HealthRecord.TYPE_STEPS, it)) }
            dataPoints.getData(DataType.DISTANCE).forEach { add(interval(HealthRecord.TYPE_DISTANCE, it)) }
            dataPoints.getData(DataType.FLOORS).forEach { add(interval(HealthRecord.TYPE_FLOORS, it)) }
            heartRates.forEach { add(HealthRecord(HealthRecord.TYPE_HEART_RATE, it.atMs, it.atMs, it.rate)) }
        }
        save(HealthRecord.compact(records))
        saveToday(boot, dataPoints)
        runCatching { countEffort(heartRates) }.onFailure { Log.e(TAG, "Couldn't count the day's effort", it) }
        runCatching {
            val walked = dataPoints.getData(DataType.STEPS).map {
                HeartAlert.Steps(it.getStartInstant(boot).toEpochMilli(), it.getEndInstant(boot).toEpochMilli(), it.value.toInt())
            }
            watchHeart(heartRates, walked)
        }.onFailure { Log.e(TAG, "Couldn't check the heart rate limits", it) }
    }

    /**
     * Tells of a heart rate that stays past a limit outside workouts ([HeartAlert]). Nothing happens
     * until the user picks a limit under Workout, Heart alerts.
     */
    private fun watchHeart(heartRates: List<DayLoad.Reading>, walked: List<HeartAlert.Steps>) {
        if (heartRates.isEmpty() && walked.isEmpty()) return
        val store = WorkoutStore(this)
        val limits = HeartAlert.Limits(store.heartHigh, store.heartLow)
        if (!limits.any) return
        synchronized(ALERT_LOCK) {
            val before = store.heartAlert
            val since = (heartRates.minOfOrNull { it.atMs } ?: System.currentTimeMillis()) - HeartAlert.MAX_GAP_MS
            val (after, notices) = before.add(heartRates, walked, limits) { store.busy(since) }
            if (after != before) store.heartAlert = after
            for (notice in notices) tell(notice)
        }
    }

    private fun tell(notice: HeartAlert.Notice) {
        // The heart rate itself stays out of the log
        Log.i(TAG, "Heart rate ${if (notice.high) "above" else "below"} its limit for ${notice.minutes} min")
        val manager = getSystemService(NotificationManager::class.java)
        manager.createNotificationChannel(
            NotificationChannel(ALERT_CHANNEL, "Heart alerts", NotificationManager.IMPORTANCE_HIGH).apply {
                description = "A heart rate that stays above or below the limits you set"
                enableVibration(true)
                vibrationPattern = longArrayOf(0, 300, 200, 300, 200, 300)
            }
        )
        val text = if (notice.high) {
            "Above ${notice.limit} for ${notice.minutes} minutes while you weren't moving much. About ${notice.average} on average."
        } else {
            "Below ${notice.limit} for ${notice.minutes} minutes. About ${notice.average} on average."
        }
        val open = PendingIntent.getActivity(
            this, if (notice.high) 1 else 2, Intent(this, WorkoutActivity::class.java),
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )
        manager.notify(
            ALERT_TAG, if (notice.high) 1 else 2,
            NotificationCompat.Builder(this, ALERT_CHANNEL)
                .setSmallIcon(R.drawable.ic_notif_health)
                .setContentTitle(if (notice.high) "High heart rate" else "Low heart rate")
                .setContentText(text)
                .setStyle(NotificationCompat.BigTextStyle().bigText(text))
                .setWhen(notice.untilMs)
                .setContentIntent(open)
                .setAutoCancel(true)
                .build()
        )
    }

    /**
     * What the heart does outside workouts counts towards the day's effort ([DayLoad]). The sum goes
     * in line for the iPhone like the day's calories: today's as often as those at most, an earlier
     * day's whenever late readings change it, which is rare.
     */
    private fun countEffort(heartRates: List<DayLoad.Reading>) {
        if (heartRates.isEmpty()) return
        val store = WorkoutStore(this)
        val zone = ZoneId.systemDefault()
        val now = System.currentTimeMillis()
        val today = Instant.ofEpochMilli(now).atZone(zone).toLocalDate().toEpochDay()
        synchronized(EFFORT_LOCK) {
            val before = store.dayLoad
            // The minute still open from the batch before may be the first to be counted
            val since = minOf(heartRates.minOf { it.atMs }, before.minute * DayLoad.MINUTE_MS) - DayLoad.MINUTE_MS
            val after = before.add(heartRates, Effort.maxHeartRate(store.age), zone) { store.busy(since) }
            if (after == before) return
            store.dayLoad = after

            val sent = store.dayLoadSent()
            val due = now - store.dayLoadSentAt() !in 0L until CALORIES_EVERY_MS
            val going = after.loads.filter { (day, load) -> sent[day] != load && (day != today || due) }
            if (going.isNotEmpty()) {
                for ((day, load) in going) {
                    val start = LocalDate.ofEpochDay(day).atStartOfDay(zone).toInstant().toEpochMilli()
                    HealthDb.get(this).setDayTotal(HealthRecord.TYPE_DAY_LOAD, start, maxOf(now, start), load)
                }
                store.noteDayLoadSent((sent + going).filterKeys { it in after.loads }, now)
                Log.i(TAG, "Effort outside workouts in line for the iPhone, for ${going.size} day(s)")
            }
            if (after.of(today) != before.of(today)) TodayTileService.requestUpdate(this)
        }
    }

    private fun saveToday(boot: Instant, dataPoints: DataPointContainer) {
        val steps = dataPoints.getData(DataType.STEPS_DAILY).maxByOrNull { it.endDurationFromBoot }
        val calories = dataPoints.getData(DataType.CALORIES_DAILY).maxByOrNull { it.endDurationFromBoot }
        val end = (steps ?: calories)?.getEndInstant(boot) ?: return
        val zone = ZoneId.systemDefault()
        // A total that ends on the stroke of midnight is the day before's
        fun dayOf(at: Instant) = at.minusMillis(1).atZone(zone).toLocalDate()
        WorkoutStore(this).setToday(dayOf(end), steps?.value, calories?.value)
        if (calories != null) {
            val at = calories.getEndInstant(boot)
            val prefs = getSharedPreferences(PREFS, MODE_PRIVATE)
            if (at.toEpochMilli() - prefs.getLong(KEY_CALORIES_QUEUED, 0L) !in 0L until CALORIES_EVERY_MS) {
                val start = dayOf(at).atStartOfDay(zone).toInstant()
                runCatching {
                    HealthDb.get(this).setDayTotal(HealthRecord.TYPE_DAY_CALORIES, start.toEpochMilli(), at.toEpochMilli(), calories.value)
                    prefs.edit().putLong(KEY_CALORIES_QUEUED, at.toEpochMilli()).apply()
                }.onFailure { Log.e(TAG, "Couldn't save the day's calories", it) }
            }
        }
        TodayTileService.requestUpdate(this)
    }

    override fun onUserActivityInfoReceived(info: UserActivityInfo) {
        val prefs = getSharedPreferences(PREFS, MODE_PRIVATE)
        val changedAt = info.stateChangeTime.toEpochMilli()
        val asleepSince = prefs.getLong(KEY_ASLEEP_SINCE, 0L)
        if (info.userActivityState == UserActivityState.USER_ACTIVITY_ASLEEP) {
            if (asleepSince == 0L) prefs.edit().putLong(KEY_ASLEEP_SINCE, changedAt).apply()
        } else if (asleepSince != 0L) {
            prefs.edit().remove(KEY_ASLEEP_SINCE).apply()
            if (changedAt - asleepSince >= MIN_SLEEP_MS) {
                save(listOf(HealthRecord(HealthRecord.TYPE_SLEEP, asleepSince, changedAt, 1.0)))
            }
        }
    }

    override fun onPermissionLost() {
        Log.w(TAG, "Health permission was taken away")
    }

    /** Called on a background thread by Wear OS, so writing here is fine. */
    private fun save(records: List<HealthRecord>) {
        if (records.isEmpty()) return
        runCatching { HealthDb.get(this).add(records) }
            .onFailure { Log.e(TAG, "Couldn't save readings", it) }
    }
}
