package com.abuzar.wristlink.health

import com.abuzar.wristlink.workout.DayLoad
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class HeartAlertTest {

    private val start = 1_767_000_000_000L
    private val limits = HeartAlert.Limits(high = 120, low = 45)

    private fun at(minutes: Int, seconds: Int = 0): Long = start + minutes * 60_000L + seconds * 1000L

    private fun reading(minutes: Int, rate: Int, seconds: Int = 0) = DayLoad.Reading(at(minutes, seconds), rate.toDouble())

    /** A reading every [every] seconds, from minute [from] up to and with minute [to]. */
    private fun steady(from: Int, to: Int, rate: Int, every: Int = 1): List<DayLoad.Reading> =
        (from * 60..to * 60 step every).map { DayLoad.Reading(start + it * 1000L, rate.toDouble()) }

    private fun HeartAlert.with(
        readings: List<DayLoad.Reading>, walked: List<HeartAlert.Steps> = emptyList(), limits: HeartAlert.Limits = this@HeartAlertTest.limits,
        busy: List<LongRange> = emptyList()
    ) = add(readings, walked, limits) { busy }

    @Test
    fun aHeartRateThatStaysHighIsToldOfOnceWhenTheWatchMeasuresEverySecond() {
        val (alert, notices) = HeartAlert().with(steady(0, 25, 130))
        assertEquals(1, notices.size)
        val notice = notices[0]
        assertTrue(notice.high)
        assertEquals(120, notice.limit)
        assertEquals(at(0), notice.sinceMs)
        assertEquals(at(10), notice.untilMs)
        assertEquals(10, notice.minutes)
        assertEquals(130, notice.average)
        // It goes on, and isn't told of again
        assertTrue(alert.high.going)
        assertTrue(alert.with(steady(26, 200, 131)).second.isEmpty())
    }

    @Test
    fun itWorksTheSameWhenTheWatchMeasuresEveryTenMinutes() {
        val (first, none) = HeartAlert().with(listOf(reading(0, 126)))
        assertTrue(none.isEmpty())
        val (_, notices) = first.with(listOf(reading(10, 124)))
        assertEquals(1, notices.size)
        assertEquals(10, notices[0].minutes)
        assertEquals(125, notices[0].average)
    }

    @Test
    fun aReadingUnderTheLimitEndsTheStretch() {
        val readings = steady(0, 9, 130, every = 30) + reading(9, 110, seconds = 40) + steady(10, 19, 130, every = 30)
        val (alert, notices) = HeartAlert().with(readings)
        assertTrue(notices.isEmpty())
        assertEquals(at(10), alert.high.sinceMs)
        // Ten minutes from where it began again
        assertEquals(1, alert.with(listOf(reading(20, 128))).second.size)
    }

    @Test
    fun readingsFarApartAreNotOneStretch() {
        val (alert, notices) = HeartAlert().with(listOf(reading(0, 130), reading(20, 130)))
        assertTrue(notices.isEmpty())
        assertEquals(at(20), alert.high.sinceMs)
        assertEquals(1, alert.with(listOf(reading(30, 130))).second.size)
    }

    @Test
    fun aWorkoutIsLeftAloneAndEndsTheStretch() {
        val workout = at(5)..at(40)
        val (alert, notices) = HeartAlert().with(steady(0, 45, 150, every = 20), busy = listOf(workout))
        assertTrue(notices.isEmpty())
        // Rest began again after it
        assertEquals(at(40, 20), alert.high.sinceMs)
        assertEquals(1, alert.with(steady(46, 51, 150, every = 20)).second.size)
    }

    @Test
    fun theWorkoutsAreOnlyLookedUpForAReadingPastALimit() {
        var asked = 0
        HeartAlert().add(steady(0, 30, 80, every = 10), emptyList(), limits) { asked++; emptyList() }
        assertEquals(0, asked)
        HeartAlert().add(steady(0, 30, 130, every = 10), emptyList(), limits) { asked++; emptyList() }
        assertEquals(1, asked)
    }

    @Test
    fun walkingAboutIsNotRest() {
        val walk = (0..11).map { HeartAlert.Steps(at(it), at(it + 1), 90) }
        val (alert, notices) = HeartAlert().with(steady(0, 12, 128, every = 15), walk)
        assertTrue(notices.isEmpty())
        assertEquals(at(10), alert.high.sinceMs)
        // The walk's last steps are in the ten minutes after that as well, so those don't count either.
        // The ten after them are at rest.
        val (_, later) = alert.with(steady(13, 40, 128, every = 15))
        assertEquals(1, later.size)
        assertEquals(at(20), later[0].sinceMs)
        assertEquals(at(30), later[0].untilMs)
    }

    @Test
    fun aFewStepsDoNotHideARacingHeart() {
        val steps = listOf(HeartAlert.Steps(at(2), at(3), 12), HeartAlert.Steps(at(6), at(7), 20))
        assertEquals(1, HeartAlert().with(steady(0, 11, 135, every = 5), steps).second.size)
    }

    @Test
    fun aSecondStretchWaitsAnHourAfterANotice() {
        val (first, told) = HeartAlert().with(steady(0, 11, 130, every = 30))
        assertEquals(1, told.size)
        // Down, then up again twenty minutes later: too soon to tell again
        val (second, quiet) = first.with(listOf(reading(12, 90)) + steady(20, 40, 130, every = 30))
        assertTrue(quiet.isEmpty())
        // Still up when the hour is over: now it is told
        val (_, again) = second.with(steady(41, 75, 130, every = 30))
        assertEquals(1, again.size)
        assertEquals(at(20), again[0].sinceMs)
        assertEquals(at(70), again[0].untilMs)
    }

    @Test
    fun aHeartRateThatStaysLowIsToldOfToo() {
        val (alert, notices) = HeartAlert().with(steady(0, 12, 42, every = 20))
        assertEquals(1, notices.size)
        assertFalse(notices[0].high)
        assertEquals(45, notices[0].limit)
        assertEquals(42, notices[0].average)
        assertTrue(alert.low.going)
        assertFalse(alert.high.going)
    }

    @Test
    fun aLimitThatIsOffTellsNothing() {
        val off = HeartAlert.Limits(0, 0)
        assertFalse(off.any)
        val (alert, notices) = HeartAlert().with(steady(0, 30, 170, every = 20) + steady(31, 60, 38, every = 20), limits = off)
        assertTrue(notices.isEmpty())
        assertFalse(alert.high.going || alert.low.going)
        assertTrue(HeartAlert().with(steady(0, 30, 170, every = 20), limits = HeartAlert.Limits(0, 45)).second.isEmpty())
    }

    @Test
    fun readingsThatComeLateAreLeftAlone() {
        val (alert, _) = HeartAlert().with(steady(20, 25, 90, every = 30))
        val (same, notices) = alert.with(steady(0, 15, 140, every = 30))
        assertTrue(notices.isEmpty())
        assertEquals(alert, same)
    }

    @Test
    fun itIsKeptAsTextAndReadBack() {
        val steps = listOf(HeartAlert.Steps(at(1), at(2), 30), HeartAlert.Steps(at(2), at(3), 12))
        val (alert, _) = HeartAlert().with(steady(0, 11, 131, every = 7), steps)
        assertEquals(alert, HeartAlert.decode(alert.encode()))
        assertEquals(HeartAlert(), HeartAlert.decode(HeartAlert().encode()))
        assertEquals(HeartAlert(), HeartAlert.decode(null))
        assertEquals(HeartAlert(), HeartAlert.decode("nonsense"))
    }

    @Test
    fun oldStepsAreForgotten() {
        val (alert, _) = HeartAlert().with(listOf(reading(0, 80)), listOf(HeartAlert.Steps(at(0), at(1), 50)))
        assertEquals(1, alert.steps.size)
        val (later, _) = alert.with(listOf(reading(120, 80)), listOf(HeartAlert.Steps(at(119), at(120), 40)))
        assertEquals(mapOf(at(120) / HeartAlert.MINUTE_MS to 40), later.steps)
    }
}
