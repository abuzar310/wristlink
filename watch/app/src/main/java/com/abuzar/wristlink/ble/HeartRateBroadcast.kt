package com.abuzar.wristlink.ble

import android.annotation.SuppressLint
import android.bluetooth.BluetoothDevice
import android.bluetooth.BluetoothGatt
import android.bluetooth.BluetoothGattCharacteristic
import android.bluetooth.BluetoothGattDescriptor
import android.bluetooth.BluetoothGattServer
import android.bluetooth.BluetoothGattServerCallback
import android.bluetooth.BluetoothGattService
import android.bluetooth.BluetoothManager
import android.bluetooth.le.AdvertiseCallback
import android.bluetooth.le.AdvertiseData
import android.bluetooth.le.AdvertiseSettings
import android.bluetooth.le.BluetoothLeAdvertiser
import android.content.Context
import android.os.ParcelUuid
import android.util.Log
import java.util.UUID
import java.util.concurrent.CopyOnWriteArraySet
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit

/**
 * A Heart Rate Measurement as the Bluetooth Heart Rate service sends it: what kind of value follows,
 * then the beats a minute. Sensor contact is said to be there, since the watch only has a heart rate
 * while it is worn.
 */
fun heartRateMeasurement(bpm: Int): ByteArray {
    val rate = bpm.coerceIn(0, 0xFFFF)
    val contact = 0x06
    return if (rate <= 0xFF) byteArrayOf(contact.toByte(), rate.toByte())
    else byteArrayOf((contact or 0x01).toByte(), (rate and 0xFF).toByte(), (rate shr 8).toByte())
}

/**
 * Offers the heart rate of the workout in progress over the standard Bluetooth Heart Rate service,
 * the way a chest strap does, so that a treadmill, a bike or another app can show it.
 *
 * Like every chest strap's, the service takes no pairing: whoever is in range can read the heart
 * rate while it is offered. So it is off until the user turns it on, and it only runs during a
 * workout. Everything it does to Bluetooth is its own: a GATT server that holds nothing but this
 * service and is closed again afterwards, and an advertisement apart from the ones for the iPhone.
 * With the setting off, none of this code runs.
 *
 * Not yet tried with a real machine.
 */
@SuppressLint("MissingPermission")
class HeartRateBroadcast(private val context: Context) {

    companion object {
        private const val TAG = "HeartRateBroadcast"

        val SERVICE: UUID = UUID.fromString("0000180d-0000-1000-8000-00805f9b34fb")
        val MEASUREMENT: UUID = UUID.fromString("00002a37-0000-1000-8000-00805f9b34fb")
        val SENSOR_LOCATION: UUID = UUID.fromString("00002a38-0000-1000-8000-00805f9b34fb")
        private val CCCD: UUID = UUID.fromString("00002902-0000-1000-8000-00805f9b34fb")

        /** Where the sensor is worn, as the service numbers it. */
        private const val WRIST: Byte = 2

        /**
         * True while the watch offers the service. A device that connects to the watch then may be a
         * machine reading the heart rate, and must not be taken for the phone.
         */
        @Volatile
        var isOn = false
            private set
    }

    private val manager = context.getSystemService(BluetoothManager::class.java)
    private val ticker = Executors.newSingleThreadScheduledExecutor()

    /** The devices that asked to be sent the heart rate. */
    private val readers = CopyOnWriteArraySet<BluetoothDevice>()

    @Volatile
    private var server: BluetoothGattServer? = null

    @Volatile
    private var measurement: BluetoothGattCharacteristic? = null

    @Volatile
    private var advertiser: BluetoothLeAdvertiser? = null

    /** The advertisement carries the watch's name, unless that turned out too long for it. */
    private var named = true

    /** What to pass on, or null while there is none, as in a pause. */
    @Volatile
    var heartRate: Int? = null

    /** False if Bluetooth is off or the watch doesn't take the service. Nothing is left behind then. */
    fun start(): Boolean {
        if (server != null) return true
        if (manager?.adapter?.isEnabled != true) return false
        val opened = runCatching { manager.openGattServer(context, callback) }.getOrNull()
        if (opened == null) {
            Log.w(TAG, "Couldn't open a GATT server for the heart rate")
            return false
        }
        val rate = BluetoothGattCharacteristic(MEASUREMENT, BluetoothGattCharacteristic.PROPERTY_NOTIFY, 0).apply {
            addDescriptor(
                BluetoothGattDescriptor(CCCD, BluetoothGattDescriptor.PERMISSION_READ or BluetoothGattDescriptor.PERMISSION_WRITE)
            )
        }
        val location = BluetoothGattCharacteristic(
            SENSOR_LOCATION, BluetoothGattCharacteristic.PROPERTY_READ, BluetoothGattCharacteristic.PERMISSION_READ
        )
        measurement = rate
        server = opened
        isOn = true
        // The advertisement starts once the service is in place
        val added = opened.addService(
            BluetoothGattService(SERVICE, BluetoothGattService.SERVICE_TYPE_PRIMARY).apply {
                addCharacteristic(rate)
                addCharacteristic(location)
            }
        )
        if (!added) {
            Log.w(TAG, "The watch didn't take the heart rate service")
            stop()
            return false
        }
        // A reader expects a value about every second, changed or not
        ticker.scheduleAtFixedRate(Runnable { runCatching { tick() } }, 1, 1, TimeUnit.SECONDS)
        return true
    }

