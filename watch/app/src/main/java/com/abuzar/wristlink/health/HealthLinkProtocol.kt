package com.abuzar.wristlink.health

import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.util.UUID
import java.util.zip.CRC32

/**
 * How the iPhone app fetches readings. The watch is the GATT server. Everything is little endian,
 * and the iPhone app's Protocol.swift mirrors this file.
 *
 * iPhone to watch (CONTROL):
 *   0x01 PULL [maxFrame u16][highest u8]
 *                                   send me what's waiting, in notifications of at most maxFrame bytes.
 *                                   highest is the highest record type the iPhone app knows; the first
 *                                   versions leave it out and know up to sleep. Newer types wait here,
 *                                   because an app that doesn't know them would confirm and lose them.
 *                                   So a new type needs a number above every one used so far, 51 being
 *                                   the highest now: the numbers left out in between can't be used.
 *   0x02 ACK  [batch u8][count u16] stored safely: delete them and send the next batch
 *   0x03 SCORE [percent u8][day i32] the recovery for a day, counted from 1970
 * Watch to iPhone (DATA, notifications):
 *   0x10 RECORDS [batch u8][records, 21 bytes each]
 *   0x11 END     [batch u8][count u16][crc32 u32 over the batch's record bytes]
 *   0x12 EMPTY   [batch u8]         nothing (more) waiting
 *   0x13 HINT    [batch u8]         new readings are waiting
 */
object HealthLinkProtocol {
    val SERVICE: UUID = UUID.fromString("521b7443-b550-4dd7-849e-a08623dd0301")
    val CONTROL: UUID = UUID.fromString("521b7443-b550-4dd7-849e-a08623dd0302")
    val DATA: UUID = UUID.fromString("521b7443-b550-4dd7-849e-a08623dd0303")
    val CCCD: UUID = UUID.fromString("00002902-0000-1000-8000-00805f9b34fb")

    const val PULL: Byte = 0x01
    const val ACK: Byte = 0x02
    const val SCORE: Byte = 0x03

    const val RECORDS: Byte = 0x10
    const val END: Byte = 0x11
    const val EMPTY: Byte = 0x12
    const val HINT: Byte = 0x13

    private const val HEADER = 2

    /** The smallest frame that still carries a record, and the most a BLE notification can hold. */
    private val FRAME_RANGE = (HEADER + HealthRecord.SIZE)..512

    /** The frames for one batch, or null when a record can't fit in [maxFrame]. */
    fun frames(batch: Byte, records: List<HealthRecord>, maxFrame: Int): List<ByteArray>? {
        if (maxFrame < FRAME_RANGE.first) return null
        val perFrame = (maxFrame.coerceAtMost(FRAME_RANGE.last) - HEADER) / HealthRecord.SIZE
        val crc = CRC32()
        val frames = records.chunked(perFrame).map { chunk ->
            val body = ByteArray(chunk.size * HealthRecord.SIZE)
            chunk.forEachIndexed { i, r -> r.encode().copyInto(body, i * HealthRecord.SIZE) }
            crc.update(body)
            byteArrayOf(RECORDS, batch) + body
        }
        val end = ByteBuffer.allocate(8).order(ByteOrder.LITTLE_ENDIAN)
            .put(END).put(batch).putShort(records.size.toShort()).putInt(crc.value.toInt()).array()
        return frames + end
    }
}
