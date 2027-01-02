package com.abuzar.wristlink.health

import android.annotation.SuppressLint
import android.bluetooth.BluetoothDevice
import android.bluetooth.BluetoothGatt
import android.bluetooth.BluetoothGattCharacteristic
import android.bluetooth.BluetoothGattDescriptor
import android.bluetooth.BluetoothGattServer
import android.bluetooth.BluetoothGattServerCallback
import android.bluetooth.BluetoothGattService
import android.bluetooth.BluetoothManager
import android.bluetooth.BluetoothStatusCodes
import android.content.Context
import android.os.SystemClock
import android.util.Log
import com.abuzar.wristlink.tile.TodayTileService
import com.abuzar.wristlink.workout.WorkoutService
import com.abuzar.wristlink.workout.WorkoutStore
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import java.util.concurrent.Executors
import java.util.concurrent.ScheduledFuture
import java.util.concurrent.Semaphore
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicBoolean

/**
 * Hands the watch's readings to the WristLink iPhone app over the same paired Bluetooth link that
 * brings the notifications (see [HealthLinkProtocol]). Every characteristic needs an encrypted
 * link, so only a phone that has been paired with the watch can read anything.
 *
 * The approach (watch as server, one frame in flight) follows galaxy-watch-ios (MIT).
 */
@SuppressLint("MissingPermission")
class HealthLinkServer(private val context: Context, private val db: HealthDb) {

    companion object {
        private const val TAG = "HealthLinkServer"
        private const val PREFS = "wristlink_health_link"
        private const val KEY_LAST_SYNC = "last_sync"
        private const val BATCH = 200
        private const val HINT_EVERY_MS = 30_000L
        private const val SEND_TIMEOUT_S = 5L

        /** Under this name the workout service is told that the iPhone app is watching. */
        private const val LIVE_LISTENER = "iphone"
    }

    private val manager = context.getSystemService(BluetoothManager::class.java)
    private val prefs = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
    private val io = Executors.newSingleThreadScheduledExecutor()
    private val sent = Semaphore(0)

    @Volatile
    private var server: BluetoothGattServer? = null

    @Volatile
    private var data: BluetoothGattCharacteristic? = null

    @Volatile
    private var phone: BluetoothDevice? = null

    // Only touched on the io thread
    private var batch: Byte = 0
    private var outstanding: List<HealthDb.Pending> = emptyList()
    private var maxFrame = 0
    private var lastHintAt = 0L
    private val planTransfer = PlanTransfer()
    private var liveExpiry: ScheduledFuture<*>? = null

    /** Until when the iPhone app wants the workout as it goes, on the clock that only goes forward. 0 for not at all. */
    @Volatile
    private var liveUntil = 0L

    /** A workout state is already in line to be sent. The newest is read when its turn comes, so one is enough. */
    private val liveQueued = AtomicBoolean(false)

    private val _appConnected = MutableStateFlow(false)

    /** The iPhone app is connected and listening. */
    val appConnected: StateFlow<Boolean> = _appConnected.asStateFlow()

    private val _lastSync = MutableStateFlow(prefs.getLong(KEY_LAST_SYNC, 0L))

    /** When the iPhone app last had everything, or 0. */
    val lastSync: StateFlow<Long> = _lastSync.asStateFlow()

    /** A phone's Bluetooth link came up, whichever side started it. */
    var onPhoneLink: ((BluetoothDevice) -> Unit)? = null

    fun open() {
        if (server != null) return
        val opened = runCatching { manager.openGattServer(context, callback) }.getOrNull()
        if (opened == null) {
            Log.w(TAG, "Couldn't open the GATT server")
            return
        }
        val control = BluetoothGattCharacteristic(
            HealthLinkProtocol.CONTROL,
            BluetoothGattCharacteristic.PROPERTY_WRITE,
            BluetoothGattCharacteristic.PERMISSION_WRITE_ENCRYPTED
        )
        val dataChar = BluetoothGattCharacteristic(
            HealthLinkProtocol.DATA,
            BluetoothGattCharacteristic.PROPERTY_NOTIFY,
            BluetoothGattCharacteristic.PERMISSION_READ_ENCRYPTED
        ).apply {
            addDescriptor(
                BluetoothGattDescriptor(
                    HealthLinkProtocol.CCCD,
                    BluetoothGattDescriptor.PERMISSION_READ or BluetoothGattDescriptor.PERMISSION_WRITE_ENCRYPTED
                )
            )
        }
        data = dataChar
        server = opened
        opened.addService(
            BluetoothGattService(HealthLinkProtocol.SERVICE, BluetoothGattService.SERVICE_TYPE_PRIMARY).apply {
                addCharacteristic(control)
                addCharacteristic(dataChar)
            }
        )
    }

