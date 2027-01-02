package com.abuzar.wristlink.service

import android.app.Notification
import android.app.PendingIntent
import android.app.Service
import android.bluetooth.BluetoothAdapter
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.os.IBinder
import android.os.PowerManager
import android.util.Log
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.core.app.NotificationCompat
import com.abuzar.wristlink.MainActivity
import com.abuzar.wristlink.R
import com.abuzar.wristlink.WristLinkApp
import com.abuzar.wristlink.ams.AmsMediaManager
import com.abuzar.wristlink.ams.MediaSessionBridge
import com.abuzar.wristlink.ancs.AncsSessionManager
import com.abuzar.wristlink.ble.BleAdvertiser
import com.abuzar.wristlink.ble.BleConnectionManager
import com.abuzar.wristlink.ble.BondManager
import com.abuzar.wristlink.ble.ConnectionStateMachine
import com.abuzar.wristlink.health.HealthDb
import com.abuzar.wristlink.health.HealthLinkServer
import com.abuzar.wristlink.health.HealthRecorder
import com.abuzar.wristlink.notification.AncsNotificationPipeline
import com.abuzar.wristlink.notification.AppIconResolver
import com.abuzar.wristlink.notification.AppNameResolver
import com.abuzar.wristlink.notification.CallNotificationHandler
import com.abuzar.wristlink.notification.NotificationActionReceiver
import com.abuzar.wristlink.notification.NotificationRenderer
import com.abuzar.wristlink.settings.SettingsManager
import com.abuzar.wristlink.workout.WorkoutService
import com.abuzar.wristlink.workout.WorkoutStore
import com.abuzar.wristlink.tile.ConnectionTileService
import com.abuzar.wristlink.tile.MediaTileService
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.combine
import kotlinx.coroutines.flow.distinctUntilChanged
import kotlinx.coroutines.flow.map
import kotlinx.coroutines.launch

/**
 * Foreground service that owns the entire BLE + ANCS lifecycle.
 */
class WristLinkService : Service() {

    companion object {
        private const val TAG = "WristLinkService"
        private const val NOTIFICATION_ID = 1
        private const val BLUETOOTH_OFF_NOTIFICATION_ID = 2
        private const val PHONE_BATTERY_NOTIFICATION_ID = 3
        private const val WAKE_LOCK_TAG = "WristLink::BleConnection"

        /** Long enough to connect after a start; Bluetooth wakes the watch by itself after that. */
        private const val WAKE_LOCK_MS = 60_000L

        /** Alert when the iPhone's battery drops to this level... */
        private const val PHONE_BATTERY_LOW_PERCENT = 20
        /** ...and again only after it has recovered past this (hysteresis, not spam). */
        private const val PHONE_BATTERY_RESET_PERCENT = 25

        /** How often the watchdog checks for a silently dead background connect. */
        private const val WATCHDOG_INTERVAL_MS = 60_000L
        /** WAITING_FOR_PHONE for this long → assume the background connect died; kick. */
        private const val WATCHDOG_STUCK_MS = 4 * 60_000L
        /** Screen-on nudge uses a shorter fuse: the user is looking at a stale watch. */
        private const val WATCHDOG_SCREEN_ON_STUCK_MS = 60_000L

        const val ACTION_START = "com.abuzar.wristlink.service.START"
        const val ACTION_STOP = "com.abuzar.wristlink.service.STOP"
        const val ACTION_CONNECT_BONDED = "com.abuzar.wristlink.service.CONNECT_BONDED"
        const val ACTION_START_ADVERTISING = "com.abuzar.wristlink.service.START_ADVERTISING"

        /** Health permissions or the setting changed: start or stop recording accordingly. */
        const val ACTION_UPDATE_HEALTH = "com.abuzar.wristlink.service.UPDATE_HEALTH"

        // Compose state, so a screen that is already open notices when the service starts or stops
        var connectionManager by mutableStateOf<BleConnectionManager?>(null)
            private set
        var advertiser by mutableStateOf<BleAdvertiser?>(null)
            private set
        var sessionManager by mutableStateOf<AncsSessionManager?>(null)
            private set
        var stateMachine by mutableStateOf<ConnectionStateMachine?>(null)
            private set
        var bondManager by mutableStateOf<BondManager?>(null)
            private set
        var pipeline by mutableStateOf<AncsNotificationPipeline?>(null)
            private set
        var settingsManager by mutableStateOf<SettingsManager?>(null)
            private set
        var mediaManager by mutableStateOf<AmsMediaManager?>(null)
            private set
        var healthLink: HealthLinkServer? = null
            private set
        var isRunning: Boolean = false
            private set
    }

