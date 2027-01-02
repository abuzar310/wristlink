package com.abuzar.wristlink.health

import android.content.ContentValues
import android.content.Context
import android.database.sqlite.SQLiteDatabase
import android.database.sqlite.SQLiteOpenHelper
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow

/**
 * Readings waiting to go to the iPhone. A reading is deleted only after the iPhone has said it
 * stored it, so nothing is lost when the phone is away or the watch restarts.
 */
class HealthDb private constructor(context: Context) :
    SQLiteOpenHelper(context.applicationContext, "health.db", null, 1) {

    class Pending(val id: Long, val record: HealthRecord)

    /**
     * The highest record type the iPhone app can store, as it says each time it asks. Newer ones wait
     * here, and aren't counted in [pending].
     */
    @Volatile
    var highestType: Byte = HealthRecord.TYPE_SLEEP
        @Synchronized set(value) {
            field = value
            refreshCount()
        }

    private val _pending = MutableStateFlow(0)

    /** How many readings are waiting. */
    val pending: StateFlow<Int> = _pending.asStateFlow()

    override fun onCreate(db: SQLiteDatabase) {
        db.execSQL(
            "CREATE TABLE reading (id INTEGER PRIMARY KEY AUTOINCREMENT, type INTEGER NOT NULL, " +
                "start INTEGER NOT NULL, stop INTEGER NOT NULL, value REAL NOT NULL)"
        )
    }

    override fun onUpgrade(db: SQLiteDatabase, oldVersion: Int, newVersion: Int) = Unit

    @Synchronized
    fun add(records: List<HealthRecord>) {
        if (records.isEmpty()) return
        val db = writableDatabase
        db.beginTransaction()
        try {
            for (r in records) {
                db.insert("reading", null, ContentValues().apply {
                    put("type", r.type.toInt())
                    put("start", r.startMs)
                    put("stop", r.endMs)
                    put("value", r.value)
                })
            }
            // A phone that stays away for weeks must not fill the watch up. Workouts are few, and stay.
            db.delete(
                "reading",
                "stop < ? AND (type < ${HealthRecord.TYPE_WORKOUT} OR type IN (${HealthRecord.TYPE_DAY_CALORIES}, ${HealthRecord.TYPE_DAY_LOAD}))",
                arrayOf((System.currentTimeMillis() - KEEP_MS).toString())
            )
            db.setTransactionSuccessful()
        } finally {
            db.endTransaction()
        }
        refreshCount()
    }

    /**
     * A day's total so far, such as its calories. It takes the place of the one waiting for the same
     * day, so a phone that is away all day gets one record for the day, not one for every change.
     */
    @Synchronized
    fun setDayTotal(type: Byte, dayStartMs: Long, atMs: Long, value: Double) {
        if (value <= 0 || !value.isFinite() || atMs < dayStartMs) return
        val db = writableDatabase
        db.beginTransaction()
        try {
            db.delete("reading", "type = ? AND start = ?", arrayOf(type.toString(), dayStartMs.toString()))
            db.insert("reading", null, ContentValues().apply {
                put("type", type.toInt())
                put("start", dayStartMs)
                put("stop", atMs)
                put("value", value)
            })
            db.setTransactionSuccessful()
        } finally {
            db.endTransaction()
        }
        refreshCount()
    }

    /** The oldest readings the iPhone app can store, up to [max]. */
    @Synchronized
    fun oldest(max: Int): List<Pending> =
        readableDatabase.rawQuery(
            "SELECT id, type, start, stop, value FROM reading WHERE type <= $highestType ORDER BY id LIMIT $max", null
        ).use { c ->
            buildList {
                while (c.moveToNext()) {
                    add(Pending(c.getLong(0), HealthRecord(c.getInt(1).toByte(), c.getLong(2), c.getLong(3), c.getDouble(4))))
                }
            }
        }

    @Synchronized
    fun delete(readings: List<Pending>) {
        if (readings.isEmpty()) return
        writableDatabase.delete("reading", "id IN (${readings.joinToString(",") { it.id.toString() }})", null)
        refreshCount()
    }

    private fun refreshCount() {
        _pending.value = readableDatabase.rawQuery("SELECT COUNT(*) FROM reading WHERE type <= $highestType", null)
            .use { if (it.moveToFirst()) it.getInt(0) else 0 }
    }

    companion object {
        private const val KEEP_MS = 21L * 24 * 60 * 60 * 1000

        @Volatile
        private var instance: HealthDb? = null

        fun get(context: Context): HealthDb =
            instance ?: synchronized(this) {
                instance ?: HealthDb(context).also {
                    it.refreshCount()
                    instance = it
                }
            }
    }
}
