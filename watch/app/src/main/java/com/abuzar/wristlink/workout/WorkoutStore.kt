package com.abuzar.wristlink.workout

import android.content.Context
import android.util.Base64
import com.abuzar.wristlink.health.HealthDb
import com.abuzar.wristlink.health.HeartAlert
import com.abuzar.wristlink.settings.SettingsManager
import org.json.JSONArray
import org.json.JSONObject
import java.time.Instant
import java.time.LocalDate
import java.time.ZoneId

/** Finished workouts, the one in progress, today's totals, the goals and the plans. All stays on the watch. */
class WorkoutStore(context: Context) {

    private val prefs = context.applicationContext.getSharedPreferences("wristlink_workouts", Context.MODE_PRIVATE)

    var age: Int by IntPref("age", 25)
    var stepsGoal: Int by IntPref("steps_goal", 8000)
    var caloriesGoal: Int by IntPref("calories_goal", 2200)
    var lastReps: Int by IntPref("last_reps", 10)

    /** The heart rate to tell of when it stays above or below it at rest, in beats a minute. 0 is off. */
    var heartHigh: Int by IntPref("heart_high", 0)
    var heartLow: Int by IntPref("heart_low", 0)

    /**
     * Offer the heart rate to gym machines during a workout (HeartRateBroadcast). Off until the user
     * turns it on: anyone near can read it while it is offered.
     */
    var heartRateOut: Boolean
        get() = prefs.getBoolean(KEY_HEART_RATE_OUT, false)
        set(value) = prefs.edit().putBoolean(KEY_HEART_RATE_OUT, value).apply()

    /** Where the watch for those limits stands. */
    var heartAlert: HeartAlert
        get() = HeartAlert.decode(prefs.getString(KEY_HEART_ALERT, null))
        set(value) = prefs.edit().putString(KEY_HEART_ALERT, value.encode()).apply()

    /** The rest after a set of an exercise, if one was picked for it. */
    fun restSeconds(exercise: Exercise?): Int? =
        exercise?.let { prefs.getInt(KEY_REST + it.name, 0) }?.takeIf { it > 0 }

    fun setRestSeconds(exercise: Exercise, seconds: Int) = prefs.edit().putInt(KEY_REST + exercise.name, seconds).apply()

    /** The exercises of the latest sets, newest first, so the next set starts where the last one was. */
    fun recentExercises(): List<Exercise> =
        prefs.getString(KEY_RECENT, "").orEmpty().split(',').mapNotNull { name -> Exercise.entries.find { it.name == name } }

    /** The weight last used for an exercise. */
    fun lastKg(exercise: Exercise?): Double =
        if (exercise == null) 0.0
        else prefs.getFloat(KEY_KG + exercise.name, if (exercise.bodyweight) 0f else DEFAULT_KG).toDouble()

    /** What the next set starts from. */
    fun noteSet(set: WorkoutSet) {
        val edit = prefs.edit().putInt("last_reps", set.reps)
        set.exercise?.let { exercise ->
            val recent = (listOf(exercise) + recentExercises().filter { it != exercise }).take(RECENT)
            edit.putString(KEY_RECENT, recent.joinToString(",") { it.name }).putFloat(KEY_KG + exercise.name, set.kg.toFloat())
        }
        edit.apply()
    }

    /** The plans made in the iPhone app, in its order. */
    fun plans(): List<Plan> = plansBytes()?.let(PlanCodec::decode).orEmpty()

    /** What the iPhone app is told the watch holds: the checksum of the plans as it sent them, 0 for none. */
    fun plansCrc(): Long = plansBytes()?.let(PlanCodec::crc) ?: 0

    /** Takes the iPhone app's plans in place of the ones here. False for bytes that aren't plans, which changes nothing. */
    fun setPlans(bytes: ByteArray): Boolean {
        val plans = PlanCodec.decode(bytes) ?: return false
        prefs.edit().apply {
            if (plans.isEmpty()) remove(KEY_PLANS) else putString(KEY_PLANS, Base64.encodeToString(bytes, Base64.NO_WRAP))
        }.apply()
        return true
    }

    private fun plansBytes(): ByteArray? =
        prefs.getString(KEY_PLANS, null)?.let { runCatching { Base64.decode(it, Base64.NO_WRAP) }.getOrNull() }

