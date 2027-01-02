package com.abuzar.wristlink.workout

/**
 * What was done before, to set a new set against: the best set of an exercise, and what to try next.
 * The rules are the iPhone app's (Progression and Lift in its Workout.swift), so the two say the same.
 */
object Progress {

    /** The reps to aim for where no plan says. */
    const val USUAL_REPS = 10

    private const val MAX_KG = 500.0
    private const val MAX_REPS = 100

    /** What to try next time. No weight means the body's own. */
    data class Next(val kg: Double, val reps: Int, val heavier: Boolean)

    /** What is added when the weight goes up: the big leg and back lifts take a bigger step. */
    fun step(exercise: Exercise): Double = when (exercise) {
        Exercise.SQUAT, Exercise.DEADLIFT, Exercise.LEG_PRESS, Exercise.ROMANIAN_DEADLIFT, Exercise.HIP_THRUST -> 5.0
        else -> 2.5
    }

    /** The sets of an exercise in the latest workout that had any. [history] is newest first. */
    fun lastSets(exercise: Exercise, history: List<Workout>): List<WorkoutSet> =
        history.firstNotNullOfOrNull { workout -> workout.sets.filter { it.exercise == exercise }.takeIf { it.isNotEmpty() } }.orEmpty()

    /**
     * Double progression, a rule of thumb: once every set at the heaviest weight of the last time
     * reached the reps to aim for, the weight goes up a step. Until then it stays, and the reps are
     * what to work on. Without a weight it is one rep more than the best set. [goalReps] is what a
     * plan asks for.
     */
    fun next(exercise: Exercise, last: List<WorkoutSet>, goalReps: Int? = null): Next? {
        val most = last.maxOfOrNull { it.reps } ?: return null
        val goal = (goalReps ?: USUAL_REPS).coerceAtLeast(1)
        val top = last.maxOf { it.kg }
        if (top <= 0) return Next(0.0, (most + 1).coerceAtMost(MAX_REPS), heavier = false)
        val reached = last.filter { it.kg == top }.all { it.reps >= goal }
        return if (reached) Next((top + step(exercise)).coerceAtMost(MAX_KG), goal, heavier = true) else Next(top, goal, heavier = false)
    }

    /** Heavier is better, and with the same weight more reps are. */
    private val order = compareBy<WorkoutSet>({ it.kg }, { it.reps })

    /** The best set of an exercise among [sets]. */
    fun best(exercise: Exercise, sets: List<WorkoutSet>): WorkoutSet? = sets.filter { it.exercise == exercise }.maxWithOrNull(order)

    /** Whether a set beats every set of its exercise in [before]. There has to be one to beat. */
    fun isNewBest(set: WorkoutSet, before: List<WorkoutSet>): Boolean {
        val exercise = set.exercise ?: return false
        val best = best(exercise, before) ?: return false
        return order.compare(set, best) > 0
    }

    /**
     * The same during a workout: the set has to beat the workouts [before], and the sets done [today]
     * as well. So the first day of an exercise has no bests, with nothing earlier to beat, and a
     * second set like the one that just was a new best isn't one again.
     */
    fun isNewBest(set: WorkoutSet, before: List<WorkoutSet>, today: List<WorkoutSet>): Boolean {
        if (!isNewBest(set, before)) return false
        val sofar = set.exercise?.let { best(it, today) } ?: return true
        return order.compare(set, sofar) > 0
    }

    /** The sets of a workout that beat everything in the workouts before it: the best one of each exercise. */
    fun newBests(workout: Workout, earlier: List<Workout>): List<WorkoutSet> {
        val before = earlier.flatMap { it.sets }
        return workout.sets.mapNotNull { it.exercise }.distinct().mapNotNull { exercise ->
            best(exercise, workout.sets)?.takeIf { isNewBest(it, before) }
        }
    }
}
