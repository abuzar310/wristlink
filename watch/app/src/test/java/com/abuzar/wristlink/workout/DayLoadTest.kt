package com.abuzar.wristlink.workout

import org.junit.Assert.assertEquals
import org.junit.Test
import java.time.LocalDate
import java.time.ZoneId

class DayLoadTest {

    private val zone = ZoneId.of("Asia/Kolkata")
    private val date = LocalDate.of(2027, 1, 2)
    private val day = date.toEpochDay()
    private val limit = Effort.maxHeartRate(20) // 200, so zone 1 starts at 100 and zone 2 at 120

    /** Ten in the morning, and so many minutes and seconds after. */
    private fun at(minutes: Int, seconds: Int = 0): Long =
        date.atTime(10, 0).atZone(zone).toInstant().toEpochMilli() + minutes * 60_000L + seconds * 1000L

    private fun reading(minutes: Int, seconds: Int, rate: Int) = DayLoad.Reading(at(minutes, seconds), rate.toDouble())

    private fun DayLoad.with(vararg readings: DayLoad.Reading, busy: List<LongRange> = emptyList()) =
        add(readings.toList(), limit, zone) { busy }

    @Test
    fun aMinuteCountsAsItsZoneOnceALaterOneHasBegun() {
        val load = DayLoad().with(
            reading(0, 5, 108), reading(0, 40, 114), // 111 on average: zone 1
            reading(1, 10, 131),                     // zone 2
            reading(2, 0, 92),                       // under half: nothing
            reading(3, 30, 150)                      // still open
        )
        assertEquals(3.0, load.of(day), 0.0)
        assertEquals(3.0, Effort.load(1, DayLoad.MINUTE_MS) + Effort.load(2, DayLoad.MINUTE_MS), 0.0)
        // The next reading closes it: zone 3
        assertEquals(6.0, load.with(reading(5, 0, 80)).of(day), 0.0)
    }

    @Test
    fun aMinuteWithoutAReadingCountsAsNothing() {
        val load = DayLoad().with(reading(0, 0, 130), reading(30, 0, 130), reading(31, 0, 60))
        assertEquals(4.0, load.of(day), 0.0)
    }

    @Test
    fun whatAWorkoutCoversIsLeftToTheWorkout() {
        val workout = at(1, 20)..at(2, 30)
        val load = DayLoad().with(
            reading(0, 0, 130), reading(1, 0, 130), reading(2, 0, 130), reading(3, 0, 130), reading(4, 0, 60),
            busy = listOf(workout)
        )
        // Minutes 1 and 2 touch the workout, 0 and 3 don't
        assertEquals(4.0, load.of(day), 0.0)
        // One that is still going has no end
        val going = DayLoad().with(reading(0, 0, 130), reading(1, 0, 130), reading(2, 0, 60), busy = listOf(at(1, 0)..Long.MAX_VALUE))
        assertEquals(2.0, going.of(day), 0.0)
    }

    @Test
    fun inTwoBatchesItIsTheSameAsInOne() {
        val readings = arrayOf(reading(0, 10, 125), reading(0, 50, 135), reading(1, 5, 141), reading(1, 55, 139), reading(2, 0, 70))
        val once = DayLoad().with(*readings)
        val twice = DayLoad().with(readings[0]).with(readings[1], readings[2]).with(readings[3], readings[4])
        assertEquals(once, twice)
        assertEquals(5.0, once.of(day), 0.0) // 130 is zone 2, 140 zone 3
    }

    @Test
    fun readingsThatComeTooLateDontCountAgain() {
        val load = DayLoad().with(reading(0, 0, 130), reading(1, 0, 130), reading(5, 0, 130))
        assertEquals(4.0, load.of(day), 0.0)
        // For a minute that is counted, for one that was passed over, and for the open one's past
        assertEquals(load, load.with(reading(1, 30, 190), reading(3, 0, 190)))
        assertEquals(load.of(day), load.with(reading(0, 0, 190)).of(day), 0.0)
        // And the order within a batch doesn't matter
        assertEquals(load, DayLoad().with(reading(5, 0, 130), reading(1, 0, 130), reading(0, 0, 130)))
    }

    @Test
    fun eachDayHasItsOwnSumAndOldDaysGo() {
        // 23:59 on the watch, then the next day
        val night = 13 * 60 + 59
        var load = DayLoad().with(reading(night, 0, 130), reading(night + 1, 0, 150), reading(night + 2, 0, 60))
        assertEquals(mapOf(day to 2.0, day + 1 to 3.0), load.loads)
        load = load.with(reading(night + 3 * 24 * 60, 0, 130), reading(night + 3 * 24 * 60 + 1, 0, 60))
        assertEquals(mapOf(day + 1 to 3.0, day + 3 to 2.0), load.loads)
    }

    @Test
    fun itIsKeptAsTextBetweenBatches() {
        val load = DayLoad().with(reading(0, 0, 130), reading(1, 0, 131), reading(1, 30, 136))
        assertEquals(load, DayLoad.decode(load.encode()))
        assertEquals(DayLoad(), DayLoad.decode(DayLoad().encode()))
        assertEquals(DayLoad(), DayLoad.decode(null))
        assertEquals(DayLoad(), DayLoad.decode("not;a;load"))
        assertEquals(mapOf(day to 2.0, day + 1 to 61.0), DayLoad.decodeLoads(DayLoad.encodeLoads(mapOf(day + 1 to 61.0, day to 2.0))))
        assertEquals(emptyMap<Long, Double>(), DayLoad.decodeLoads(""))
    }

    @Test
    fun theWorkoutsAreLookedUpOnlyWhenAMinuteCounts() {
        var asked = 0
        val busy = { asked++; emptyList<LongRange>() }
        // Resting all through: nothing to count, so nothing to look up
        var load = DayLoad().add(listOf(reading(0, 0, 70), reading(1, 0, 72), reading(2, 0, 69)), limit, zone, busy)
        assertEquals(0, asked)
        // Two raised minutes in one batch: looked up once
        load = load.add(listOf(reading(3, 0, 130), reading(4, 0, 130), reading(5, 0, 70)), limit, zone, busy)
        assertEquals(1, asked)
        assertEquals(4.0, load.of(day), 0.0)
    }

    @Test
    fun readingsOfNothingAreLeftOut() {
        val load = DayLoad().with(reading(0, 0, 0), DayLoad.Reading(at(0, 30), Double.NaN), reading(1, 0, 130), reading(2, 0, 60))
        assertEquals(2.0, load.of(day), 0.0)
    }
}
