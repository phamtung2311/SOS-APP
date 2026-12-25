package vn.atbm.sos.sos_safe_family

import android.Manifest
import android.app.Activity
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.PowerManager
import android.os.VibrationEffect
import android.os.Vibrator
import android.os.VibratorManager
import androidx.core.app.ActivityCompat
import androidx.core.app.NotificationCompat
import androidx.core.app.NotificationManagerCompat
import androidx.core.content.ContextCompat
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import org.json.JSONArray
import org.json.JSONObject
import java.util.UUID

/**
 * Cầu nối native cho toàn bộ các bề mặt kích hoạt SOS không cần mở app (R3.1):
 * - Home / Lock-screen Widget (`widget`)
 * - Quick Settings Tile (`quick_tile`)
 * - Smartwatch / Wear OS (`wearable`)
 * - Bluetooth HID Shutter / BLE Keyfob (`bluetooth_button`)
 *
 * Tuân thủ hạn chế Background Activity Launch (BAL) của Android 10–16:
 * - Bề mặt tương tác (Widget / Quick Tile) mở [SosQuickTriggerActivity] qua PendingIntent.
 * - Dịch vụ/Receiver nền (BLE / MediaSession / Wearable) phát 3 nhịp rung + WakeLock ngắn,
 *   gửi sự kiện qua EventChannel hoặc hàng đợi `SharedPreferences("sos_pending_triggers")`,
 *   đồng thời dựng notification `setFullScreenIntent(..., true)`.
 */
class SosTriggerBridge(private val context: Context) {

    private val appContext: Context = context.applicationContext
    private val hostActivity: Activity? = context as? Activity
    private var methodChannel: MethodChannel? = null
    private var eventChannel: EventChannel? = null
    private var pendingBluetoothPermissionResult: MethodChannel.Result? = null

