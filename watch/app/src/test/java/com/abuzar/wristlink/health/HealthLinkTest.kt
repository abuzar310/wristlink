package com.abuzar.wristlink.health

import com.abuzar.wristlink.workout.Effort
import com.abuzar.wristlink.workout.Exercise
import com.abuzar.wristlink.workout.PlanCodec
import com.abuzar.wristlink.workout.Workout
import com.abuzar.wristlink.workout.WorkoutKind
import com.abuzar.wristlink.workout.WorkoutSet
import com.abuzar.wristlink.workout.WorkoutState
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test
import java.nio.ByteBuffer
import java.nio.ByteOrder

class HealthLinkTest {

    private fun hex(bytes: ByteArray) = bytes.joinToString("") { "%02x".format(it) }
    private fun bytes(hex: String) = hex.chunked(2).map { it.toInt(16).toByte() }.toByteArray()

    /** The same bytes are checked in the iPhone app's ProtocolChecks.swift. Change both together. */
    @Test
    fun `frames match the bytes the iPhone app expects`() {
        val records = listOf(
            HealthRecord(HealthRecord.TYPE_HEART_RATE, 1_767_000_000_000, 1_767_000_000_000, 72.5),
            HealthRecord(HealthRecord.TYPE_STEPS, 1_767_000_000_000, 1_767_000_300_000, 321.0)
        )
        val frames = HealthLinkProtocol.frames(7, records, 60)!!.map(::hex)
        assertEquals(
            listOf(
                "100701004668699b010000004668699b0100000000914202004668699b010000e0d96c699b0100000080a043",
                "1107020006601874"
            ),
            frames
        )
    }

    /** Also in ProtocolChecks.swift. */
    @Test
    fun `a workout is sent as records the iPhone app expects, without zeros`() {
        val start = 1_767_000_000_000
        val workout = Workout(
            WorkoutKind.STRENGTH, start, start + 1_800_000, 1_700_000, 212.5, 128, null,
            listOf(600_000, 0, 300_000, 0, 0), 25.0, listOf(WorkoutSet(12), WorkoutSet(10))
        )
        val end = start + 1_800_000
        val expected = listOf(32 to 1.0, 33 to 1700.0, 34 to 212.5, 35 to 128.0, 37 to 25.0, 41 to 600.0, 43 to 300.0, 48 to 12.0)
            .map { (type, value) -> HealthRecord(type.toByte(), start, end, value) } + HealthRecord(48, start + 1, end, 10.0)
        assertEquals(expected, workout.records())
        assertEquals(
            listOf(
                "100920004668699b01000040bd83699b0100000000803f21004668699b01000040bd83699b0100000080d44422004668699b01000040bd83699b0100000080544323004668699b01000040bd83699b0100000000004325004668699b0100004" +
                    "0bd83699b0100000000c84129004668699b01000040bd83699b010000000016442b004668699b01000040bd83699b0100000000964330004668699b01000040bd83699b0100000000404130014668699b01000040bd83699b01000000002041",
                "110909003cb0db32"
            ),
            HealthLinkProtocol.frames(9, workout.records(), 512)!!.map(::hex)
        )
    }

    /** Also in ProtocolChecks.swift. */
    @Test
    fun `a set's exercise and weight follow its reps, and are left out when not known`() {
        val start = 1_767_000_000_000
        val end = start + 1_800_000
        val workout = Workout(
            WorkoutKind.STRENGTH, start, end, 1_700_000, null, null, null, List(5) { 0L }, 0.0,
            listOf(
                WorkoutSet(12, Exercise.BENCH_PRESS, 60.0), WorkoutSet(10, Exercise.BENCH_PRESS, 62.5),
                WorkoutSet(15, Exercise.PUSH_UP)
            )
        )
        val expected = listOf(32 to 1.0, 33 to 1700.0).map { (type, value) -> HealthRecord(type.toByte(), start, end, value) } +
            listOf(
                Triple(48, 0, 12.0), Triple(49, 0, 1.0), Triple(50, 0, 60.0),
                Triple(48, 1, 10.0), Triple(49, 1, 1.0), Triple(50, 1, 62.5),
                Triple(48, 2, 15.0), Triple(49, 2, 4.0)
            ).map { (type, set, value) -> HealthRecord(type.toByte(), start + set, end, value) }
        assertEquals(expected, workout.records())
        assertEquals(
            listOf(
                "100320004668699b01000040bd83699b0100000000803f21004668699b01000040bd83699b0100000080d44430004668699b01000040bd83699b0100000000404131004668699b01000040bd83699b0100000000803f32004668699b01000040bd83699b01000000007042300146" +
                    "68699b01000040bd83699b0100000000204131014668699b01000040bd83699b0100000000803f32014668699b01000040bd83699b01000000007a4230024668699b01000040bd83699b0100000000704131024668699b01000040bd83699b01000000008040",
                "11030a0045358663"
            ),
            HealthLinkProtocol.frames(3, workout.records(), 512)!!.map(::hex)
        )
    }

