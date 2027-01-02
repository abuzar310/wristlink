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

enum class Muscle(val title: String) {
    CHEST("Chest"), BACK("Back"), LEGS("Legs"), SHOULDERS("Shoulders"), ARMS("Arms"), CORE("Core"), OTHER("Other")
}

/**
 * What a set was of. The iPhone app is sent the place in this list (Exercise in its Workout.swift),
 * so new ones go at the end, whatever muscle they are for.
 */
enum class Exercise(val title: String, val muscle: Muscle, val bodyweight: Boolean = false) {
    BENCH_PRESS("Bench press", Muscle.CHEST),
    INCLINE_PRESS("Incline press", Muscle.CHEST),
    CHEST_FLY("Chest fly", Muscle.CHEST),
    PUSH_UP("Push-up", Muscle.CHEST, bodyweight = true),
    DIP("Dip", Muscle.CHEST, bodyweight = true),
    PULL_UP("Pull-up", Muscle.BACK, bodyweight = true),
    LAT_PULLDOWN("Lat pulldown", Muscle.BACK),
    BARBELL_ROW("Barbell row", Muscle.BACK),
    SEATED_ROW("Seated row", Muscle.BACK),
    DEADLIFT("Deadlift", Muscle.BACK),
    SQUAT("Squat", Muscle.LEGS),
    LEG_PRESS("Leg press", Muscle.LEGS),
    LUNGE("Lunge", Muscle.LEGS),
    LEG_EXTENSION("Leg extension", Muscle.LEGS),
    LEG_CURL("Leg curl", Muscle.LEGS),
    ROMANIAN_DEADLIFT("Romanian deadlift", Muscle.LEGS),
    HIP_THRUST("Hip thrust", Muscle.LEGS),
    CALF_RAISE("Calf raise", Muscle.LEGS),
    SHOULDER_PRESS("Shoulder press", Muscle.SHOULDERS),
    LATERAL_RAISE("Lateral raise", Muscle.SHOULDERS),
    FACE_PULL("Face pull", Muscle.SHOULDERS),
    SHRUG("Shrug", Muscle.SHOULDERS),
    BICEPS_CURL("Biceps curl", Muscle.ARMS),
    HAMMER_CURL("Hammer curl", Muscle.ARMS),
    TRICEPS_PUSHDOWN("Triceps pushdown", Muscle.ARMS),
    SKULL_CRUSHER("Skull crusher", Muscle.ARMS),
    CRUNCH("Crunch", Muscle.CORE, bodyweight = true),
    LEG_RAISE("Leg raise", Muscle.CORE, bodyweight = true),
    OTHER("Other exercise", Muscle.OTHER)
}

/** One set of a strength workout. No weight means the body's own, or that it wasn't noted. */
data class WorkoutSet(val reps: Int, val exercise: Exercise? = null, val kg: Double = 0.0) {
    /** "60 kg x 12", or "12" without a weight. */
    val text: String get() = if (kg > 0) "${formatKg(kg)} kg × $reps" else "$reps"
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
    val sets: List<WorkoutSet>
) {
    val effort: Double get() = Effort.score(load)

    /** The sets of each exercise, in the order they were first done. */
    fun setsByExercise(): List<Pair<Exercise?, List<WorkoutSet>>> =
        sets.groupBy { it.exercise }.map { it.key to it.value }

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
        sets.forEachIndexed { i, set ->
            put(HealthRecord.TYPE_WORKOUT_SET.toInt(), set.reps, startMs + i)
            put(HealthRecord.TYPE_WORKOUT_SET_EXERCISE.toInt(), set.exercise?.let { it.ordinal + 1 }, startMs + i)
            put(HealthRecord.TYPE_WORKOUT_SET_KG.toInt(), set.kg, startMs + i)
        }
    }
}

/**
 * How hard the heart worked. A minute counts as much as its zone's number (Edwards' training
 * load), and the total is put on a scale from 0 to 21 that gets harder to climb the higher it is.
 * A workout has its own, and a day's is of all its workouts and the rest of the day together.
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

    /**
     * How much effort suits a day: its workouts and what the heart did outside them ([DayLoad]). With
     * a low recovery there is nothing to reach, only a top to stay under.
     */
    data class Target(val from: Double, val to: Double) {
        val text: String get() = if (from <= 0) "Keep effort under ${to.toInt()}" else "Aim for effort ${from.toInt()} to ${to.toInt()}"

        /** Where the watch says so during a workout. */
        val tellAt: Double get() = if (from <= 0) to else from
    }

    /**
     * A rule of thumb of our own, with the same limits as the recovery's three colours and the same
     * numbers as EffortTarget in the iPhone app for a day that counts whole. They are what used to be
     * asked of the workouts alone (10 to 14, 6 to 10, under 6) with an ordinary day's moving about
     * added, taken as an hour in the lowest zone.
     */
    fun target(recovery: Int): Target = when {
        recovery >= 67 -> Target(13.0, 16.0)
        recovery >= 34 -> Target(10.0, 13.0)
        else -> Target(0.0, 10.0)
    }
}

/** 65000 is "1:05", and an hour more "1:01:05". */
fun formatDuration(ms: Long): String {
    val s = ms / 1000
    return if (s >= 3600) "%d:%02d:%02d".format(s / 3600, s / 60 % 60, s % 60) else "%d:%02d".format(s / 60, s % 60)
}

/** 60.0 is "60" and 62.5 stays "62.5". */
fun formatKg(kg: Double): String = if (kg % 1.0 == 0.0) kg.toInt().toString() else kg.toString()
