package com.abuzar.wristlink.health

import android.Manifest
import android.content.Context
import android.content.pm.PackageManager
import android.os.SystemClock
import android.util.Log
import androidx.core.content.ContextCompat
import androidx.health.services.client.HealthServices
import androidx.health.services.client.PassiveListenerService
import androidx.health.services.client.data.DataPointContainer
import androidx.health.services.client.data.DataType
import androidx.health.services.client.data.IntervalDataPoint
import androidx.health.services.client.data.PassiveListenerConfig
import androidx.health.services.client.data.UserActivityInfo
import androidx.health.services.client.data.UserActivityState
import com.abuzar.wristlink.tile.TodayTileService
import com.abuzar.wristlink.workout.WorkoutStore
import kotlinx.coroutines.guava.await
import java.time.Instant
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

        val records = buildList {
            dataPoints.getData(DataType.STEPS).forEach { add(interval(HealthRecord.TYPE_STEPS, it)) }
            dataPoints.getData(DataType.DISTANCE).forEach { add(interval(HealthRecord.TYPE_DISTANCE, it)) }
            dataPoints.getData(DataType.FLOORS).forEach { add(interval(HealthRecord.TYPE_FLOORS, it)) }
            dataPoints.getData(DataType.HEART_RATE_BPM).forEach { p ->
                val at = p.getTimeInstant(boot).toEpochMilli()
                add(HealthRecord(HealthRecord.TYPE_HEART_RATE, at, at, p.value))
            }
        }
        save(HealthRecord.compact(records))
        saveToday(boot, dataPoints)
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
