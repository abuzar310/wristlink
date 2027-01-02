package com.abuzar.wristlink.workout

import java.time.Instant
import java.time.ZoneId
import kotlin.math.roundToInt

/**
 * What the heart did outside workouts, from the heart rate the watch measures anyway. A minute counts
 * as much as the zone of its average heart rate, the same as a minute of a workout ([Effort.load]).
 * A minute without a reading counts as nothing, and so does one a workout covers, which has counted
 * it already.
 *
 * The iPhone app is sent a day's sum (HealthRecord.TYPE_DAY_LOAD) and adds the loads of that day's
 * workouts, so both show the same effort for the day.
 */
data class DayLoad(
    /** The minute being collected, counted from 1970, with the sum and number of its readings. */
    val minute: Long = 0,
    val sum: Double = 0.0,
    val count: Int = 0,
    /** The last minute that was closed. A reading from it or from before comes too late to count. */
    val closed: Long = 0,
    /** The load of each of the last few days, by the day's number from 1970. */
    val loads: Map<Long, Double> = emptyMap()
) {
    data class Reading(val atMs: Long, val rate: Double)

    fun of(day: Long): Double = loads[day] ?: 0.0

    /**
     * Takes heart rates in. A minute is counted when a reading of a later one comes, so the newest
     * minute is always still open. [limit] is the highest heart rate for the user's age, and [busy]
     * gives the stretches that workouts cover: it is asked once at most, and only when a minute with
     * a raised heart rate is to be counted, since most batches count none.
     */
    fun add(readings: List<Reading>, limit: Int, zone: ZoneId, busy: () -> List<LongRange>): DayLoad {
        val covered by lazy(busy)
        var s = this
        for (r in readings.sortedBy { it.atMs }) {
            if (r.rate <= 0 || !r.rate.isFinite()) continue
            val minute = r.atMs / MINUTE_MS
            if (minute <= s.closed || minute < s.minute) continue
            if (minute != s.minute) s = s.close(limit, zone) { covered }.copy(minute = minute)
            s = s.copy(sum = s.sum + r.rate, count = s.count + 1)
        }
        return s
    }

    private fun close(limit: Int, zone: ZoneId, busy: () -> List<LongRange>): DayLoad {
        if (count == 0) return this
        val start = minute * MINUTE_MS
        val done = copy(closed = minute, sum = 0.0, count = 0)
        val level = Effort.zone((sum / count).roundToInt(), limit)
        if (level == 0 || busy().any { it.first < start + MINUTE_MS && it.last >= start }) return done
        val day = Instant.ofEpochMilli(start).atZone(zone).toLocalDate().toEpochDay()
        val grown = loads + (day to of(day) + Effort.load(level, MINUTE_MS))
        return done.copy(loads = grown.filterKeys { it > day - KEEP_DAYS })
    }

    /** For keeping between two batches of readings: "minute;sum;count;closed;day:load,day:load". */
    fun encode(): String = "$minute;$sum;$count;$closed;${encodeLoads(loads)}"

    companion object {
        const val MINUTE_MS = 60_000L

        /** Readings come late at times, a night's in the morning, so yesterday's sum can still grow. */
        private const val KEEP_DAYS = 3

        /** Anything that isn't [encode]'s starts from nothing. */
        fun decode(text: String?): DayLoad = runCatching {
            val parts = text!!.split(';')
            DayLoad(parts[0].toLong(), parts[1].toDouble(), parts[2].toInt(), parts[3].toLong(), decodeLoads(parts[4]))
        }.getOrDefault(DayLoad())

        /** "day:load,day:load", which is also how what the iPhone app was sent is kept. */
        fun decodeLoads(text: String?): Map<Long, Double> = runCatching {
            text!!.split(',').filter { it.isNotEmpty() }.associate {
                val (day, load) = it.split(':')
                day.toLong() to load.toDouble()
            }
        }.getOrDefault(emptyMap())

        fun encodeLoads(loads: Map<Long, Double>): String =
            loads.entries.sortedBy { it.key }.joinToString(",") { "${it.key}:${it.value}" }
    }
}
