package com.abuzar.wristlink.health

import com.abuzar.wristlink.workout.Effort
import com.abuzar.wristlink.workout.PlanCodec
import com.abuzar.wristlink.workout.WorkoutState
import java.io.ByteArrayOutputStream
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.util.UUID
import java.util.zip.CRC32
import kotlin.math.roundToInt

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
 *                                   So a new type needs a number above every one used so far, 52 being
 *                                   the highest now: the numbers left out in between can't be used.
 *   0x02 ACK  [batch u8][count u16] stored safely: delete them and send the next batch
 *   0x03 SCORE [percent u8][day i32] the recovery for a day, counted from 1970
 *   0x04 PLANS [transfer u8][bytes] a piece of the workout plans ([PlanCodec] has their layout), cut to
 *                                   fit one write. Pieces with the same transfer number follow each other.
 *   0x05 PLANS_END [transfer u8][length u16][crc32 u32 over all the pieces]
 *                                   that was all: keep them in place of the plans here, then say PLANS_STATE
 *   0x06 LIVE [seconds u8]          the iPhone app's live screen is up: say LIVE_STATE now, and again whenever
 *                                   the workout changes, for so many seconds (60 at most, 0 to stop). The app
 *                                   asks again before they are over, so a screen that went away without a word
 *                                   stops costing battery by itself. Versions before this ignore it.
 * Watch to iPhone (DATA, notifications):
 *   0x10 RECORDS [batch u8][records, 21 bytes each]
 *   0x11 END     [batch u8][count u16][crc32 u32 over the batch's record bytes]
 *   0x12 EMPTY   [batch u8]         nothing (more) waiting
 *   0x13 HINT    [batch u8]         new readings are waiting
 *   0x14 PLANS_STATE [crc32 u32]    the checksum of the plans kept here, 0 for none. Said after every
 *                                   PLANS_END, and in answer to every PULL, before its records. That is
 *                                   how the iPhone app knows whether to send its plans, and that this app
 *                                   takes them: versions before plans never say it, and ignore PLANS. It
 *                                   has to come with every PULL, because the iPhone app reads a PULL
 *                                   answered without it as an old watch app.
 *   0x15 LIVE_STATE [phase u8][kind u8][heart rate u8][zone u8][seconds u32][kcal u16][effort u8][day effort u8]
 *                   [sets u8][average u8][highest u8][limit u8][target from u8][target to u8]
 *                                   the workout as it is now, only while LIVE holds. Phase is 0 for no
 *                                   workout (the rest is then 0 too), 1 starting, 2 going, 3 paused. Kind is
 *                                   the place in WorkoutKind counted from 1. A heart rate of 0 is none right
 *                                   now. The efforts are times ten, the limit is the highest heart rate the
 *                                   zones go by, and a target of 0 to 0 is none. It is not a record: nothing
 *                                   is stored or confirmed, and the newest one replaces the one before.
 */
object HealthLinkProtocol {
    val SERVICE: UUID = UUID.fromString("521b7443-b550-4dd7-849e-a08623dd0301")
    val CONTROL: UUID = UUID.fromString("521b7443-b550-4dd7-849e-a08623dd0302")
    val DATA: UUID = UUID.fromString("521b7443-b550-4dd7-849e-a08623dd0303")
    val CCCD: UUID = UUID.fromString("00002902-0000-1000-8000-00805f9b34fb")

    const val PULL: Byte = 0x01
    const val ACK: Byte = 0x02
    const val SCORE: Byte = 0x03
    const val PLANS: Byte = 0x04
    const val PLANS_END: Byte = 0x05
    const val LIVE: Byte = 0x06

    const val RECORDS: Byte = 0x10
    const val END: Byte = 0x11
    const val EMPTY: Byte = 0x12
    const val HINT: Byte = 0x13
    const val PLANS_STATE: Byte = 0x14
    const val LIVE_STATE: Byte = 0x15

    /** The longest the iPhone app can ask for the workout as it goes, in seconds. */
    const val MAX_LIVE_SECONDS = 60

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

    fun plansState(crc: Long): ByteArray =
        ByteBuffer.allocate(5).order(ByteOrder.LITTLE_ENDIAN).put(PLANS_STATE).putInt(crc.toInt()).array()

    /** The workout as it is at [nowMs], as a LIVE_STATE frame. Small enough for any link. */
    fun liveState(s: WorkoutState, nowMs: Long): ByteArray {
        fun u8(value: Int) = value.coerceIn(0, 255).toByte()
        val frame = ByteBuffer.allocate(19).order(ByteOrder.LITTLE_ENDIAN).put(LIVE_STATE)
        val phase = when (s.phase) {
            WorkoutState.Phase.NONE -> return frame.array()
            WorkoutState.Phase.STARTING -> 1
            WorkoutState.Phase.ACTIVE -> 2
            WorkoutState.Phase.PAUSED -> 3
        }
        return frame
            .put(u8(phase)).put(u8(s.kind.ordinal + 1)).put(u8(s.heartRate ?: 0)).put(u8(s.zone))
            .putInt((s.elapsedMs(nowMs) / 1000).coerceIn(0, Int.MAX_VALUE.toLong()).toInt())
            .putShort((s.calories?.roundToInt() ?: 0).coerceIn(0, 0xFFFF).toShort())
            .put(u8((Effort.score(s.load) * 10).roundToInt())).put(u8((s.dayEffort * 10).roundToInt()))
            .put(u8(s.sets.size)).put(u8(s.averageHeartRate ?: 0)).put(u8(s.maxHeartRate ?: 0)).put(u8(s.limit))
            .put(u8(s.target?.from?.toInt() ?: 0)).put(u8(s.target?.to?.toInt() ?: 0))
            .array()
    }
}

/** Puts the pieces of the plans back together as they come from the iPhone app. */
class PlanTransfer {
    private var transfer = -1
    private var tooLong = false
    private var lastPieceAt = 0L
    private val bytes = ByteArrayOutputStream()

    /**
     * A PLANS command, and when it came, on a clock that only goes forward. The pieces of a transfer
     * follow each other within moments. One that comes long after the last belongs to a new transfer,
     * whatever its number: the iPhone app counts its transfers from the start each time it is started,
     * so a transfer that broke off must not be carried on by a later one that happens to have its number.
     */
    fun piece(command: ByteArray, atMs: Long) {
        if (command.size < 2) return
        val number = command[1].toInt() and 0xFF
        if (number != transfer || atMs - lastPieceAt > STALE_MS) {
            transfer = number
            tooLong = false
            bytes.reset()
        }
        lastPieceAt = atMs
        // More than plans can take up isn't plans, and needn't be kept to know that
        if (bytes.size() + command.size - 2 > PlanCodec.MAX_BYTES) tooLong = true
        else bytes.write(command, 2, command.size - 2)
    }

    /**
     * A PLANS_END command: all the bytes, or null if a piece went missing or got damaged. The next
     * transfer starts afresh either way.
     */
    fun end(command: ByteArray): ByteArray? {
        val whole = bytes.toByteArray()
        val ours = command.size >= 8 && !tooLong && (command[1].toInt() and 0xFF) == transfer
        transfer = -1
        tooLong = false
        bytes.reset()
        if (!ours) return null
        val sizes = ByteBuffer.wrap(command, 2, 6).order(ByteOrder.LITTLE_ENDIAN)
        val length = sizes.short.toInt() and 0xFFFF
        val crc = sizes.int.toLong() and 0xFFFFFFFFL
        return whole.takeIf { it.size == length && PlanCodec.crc(it) == crc }
    }

    private companion object {
        const val STALE_MS = 30_000L
    }
}