    private val serviceScope = CoroutineScope(SupervisorJob() + Dispatchers.Default)
    private var wakeLock: PowerManager.WakeLock? = null
    private var actionReceiver: NotificationActionReceiver? = null
    private var mediaSessionBridge: MediaSessionBridge? = null

    /** When the state machine last changed state; the watchdog measures stuckness from it. */
    @Volatile
    private var lastStateChangeMs = System.currentTimeMillis()

    /** Screen-on nudge: the user just raised their wrist — recover right now, not in minutes. */
    private val screenOnReceiver = object : BroadcastReceiver() {
        override fun onReceive(context: Context, intent: Intent) {
            if (intent.action != Intent.ACTION_SCREEN_ON) return
            val sm = stateMachine ?: return
            val forMs = System.currentTimeMillis() - lastStateChangeMs
            if (sm.state.value == ConnectionStateMachine.State.WAITING_FOR_PHONE && forMs >= WATCHDOG_SCREEN_ON_STUCK_MS) {
                Log.i(TAG, "Screen-on nudge: kicking stale background connect")
                sm.kickReconnect()
            } else {
                sm.restartIfStuck(forMs)
            }
        }
    }

    /** Pauses reconnecting while the watch's Bluetooth is off, resumes when it's back on. */
    private val bluetoothStateReceiver = object : BroadcastReceiver() {
        override fun onReceive(context: Context, intent: Intent) {
            when (intent.getIntExtra(BluetoothAdapter.EXTRA_STATE, BluetoothAdapter.ERROR)) {
                BluetoothAdapter.STATE_TURNING_OFF,
                BluetoothAdapter.STATE_OFF -> {
                    advertiser?.onBluetoothOff()
                    healthLink?.close()
                    stateMachine?.onBluetoothStateChanged(enabled = false)
                }
                BluetoothAdapter.STATE_ON -> {
                    healthLink?.open()
                    stateMachine?.onBluetoothStateChanged(enabled = true)
                }
            }
        }
    }

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onCreate() {
        super.onCreate()
        Log.i(TAG, "Service created")

        val settings = SettingsManager(this)
        val connMgr = BleConnectionManager(this)
        val bondMgr = BondManager(this)
        val adv = BleAdvertiser(this)
        val sessMgr = AncsSessionManager()
        val sm = ConnectionStateMachine(connMgr, bondMgr)

        val renderer = NotificationRenderer(this, settings)
        val callHandler = CallNotificationHandler(this, renderer)
        val appNameResolver = AppNameResolver(this)
        val appIconResolver = AppIconResolver(this)
        val pipe = AncsNotificationPipeline(
            context = this,
            connectionManager = connMgr,
            sessionManager = sessMgr,
            renderer = renderer,
            callHandler = callHandler,
            appNameResolver = appNameResolver,
            appIconResolver = appIconResolver,
            settings = settings
        )

        val media = AmsMediaManager(connMgr)
        connMgr.setAmsCallbacks(
            onReady = media::onSubscribed,
            onRemoteCommands = media::onRemoteCommandsUpdate,
            onEntityUpdate = media::onEntityUpdate
        )

        connMgr.setAncsCallbacks(
            onNotificationSource = { data ->
                sessMgr.processNotificationEvent(data)
            },
            onDataSource = { data ->
                val result = sessMgr.processDataSourceFragment(data)
                if (result != null) {
                    pipe.handleDataSourceResponse(result)
                }
            }
        )

        sm.onDisconnected = {
            pipe.onDisconnected()
            sessMgr.onDisconnected()
            media.reset()
            updateNotification("Reconnecting...")
        }
        sm.onSessionReset = {
            sessMgr.resetSession()
        }

        connectionManager = connMgr
        sessionManager = sessMgr
        stateMachine = sm
        bondManager = bondMgr
        pipeline = pipe
        settingsManager = settings
        mediaManager = media
        advertiser = adv

        val healthDb = HealthDb.get(this)
        val health = HealthLinkServer(this, healthDb)
        health.onPhoneLink = sm::onPhoneLink
        healthLink = health

        bondMgr.register()

        val receiver = NotificationActionReceiver()
        registerReceiver(
            receiver,
            IntentFilter(NotificationActionReceiver.ACTION_PERFORM),
            RECEIVER_NOT_EXPORTED
        )
        actionReceiver = receiver

        pipe.start()
        sm.start()
        registerReceiver(bluetoothStateReceiver, IntentFilter(BluetoothAdapter.ACTION_STATE_CHANGED))
        // Bluetooth may already be off when the service starts (e.g. at boot)
        sm.onBluetoothStateChanged(enabled = bondMgr.isBluetoothEnabled())

        serviceScope.launch {
            sm.state.collect { state ->
                lastStateChangeMs = System.currentTimeMillis()
                val statusText = when (state) {
                    ConnectionStateMachine.State.IDLE -> "Not connected"
                    ConnectionStateMachine.State.ADVERTISING -> "Waiting for phone..."
                    ConnectionStateMachine.State.CONNECTING -> "Connecting..."
                    ConnectionStateMachine.State.CONNECTED -> "Bonding & discovering..."
                    ConnectionStateMachine.State.READY -> "Connected to phone"
                    ConnectionStateMachine.State.DISCONNECTED -> "Disconnected"
                    ConnectionStateMachine.State.WAITING_TO_RECONNECT -> "Waiting to reconnect..."
                    ConnectionStateMachine.State.RECONNECTING -> "Reconnecting..."
                    ConnectionStateMachine.State.WAITING_FOR_PHONE -> "Waiting for phone (out of range)"
                    ConnectionStateMachine.State.BLUETOOTH_OFF -> "Bluetooth is off"
                    ConnectionStateMachine.State.FAILED -> "Not paired"
                }
                updateNotification(statusText)
                ConnectionTileService.requestUpdate(this@WristLinkService)
                showBluetoothOffAlert(state == ConnectionStateMachine.State.BLUETOOTH_OFF)

                when (state) {
                    ConnectionStateMachine.State.READY ->
                        sessMgr.updateState(AncsSessionManager.SessionState.ACTIVE)
                    ConnectionStateMachine.State.RECONNECTING ->
                        sessMgr.updateState(AncsSessionManager.SessionState.RECONNECTING)
                    ConnectionStateMachine.State.DISCONNECTED ->
                        sessMgr.updateState(AncsSessionManager.SessionState.DISCONNECTED)
                    else -> {}
                }
            }
        }

        // Health readings for the iPhone app
        health.open()
        serviceScope.launch { healthDb.pending.collect { if (it > 0) health.hint() } }
        // The workout as it goes, for the iPhone app's live screen while that is up
        serviceScope.launch { WorkoutService.state.collect { health.workoutChanged() } }
        // Be visible to the paired phone while it isn't connected, or while the iPhone app has
        // yet to find the watch
        serviceScope.launch {
            combine(sm.state, health.appConnected, settings.healthSync) { state, app, healthOn ->
                when (state) {
                    ConnectionStateMachine.State.DISCONNECTED,
                    ConnectionStateMachine.State.WAITING_TO_RECONNECT,
                    ConnectionStateMachine.State.RECONNECTING,
                    ConnectionStateMachine.State.WAITING_FOR_PHONE -> true
                    // Also during an attempt of our own: the iPhone often answers only a watch it can see
                    ConnectionStateMachine.State.CONNECTING -> bondMgr.hasPairedPhone()
                    ConnectionStateMachine.State.READY -> healthOn && !app
                    else -> false
                }
            }.distinctUntilChanged().collect { adv.setReconnectBeacon(it) }
        }
        updateHealthRecording()

        // The phone's now playing, as a media session the watch's own media controls can use
        val sessionBridge = MediaSessionBridge(this, media)
        mediaSessionBridge = sessionBridge
        serviceScope.launch(Dispatchers.Main) {
            media.state.collect { sessionBridge.update(it) }
        }

        // Watchdog: Android's background connect dies silently when the iPhone rotates its
        // BLE address, leaving WAITING_FOR_PHONE forever with the phone in range. Kick the
        // state machine when that state has visibly outlived the rotation interval.
        serviceScope.launch {
            while (true) {
                delay(WATCHDOG_INTERVAL_MS)
                val forMs = System.currentTimeMillis() - lastStateChangeMs
                if (sm.state.value == ConnectionStateMachine.State.WAITING_FOR_PHONE && forMs >= WATCHDOG_STUCK_MS) {
                    Log.i(TAG, "Watchdog: WAITING_FOR_PHONE too long, kicking reconnect")
                    sm.kickReconnect()
                } else {
                    // "Connecting…" that nothing stands behind any more
                    sm.restartIfStuck(forMs)
                }
            }
        }
        registerReceiver(screenOnReceiver, IntentFilter(Intent.ACTION_SCREEN_ON))

        // The connection tile shows the iPhone's battery
        var phoneBatteryAlerted = false
        serviceScope.launch {
            connMgr.phoneBattery.collect { level ->
                ConnectionTileService.requestUpdate(this@WristLinkService)

                // Buzz once when the phone's battery drops low, so it can be charged
                // before notifications stop arriving
                when {
                    level == null || level >= PHONE_BATTERY_RESET_PERCENT ->
                        phoneBatteryAlerted = false
                    level <= PHONE_BATTERY_LOW_PERCENT && !phoneBatteryAlerted -> {
                        phoneBatteryAlerted = true
                        if (settings.isPhoneBatteryAlertEnabled) showPhoneBatteryAlert(level)
                    }
                }
            }
        }
        serviceScope.launch {
            connMgr.phoneDeviceName.collect { ConnectionTileService.requestUpdate(this@WristLinkService) }
        }

        // Refresh the media tile when what it shows changes (not on every position tick)
        serviceScope.launch {
            media.state
                .map {
                    listOf(
                        it.available, it.playerName, it.title, it.artist, it.isPlaying,
                        it.supportedCommands, it.volume?.let { volume -> (volume * 100).toInt() }
                    )
                }
                .distinctUntilChanged()
                .collect { MediaTileService.requestUpdate(this@WristLinkService) }
        }

        isRunning = true
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        startForeground(NOTIFICATION_ID, buildNotification("Starting..."))

        when (intent?.action) {
            ACTION_CONNECT_BONDED -> {
                stateMachine?.autoConnectToBonded()
            }
            ACTION_START_ADVERTISING -> {
                val adv = advertiser
                val sm = stateMachine
                if (adv != null && sm != null) {
                    sm.startAdvertisingForPairing(adv)
                } else {
                    Log.e(TAG, "Cannot start advertising: advertiser=$adv, stateMachine=$sm")
                }
            }
            ACTION_UPDATE_HEALTH -> updateHealthRecording()
            ACTION_STOP -> {
                stateMachine?.disconnect()
                advertiser?.close()
                stopSelf()
                return START_NOT_STICKY
            }
        }

        acquireWakeLock()
        return START_STICKY
    }