    /**
     * The plan the workout in progress follows, as it was when the workout started: the iPhone app may
     * send other plans meanwhile, and Wear OS may stop this app in the middle.
     */
    var activePlan: Plan?
        get() = prefs.getString(KEY_ACTIVE_PLAN, null)?.let {
            runCatching { PlanCodec.decode(Base64.decode(it, Base64.NO_WRAP))?.firstOrNull() }.getOrNull()
        }
        set(value) = prefs.edit().apply {
            if (value == null) remove(KEY_ACTIVE_PLAN)
            else putString(KEY_ACTIVE_PLAN, Base64.encodeToString(PlanCodec.encode(listOf(value)), Base64.NO_WRAP))
        }.apply()

    /** Newest first. */
    fun workouts(): List<Workout> {
        val saved = JSONArray(prefs.getString(KEY_WORKOUTS, "[]"))
        return (0 until saved.length()).mapNotNull { i -> runCatching { decode(saved.getJSONObject(i)) }.getOrNull() }
    }

    /**
     * Today's load so far, which is what the day's effort comes from: the workouts that started today,
     * and what the heart did outside workouts.
     */
    fun loadToday(): Double {
        val zone = ZoneId.systemDefault()
        val today = LocalDate.now(zone)
        return workouts().filter { Instant.ofEpochMilli(it.startMs).atZone(zone).toLocalDate() == today }.sumOf { it.load } +
            dayLoad.of(today.toEpochDay())
    }

    /** What the heart did outside workouts, as far as it's counted. */
    var dayLoad: DayLoad
        get() = DayLoad.decode(prefs.getString(KEY_DAY_LOAD, null))
        set(value) = prefs.edit().putString(KEY_DAY_LOAD, value.encode()).apply()

    /** The sums of [dayLoad] that are in line for the iPhone or went there, by day, and when the last was put in line. */
    fun dayLoadSent(): Map<Long, Double> = DayLoad.decodeLoads(prefs.getString(KEY_DAY_LOAD_SENT, null))

    fun dayLoadSentAt(): Long = prefs.getLong(KEY_DAY_LOAD_SENT_AT, 0)

    fun noteDayLoadSent(loads: Map<Long, Double>, atMs: Long) =
        prefs.edit().putString(KEY_DAY_LOAD_SENT, DayLoad.encodeLoads(loads)).putLong(KEY_DAY_LOAD_SENT_AT, atMs).apply()

    /**
     * The stretches that workouts cover, since [sinceMs]. One in progress has no end yet. Their minutes
     * count in the workout, not in [dayLoad].
     */
    fun busy(sinceMs: Long): List<LongRange> =
        workouts().filter { it.endMs >= sinceMs }.map { it.startMs..it.endMs } +
            // A draft left over from long ago must not swallow every day after it
            listOfNotNull(draft?.takeIf { System.currentTimeMillis() - it.startMs < STALE_DRAFT_MS }?.let { it.startMs..Long.MAX_VALUE })

    fun add(workout: Workout) = save(KEY_WORKOUTS, (listOf(workout) + workouts()).take(KEEP))

    /** Puts the workouts that haven't been yet in line for the iPhone, if the user sends it readings. */
    fun queueForPhone(context: Context) {
        if (!SettingsManager(context).healthSync.value) return
        synchronized(LOCK) { queue(HealthDb.get(context)) }
    }

    private fun queue(db: HealthDb) {
        val last = prefs.getLong(KEY_QUEUED, 0)
        val new = workouts().filter { it.startMs > last }.sortedBy { it.startMs }
        if (new.isEmpty()) return
        // A workout queued twice is no problem: the iPhone keeps one of each
        db.add(new.flatMap { it.records() })
        prefs.edit().putLong(KEY_QUEUED, new.last().startMs).apply()
    }

    /** The iPhone works the recovery out, since it has the history. */
    fun setRecovery(day: Long, percent: Int) = prefs.edit().putLong(KEY_RECOVERY_DAY, day).putInt(KEY_RECOVERY, percent).apply()

    fun recoveryToday(): Int? =
        if (prefs.getLong(KEY_RECOVERY_DAY, 0) == LocalDate.now().toEpochDay()) prefs.getInt(KEY_RECOVERY, 0) else null

    /** The workout in progress, in case Wear OS stops the app during it. */
    var draft: Workout?
        get() = prefs.getString(KEY_DRAFT, null)?.let { runCatching { decode(JSONObject(it)) }.getOrNull() }
        set(value) = prefs.edit().putString(KEY_DRAFT, value?.let { encode(it).toString() }).apply()