    fun attach(flutterEngine: FlutterEngine) {
        val messenger = flutterEngine.dartExecutor.binaryMessenger

        methodChannel = MethodChannel(messenger, METHOD_CHANNEL).apply {
            setMethodCallHandler { call: MethodCall, result: MethodChannel.Result ->
                when (call.method) {
                    "consumePendingTriggers" -> {
                        result.success(consumePendingTriggers(appContext))
                    }

                    "getTriggerCapabilities" -> {
                        result.success(getTriggerCapabilities(appContext))
                    }

                    "requestPinWidget" -> {
                        result.success(requestPinWidget(appContext))
                    }

                    "requestBluetoothPermissions" -> {
                        requestBluetoothPermissions(result)
                    }

                    "configureBluetoothTrigger" -> {
                        val enabled = call.argument<Boolean>("enabled") ?: false
                        val hidTriplePressEnabled =
                            call.argument<Boolean>("hidTriplePressEnabled") ?: true
                        val bleDeviceAddress = call.argument<String>("bleDeviceAddress")
                        val bleCharacteristicUuid = call.argument<String>("bleCharacteristicUuid")
                        result.success(
                            configureBluetoothTrigger(
                                appContext,
                                enabled = enabled,
                                hidTriplePressEnabled = hidTriplePressEnabled,
                                bleDeviceAddress = bleDeviceAddress,
                                bleCharacteristicUuid = bleCharacteristicUuid,
                            ),
                        )
                    }

                    "configureWearableMirror" -> {
                        val enabled = call.argument<Boolean>("enabled") ?: false
                        result.success(configureWearableMirror(appContext, enabled))
                    }

                    "simulateExternalTrigger" -> {
                        val source = normalizeSource(call.argument<String>("source"))
                        dispatchTrigger(appContext, source)
                        result.success(true)
                    }

                    else -> result.notImplemented()
                }
            }
        }

        eventChannel = EventChannel(messenger, EVENT_CHANNEL).apply {
            setStreamHandler(
                object : EventChannel.StreamHandler {
                    override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
                        synchronized(sinkLock) {
                            activeEventSink = events
                        }
                    }

                    override fun onCancel(arguments: Any?) {
                        synchronized(sinkLock) {
                            activeEventSink = null
                        }
                    }
                },
            )
        }
    }

    fun detach() {
        methodChannel?.setMethodCallHandler(null)
        methodChannel = null
        eventChannel?.setStreamHandler(null)
        eventChannel = null
        pendingBluetoothPermissionResult = null
        synchronized(sinkLock) {
            activeEventSink = null
        }
    }

    fun onRequestPermissionsResult(
        requestCode: Int,
        grantResults: IntArray,
    ): Boolean {
        if (requestCode != REQUEST_CODE_BLUETOOTH_PERMISSIONS) return false
        val pending = pendingBluetoothPermissionResult
        pendingBluetoothPermissionResult = null
        val granted = hasBluetoothPermissions(appContext) ||
            (grantResults.isNotEmpty() && grantResults.all { it == PackageManager.PERMISSION_GRANTED })
        pending?.success(granted)
        return true
    }

    private fun requestBluetoothPermissions(result: MethodChannel.Result) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.S || hasBluetoothPermissions(appContext)) {
            result.success(true)
            return
        }
        val activity = hostActivity
        if (activity == null) {
            result.success(false)
            return
        }
        pendingBluetoothPermissionResult?.success(false)
        pendingBluetoothPermissionResult = result
        ActivityCompat.requestPermissions(
            activity,
            arrayOf(
                Manifest.permission.BLUETOOTH_SCAN,
                Manifest.permission.BLUETOOTH_CONNECT,
            ),
            REQUEST_CODE_BLUETOOTH_PERMISSIONS,
        )
    }

    companion object {
        const val METHOD_CHANNEL = "vn.atbm.sos/triggers"
        const val EVENT_CHANNEL = "vn.atbm.sos/trigger_events"

        const val PREFS_PENDING_TRIGGERS = "sos_pending_triggers"
        private const val KEY_PENDING_LIST = "pending_triggers_json"
        private const val MAX_PENDING_QUEUE = 20
        private const val MAX_SEEN_REQUEST_IDS = 64

        const val PREFS_CONFIG = "sos_trigger_config"
        const val KEY_BT_ENABLED = "bt_enabled"
        const val KEY_BT_HID_TRIPLE = "bt_hid_triple"
        const val KEY_BT_ADDRESS = "bt_address"
        const val KEY_BT_CHAR_UUID = "bt_char_uuid"
        const val KEY_WEARABLE_ENABLED = "wearable_mirror_enabled"

        const val EXTRA_SOURCE = "sos_trigger_source"
        const val EXTRA_REQUEST_ID = "sos_trigger_request_id"
        const val EXTRA_TRIGGERED_AT_MS = "sos_triggered_at_ms"
        const val EXTRA_ALREADY_DISPATCHED = "sos_already_dispatched"

        private const val REQUEST_CODE_BLUETOOTH_PERMISSIONS = 4105
        private const val FULL_SCREEN_CHANNEL_ID = "sos_quick_trigger_alert_v1"
        private const val FULL_SCREEN_NOTIFICATION_ID = 4109

        private val VALID_SOURCES = setOf(
            "widget",
            "quick_tile",
            "wearable",
            "bluetooth_button",
            "fall_detection",
            "crash_detection",
            "manual",
        )

        private val queueLock = Any()
        private val sinkLock = Any()
        private val seenRequestIds = LinkedHashSet<String>()
        private val mainHandler = Handler(Looper.getMainLooper())

        @Volatile
        private var activeEventSink: EventChannel.EventSink? = null

        fun normalizeSource(raw: String?): String {
            val cleaned = raw?.trim()?.lowercase().orEmpty()
            return if (VALID_SOURCES.contains(cleaned)) cleaned else "widget"
        }

        fun buildQuickTriggerIntent(
            context: Context,
            source: String,
            requestId: String = UUID.randomUUID().toString(),
            triggeredAtMs: Long = System.currentTimeMillis(),
            alreadyDispatched: Boolean = false,
        ): Intent {
            return Intent(context, SosQuickTriggerActivity::class.java).apply {
                addFlags(
                    Intent.FLAG_ACTIVITY_NEW_TASK or
                        Intent.FLAG_ACTIVITY_CLEAR_TOP or
                        Intent.FLAG_ACTIVITY_SINGLE_TOP,
                )
                putExtra(EXTRA_SOURCE, normalizeSource(source))
                putExtra(EXTRA_REQUEST_ID, requestId)
                putExtra(EXTRA_TRIGGERED_AT_MS, triggeredAtMs)
                putExtra(EXTRA_ALREADY_DISPATCHED, alreadyDispatched)
            }
        }

        /**
         * Được gọi từ background receiver / service (BLE Keyfob, MediaSession, Wearable).
         * Không gọi `startActivity` trực tiếp để tuân thủ Android 10–16 BAL:
         * 1. Rung 3 nhịp + WakeLock ngắn.
         * 2. Gửi payload qua EventChannel hoặc lưu hàng đợi SharedPreferences.
         * 3. Hiển thị Full-Screen Intent notification đánh thức màn hình khóa.
         */
        fun triggerFromBackground(context: Context, rawSource: String) {
            val appCtx = context.applicationContext
            val source = normalizeSource(rawSource)
            val requestId = UUID.randomUUID().toString()
            val triggeredAtMs = System.currentTimeMillis()

            acquireBriefWakeLock(appCtx)
            emitTripleHaptic(appCtx)
            dispatchTrigger(appCtx, source, requestId, triggeredAtMs)
            postFullScreenTriggerNotification(appCtx, source, requestId, triggeredAtMs)
        }

        /**
         * Đẩy sự kiện kích hoạt tới Flutter qua [EventChannel] (nếu đang lắng nghe)
         * hoặc lưu vào `SharedPreferences("sos_pending_triggers")` để [consumePendingTriggers] lấy khi khởi động.
         * Chống trùng lặp theo `requestId`.
         */
        fun dispatchTrigger(
            context: Context,
            rawSource: String,
            requestId: String = UUID.randomUUID().toString(),
            triggeredAtMs: Long = System.currentTimeMillis(),
        ) {
            val appCtx = context.applicationContext
            val source = normalizeSource(rawSource)
            val cleanRequestId = requestId.ifBlank { UUID.randomUUID().toString() }

            synchronized(queueLock) {
                if (seenRequestIds.contains(cleanRequestId)) {
                    return
                }
                seenRequestIds.add(cleanRequestId)
                while (seenRequestIds.size > MAX_SEEN_REQUEST_IDS) {
                    val oldest = seenRequestIds.firstOrNull() ?: break
                    seenRequestIds.remove(oldest)
                }
            }

            val payload = mapOf<String, Any>(
                "source" to source,
                "triggeredAtMs" to triggeredAtMs,
                "requestId" to cleanRequestId,
            )

            val sink = synchronized(sinkLock) { activeEventSink }
            if (sink != null) {
                mainHandler.post {
                    val currentSink = synchronized(sinkLock) { activeEventSink }
                    if (currentSink != null) {
                        try {
                            currentSink.success(payload)
                        } catch (_: Exception) {
                            enqueuePendingTrigger(appCtx, source, triggeredAtMs, cleanRequestId)
                        }
                    } else {
                        enqueuePendingTrigger(appCtx, source, triggeredAtMs, cleanRequestId)
                    }
                }
            } else {
                enqueuePendingTrigger(appCtx, source, triggeredAtMs, cleanRequestId)
            }
        }

        private fun enqueuePendingTrigger(
            context: Context,
            source: String,
            triggeredAtMs: Long,
            requestId: String,
        ) {
            synchronized(queueLock) {
                val prefs = context.getSharedPreferences(PREFS_PENDING_TRIGGERS, Context.MODE_PRIVATE)
                val existingJson = prefs.getString(KEY_PENDING_LIST, "[]") ?: "[]"
                val array = try {
                    JSONArray(existingJson)
                } catch (_: Exception) {
                    JSONArray()
                }

                for (i in 0 until array.length()) {
                    val item = array.optJSONObject(i) ?: continue
                    if (item.optString("requestId") == requestId) {
                        return
                    }
                }

                val entry = JSONObject().apply {
                    put("source", source)
                    put("triggeredAtMs", triggeredAtMs)
                    put("requestId", requestId)
                }
                array.put(entry)

                val trimmed = if (array.length() > MAX_PENDING_QUEUE) {
                    JSONArray().apply {
                        val start = array.length() - MAX_PENDING_QUEUE
                        for (i in start until array.length()) {
                            put(array.optJSONObject(i))
                        }
                    }
                } else {
                    array
                }

                prefs.edit().putString(KEY_PENDING_LIST, trimmed.toString()).commit()
            }
        }

        fun consumePendingTriggers(context: Context): List<Map<String, Any>> {
            synchronized(queueLock) {
                val prefs = context.getSharedPreferences(PREFS_PENDING_TRIGGERS, Context.MODE_PRIVATE)
                val raw = prefs.getString(KEY_PENDING_LIST, null) ?: return emptyList()
                prefs.edit().remove(KEY_PENDING_LIST).commit()

                val array = try {
                    JSONArray(raw)
                } catch (_: Exception) {
                    return emptyList()
                }

                val out = ArrayList<Map<String, Any>>(array.length())
                val dedupe = HashSet<String>()
                for (i in 0 until array.length()) {
                    val obj = array.optJSONObject(i) ?: continue
                    val requestId = obj.optString("requestId").takeIf { it.isNotBlank() } ?: continue
                    if (!dedupe.add(requestId)) continue
                    val source = normalizeSource(obj.optString("source"))
                    val triggeredAtMs = obj.optLong("triggeredAtMs", System.currentTimeMillis())
                    out.add(
                        mapOf(
                            "source" to source,
                            "triggeredAtMs" to triggeredAtMs,
                            "requestId" to requestId,
                        ),
                    )
                }
                return out
            }
        }

        fun hasBluetoothPermissions(context: Context): Boolean {
            return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                ContextCompat.checkSelfPermission(
                    context,
                    Manifest.permission.BLUETOOTH_SCAN,
                ) == PackageManager.PERMISSION_GRANTED &&
                    ContextCompat.checkSelfPermission(
                        context,
                        Manifest.permission.BLUETOOTH_CONNECT,
                    ) == PackageManager.PERMISSION_GRANTED
            } else {
                true
            }
        }

        fun getTriggerCapabilities(context: Context): Map<String, Any> {
            val appWidgetAvailable = try {
                AppWidgetManager.getInstance(context) != null
            } catch (_: Exception) {
                false
            }
            val isTileSupported = Build.VERSION.SDK_INT >= Build.VERSION_CODES.N
            val supportsBleKeyfob = context.packageManager
                .hasSystemFeature(PackageManager.FEATURE_BLUETOOTH_LE)

            return mapOf(
                "supportsWidget" to appWidgetAvailable,
                "supportsQuickTile" to isTileSupported,
                "supportsBleKeyfob" to supportsBleKeyfob,
                "supportsWearable" to true,
                "bluetoothPermissionsGranted" to hasBluetoothPermissions(context),
                "isTileSupported" to isTileSupported,
            )
        }

        fun requestPinWidget(context: Context): Boolean {
            if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return false
            return try {
                val manager = AppWidgetManager.getInstance(context) ?: return false
                if (!manager.isRequestPinAppWidgetSupported) return false
                val provider = ComponentName(context, SosAppWidgetProvider::class.java)
                manager.requestPinAppWidget(provider, null, null)
            } catch (_: Exception) {
                false
            }
        }

        fun configureBluetoothTrigger(
            context: Context,
            enabled: Boolean,
            hidTriplePressEnabled: Boolean,
            bleDeviceAddress: String?,
            bleCharacteristicUuid: String?,
        ): Boolean {
            val prefs = context.getSharedPreferences(PREFS_CONFIG, Context.MODE_PRIVATE)
            prefs.edit()
                .putBoolean(KEY_BT_ENABLED, enabled)
                .putBoolean(KEY_BT_HID_TRIPLE, hidTriplePressEnabled)
                .putString(KEY_BT_ADDRESS, bleDeviceAddress?.trim()?.takeIf { it.isNotEmpty() })
                .putString(KEY_BT_CHAR_UUID, bleCharacteristicUuid?.trim()?.takeIf { it.isNotEmpty() })
                .apply()

            val serviceIntent = Intent(context, SosBluetoothTriggerService::class.java).apply {
                putExtra(KEY_BT_HID_TRIPLE, hidTriplePressEnabled)
                putExtra(KEY_BT_ADDRESS, bleDeviceAddress?.trim())
                putExtra(KEY_BT_CHAR_UUID, bleCharacteristicUuid?.trim())
            }
            return try {
                if (enabled) {
                    ContextCompat.startForegroundService(context, serviceIntent)
                } else {
                    context.stopService(serviceIntent)
                }
                true
            } catch (_: Exception) {
                false
            }
        }

        fun configureWearableMirror(context: Context, enabled: Boolean): Boolean {
            val prefs = context.getSharedPreferences(PREFS_CONFIG, Context.MODE_PRIVATE)
            prefs.edit().putBoolean(KEY_WEARABLE_ENABLED, enabled).apply()
            return if (enabled) {
                SosWearableBridge.showWatchMirroredNotification(context)
            } else {
                SosWearableBridge.cancelWatchMirroredNotification(context)
                true
            }
        }

        fun emitTripleHaptic(context: Context) {
            try {
                val pattern = longArrayOf(0, 120, 80, 120, 80, 160)
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                    val vm = context.getSystemService(Context.VIBRATOR_MANAGER_SERVICE) as? VibratorManager
                    val vibrator = vm?.defaultVibrator
                    vibrator?.vibrate(VibrationEffect.createWaveform(pattern, -1))
                } else if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                    @Suppress("DEPRECATION")
                    val vibrator = context.getSystemService(Context.VIBRATOR_SERVICE) as? Vibrator
                    vibrator?.vibrate(VibrationEffect.createWaveform(pattern, -1))
                } else {
                    @Suppress("DEPRECATION")
                    val vibrator = context.getSystemService(Context.VIBRATOR_SERVICE) as? Vibrator
                    @Suppress("DEPRECATION")
                    vibrator?.vibrate(pattern, -1)
                }
            } catch (_: Exception) {
            }
        }

        fun acquireBriefWakeLock(context: Context, timeoutMs: Long = 5_000L) {
            try {
                if (ContextCompat.checkSelfPermission(context, Manifest.permission.WAKE_LOCK) !=
                    PackageManager.PERMISSION_GRANTED
                ) {
                    return
                }
                val pm = context.getSystemService(Context.POWER_SERVICE) as? PowerManager ?: return
                val wl = pm.newWakeLock(
                    PowerManager.PARTIAL_WAKE_LOCK,
                    "vn.atbm.sos:external_trigger_wakelock",
                )
                wl.setReferenceCounted(false)
                wl.acquire(timeoutMs)
            } catch (_: Exception) {
            }
        }

        private fun postFullScreenTriggerNotification(
            context: Context,
            source: String,
            requestId: String,
            triggeredAtMs: Long,
        ) {
            try {
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU &&
                    ContextCompat.checkSelfPermission(
                        context,
                        Manifest.permission.POST_NOTIFICATIONS,
                    ) != PackageManager.PERMISSION_GRANTED
                ) {
                    return
                }

                val manager = context.getSystemService(Context.NOTIFICATION_SERVICE) as? NotificationManager
                    ?: return
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                    val channel = NotificationChannel(
                        FULL_SCREEN_CHANNEL_ID,
                        "Cảnh báo kích hoạt SOS khẩn cấp",
                        NotificationManager.IMPORTANCE_HIGH,
                    ).apply {
                        description = "Thông báo ưu tiên cao khi kích hoạt SOS từ nút ngoài hoặc đồng hồ"
                        enableVibration(true)
                        lockscreenVisibility = NotificationCompat.VISIBILITY_PUBLIC
                    }
                    manager.createNotificationChannel(channel)
                }

                val launchIntent = buildQuickTriggerIntent(
                    context,
                    source,
                    requestId,
                    triggeredAtMs,
                    alreadyDispatched = true,
                )
                val fullScreenPi = PendingIntent.getActivity(
                    context,
                    requestId.hashCode(),
                    launchIntent,
                    PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
                )

                val sourceLabel = when (source) {
                    "bluetooth_button" -> "Nút Bluetooth"
                    "wearable" -> "Đồng hồ thông minh"
                    "quick_tile" -> "Ô Quick Settings"
                    else -> "Tiện ích nhanh"
                }

                val notification = NotificationCompat.Builder(context, FULL_SCREEN_CHANNEL_ID)
                    .setSmallIcon(android.R.drawable.ic_dialog_alert)
                    .setContentTitle("SOS đã được kích hoạt")
                    .setContentText("Nguồn: $sourceLabel — Chạm để mở ứng dụng")
                    .setPriority(NotificationCompat.PRIORITY_MAX)
                    .setCategory(NotificationCompat.CATEGORY_ALARM)
                    .setVisibility(NotificationCompat.VISIBILITY_PUBLIC)
                    .setAutoCancel(true)
                    .setFullScreenIntent(fullScreenPi, true)
                    .setContentIntent(fullScreenPi)
                    .build()

                NotificationManagerCompat.from(context)
                    .notify(FULL_SCREEN_NOTIFICATION_ID, notification)
            } catch (_: Exception) {
            }
        }
    }
}