    override fun onDestroy() {
        Log.i(TAG, "Service destroyed")

        healthLink?.shutdown()
        advertiser?.close()
        stateMachine?.disconnect()
        bondManager?.unregister()

        try {
            actionReceiver?.let { unregisterReceiver(it) }
        } catch (_: IllegalArgumentException) { }
        try {
            unregisterReceiver(bluetoothStateReceiver)
        } catch (_: IllegalArgumentException) { }
        try {
            unregisterReceiver(screenOnReceiver)
        } catch (_: IllegalArgumentException) { }
        showBluetoothOffAlert(false)

        releaseWakeLock()
        serviceScope.cancel()
        mediaSessionBridge?.release()
        mediaSessionBridge = null

        connectionManager = null
        sessionManager = null
        stateMachine = null
        bondManager = null
        pipeline = null
        settingsManager = null
        mediaManager = null
        advertiser = null
        healthLink = null
        isRunning = false
        ConnectionTileService.requestUpdate(this)
        MediaTileService.requestUpdate(this)

        super.onDestroy()
    }

    /** Wear OS forgets who records after a reboot, so this runs on every start too. */
    private fun updateHealthRecording() {
        serviceScope.launch(Dispatchers.IO) {
            try {
                WorkoutStore(this@WristLinkService).queueForPhone(this@WristLinkService)
                if (settingsManager?.healthSync?.value == true && HealthRecorder.hasAnyPermission(this@WristLinkService)) {
                    HealthRecorder.start(this@WristLinkService)
                } else {
                    HealthRecorder.stop(this@WristLinkService)
                }
            } catch (e: Exception) {
                Log.w(TAG, "Health recording couldn't be changed", e)
            }
        }
    }

