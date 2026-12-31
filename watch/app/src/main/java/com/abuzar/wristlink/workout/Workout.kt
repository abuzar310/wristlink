package com.abuzar.wristlink.workout

import androidx.health.services.client.data.ExerciseType
import com.abuzar.wristlink.health.HealthRecord
import kotlin.math.exp

/**
 * What can be recorded. Wear OS counts calories differently for each. The iPhone app is sent the
 * place in this list, so new ones go at the end.
 */
enum class WorkoutKind(val title: String, val exercise: ExerciseType, val hasSets: Boolean = false) {
    STRENGTH("Strength", ExerciseType.STRENGTH_TRAINING, hasSets = true),
    TREADMILL("Treadmill", ExerciseType.RUNNING_TREADMILL),
    WALK("Walk", ExerciseType.WALKING),
    BIKE("Indoor bike", ExerciseType.BIKING_STATIONARY),
    HIIT("HIIT", ExerciseType.HIGH_INTENSITY_INTERVAL_TRAINING),
    OTHER("Other", ExerciseType.WORKOUT)
}

/** A finished workout. */
data class Workout(
    val kind: WorkoutKind,
    val startMs: Long,
    val endMs: Long,
    /** Without the pauses. */
    val durationMs: Long,
    val calories: Double?,
    val averageHeartRate: Int?,
    val maxHeartRate: Int?,
    /** Time in heart rate zones 1 to 5. */
    val zoneMs: List<Long>,
    val load: Double,
    /** The reps of each set. */
    val reps: List<Int>
) {
    val effort: Double get() = Effort.score(load)

    /** For the iPhone app; see [HealthRecord]. */
    fun records(): List<HealthRecord> = buildList {
        fun put(type: Int, value: Number?, start: Long = startMs) {
            val v = value?.toDouble() ?: return
            if (v > 0 && v.isFinite()) add(HealthRecord(type.toByte(), start, maxOf(endMs, start), v))
        }
        put(HealthRecord.TYPE_WORKOUT.toInt(), kind.ordinal + 1)
        put(HealthRecord.TYPE_WORKOUT_SECONDS.toInt(), durationMs / 1000)
        put(HealthRecord.TYPE_WORKOUT_CALORIES.toInt(), calories)
        put(HealthRecord.TYPE_WORKOUT_AVERAGE_HEART_RATE.toInt(), averageHeartRate)
        put(HealthRecord.TYPE_WORKOUT_MAX_HEART_RATE.toInt(), maxHeartRate)
        put(HealthRecord.TYPE_WORKOUT_LOAD.toInt(), load)
        zoneMs.forEachIndexed { i, ms -> put(HealthRecord.TYPE_WORKOUT_ZONE_1 + i, ms / 1000) }
        reps.forEachIndexed { i, n -> put(HealthRecord.TYPE_WORKOUT_SET.toInt(), n, startMs + i) }
    }
}

/**
 * How hard the heart worked. A minute counts as much as its zone's number (Edwards' training
 * load), and the total is put on a scale from 0 to 21 that gets harder to climb the higher it is.
 * An estimate of our own: not WHOOP's formula, and its numbers won't match.
 */
object Effort {
    const val MAX = 21.0
    private const val HALFWAY = 220.0

    /** Between two readings further apart than this, nothing is assumed. */
    const val MAX_GAP_MS = 10_000L

    val ZONE_NAMES = listOf("Warm up", "Fat burn", "Cardio", "Hard", "Peak")

    fun maxHeartRate(age: Int): Int = 220 - age

    /** 1 to 5, or 0 below half of the highest heart rate. */
    fun zone(heartRate: Int, maxHeartRate: Int): Int {
        val percent = heartRate * 100 / maxHeartRate
        return if (percent < 50) 0 else ((percent - 50) / 10 + 1).coerceAtMost(5)
    }

    fun load(zone: Int, durationMs: Long): Double = zone * durationMs / 60_000.0

    fun score(load: Double): Double = MAX * (1 - exp(-load / HALFWAY))
}

/** 65000 is "1:05", and an hour more "1:01:05". */
fun formatDuration(ms: Long): String {
    val s = ms / 1000
    return if (s >= 3600) "%d:%02d:%02d".format(s / 3600, s / 60 % 60, s % 60) else "%d:%02d".format(s / 60, s % 60)
}
