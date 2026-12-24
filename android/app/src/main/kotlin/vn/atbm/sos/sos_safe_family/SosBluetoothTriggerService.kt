package vn.atbm.sos.sos_safe_family

import android.annotation.SuppressLint
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.bluetooth.BluetoothDevice
import android.bluetooth.BluetoothGatt
import android.bluetooth.BluetoothGattCallback
import android.bluetooth.BluetoothGattCharacteristic
import android.bluetooth.BluetoothGattDescriptor
import android.bluetooth.BluetoothManager
import android.bluetooth.BluetoothProfile
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.media.session.MediaSession
import android.media.session.PlaybackState
import android.os.Build
import android.os.IBinder
import android.view.KeyEvent
import androidx.core.app.NotificationCompat
import java.util.UUID

/**
 * Dịch vụ lắng nghe nút bấm Bluetooth ngoài để kích hoạt SOS không cần mở app (R3.1):
 * 1. Mode HID / Camera Shutter / Media Button: sử dụng `android.media.session.MediaSession`
 *    phát hiện nhấn nhanh 3 lần trong 1500ms (`KEYCODE_VOLUME_UP`, `KEYCODE_CAMERA`,
 *    `KEYCODE_MEDIA_PLAY_PAUSE`, `KEYCODE_HEADSETHOOK`).
 * 2. Mode BLE GATT Keyfob: kết nối thiết bị đã ghép nối qua `BluetoothGatt`, đăng ký notify
 *    characteristic (`0xFFE1` hoặc UUID tùy chỉnh) có kiểm tra quyền API 31+ (`BLUETOOTH_SCAN`/`BLUETOOTH_CONNECT`).
 */
class SosBluetoothTriggerService : Service() {

    private var mediaSession: MediaSession? = null
    private var bluetoothGatt: BluetoothGatt? = null
    private var targetCharUuid: UUID = DEFAULT_BLE_CHAR_UUID

    private val pressTimestamps = ArrayDeque<Long>()
    private var lastTriggeredAtMs: Long = 0L

    override fun onCreate() {
        super.onCreate()
        promoteToForeground()
    }

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        promoteToForeground()
        val prefs = getSharedPreferences(SosTriggerBridge.PREFS_CONFIG, Context.MODE_PRIVATE)
        val hidEnabled = intent?.getBooleanExtra(
            SosTriggerBridge.KEY_BT_HID_TRIPLE,
            prefs.getBoolean(SosTriggerBridge.KEY_BT_HID_TRIPLE, true),
        ) ?: prefs.getBoolean(SosTriggerBridge.KEY_BT_HID_TRIPLE, true)

        val bleAddress = intent?.getStringExtra(SosTriggerBridge.KEY_BT_ADDRESS)
            ?: prefs.getString(SosTriggerBridge.KEY_BT_ADDRESS, null)

        val charUuidRaw = intent?.getStringExtra(SosTriggerBridge.KEY_BT_CHAR_UUID)
            ?: prefs.getString(SosTriggerBridge.KEY_BT_CHAR_UUID, null)

        targetCharUuid = parseCharacteristicUuid(charUuidRaw)

        if (hidEnabled) {
            ensureMediaSession()
        } else {
            releaseMediaSession()
        }

        if (!bleAddress.isNullOrBlank()) {
            connectBleKeyfob(bleAddress.trim())
        } else {
            disconnectBleGatt()
        }

