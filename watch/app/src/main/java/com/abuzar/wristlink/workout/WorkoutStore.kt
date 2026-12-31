package com.abuzar.wristlink.workout

import android.content.Context
import org.json.JSONArray
import org.json.JSONObject
import java.time.LocalDate

/** Finished workouts, the one in progress, today's totals and the goals. All stays on the watch. */
class WorkoutStore(context: Context) {

    private val prefs = context.applicationContext.getSharedPreferences("wristlink_workouts", Context.MODE_PRIVATE)

    var age: Int by IntPref("age", 25)
    var stepsGoal: Int by IntPref("steps_goal", 8000)
    var caloriesGoal: Int by IntPref("calories_goal", 2200)
    var lastReps: Int by IntPref("last_reps", 10)

    /** Newest first. */
    fun workouts(): List<Workout> {
        val saved = JSONArray(prefs.getString(KEY_WORKOUTS, "[]"))
        return (0 until saved.length()).mapNotNull { i -> runCatching { decode(saved.getJSONObject(i)) }.getOrNull() }
    }

    fun add(workout: Workout) = save(KEY_WORKOUTS, (listOf(workout) + workouts()).take(KEEP))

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
        .put("kind", w.kind.name).put("start", w.startMs).put("duration", w.durationMs)
        .putOpt("calories", w.calories).putOpt("average", w.averageHeartRate).putOpt("max", w.maxHeartRate)
        .put("zones", JSONArray(w.zoneMs)).put("load", w.load).put("reps", JSONArray(w.reps))

    private fun decode(o: JSONObject): Workout {
        val zones = o.getJSONArray("zones")
        val reps = o.getJSONArray("reps")
        return Workout(
            kind = WorkoutKind.valueOf(o.getString("kind")),
            startMs = o.getLong("start"),
            durationMs = o.getLong("duration"),
            calories = if (o.has("calories")) o.getDouble("calories") else null,
            averageHeartRate = if (o.has("average")) o.getInt("average") else null,
            maxHeartRate = if (o.has("max")) o.getInt("max") else null,
            zoneMs = List(5) { zones.getLong(it) },
            load = o.getDouble("load"),
            reps = List(reps.length()) { reps.getInt(it) }
        )
    }

    private inner class IntPref(private val key: String, private val default: Int) {
        operator fun getValue(owner: Any?, property: kotlin.reflect.KProperty<*>): Int = prefs.getInt(key, default)
        operator fun setValue(owner: Any?, property: kotlin.reflect.KProperty<*>, value: Int) =
            prefs.edit().putInt(key, value).apply()
    }

    private companion object {
        const val KEEP = 200
        const val KEY_WORKOUTS = "workouts"
        const val KEY_DRAFT = "draft"
        const val KEY_DAY = "day"
        const val KEY_STEPS = "steps"
        const val KEY_CALORIES = "calories"
    }
}