    /** Also in ProtocolChecks.swift. */
    @Test
    fun `the day's calories start at its midnight`() {
        val day = HealthRecord(HealthRecord.TYPE_DAY_CALORIES, 1_766_966_400_000, 1_767_000_000_000, 1480.0)
        assertEquals(
            listOf("100433009467679b010000004668699b0100000000b944", "1104010016c74316"),
            HealthLinkProtocol.frames(4, listOf(day), 182)!!.map(::hex)
        )
    }

    /** Also in ProtocolChecks.swift. */
    @Test
    fun `what the heart did outside workouts is a day's total too, and the highest type`() {
        val day = HealthRecord(HealthRecord.TYPE_DAY_LOAD, 1_766_966_400_000, 1_767_000_000_000, 86.0)
        assertEquals(
            listOf("100534009467679b010000004668699b0100000000ac42", "110501006f0272a1"),
            HealthLinkProtocol.frames(5, listOf(day), 182)!!.map(::hex)
        )
        assertEquals(52, HealthRecord.TYPE_DAY_LOAD.toInt())
        assertEquals(HealthRecord.TYPE_DAY_LOAD, HealthRecord.HIGHEST_TYPE)
    }

    /** The same writes as in ProtocolChecks.swift, which makes them from the same plans. */
    @Test
    fun `plans come in pieces, and count only when all of them are right`() {
        val pieces = listOf(
            "040501020850757368206461790301040a580202030ca90104030f00000e4c65677320e280932068",
            "040565617679020b0505e8034d0208c800"
        ).map(::bytes)
        val end = bytes("050535007cd900f9")
        val transfer = PlanTransfer()
        var now = 1_000_000L
        fun send(vararg commands: ByteArray) = commands.forEach { transfer.piece(it, now++) }

        send(*pieces.toTypedArray())
        val whole = transfer.end(end)!!
        assertEquals(
            "01020850757368206461790301040a580202030ca90104030f00000e4c65677320e28093206865617679020b0505e8034d0208c800",
            hex(whole)
        )
        assertEquals(listOf("Push day", "Legs \u2013 heavy"), PlanCodec.decode(whole)!!.map { it.name })

        assertNull("an end with nothing before it", transfer.end(end))
        send(pieces[0])
        assertNull("a piece missing", transfer.end(end))
        send(*pieces.toTypedArray())
        assertNull("the end of another transfer", transfer.end(bytes("050635007cd900f9")))
        send(*pieces.toTypedArray())
        assertNull("a wrong checksum", transfer.end(bytes("050535007cd900f8")))
        // A transfer that was broken off doesn't spoil the one after it
        send(bytes("0404ffff"))
        send(*pieces.toTypedArray())
        assertEquals(hex(whole), hex(transfer.end(end)!!))
        // Not even one with the same number: the iPhone app counts from the start again when it is started anew
        send(pieces[0])
        now += 60_000
        send(*pieces.toTypedArray())
        assertEquals(hex(whole), hex(transfer.end(end)!!))

        // More than plans can take up isn't kept, even when its own end matches it
        val much = ByteArray(20 * 180)
        repeat(20) { send(byteArrayOf(HealthLinkProtocol.PLANS, 9) + ByteArray(180)) }
        val endOfMuch = ByteBuffer.allocate(8).order(ByteOrder.LITTLE_ENDIAN)
            .put(HealthLinkProtocol.PLANS_END).put(9.toByte()).putShort(much.size.toShort()).putInt(PlanCodec.crc(much).toInt()).array()
        assertNull(transfer.end(endOfMuch))

        assertEquals("147cd900f9", hex(HealthLinkProtocol.plansState(4177582460L)))
        assertEquals("1400000000", hex(HealthLinkProtocol.plansState(0)))
    }

