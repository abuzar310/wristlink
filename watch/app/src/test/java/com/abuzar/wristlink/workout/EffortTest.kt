package com.abuzar.wristlink.workout

import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

class EffortTest {

    @Test
    fun zonesAreSharesOfTheHighestHeartRate() {
        val limit = Effort.maxHeartRate(20) // 200
        assertEquals(listOf(0, 1, 2, 3, 4, 5, 5), listOf(99, 100, 120, 140, 160, 180, 210).map { Effort.zone(it, limit) })
    }

    @Test
    fun effortRisesButNeverPassesTheTop() {
        assertEquals(0.0, Effort.score(0.0), 0.0)
        val easy = Effort.score(Effort.load(2, 30 * 60_000))
        val hard = Effort.score(Effort.load(4, 60 * 60_000))
        assertTrue(easy < hard && hard < Effort.MAX)
        assertTrue(Effort.score(5000.0) <= Effort.MAX)
    }

    /** The same numbers as in the iPhone app's checks. */
    @Test
    fun theTargetGoesByTheRecovery() {
        assertEquals(Effort.Target(10.0, 14.0), Effort.target(67))
        assertEquals(Effort.Target(6.0, 10.0), Effort.target(66))
        assertEquals(Effort.Target(6.0, 10.0), Effort.target(34))
        assertEquals(Effort.Target(0.0, 6.0), Effort.target(33))
        assertEquals(10.0, Effort.target(90).tellAt, 0.0)
        assertEquals(6.0, Effort.target(10).tellAt, 0.0)
        assertEquals("Aim for effort 10 to 14", Effort.target(90).text)
        assertEquals("Keep effort under 6", Effort.target(10).text)
    }

    /** The iPhone app has the same list in the same order (ProtocolChecks.swift). New ones go at the end of both. */
    @Test
    fun theExercisesAreTheIPhoneApps() {
        assertEquals(
            "Bench press,Incline press,Chest fly,Push-up,Dip,Pull-up,Lat pulldown,Barbell row,Seated row,Deadlift,Squat,Leg press,Lunge,Leg extension,Leg curl,Romanian deadlift,Hip thrust,Calf raise,Shoulder press,Lateral raise,Face pull,Shrug,Biceps curl,Hammer curl,Triceps pushdown,Skull crusher,Crunch,Leg raise,Other exercise",
            Exercise.entries.joinToString(",") { it.title }
        )
        assertEquals(3, Exercise.PUSH_UP.ordinal)
    }

    @Test
    fun setsReadWithTheirWeight() {
        assertEquals("62.5 kg × 10", WorkoutSet(10, Exercise.BENCH_PRESS, 62.5).text)
        assertEquals("60 kg × 12", WorkoutSet(12, null, 60.0).text)
        assertEquals("15", WorkoutSet(15, Exercise.PUSH_UP).text)
    }

    @Test
    fun theClockStopsDuringAPause() {
        val running = WorkoutState(WorkoutState.Phase.ACTIVE, activeMs = 60_000, checkpointMs = 1_000_000)
        assertEquals(65_000, running.elapsedMs(1_005_000))
        assertEquals(60_000, running.copy(phase = WorkoutState.Phase.PAUSED).elapsedMs(1_005_000))
    }

    @Test
    fun durations() {
        assertEquals("1:05", formatDuration(65_000))
        assertEquals("1:01:05", formatDuration(3_665_000))
    }
}
