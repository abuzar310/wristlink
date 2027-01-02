package com.abuzar.wristlink.health

import java.nio.ByteBuffer
import java.nio.ByteOrder

/**
 * One health reading from the watch: a heart rate at a moment (start == end), or an amount
 * (steps, metres, floors) or sleep over an interval.
 */
data class HealthRecord(
    val type: Byte,
    val startMs: Long,
    val endMs: Long,
    val value: Double
) {
    /** Wire format, shared with the iPhone app (Protocol.swift): u8, i64, i64, f32, little endian. */
    fun encode(): ByteArray = ByteBuffer.allocate(SIZE).order(ByteOrder.LITTLE_ENDIAN)
        .put(type).putLong(startMs).putLong(endMs).putFloat(value.toFloat())
        .array()

    companion object {
        const val SIZE = 21

        const val TYPE_HEART_RATE: Byte = 1
        const val TYPE_STEPS: Byte = 2
        const val TYPE_DISTANCE: Byte = 3
        const val TYPE_FLOORS: Byte = 4
        const val TYPE_SLEEP: Byte = 5

        /*
         * A workout is sent as several records with the same end, one for each thing known about it
         * (Workout.records() here, Workout.swift in the iPhone app). Nothing is sent for a zero.
         */
        const val TYPE_WORKOUT: Byte = 32
        const val TYPE_WORKOUT_SECONDS: Byte = 33
        const val TYPE_WORKOUT_CALORIES: Byte = 34
        const val TYPE_WORKOUT_AVERAGE_HEART_RATE: Byte = 35
        const val TYPE_WORKOUT_MAX_HEART_RATE: Byte = 36
        const val TYPE_WORKOUT_LOAD: Byte = 37
        /** Seconds in zone 1; zones 2 to 5 follow. */
        const val TYPE_WORKOUT_ZONE_1: Byte = 41
        /** The reps of a set. Each set starts a millisecond after the one before, to keep their order. */
        const val TYPE_WORKOUT_SET: Byte = 48
        /** What the set with the same start was of: the place in Exercise, counted from 1. Left out if not noted. */
        const val TYPE_WORKOUT_SET_EXERCISE: Byte = 49
        /** The weight of the set with the same start, in kilograms. Left out for the body's own weight. */
        const val TYPE_WORKOUT_SET_KG: Byte = 50

        /**
         * The calories burned so far on the day that starts at the record's start, as Wear OS counts
         * them, which includes what the body burns at rest. The watch holds one for a day at most, and
         * the newest the iPhone app gets replaces the one it had.
         */
        const val TYPE_DAY_CALORIES: Byte = 51

        /**
         * What the heart did outside workouts so far on the day that starts at the record's start, as a
         * load (DayLoad in the workout package). The iPhone app adds the loads of the day's workouts to
         * it for the day's effort. Held and replaced like the day's calories. A day without any has none.
         */
        const val TYPE_DAY_LOAD: Byte = 52

        /** The highest type in use. A new one needs a higher number; see [HealthLinkProtocol]. */
        const val HIGHEST_TYPE: Byte = TYPE_DAY_LOAD

        private const val HEART_RATE_BUCKET_MS = 60_000L
        private const val AMOUNT_BUCKET_MS = 5 * 60_000L

        /**
         * The watch can deliver a reading every second. Keep one average heart rate per minute
         * and one total per five minutes: enough for Apple Health, and far less to send.
         */
        fun compact(records: List<HealthRecord>): List<HealthRecord> =
            records
                .filter { it.value > 0 && it.value.isFinite() && it.endMs >= it.startMs }
                .groupBy { r ->
                    when (r.type) {
                        TYPE_SLEEP -> Triple(r.type, r.startMs, r.endMs)
                        TYPE_HEART_RATE -> Triple(r.type, r.startMs / HEART_RATE_BUCKET_MS, 0L)
                        else -> Triple(r.type, r.startMs / AMOUNT_BUCKET_MS, 0L)
                    }
                }
                .values
                .map { group ->
                    val first = group.first()
                    when (first.type) {
                        TYPE_SLEEP -> first
                        TYPE_HEART_RATE -> {
                            val at = group.minOf { it.startMs }
                            first.copy(startMs = at, endMs = at, value = group.map { it.value }.average())
                        }
                        else -> first.copy(
                            startMs = group.minOf { it.startMs },
                            endMs = group.maxOf { it.endMs },
                            value = group.sumOf { it.value }
                        )
                    }
                }
                .sortedBy { it.startMs }
    }
}