    /** The same bytes as in the iPhone app's ProtocolChecks.swift. Change both together. */
    @Test
    fun `the workout as it goes is one small frame`() {
        val going = WorkoutState(
            WorkoutState.Phase.ACTIVE, WorkoutKind.STRENGTH, startMs = 1_767_000_000_000, heartRate = 146, averageHeartRate = 128,
            maxHeartRate = 171, calories = 212.4, load = 95.6, sets = List(4) { WorkoutSet(10, Exercise.BENCH_PRESS, 60.0) },
            loadBefore = 48.7, target = Effort.target(74), activeMs = 1_934_000, limit = 195
        )
        // Going, strength, 146 in zone 3, 32:14, 212 kcal, effort 7.4 and 10.1 for the day, 4 sets, 128 and 171, 195, 13 to 16
        assertEquals("15020192038e070000d4004a650480abc30d10", hex(HealthLinkProtocol.liveState(going, 1_767_000_000_000 + 2_000_000)))
        // A pause says so, and the time stands still
        val paused = going.copy(phase = WorkoutState.Phase.PAUSED, heartRate = null, checkpointMs = 1_767_000_000_000)
        assertEquals("15030100008e070000d4004a650480abc30d10", hex(HealthLinkProtocol.liveState(paused, 1_767_000_000_000 + 2_500_000)))
        // While it runs, the time is counted on from the last word of Wear OS
        val running = going.copy(checkpointMs = 1_767_000_000_000)
        assertEquals("15020192039007", hex(HealthLinkProtocol.liveState(running, 1_767_000_000_000 + 2_000)).take(14))
        // Without a workout there is only that to say
        assertEquals("15" + "00".repeat(18), hex(HealthLinkProtocol.liveState(WorkoutState(), 1_767_000_000_000)))
        assertEquals(19, HealthLinkProtocol.liveState(going, 0).size)
    }

    @Test
    fun `records are split over frames that fit the link`() {
        val records = List(50) { HealthRecord(HealthRecord.TYPE_STEPS, it * 1000L, it * 1000L + 500, 1.0) }
        val frames = HealthLinkProtocol.frames(1, records, 182)!!
        assertEquals(8, frames.size) // 8 records a frame: 7 frames, plus the end
        assertEquals(true, frames.all { it.size <= 182 })
        assertEquals(50, frames.dropLast(1).sumOf { (it.size - 2) / HealthRecord.SIZE })
    }

    @Test
    fun `a link too small for one record is refused`() {
        assertNull(HealthLinkProtocol.frames(1, listOf(HealthRecord(1, 0, 0, 1.0)), 20))
    }

    @Test
    fun `heart rate is averaged per minute and steps are summed per five minutes`() {
        val minute = 60_000L
        val compact = HealthRecord.compact(
            listOf(
                HealthRecord(HealthRecord.TYPE_HEART_RATE, 1000, 1000, 60.0),
                HealthRecord(HealthRecord.TYPE_HEART_RATE, 2000, 2000, 80.0),
                HealthRecord(HealthRecord.TYPE_HEART_RATE, 2 * minute, 2 * minute, 90.0),
                HealthRecord(HealthRecord.TYPE_HEART_RATE, 2 * minute + 1, 2 * minute + 1, 0.0), // Off the wrist
                HealthRecord(HealthRecord.TYPE_STEPS, 0, minute, 10.0),
                HealthRecord(HealthRecord.TYPE_STEPS, minute, 2 * minute, 15.0),
                HealthRecord(HealthRecord.TYPE_STEPS, 6 * minute, 7 * minute, 5.0)
            )
        )
        assertEquals(listOf(70.0, 90.0), compact.filter { it.type == HealthRecord.TYPE_HEART_RATE }.map { it.value })
        assertEquals(
            listOf(HealthRecord(HealthRecord.TYPE_STEPS, 0, 2 * minute, 25.0), HealthRecord(HealthRecord.TYPE_STEPS, 6 * minute, 7 * minute, 5.0)),
            compact.filter { it.type == HealthRecord.TYPE_STEPS }
        )
    }
}