    private fun acquireWakeLock() {
        if (wakeLock == null) {
            val pm = getSystemService(PowerManager::class.java)
            wakeLock = pm.newWakeLock(
                PowerManager.PARTIAL_WAKE_LOCK,
                WAKE_LOCK_TAG
            ).apply {
                acquire(WAKE_LOCK_MS)
            }
        }
    }

    private fun releaseWakeLock() {
        wakeLock?.let {
            if (it.isHeld) it.release()
        }
        wakeLock = null
    }

    /**
     * A notification while the watch's Bluetooth is off, since nothing arrives from the
     * iPhone meanwhile. Posted once per time Bluetooth goes off; removed when it's back on.
     */
    private fun showBluetoothOffAlert(show: Boolean) {
        val nm = getSystemService(android.app.NotificationManager::class.java)
        if (!show) {
            nm.cancel(BLUETOOTH_OFF_NOTIFICATION_ID)
            return
        }

        val openApp = PendingIntent.getActivity(
            this, BLUETOOTH_OFF_NOTIFICATION_ID, Intent(this, MainActivity::class.java),
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )
        val notification = NotificationCompat.Builder(this, WristLinkApp.CONNECTION_ALERTS_CHANNEL_ID)
            .setSmallIcon(R.drawable.ic_bluetooth_disabled)
            .setContentTitle("Bluetooth is off")
            .setContentText("Turn on Bluetooth to get your phone's notifications")
            .setContentIntent(openApp)
            .setAutoCancel(true)
            .setOnlyAlertOnce(true)
            .build()
        nm.notify(BLUETOOTH_OFF_NOTIFICATION_ID, notification)
    }