    /** Wear OS sends the day's totals so far; null leaves a value as it is. */
    fun setToday(day: LocalDate, steps: Long?, calories: Double?) {
        val same = prefs.getLong(KEY_DAY, 0) == day.toEpochDay()
        prefs.edit().apply {
            if (!same) remove(KEY_STEPS).remove(KEY_CALORIES).putLong(KEY_DAY, day.toEpochDay())
            if (steps != null) putInt(KEY_STEPS, steps.toInt())
            if (calories != null) putInt(KEY_CALORIES, calories.toInt())
        }.apply()
    }

    fun stepsToday(): Int? = today(KEY_STEPS)
    fun caloriesToday(): Int? = today(KEY_CALORIES)

    private fun today(key: String): Int? =
        if (prefs.getLong(KEY_DAY, 0) == LocalDate.now().toEpochDay() && prefs.contains(key)) prefs.getInt(key, 0) else null

    private fun save(key: String, workouts: List<Workout>) =
        prefs.edit().putString(key, JSONArray(workouts.map(::encode)).toString()).apply()

    private fun encode(w: Workout) = JSONObject()
        .put("kind", w.kind.name).put("start", w.startMs).put("end", w.endMs).put("duration", w.durationMs)
        .putOpt("calories", w.calories).putOpt("average", w.averageHeartRate).putOpt("max", w.maxHeartRate)
        .put("zones", JSONArray(w.zoneMs)).put("load", w.load)
        // "reps" is what versions before 1.0.18 read, and all they wrote
        .put("reps", JSONArray(w.sets.map { it.reps }))
        .put("sets", JSONArray(w.sets.map { JSONObject().put("reps", it.reps).putOpt("exercise", it.exercise?.name).put("kg", it.kg) }))

    private fun decodeSets(o: JSONObject): List<WorkoutSet> {
        val sets = o.optJSONArray("sets")
        if (sets == null) {
            val reps = o.getJSONArray("reps")
            return List(reps.length()) { WorkoutSet(reps.getInt(it)) }
        }
        return List(sets.length()) {
            val set = sets.getJSONObject(it)
            val name = set.optString("exercise")
            WorkoutSet(set.getInt("reps"), Exercise.entries.find { e -> e.name == name }, set.optDouble("kg", 0.0))
        }
    }

    private fun decode(o: JSONObject): Workout {
        val zones = o.getJSONArray("zones")
        return Workout(
            kind = WorkoutKind.valueOf(o.getString("kind")),
            startMs = o.getLong("start"),
            endMs = if (o.has("end")) o.getLong("end") else o.getLong("start") + o.getLong("duration"),
            durationMs = o.getLong("duration"),
            calories = if (o.has("calories")) o.getDouble("calories") else null,
            averageHeartRate = if (o.has("average")) o.getInt("average") else null,
            maxHeartRate = if (o.has("max")) o.getInt("max") else null,
            zoneMs = List(5) { zones.getLong(it) },
            load = o.getDouble("load"),
            sets = decodeSets(o)
        )
    }

    private inner class IntPref(private val key: String, private val default: Int) {
        operator fun getValue(owner: Any?, property: kotlin.reflect.KProperty<*>): Int = prefs.getInt(key, default)
        operator fun setValue(owner: Any?, property: kotlin.reflect.KProperty<*>, value: Int) =
            prefs.edit().putInt(key, value).apply()
    }

    private companion object {
        val LOCK = Any()
        const val KEEP = 200
        const val KEY_QUEUED = "queued_until"
        const val KEY_RECOVERY = "recovery"
        const val KEY_RECOVERY_DAY = "recovery_day"
        const val KEY_WORKOUTS = "workouts"
        const val KEY_DRAFT = "draft"
        const val KEY_DAY = "day"
        const val KEY_STEPS = "steps"
        const val KEY_CALORIES = "calories"
        const val KEY_DAY_LOAD = "day_load"
        const val KEY_DAY_LOAD_SENT = "day_load_sent"
        const val KEY_DAY_LOAD_SENT_AT = "day_load_sent_at"
        const val KEY_RECENT = "recent_exercises"
        const val KEY_PLANS = "plans"
        const val KEY_ACTIVE_PLAN = "active_plan"
        const val KEY_KG = "kg_"
        const val KEY_REST = "rest_"
        const val KEY_HEART_ALERT = "heart_alert"
        const val KEY_HEART_RATE_OUT = "heart_rate_out"
        const val RECENT = 4
        const val STALE_DRAFT_MS = 12L * 60 * 60 * 1000

        /** An empty barbell. */
        const val DEFAULT_KG = 20f
    }
}