    /** Bluetooth went off: the server is gone with it, and has to be opened again. */
    fun close() {
        setPhone(null)
        runCatching { server?.close() }
        server = null
        data = null
    }

    fun shutdown() {
        onPhoneLink = null
        close()
        io.shutdownNow()
    }

    /** New readings were saved: let a listening iPhone app know, which also wakes it in the background. */
    fun hint() = onIo {
        val now = SystemClock.elapsedRealtime()
        if (phone == null || now - lastHintAt < HINT_EVERY_MS) return@onIo
        lastHintAt = now
        send(byteArrayOf(HealthLinkProtocol.HINT, batch))
    }

    private fun setPhone(device: BluetoothDevice?) {
        phone = device
        _appConnected.value = device != null
        if (device == null) {
            endLive() // Nobody is watching any more
            sent.release() // Don't leave a send waiting for a phone that's gone
        }
    }

    /**
     * The iPhone app's live screen wants the workout as it goes, for so many seconds. It is answered at
     * once, with a workout or without, which is also how the app knows this watch app can do it.
     */
    private fun live(seconds: Int) {
        liveExpiry?.cancel(false)
        liveExpiry = null
        if (seconds <= 0) return endLive()
        val lasts = minOf(seconds, HealthLinkProtocol.MAX_LIVE_SECONDS)
        liveUntil = SystemClock.elapsedRealtime() + lasts * 1000L
        // While someone watches, the workout service asks Wear OS for the heart rate every few seconds
        WorkoutService.setLive(LIVE_LISTENER, true)
        liveExpiry = runCatching {
            io.schedule(Runnable { if (SystemClock.elapsedRealtime() >= liveUntil) endLive() }, lasts + 1L, TimeUnit.SECONDS)
        }.getOrNull()
        send(HealthLinkProtocol.liveState(WorkoutService.state.value, System.currentTimeMillis()))
    }

    private fun endLive() {
        liveUntil = 0L
        WorkoutService.setLive(LIVE_LISTENER, false)
    }

    /** The workout changed: pass it on if the iPhone app is watching. */
    fun workoutChanged() {
        if (liveUntil == 0L || phone == null) return
        if (!liveQueued.compareAndSet(false, true)) return
        onIo {
            liveQueued.set(false)
            if (liveUntil != 0L && SystemClock.elapsedRealtime() < liveUntil) {
                send(HealthLinkProtocol.liveState(WorkoutService.state.value, System.currentTimeMillis()))
            }
        }
    }

    private fun onIo(block: () -> Unit) {
        if (io.isShutdown) return
        io.execute { runCatching(block).onFailure { Log.e(TAG, "Health link error", it) } }
    }

    private fun sendNextBatch() {
        val waiting = db.oldest(BATCH)
        outstanding = waiting
        batch++
        if (waiting.isEmpty()) {
            send(byteArrayOf(HealthLinkProtocol.EMPTY, batch))
            val now = System.currentTimeMillis()
            prefs.edit().putLong(KEY_LAST_SYNC, now).apply()
            _lastSync.value = now
            return
        }
        val frames = HealthLinkProtocol.frames(batch, waiting.map { it.record }, maxFrame)
        if (frames == null) {
            Log.w(TAG, "The link's packets are too small ($maxFrame bytes)")
            return
        }
        for (frame in frames) if (!send(frame)) return
    }

    /** Sends one notification and waits until it's out, so the Bluetooth stack never overflows. */
    private fun send(frame: ByteArray): Boolean {
        val target = phone ?: return false
        val characteristic = data ?: return false
        val gatt = server ?: return false
        sent.drainPermits()
        val result = gatt.notifyCharacteristicChanged(target, characteristic, false, frame)
        if (result != BluetoothStatusCodes.SUCCESS) {
            Log.w(TAG, "Notification failed: $result")
            return false
        }
        return sent.tryAcquire(SEND_TIMEOUT_S, TimeUnit.SECONDS) && phone != null
    }