    private fun showPhoneBatteryAlert(level: Int) {
        val openApp = PendingIntent.getActivity(
            this, PHONE_BATTERY_NOTIFICATION_ID, Intent(this, MainActivity::class.java),
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )
        val notification = NotificationCompat.Builder(this, WristLinkApp.PHONE_BATTERY_CHANNEL_ID)
            .setSmallIcon(R.drawable.ic_battery)
            .setContentTitle("Phone battery low")
            .setContentText("$level% left on your phone")
            .setContentIntent(openApp)
            .setAutoCancel(true)
            .setOnlyAlertOnce(true)
            .build()
        getSystemService(android.app.NotificationManager::class.java)
            .notify(PHONE_BATTERY_NOTIFICATION_ID, notification)
    }

    private fun updateNotification(statusText: String) {
        val notification = buildNotification(statusText)
        val nm = getSystemService(android.app.NotificationManager::class.java)
        nm.notify(NOTIFICATION_ID, notification)
    }

    private fun buildNotification(statusText: String = "Active"): Notification {
        val launchIntent = Intent(this, MainActivity::class.java)
        val pendingIntent = PendingIntent.getActivity(
            this, 0, launchIntent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )

        val stopIntent = Intent(this, WristLinkService::class.java).apply {
            action = ACTION_STOP
        }
        val stopPendingIntent = PendingIntent.getService(
            this, 1, stopIntent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )

        return NotificationCompat.Builder(this, WristLinkApp.SERVICE_CHANNEL_ID)
            .setContentTitle(getString(R.string.service_notification_title))
            .setContentText(statusText)
            .setSmallIcon(R.drawable.ic_launcher)
            .setContentIntent(pendingIntent)
            .addAction(R.drawable.ic_launcher, "Stop", stopPendingIntent)
            .setOngoing(true)
            .setSilent(true)
            .build()
    }
}
