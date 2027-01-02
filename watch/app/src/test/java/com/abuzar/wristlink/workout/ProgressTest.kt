package com.abuzar.wristlink.workout

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** The same cases as the iPhone app's checks of Progression (ProtocolChecks.swift). Change both together. */
class ProgressTest {

    private fun bench(kg: Double, reps: Int) = WorkoutSet(reps, Exercise.BENCH_PRESS, kg)
    private fun squat(kg: Double, reps: Int) = WorkoutSet(reps, Exercise.SQUAT, kg)
    private fun pushUps(reps: Int) = WorkoutSet(reps, Exercise.PUSH_UP)

    private fun workout(daysAgo: Int, vararg sets: WorkoutSet): Workout {
        val start = 1_767_000_000_000L - daysAgo * 86_400_000L
        return Workout(WorkoutKind.STRENGTH, start, start + 1, 1, null, null, null, List(5) { 0L }, 0.0, sets.toList())
    }

    @Test
    fun everySetReachedTenSoTheWeightGoesUp() {
        val tens = listOf(bench(60.0, 10), bench(60.0, 10), bench(60.0, 10))
        assertEquals(Progress.Next(62.5, 10, heavier = true), Progress.next(Exercise.BENCH_PRESS, tens))
    }

    @Test
    fun aSetFellShortSoTheWeightStays() {
        assertEquals(Progress.Next(62.5, 10, heavier = false), Progress.next(Exercise.BENCH_PRESS, listOf(bench(62.5, 8), bench(62.5, 7))))
    }

    @Test
    fun aPlansRepsAreWhatToReach() {
        assertEquals(Progress.Next(62.5, 8, heavier = false), Progress.next(Exercise.BENCH_PRESS, listOf(bench(62.5, 8), bench(62.5, 7)), 8))
        assertEquals(Progress.Next(65.0, 8, heavier = true), Progress.next(Exercise.BENCH_PRESS, listOf(bench(62.5, 8), bench(62.5, 9)), 8))
    }

    @Test
    fun theBigLegAndBackLiftsGoUpByFive() {
        assertEquals(Progress.Next(85.0, 5, heavier = true), Progress.next(Exercise.SQUAT, listOf(squat(80.0, 5), squat(80.0, 5)), 5))
        assertEquals(5.0, Progress.step(Exercise.DEADLIFT), 0.0)
        assertEquals(2.5, Progress.step(Exercise.BENCH_PRESS), 0.0)
        assertEquals(2.5, Progress.step(Exercise.OTHER), 0.0)
    }

    @Test
    fun onlyTheSetsAtTheHeaviestWeightCount() {
        val pyramid = listOf(bench(60.0, 12), bench(62.5, 10), bench(65.0, 8))
        assertEquals(Progress.Next(65.0, 10, heavier = false), Progress.next(Exercise.BENCH_PRESS, pyramid))
    }

    @Test
    fun withoutAWeightItIsOneRepMore() {
        assertEquals(Progress.Next(0.0, 16, heavier = false), Progress.next(Exercise.PUSH_UP, listOf(pushUps(15), pushUps(12))))
    }

    @Test
    fun nothingDoneNothingToSay() {
        assertNull(Progress.next(Exercise.BENCH_PRESS, emptyList()))
    }

    @Test
    fun noMoreThanTheWatchCanNote() {
        assertEquals(500.0, Progress.next(Exercise.BENCH_PRESS, listOf(bench(500.0, 10)))!!.kg, 0.0)
    }

    @Test
    fun theLastSetsAreOfTheLatestWorkoutThatHadTheExercise() {
        val history = listOf(
            workout(1, squat(80.0, 5)),
            workout(3, bench(60.0, 10), squat(75.0, 5), bench(62.5, 8)),
            workout(6, bench(55.0, 12))
        )
        assertEquals(listOf(bench(60.0, 10), bench(62.5, 8)), Progress.lastSets(Exercise.BENCH_PRESS, history))
        assertEquals(listOf(squat(80.0, 5)), Progress.lastSets(Exercise.SQUAT, history))
        assertTrue(Progress.lastSets(Exercise.DEADLIFT, history).isEmpty())
    }

    @Test
    fun aHeavierSetOrMoreRepsWithTheSameWeightIsANewBest() {
        val before = listOf(bench(60.0, 10), bench(62.5, 8), pushUps(20), squat(80.0, 5))
        assertTrue(Progress.isNewBest(bench(65.0, 3), before))
        assertTrue(Progress.isNewBest(bench(62.5, 9), before))
        assertFalse(Progress.isNewBest(bench(62.5, 8), before))
        assertFalse(Progress.isNewBest(bench(60.0, 15), before))
        assertTrue(Progress.isNewBest(pushUps(21), before))
        assertFalse(Progress.isNewBest(pushUps(20), before))
    }

    @Test
    fun duringAWorkoutASetHasToBeatTodaysSetsToo() {
        val before = listOf(bench(57.5, 10))
        assertTrue(Progress.isNewBest(bench(60.0, 10), before, emptyList()))
        // The same again isn't a new best again, but one rep more is
        assertFalse(Progress.isNewBest(bench(60.0, 10), before, listOf(bench(60.0, 10))))
        assertTrue(Progress.isNewBest(bench(60.0, 11), before, listOf(bench(60.0, 10))))
        // Other exercises done today don't matter
        assertTrue(Progress.isNewBest(bench(60.0, 10), before, listOf(squat(100.0, 5))))
        // The first day of an exercise has nothing earlier to beat, however the sets climb
        assertFalse(Progress.isNewBest(bench(50.0, 8), emptyList(), listOf(bench(40.0, 10))))
    }

    @Test
    fun thereHasToBeASetToBeat() {
        assertFalse(Progress.isNewBest(bench(100.0, 1), listOf(squat(80.0, 5))))
        assertFalse(Progress.isNewBest(WorkoutSet(12), listOf(WorkoutSet(10))))
    }

    @Test
    fun aWorkoutsNewBestsAreItsBestSetOfEachExerciseThatBeatsAllBefore() {
        val earlier = listOf(workout(3, bench(57.5, 10), squat(85.0, 3)), workout(6, bench(55.0, 12)))
        val today = workout(0, bench(60.0, 10), bench(62.5, 8), bench(62.5, 7), squat(80.0, 5), pushUps(15))
        assertEquals(listOf(bench(62.5, 8)), Progress.newBests(today, earlier))
        assertTrue(Progress.newBests(today, emptyList()).isEmpty())
    }
}