    fun stop() {
        isOn = false
        ticker.shutdownNow()
        runCatching { advertiser?.stopAdvertising(advertiseCallback) }
        advertiser = null
        val gatt = server
        server = null
        measurement = null
        for (device in readers) {
            // A paired device may be among the readers: the iPhone, which reads such a service by itself.
            // It reads over the link that carries everything else, and that link has to stay.
            if (device.bondState != BluetoothDevice.BOND_BONDED) runCatching { gatt?.cancelConnection(device) }
        }
        readers.clear()
        // Takes the service away again
        runCatching { gatt?.close() }
        Log.i(TAG, "No longer offering the heart rate")
    }

    private fun tick() {
        val rate = heartRate ?: return
        val gatt = server ?: return
        val characteristic = measurement ?: return
        val value = heartRateMeasurement(rate)
        for (device in readers) gatt.notifyCharacteristicChanged(device, characteristic, false, value)
    }

    private fun advertise() {
        val leAdvertiser = manager?.adapter?.bluetoothLeAdvertiser
        if (leAdvertiser == null || !isOn) {
            Log.w(TAG, "The watch can't advertise the heart rate service")
            return
        }
        advertiser = leAdvertiser
        val settings = AdvertiseSettings.Builder()
            .setAdvertiseMode(AdvertiseSettings.ADVERTISE_MODE_BALANCED)
            .setTxPowerLevel(AdvertiseSettings.ADVERTISE_TX_POWER_MEDIUM)
            .setConnectable(true)
            .setTimeout(0)
            .build()
        // The service first, which is what machines look for. The watch's own name goes in the answer to a scan.
        val service = AdvertiseData.Builder().setIncludeDeviceName(false).addServiceUuid(ParcelUuid(SERVICE)).build()
        val name = AdvertiseData.Builder().setIncludeDeviceName(named).build()
        leAdvertiser.startAdvertising(settings, service, name, advertiseCallback)
    }

    private val advertiseCallback = object : AdvertiseCallback() {
        override fun onStartSuccess(settingsInEffect: AdvertiseSettings) {
            Log.i(TAG, "Offering the heart rate" + if (named) "" else ", without the watch's name")
        }

        override fun onStartFailure(errorCode: Int) {
            if (errorCode == ADVERTISE_FAILED_DATA_TOO_LARGE && named) {
                named = false
                advertise()
                return
            }
            Log.w(TAG, "Couldn't advertise the heart rate service: $errorCode")
        }
    }

    private val callback = object : BluetoothGattServerCallback() {
        override fun onServiceAdded(status: Int, service: BluetoothGattService) {
            if (service.uuid != SERVICE) return
            if (status == BluetoothGatt.GATT_SUCCESS) advertise() else Log.w(TAG, "The heart rate service wasn't added: $status")
        }

        override fun onConnectionStateChange(device: BluetoothDevice, status: Int, newState: Int) {
            // Who it is stays out of the log
            if (newState == BluetoothGatt.STATE_DISCONNECTED && readers.remove(device)) Log.i(TAG, "A reader left, ${readers.size} now")
        }

        override fun onCharacteristicReadRequest(
            device: BluetoothDevice, requestId: Int, offset: Int, characteristic: BluetoothGattCharacteristic
        ) {
            val known = characteristic.uuid == SENSOR_LOCATION && offset == 0
            server?.sendResponse(
                device, requestId, if (known) BluetoothGatt.GATT_SUCCESS else BluetoothGatt.GATT_READ_NOT_PERMITTED, 0,
                if (known) byteArrayOf(WRIST) else null
            )
        }

        override fun onDescriptorReadRequest(
            device: BluetoothDevice, requestId: Int, offset: Int, descriptor: BluetoothGattDescriptor
        ) {
            val value = if (device in readers) BluetoothGattDescriptor.ENABLE_NOTIFICATION_VALUE
            else BluetoothGattDescriptor.DISABLE_NOTIFICATION_VALUE
            server?.sendResponse(device, requestId, BluetoothGatt.GATT_SUCCESS, 0, value)
        }

        override fun onDescriptorWriteRequest(
            device: BluetoothDevice, requestId: Int, descriptor: BluetoothGattDescriptor,
            preparedWrite: Boolean, responseNeeded: Boolean, offset: Int, value: ByteArray
        ) {
            if (descriptor.uuid == CCCD && descriptor.characteristic?.uuid == MEASUREMENT) {
                val on = value.isNotEmpty() && value[0].toInt() and 1 == 1
                val changed = if (on) readers.add(device) else readers.remove(device)
                if (changed) Log.i(TAG, "A reader ${if (on) "joined" else "left"}, ${readers.size} now")
            }
            if (responseNeeded) server?.sendResponse(device, requestId, BluetoothGatt.GATT_SUCCESS, 0, null)
        }
    }
}
