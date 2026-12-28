package com.abuzar.wristlink.health

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

class HealthLinkTest {

    private fun hex(bytes: ByteArray) = bytes.joinToString("") { "%02x".format(it) }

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