        return START_STICKY
    }

    override fun onDestroy() {
        releaseMediaSession()
        disconnectBleGatt()
        try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.N) {
                stopForeground(STOP_FOREGROUND_REMOVE)
            } else {
                @Suppress("DEPRECATION")
                stopForeground(true)
            }
        } catch (_: Exception) {
        }
        super.onDestroy()
    }

    private fun promoteToForeground() {
        try {
            val notification = buildForegroundNotification()
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE) {
                val hasBtPerms = SosTriggerBridge.hasBluetoothPermissions(this)
                if (hasBtPerms) {
                    try {
                        startForeground(
                            FOREGROUND_NOTIFICATION_ID,
                            notification,
                            ServiceInfo.FOREGROUND_SERVICE_TYPE_CONNECTED_DEVICE,
                        )
                        return
                    } catch (_: SecurityException) {
                    }
                }
                startForeground(
                    FOREGROUND_NOTIFICATION_ID,
                    notification,
                    ServiceInfo.FOREGROUND_SERVICE_TYPE_DATA_SYNC,
                )
            } else if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                val fgsType = if (SosTriggerBridge.hasBluetoothPermissions(this)) {
                    ServiceInfo.FOREGROUND_SERVICE_TYPE_CONNECTED_DEVICE
                } else {
                    ServiceInfo.FOREGROUND_SERVICE_TYPE_DATA_SYNC
                }
                try {
                    startForeground(FOREGROUND_NOTIFICATION_ID, notification, fgsType)
                } catch (_: SecurityException) {
                    startForeground(
                        FOREGROUND_NOTIFICATION_ID,
                        notification,
                        ServiceInfo.FOREGROUND_SERVICE_TYPE_DATA_SYNC,
                    )
                }
            } else if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                startForeground(FOREGROUND_NOTIFICATION_ID, notification)
            }
        } catch (_: Exception) {
        }
    }

    private fun buildForegroundNotification(): Notification {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val manager = getSystemService(Context.NOTIFICATION_SERVICE) as? NotificationManager
            val channel = NotificationChannel(
                FOREGROUND_CHANNEL_ID,
                "Kích hoạt SOS qua nút Bluetooth",
                NotificationManager.IMPORTANCE_LOW,
            ).apply {
                description = "Lắng nghe nút bấm Bluetooth / BLE Keyfob để phát SOS khẩn cấp"
                setShowBadge(false)
                setSound(null, null)
                enableVibration(false)
            }
            manager?.createNotificationChannel(channel)
        }

        val launchIntent = Intent(this, MainActivity::class.java).apply {
            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP)
        }
        val contentIntent = PendingIntent.getActivity(
            this,
            FOREGROUND_NOTIFICATION_ID,
            launchIntent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )

        return NotificationCompat.Builder(this, FOREGROUND_CHANNEL_ID)
            .setSmallIcon(android.R.drawable.ic_dialog_alert)
            .setContentTitle("Nút SOS Bluetooth đang sẵn sàng")
            .setContentText("Đang lắng nghe phím bấm khẩn cấp ngoại vi")
            .setOngoing(true)
            .setSilent(true)
            .setPriority(NotificationCompat.PRIORITY_LOW)
            .setCategory(NotificationCompat.CATEGORY_SERVICE)
            .setContentIntent(contentIntent)
            .build()
    }

    private fun ensureMediaSession() {
        if (mediaSession != null) return
        val session = MediaSession(this, "SosBluetoothHidSession")
        session.setCallback(
            object : MediaSession.Callback() {
                override fun onMediaButtonEvent(mediaButtonIntent: Intent): Boolean {
                    val keyEvent = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                        mediaButtonIntent.getParcelableExtra(
                            Intent.EXTRA_KEY_EVENT,
                            KeyEvent::class.java,
                        )
                    } else {
                        @Suppress("DEPRECATION")
                        mediaButtonIntent.getParcelableExtra(Intent.EXTRA_KEY_EVENT)
                    } ?: return super.onMediaButtonEvent(mediaButtonIntent)

                    if (keyEvent.action == KeyEvent.ACTION_DOWN &&
                        keyEvent.repeatCount == 0 &&
                        SUPPORTED_KEYCODES.contains(keyEvent.keyCode)
                    ) {
                        recordHidButtonPress()
                        return true
                    }
                    return super.onMediaButtonEvent(mediaButtonIntent)
                }
            },
        )
        val state = PlaybackState.Builder()
            .setActions(PlaybackState.ACTION_PLAY or PlaybackState.ACTION_PAUSE or PlaybackState.ACTION_PLAY_PAUSE)
            .setState(PlaybackState.STATE_PAUSED, 0L, 1.0f)
            .build()
        session.setPlaybackState(state)
        session.isActive = true
        mediaSession = session
    }

    private fun releaseMediaSession() {
        try {
            mediaSession?.isActive = false
            mediaSession?.release()
        } catch (_: Exception) {
        } finally {
            mediaSession = null
        }
    }

    @Synchronized
    private fun recordHidButtonPress() {
        val now = System.currentTimeMillis()
        if (now - lastTriggeredAtMs < TRIGGER_COOLDOWN_MS) {
            return
        }
        pressTimestamps.addLast(now)
        while (pressTimestamps.isNotEmpty() && now - pressTimestamps.first() > TRIPLE_PRESS_WINDOW_MS) {
            pressTimestamps.removeFirst()
        }
        if (pressTimestamps.size >= 3) {
            pressTimestamps.clear()
            lastTriggeredAtMs = now
            SosTriggerBridge.triggerFromBackground(applicationContext, "bluetooth_button")
        }
    }

    @SuppressLint("MissingPermission")
    private fun connectBleKeyfob(address: String) {
        if (!SosTriggerBridge.hasBluetoothPermissions(this)) {
            return
        }
        try {
            val manager = getSystemService(Context.BLUETOOTH_SERVICE) as? BluetoothManager ?: return
            val adapter = manager.adapter ?: return
            if (!adapter.isEnabled) return

            val device = adapter.getRemoteDevice(address) ?: return
            disconnectBleGatt()
            bluetoothGatt = device.connectGatt(
                this,
                true,
                gattCallback,
                BluetoothDevice.TRANSPORT_LE,
            )
        } catch (_: Exception) {
        }
    }

    @SuppressLint("MissingPermission")
    private fun disconnectBleGatt() {
        try {
            bluetoothGatt?.disconnect()
            bluetoothGatt?.close()
        } catch (_: Exception) {
        } finally {
            bluetoothGatt = null
        }
    }

    private val gattCallback = object : BluetoothGattCallback() {
        @SuppressLint("MissingPermission")
        override fun onConnectionStateChange(gatt: BluetoothGatt, status: Int, newState: Int) {
            if (!SosTriggerBridge.hasBluetoothPermissions(this@SosBluetoothTriggerService)) {
                return
            }
            if (newState == BluetoothProfile.STATE_CONNECTED) {
                try {
                    gatt.discoverServices()
                } catch (_: Exception) {
                }
            }
        }

        @SuppressLint("MissingPermission")
        override fun onServicesDiscovered(gatt: BluetoothGatt, status: Int) {
            if (status != BluetoothGatt.GATT_SUCCESS) return
            if (!SosTriggerBridge.hasBluetoothPermissions(this@SosBluetoothTriggerService)) return

            var matchedChar: BluetoothGattCharacteristic? = null
            for (service in gatt.services) {
                val exact = service.getCharacteristic(targetCharUuid)
                if (exact != null) {
                    matchedChar = exact
                    break
                }
                if (matchedChar == null) {
                    matchedChar = service.characteristics.firstOrNull { ch ->
                        (ch.properties and BluetoothGattCharacteristic.PROPERTY_NOTIFY) != 0
                    }
                }
            }

            val characteristic = matchedChar ?: return
            try {
                gatt.setCharacteristicNotification(characteristic, true)
                val cccd = characteristic.getDescriptor(CCCD_UUID) ?: return
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                    gatt.writeDescriptor(cccd, BluetoothGattDescriptor.ENABLE_NOTIFICATION_VALUE)
                } else {
                    @Suppress("DEPRECATION")
                    cccd.value = BluetoothGattDescriptor.ENABLE_NOTIFICATION_VALUE
                    @Suppress("DEPRECATION")
                    gatt.writeDescriptor(cccd)
                }
            } catch (_: Exception) {
            }
        }

        override fun onCharacteristicChanged(
            gatt: BluetoothGatt,
            characteristic: BluetoothGattCharacteristic,
            value: ByteArray,
        ) {
            handleBleNotifyPacket()
        }

        @Deprecated("Deprecated in API 33")
        override fun onCharacteristicChanged(
            gatt: BluetoothGatt,
            characteristic: BluetoothGattCharacteristic,
        ) {
            if (Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU) {
                handleBleNotifyPacket()
            }
        }
    }

    @Synchronized
    private fun handleBleNotifyPacket() {
        val now = System.currentTimeMillis()
        if (now - lastTriggeredAtMs < TRIGGER_COOLDOWN_MS) return
        lastTriggeredAtMs = now
        SosTriggerBridge.triggerFromBackground(applicationContext, "bluetooth_button")
    }

    private fun parseCharacteristicUuid(raw: String?): UUID {
        val cleaned = raw?.trim().orEmpty()
        if (cleaned.isEmpty()) return DEFAULT_BLE_CHAR_UUID
        return try {
            if (cleaned.equals("0xFFE1", ignoreCase = true) || cleaned.equals("FFE1", ignoreCase = true)) {
                DEFAULT_BLE_CHAR_UUID
            } else {
                UUID.fromString(cleaned)
            }
        } catch (_: Exception) {
            DEFAULT_BLE_CHAR_UUID
        }
    }

    companion object {
        private const val FOREGROUND_CHANNEL_ID = "sos_bluetooth_trigger_v1"
        private const val FOREGROUND_NOTIFICATION_ID = 4108
        private const val TRIPLE_PRESS_WINDOW_MS = 1500L
        private const val TRIGGER_COOLDOWN_MS = 3000L

        private val DEFAULT_BLE_CHAR_UUID: UUID =
            UUID.fromString("0000ffe1-0000-1000-8000-00805f9b34fb")
        private val CCCD_UUID: UUID =
            UUID.fromString("00002902-0000-1000-8000-00805f9b34fb")

        private val SUPPORTED_KEYCODES = setOf(
            KeyEvent.KEYCODE_VOLUME_UP,
            KeyEvent.KEYCODE_CAMERA,
            KeyEvent.KEYCODE_MEDIA_PLAY_PAUSE,
            KeyEvent.KEYCODE_HEADSETHOOK,
        )
    }
}
