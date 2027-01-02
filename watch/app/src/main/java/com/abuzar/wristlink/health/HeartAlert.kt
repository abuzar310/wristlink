package com.abuzar.wristlink.health

import com.abuzar.wristlink.workout.DayLoad
import kotlin.math.roundToInt

/**
 * Notices a heart rate that stays above a limit while the wearer isn't moving much, or below one,
 * outside workouts. It goes by the readings Wear OS hands over anyway, so it costs no battery, and
 * it can be minutes late: those readings come in batches. A notice, not a diagnosis.
 *
 * A stretch is the time the readings cover, from the first one past the limit to the latest. It ends
 * with a reading on the other side of the limit, with a workout, or when the readings stop for longer
 * than [MAX_GAP_MS]. So it works the same whether the watch measures every second or every ten
 * minutes. Each stretch is told of once, and no two notices of a kind come within [QUIET_MS].
 */
data class HeartAlert(
    val high: Run = Run(),
    val low: Run = Run(),
    /** The latest reading looked at. Older ones that come late are left alone. */
    val seenMs: Long = 0,
    /** Steps lately, by minute: what tells walking about from sitting with a racing heart. */
    val steps: Map<Long, Int> = emptyMap()
) {
    /** The limits in beats a minute. 0 turns one off. */
    data class Limits(val high: Int, val low: Int) {
        val any: Boolean get() = high > 0 || low > 0
    }

    /** Steps counted between two moments. */
    data class Steps(val startMs: Long, val endMs: Long, val count: Int)

    /** A stretch past a limit. [sinceMs] is 0 while there is none. */
    data class Run(val sinceMs: Long = 0, val latestMs: Long = 0, val sum: Double = 0.0, val count: Int = 0, val toldMs: Long = 0) {
        val going: Boolean get() = sinceMs > 0

        fun ended() = Run(toldMs = toldMs)

        fun encode() = "$sinceMs,$latestMs,$sum,$count,$toldMs"
    }

    data class Notice(val high: Boolean, val limit: Int, val sinceMs: Long, val untilMs: Long, val average: Int) {
        val minutes: Int get() = ((untilMs - sinceMs) / MINUTE_MS).toInt()
    }

    /**
     * Takes in new readings and steps, and says what there is to tell. [busy] gives the stretches
     * that workouts cover, and is only asked when a reading is past a limit.
     */
    fun add(readings: List<DayLoad.Reading>, walked: List<Steps>, limits: Limits, busy: () -> List<LongRange>): Pair<HeartAlert, List<Notice>> {
        val covered by lazy(busy)
        val notices = ArrayList<Notice>()
        val counted = HashMap<Long, Int>(steps)
        for (w in walked) {
            if (w.count > 0) counted[w.endMs / MINUTE_MS] = (counted[w.endMs / MINUTE_MS] ?: 0) + w.count
        }

        var high = high
        var low = low
        var seen = seenMs
        for (r in readings.sortedBy { it.atMs }) {
            if (r.atMs <= seen || r.rate <= 0 || !r.rate.isFinite()) continue
            seen = r.atMs
            val above = limits.high > 0 && r.rate >= limits.high
            val below = limits.low > 0 && r.rate <= limits.low
            // A workout is no rest, and ends a stretch
            val free = !(above || below) || covered.none { r.atMs in it }

            val (nextHigh, highNotice) = step(high, r, above && free) { run ->
                // Walking about isn't rest either: the ten minutes begin again from here
                if (moved(counted, run.sinceMs, run.latestMs)) null
                else Notice(true, limits.high, run.sinceMs, run.latestMs, (run.sum / run.count).roundToInt())
            }
            high = nextHigh
            if (highNotice != null) notices.add(highNotice)

            val (nextLow, lowNotice) = step(low, r, below && free) { run ->
                Notice(false, limits.low, run.sinceMs, run.latestMs, (run.sum / run.count).roundToInt())
            }
            low = nextLow
            if (lowNotice != null) notices.add(lowNotice)
        }
        val newest = maxOf(seen / MINUTE_MS, counted.keys.maxOrNull() ?: 0)
        val kept = counted.filterKeys { it > newest - KEEP_STEPS_MINUTES }
        return copy(high = high, low = low, seenMs = seen, steps = kept) to notices
    }

    /**
     * One reading for one limit. [tell] makes the notice for a stretch that has lasted long enough,
     * or returns null when it shouldn't count, which starts the stretch again from this reading.
     */
    private fun step(run: Run, r: DayLoad.Reading, past: Boolean, tell: (Run) -> Notice?): Pair<Run, Notice?> {
        if (!past) return run.ended() to null
        val carried = run.going && r.atMs - run.latestMs <= MAX_GAP_MS
        val now = if (carried) run.copy(latestMs = r.atMs, sum = run.sum + r.rate, count = run.count + 1)
        else run.copy(sinceMs = r.atMs, latestMs = r.atMs, sum = r.rate, count = 1)
        val due = now.latestMs - now.sinceMs >= HOLD_MS && now.toldMs < now.sinceMs && r.atMs - now.toldMs >= QUIET_MS
        if (!due) return now to null
        val notice = tell(now) ?: return now.copy(sinceMs = r.atMs, latestMs = r.atMs, sum = r.rate, count = 1) to null
        return now.copy(toldMs = r.atMs) to notice
    }

    fun encode(): String = "$seenMs;${high.encode()};${low.encode()};" + steps.entries.joinToString(",") { "${it.key}:${it.value}" }

    companion object {
        const val MINUTE_MS = 60_000L

        /** How long a stretch has to last. */
        const val HOLD_MS = 10 * MINUTE_MS

        /** Readings further apart than this don't belong to one stretch. A watch at rest may measure only every ten minutes. */
        const val MAX_GAP_MS = 15 * MINUTE_MS

        /** The least time between two notices of a kind. */
        const val QUIET_MS = 60 * MINUTE_MS

        /** This many steps during a stretch mean walking about, not rest. */
        const val MOVING_STEPS = 100

        private const val KEEP_STEPS_MINUTES = 45L

        val HIGH_LIMITS = listOf(0, 100, 110, 120, 130, 140, 150)
        val LOW_LIMITS = listOf(0, 40, 45, 50)

        private fun moved(steps: Map<Long, Int>, fromMs: Long, toMs: Long): Boolean =
            (fromMs / MINUTE_MS..toMs / MINUTE_MS).sumOf { steps[it] ?: 0 } >= MOVING_STEPS

        /** What [encode] wrote. Anything else starts afresh. */
        fun decode(text: String?): HeartAlert = runCatching {
            val parts = text!!.split(';')
            fun run(part: String) = part.split(',').let { Run(it[0].toLong(), it[1].toLong(), it[2].toDouble(), it[3].toInt(), it[4].toLong()) }
            val steps = parts[3].split(',').filter { it.isNotEmpty() }.associate { it.substringBefore(':').toLong() to it.substringAfter(':').toInt() }
            HeartAlert(run(parts[1]), run(parts[2]), parts[0].toLong(), steps)
        }.getOrDefault(HeartAlert())
    }
}
