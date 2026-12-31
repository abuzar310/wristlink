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
