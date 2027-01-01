package com.abuzar.wristlink.workout

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

class PlanTest {

    private fun bytes(hex: String) = hex.chunked(2).map { it.toInt(16).toByte() }.toByteArray()
    private fun hex(bytes: ByteArray) = bytes.joinToString("") { "%02x".format(it) }

    /** The same bytes as in the iPhone app's ProtocolChecks.swift. Change both together. */
    private val sent = "01020850757368206461790301040a580202030ca90104030f00000e4c65677320e28093206865617679020b0505e8034d0208c800"

    @Test
    fun `the iPhone app's plans are read`() {
        val plans = PlanCodec.decode(bytes(sent))!!
        assertEquals(
            listOf(
                Plan(
                    "Push day",
                    listOf(
                        PlanItem(Exercise.BENCH_PRESS, 4, 10, 60.0), PlanItem(Exercise.INCLINE_PRESS, 3, 12, 42.5),
                        PlanItem(Exercise.PUSH_UP, 3, 15)
                    )
                ),
                // Its second line is exercise 77, which a newer iPhone app may know and this app doesn't
                Plan("Legs \u2013 heavy", listOf(PlanItem(Exercise.SQUAT, 5, 5, 100.0), PlanItem(Exercise.OTHER, 2, 8, 20.0)))
            ),
            plans
        )
        assertEquals(4177582460L, PlanCodec.crc(bytes(sent)))
        assertEquals("3 exercises · 10 sets", plans[0].summary)
        assertEquals("1 exercise · 1 set", Plan("", listOf(PlanItem(Exercise.SQUAT, 1, 5))).summary)
    }

    @Test
    fun `what isn't plans is refused`() {
        assertNull(PlanCodec.decode(ByteArray(0)))
        assertNull(PlanCodec.decode(bytes("0200"))) // Another layout
        assertNull(PlanCodec.decode(bytes(sent).copyOf(40))) // Cut short
        assertNull(PlanCodec.decode(bytes(sent) + 0.toByte())) // Something left over
        assertNull(PlanCodec.decode(ByteArray(PlanCodec.MAX_BYTES + 1).also { it[0] = 1 }))
        // No plans at all is an answer too: the iPhone app's were all deleted
        assertEquals(emptyList<Plan>(), PlanCodec.decode(bytes("0100")))
    }

    @Test
    fun `a line without sets or reps is left out, and so is a plan without lines`() {
        // "A" with one line of no sets, then "B" with a good line and one of no reps
        val plans = PlanCodec.decode(bytes("0102" + "014101" + "01000a0000" + "014202" + "02030a0000" + "0303000000"))
        assertEquals(listOf(Plan("B", listOf(PlanItem(Exercise.INCLINE_PRESS, 3, 10)))), plans)
    }

    @Test
    fun `a plan is written as it was read`() {
        val one = "01010850757368206461790301040a580202030ca90104030f0000"
        assertEquals(one, hex(PlanCodec.encode(PlanCodec.decode(bytes(one))!!)))
    }

    @Test
    fun `the next set comes from the sets that are done`() {
        val bench = Exercise.BENCH_PRESS
        val pull = Exercise.LAT_PULLDOWN
        val plan = Plan("Push", listOf(PlanItem(bench, 3, 10, 60.0), PlanItem(pull, 2, 12, 45.0)))
        fun sets(vararg of: Exercise?) = of.map { WorkoutSet(10, it) }

        assertEquals(5, plan.totalSets)
        assertEquals(Plan.Next(plan.items[0], 1), plan.next(emptyList()))
        assertEquals("Bench press 2/3", plan.next(sets(bench))!!.text)
        // A set of something that isn't in the plan, or of nothing named, puts nothing off track
        assertEquals(Plan.Next(plan.items[0], 2), plan.next(sets(pull, bench, Exercise.SQUAT, null)))
        assertEquals(2, plan.setsDone(sets(pull, bench, Exercise.SQUAT, null)))
        assertEquals(Plan.Next(plan.items[1], 2), plan.next(sets(bench, bench, bench, pull)))
        // An exercise from further down, started first: the plan stays with it until it is done, then goes back up
        assertEquals(Plan.Next(plan.items[1], 2), plan.next(sets(pull)))
        assertEquals(Plan.Next(plan.items[0], 1), plan.next(sets(pull, pull)))
        assertEquals(Plan.Next(plan.items[0], 2), plan.next(sets(pull, bench)))
        assertEquals(Plan.Next(plan.items[1], 2), plan.next(sets(bench, pull)))
        // More sets than a line asks for don't count for anything else
        assertEquals(Plan.Next(plan.items[1], 1), plan.next(sets(bench, bench, bench, bench, bench)))
        assertEquals(3, plan.setsDone(sets(bench, bench, bench, bench, bench)))
        assertNull(plan.next(sets(bench, bench, bench, pull, pull)))
        assertEquals(5, plan.setsDone(sets(bench, bench, bench, pull, pull)))
    }

    @Test
    fun `an exercise that comes twice in a plan is counted line by line`() {
        val bench = Exercise.BENCH_PRESS
        val plan = Plan(" ", listOf(PlanItem(bench, 2, 5), PlanItem(Exercise.SQUAT, 1, 5), PlanItem(bench, 2, 8)))
        fun sets(vararg of: Exercise) = of.map { WorkoutSet(5, it) }

        assertEquals("Plan", plan.title)
        // The first two sets fill the first line: what stands between comes before the exercise's second line
        assertEquals(Plan.Next(plan.items[1], 1), plan.next(sets(bench, bench)))
        assertEquals(Plan.Next(plan.items[2], 1), plan.next(sets(bench, bench, Exercise.SQUAT)))
        // A third set right away is a start on the second line, which the plan then stays with
        assertEquals(Plan.Next(plan.items[2], 2), plan.next(sets(bench, bench, bench)))
        assertEquals(Plan.Next(plan.items[1], 1), plan.next(sets(bench, bench, bench, bench)))
        assertEquals(Plan.Next(plan.items[2], 2), plan.next(sets(bench, bench, bench, Exercise.SQUAT)))
        assertNull(plan.next(sets(bench, bench, Exercise.SQUAT, bench, bench)))
    }
}
