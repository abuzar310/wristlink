package com.abuzar.wristlink.workout

import java.io.ByteArrayOutputStream
import java.util.zip.CRC32
import kotlin.math.roundToInt

/** One line of a plan: so many sets of an exercise, with the reps and the weight to aim for. */
data class PlanItem(
    val exercise: Exercise,
    val sets: Int,
    val reps: Int,
    /** 0 for the body's own weight, or when the plan names none. */
    val kg: Double = 0.0
) {
    /** "4 × 10 · 60 kg", or "3 × 15" without a weight. */
    val text: String get() = "$sets × $reps" + if (kg > 0) " · ${formatKg(kg)} kg" else ""
}

/** A strength workout written down beforehand in the iPhone app: what to do, and in which order. */
data class Plan(val name: String, val items: List<PlanItem>) {

    /** The set to do now: a line of the plan, and which of its sets it is, counted from 1. */
    data class Next(val item: PlanItem, val number: Int) {
        /** "Bench press 2/4" */
        val text: String get() = "${item.exercise.title} $number/${item.sets}"
    }

    val title: String get() = name.ifBlank { "Plan" }

    val totalSets: Int get() = items.sumOf { it.sets }

    /** "4 exercises · 14 sets" */
    val summary: String
        get() = "${if (items.size == 1) "1 exercise" else "${items.size} exercises"} · ${if (totalSets == 1) "1 set" else "$totalSets sets"}"

    /**
     * What comes next after the sets done so far, or null when the plan is done. Nothing keeps count
     * but the sets themselves: a set counts for the first line of its exercise that isn't full yet,
     * whenever it was done. So a set of something that isn't in the plan puts nothing off track.
     *
     * It is the first line that isn't full, unless the last set was for a line further down that
     * still has sets to go: then the plan stays with that line until it is done. The bench being taken
     * shouldn't mean picking the other exercise again for every set. It is the line that is stayed
     * with, not the exercise: where a plan has an exercise twice, what stands between still comes first.
     */
    fun next(done: List<WorkoutSet>): Next? {
        val last = done.lastOrNull()?.exercise
        var first: Next? = null
        var begun: Next? = null
        walk(done) { item, did ->
            val next = if (did < item.sets) Next(item, did + 1) else null
            if (first == null) first = next
            // The line the last set counted for is the last one of its exercise that has a set
            if (did > 0 && item.exercise == last) begun = next
        }
        return begun ?: first
    }

    /** How many of the plan's sets are done. More sets of an exercise than it asks for don't count. */
    fun setsDone(done: List<WorkoutSet>): Int {
        var total = 0
        walk(done) { _, did -> total += did }
        return total
    }

    /** Goes through the lines in order, with how many of each line's sets are done. */
    private inline fun walk(done: List<WorkoutSet>, line: (PlanItem, Int) -> Unit) {
        val left = done.groupingBy { it.exercise }.eachCount().toMutableMap()
        for (item in items) {
            val did = minOf(left[item.exercise] ?: 0, item.sets)
            left[item.exercise] = (left[item.exercise] ?: 0) - did
            line(item, did)
        }
    }
}

/**
 * The plans as the iPhone app sends them (PlanCode in its Plan.swift). Little endian:
 *
 *   format u8 (1), plans u8, then for each plan:
 *     name length u8, the name in UTF-8, lines u8, then for each line:
 *       exercise u8 (the place in [Exercise], counted from 1), sets u8, reps u8, kilograms times ten u16
 */
object PlanCodec {
    const val FORMAT = 1
    const val MAX_PLANS = 12
    const val MAX_ITEMS = 20
    const val MAX_NAME_BYTES = 40
    private const val ITEM_BYTES = 5

    /** The most room plans can take up. */
    const val MAX_BYTES = 2 + MAX_PLANS * (2 + MAX_NAME_BYTES + MAX_ITEMS * ITEM_BYTES)

    fun crc(bytes: ByteArray): Long = CRC32().apply { update(bytes) }.value

    /**
     * Null for bytes that aren't plans. A newer iPhone app may know exercises this app has no name
     * for yet: those become "Other exercise". A line without sets or reps, and a plan without lines,
     * is left out.
     */
    fun decode(bytes: ByteArray): List<Plan>? {
        if (bytes.size < 2 || bytes.size > MAX_BYTES || bytes[0].toInt() != FORMAT) return null
        var at = 2
        fun u8() = bytes[at++].toInt() and 0xFF
        val plans = ArrayList<Plan>()
        repeat(bytes[1].toInt() and 0xFF) {
            if (at >= bytes.size) return null
            val nameBytes = u8()
            if (at + nameBytes >= bytes.size) return null
            val name = String(bytes, at, nameBytes, Charsets.UTF_8)
            at += nameBytes
            val lines = u8()
            if (at + lines * ITEM_BYTES > bytes.size) return null
            val items = ArrayList<PlanItem>()
            repeat(lines) {
                val exercise = u8()
                val sets = u8()
                val reps = u8()
                val kg = (u8() or (u8() shl 8)) / 10.0
                if (exercise > 0 && sets > 0 && reps > 0) {
                    items += PlanItem(Exercise.entries.getOrNull(exercise - 1) ?: Exercise.OTHER, sets, reps, kg)
                }
            }
            if (items.isNotEmpty()) plans += Plan(name, items)
        }
        return if (at == bytes.size) plans else null
    }

    /** The other way round, for keeping the plan of the workout in progress. */
    fun encode(plans: List<Plan>): ByteArray = ByteArrayOutputStream().apply {
        write(FORMAT)
        write(plans.size)
        for (plan in plans) {
            val name = plan.name.toByteArray(Charsets.UTF_8)
            write(name.size)
            write(name)
            write(plan.items.size)
            for (item in plan.items) {
                val kg = (item.kg * 10).roundToInt().coerceIn(0, 0xFFFF)
                write(item.exercise.ordinal + 1)
                write(item.sets)
                write(item.reps)
                write(kg and 0xFF)
                write(kg shr 8)
            }
        }
    }.toByteArray()
}