    private fun handle(command: ByteArray) {
        fun u16(at: Int) = (command[at].toInt() and 0xFF) or ((command[at + 1].toInt() and 0xFF) shl 8)
        when {
            command.size >= 3 && command[0] == HealthLinkProtocol.PULL -> {
                maxFrame = u16(1)
                db.highestType = if (command.size >= 4) command[3] else HealthRecord.TYPE_SLEEP
                // Every time, and first: the iPhone app takes a request answered without this for a watch
                // app from before plans. It may start anew over a link that stayed up, so nothing here
                // can tell when it last heard.
                reportPlans()
                sendNextBatch()
            }
            command.size >= 4 && command[0] == HealthLinkProtocol.ACK -> {
                if (command[1] == batch && u16(2) == outstanding.size) db.delete(outstanding)
                outstanding = emptyList()
                sendNextBatch()
            }
            command.size >= 6 && command[0] == HealthLinkProtocol.SCORE -> {
                val percent = command[1].toInt() and 0xFF
                val day = u16(2) or (u16(4) shl 16)
                if (percent in 1..100) {
                    WorkoutStore(context).setRecovery(day.toLong(), percent)
                    TodayTileService.requestUpdate(context)
                }
            }
            command.size >= 2 && command[0] == HealthLinkProtocol.LIVE -> live(command[1].toInt() and 0xFF)
            command.size >= 2 && command[0] == HealthLinkProtocol.PLANS -> planTransfer.piece(command, SystemClock.elapsedRealtime())
            command.size >= 8 && command[0] == HealthLinkProtocol.PLANS_END -> {
                val plans = planTransfer.end(command)
                if (plans == null || !WorkoutStore(context).setPlans(plans)) Log.w(TAG, "The plans didn't arrive whole")
                // Said either way: after a failure it still names the old plans, so the iPhone app knows
                reportPlans()
            }
        }
    }

    private fun reportPlans() {
        send(HealthLinkProtocol.plansState(WorkoutStore(context).plansCrc()))
    }

    private val callback = object : BluetoothGattServerCallback() {
        override fun onConnectionStateChange(device: BluetoothDevice, status: Int, newState: Int) {
            if (newState == BluetoothGatt.STATE_CONNECTED) {
                onPhoneLink?.invoke(device)
            } else if (newState == BluetoothGatt.STATE_DISCONNECTED && phone?.address == device.address) {
                setPhone(null)
            }
        }

        override fun onDescriptorReadRequest(
            device: BluetoothDevice, requestId: Int, offset: Int, descriptor: BluetoothGattDescriptor
        ) {
            val on = phone?.address == device.address
            val value = if (on) BluetoothGattDescriptor.ENABLE_NOTIFICATION_VALUE
            else BluetoothGattDescriptor.DISABLE_NOTIFICATION_VALUE
            server?.sendResponse(device, requestId, BluetoothGatt.GATT_SUCCESS, 0, value)
        }

        override fun onDescriptorWriteRequest(
            device: BluetoothDevice, requestId: Int, descriptor: BluetoothGattDescriptor,
            preparedWrite: Boolean, responseNeeded: Boolean, offset: Int, value: ByteArray
        ) {
            if (descriptor.uuid == HealthLinkProtocol.CCCD) {
                val on = value.isNotEmpty() && value[0].toInt() and 1 == 1
                Log.i(TAG, "iPhone app ${if (on) "connected" else "left"}")
                setPhone(if (on) device else null)
            }
            if (responseNeeded) server?.sendResponse(device, requestId, BluetoothGatt.GATT_SUCCESS, 0, null)
        }

        override fun onCharacteristicWriteRequest(
            device: BluetoothDevice, requestId: Int, characteristic: BluetoothGattCharacteristic,
            preparedWrite: Boolean, responseNeeded: Boolean, offset: Int, value: ByteArray
        ) {
            if (responseNeeded) server?.sendResponse(device, requestId, BluetoothGatt.GATT_SUCCESS, 0, null)
            if (characteristic.uuid == HealthLinkProtocol.CONTROL && device.address == phone?.address) {
                onIo { handle(value) }
            }
        }

        override fun onNotificationSent(device: BluetoothDevice, status: Int) = sent.release()
    }
}
