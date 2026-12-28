package vn.atbm.sos.sos_safe_family

import android.Manifest
import android.app.NotificationChannel
import android.app.KeyguardManager
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.pm.PackageManager
import android.net.Uri
import android.media.AudioAttributes
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.util.Log
import android.provider.Settings
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import android.util.Base64
import androidx.core.app.NotificationCompat
import androidx.core.app.NotificationManagerCompat
import androidx.core.content.ContextCompat
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import org.json.JSONArray
import org.json.JSONObject
import java.security.KeyStore
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec

/**
 * Cầu nối native cho Thẻ Y Tế Khẩn Cấp (R4.2 — Zero-Server-PHI, Lock-screen OFF mặc định).
 *
 * - Dữ liệu chỉ lưu cục bộ trong `SharedPreferences("sos_medical_lock_cache")` được mã hóa
 *   bằng khóa AndroidKeyStore AES-256-GCM (`sos_medical_lock_key`) khi người dùng chủ động bật
 *   `showOnLockScreen = true`.
 * - Khi tắt hoặc wipe, xóa sạch cache mã hóa và hủy thông báo ngay lập tức.
 * - Mở trình quay số nhanh `112/113/114/115` bằng `Intent.ACTION_DIAL` (không tự động gọi).
 */
class MedicalCardHandler(private val context: Context) {

    private val appContext: Context = context.applicationContext
    private var channel: MethodChannel? = null

    fun attach(flutterEngine: FlutterEngine) {
        // Chỉ đăng ký receiver khi opt-in đang bật.
        if (isLockScreenCardActive(appContext)) {
            registerLockRepostReceiver(appContext)
        }
        channel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL_NAME).apply {
            setMethodCallHandler { call: MethodCall, result: MethodChannel.Result ->
                when (call.method) {
                    "syncLockScreenCard" -> {
                        val args = call.arguments as? Map<*, *> ?: emptyMap<String, Any>()
                        result.success(syncLockScreenCard(appContext, args))
                    }

                    "clearLockScreenCard" -> {
                        result.success(clearLockScreenCard(appContext))
                    }

                    "isLockScreenCardActive" -> {
                        result.success(isLockScreenCardActive(appContext))
                    }

                    "openNotificationSettings" -> {
                        result.success(openNotificationSettings(appContext))
                    }

                    "isLockNotificationActive" -> {
                        result.success(isLockNotificationActive(appContext))
                    }

                    "openDialer" -> {
                        val number = call.argument<String>("number")?.trim().orEmpty()
                        val dryRun = call.argument<Boolean>("dryRun") ?: false
                        result.success(openDialer(appContext, number, dryRun))
                    }

                    else -> result.notImplemented()
                }
            }
        }
    }

    fun detach() {
        channel?.setMethodCallHandler(null)
        channel = null
    }

    companion object {
        const val CHANNEL_NAME = "vn.atbm.sos/medical_card"
        const val PREFS_LOCK_CACHE = "sos_medical_lock_cache"
        private const val KEY_IV_B64 = "iv_b64"
        private const val KEY_CT_B64 = "ct_b64"

        private const val KEYSTORE_PROVIDER = "AndroidKeyStore"
        private const val KEY_ALIAS = "sos_medical_lock_key"
        private const val AES_GCM_TRANSFORMATION = "AES/GCM/NoPadding"
        private const val GCM_TAG_BITS = 128

        // Channel cũ "sos_medical_lock" được tạo với IMPORTANCE_LOW nên Android
        // xếp thông báo vào nhóm im lặng (Aggregate_SilentSection) và thu nhỏ
        // ở màn hình khóa. Android không cho app tự nâng importance của channel
        // đã tồn tại, vì vậy phải chuyển sang channel mới IMPORTANCE_DEFAULT.
        private const val LEGACY_LOCK_NOTIFICATION_CHANNEL_ID = "sos_medical_lock"
        const val LOCK_NOTIFICATION_CHANNEL_ID = "sos_medical_lock_v2"
        const val LOCK_NOTIFICATION_ID = 4209

        /**
         * Đồng bộ cache mã hóa và đăng lối tắt thông báo.
         *
         * Trả về trạng thái thật thay vì chỉ Boolean: cache có thể đã lưu nhưng
         * thông báo không đăng được (thiếu quyền POST_NOTIFICATIONS, thông báo
         * bị tắt, channel bị chặn/hạ mức). UI dựa vào `status` để báo đúng
         * tình trạng, không báo thành công giả.
         */
        fun syncLockScreenCard(context: Context, args: Map<*, *>): Map<String, Any> {
            val appCtx = context.applicationContext
            val showOnLockScreen = args["showOnLockScreen"] == true
            if (!showOnLockScreen) {
                val cleared = clearLockScreenCard(appCtx)
                return syncResult(
                    status = if (cleared) "cleared" else "failed",
                    cacheSaved = false,
                    notificationPosted = false,
                )
            }

            val cardData = (args["card"] as? Map<*, *>) ?: args
            val json = JSONObject().apply {
                put("fullName", cardData["fullName"]?.toString()?.trim().orEmpty())
                put("bloodType", cardData["bloodType"]?.toString()?.trim().orEmpty())
                put("allergies", formatStringList(cardData["allergies"]))
                put("chronicConditions", formatStringList(cardData["chronicConditions"]))
                put("medications", formatStringList(cardData["medications"]))
                put("notes", cardData["notes"]?.toString()?.trim().orEmpty())
                put("emergencyContacts", serializeContacts(cardData["emergencyContacts"]))
            }

            return try {
                val secretKey = getOrCreateKey()
                val cipher = Cipher.getInstance(AES_GCM_TRANSFORMATION)
                cipher.init(Cipher.ENCRYPT_MODE, secretKey)
                val ciphertext = cipher.doFinal(json.toString().toByteArray(Charsets.UTF_8))
                val iv = cipher.iv

                val prefs = appCtx.getSharedPreferences(PREFS_LOCK_CACHE, Context.MODE_PRIVATE)
                val committed = prefs.edit()
                    .putString(KEY_IV_B64, Base64.encodeToString(iv, Base64.NO_WRAP))
                    .putString(KEY_CT_B64, Base64.encodeToString(ciphertext, Base64.NO_WRAP))
                    .commit()
                if (!committed) {
                    throw IllegalStateException("Không ghi được cache Thẻ Y tế")
                }

                registerLockRepostReceiver(appCtx)
                val notificationStatus =
                    postLockScreenNotification(appCtx, json.optString("bloodType"))
                syncResult(
                    status = notificationStatus,
                    cacheSaved = true,
                    notificationPosted =
                        notificationStatus == "posted" ||
                            notificationStatus == "posted_pending" ||
                            notificationStatus == "posted_low_importance",
                    context = appCtx,
                )
            } catch (_: Exception) {
                clearLockScreenCard(appCtx)
                syncResult(
                    status = "failed",
                    cacheSaved = false,
                    notificationPosted = false,
                    context = appCtx,
                )
            }
        }

        private fun syncResult(
            status: String,
            cacheSaved: Boolean,
            notificationPosted: Boolean,
            context: Context? = null,
        ): Map<String, Any> {
            val result = mutableMapOf<String, Any>(
                "ok" to (
                    status == "posted" ||
                        status == "posted_pending" ||
                        status == "cleared"
                    ),
                "status" to status,
                "cacheSaved" to cacheSaved,
                "notificationPosted" to notificationPosted,
            )
            if (context != null) {
                result["hasPostPermission"] = hasPostNotificationPermission(context)
                result["notificationsEnabled"] =
                    NotificationManagerCompat.from(context).areNotificationsEnabled()
                result["channelImportance"] = currentChannelImportance(context)
                result["notificationActive"] = isLockNotificationActive(context)
                // Chỉ để UI chọn hướng dẫn cài đặt theo hãng máy (ví dụ MIUI
                // có công tắc thông báo màn hình khóa riêng mà app không đọc
                // được trạng thái). Không phải dữ liệu y tế.
                result["deviceManufacturer"] = Build.MANUFACTURER ?: ""
            }
            return result
        }

        private fun hasPostNotificationPermission(context: Context): Boolean {
            if (Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU) return true
            return ContextCompat.checkSelfPermission(
                context,
                Manifest.permission.POST_NOTIFICATIONS,
            ) == PackageManager.PERMISSION_GRANTED
        }

        private fun currentChannelImportance(context: Context): Int {
            if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) {
                return NotificationManager.IMPORTANCE_DEFAULT
            }
            val manager =
                context.getSystemService(Context.NOTIFICATION_SERVICE) as? NotificationManager
                    ?: return NotificationManager.IMPORTANCE_NONE
            return manager.getNotificationChannel(LOCK_NOTIFICATION_CHANNEL_ID)
                ?.importance ?: NotificationManager.IMPORTANCE_NONE
        }

        private fun isLockNotificationActive(context: Context): Boolean {
            val manager =
                context.getSystemService(Context.NOTIFICATION_SERVICE) as? NotificationManager
                    ?: return false
            return try {
                manager.activeNotifications.any { it.id == LOCK_NOTIFICATION_ID }
            } catch (_: Exception) {
                false
            }
        }

        /**
         * Mở cài đặt thông báo để người dùng tự cấp quyền / bật lại channel.
         * Nếu channel đang bị chặn hoặc bị hạ mức hiển thị thì mở thẳng cài đặt
         * của channel; ngược lại mở cài đặt thông báo của ứng dụng.
         */
        fun openNotificationSettings(context: Context): Boolean {
            val appCtx = context.applicationContext
            val channelImportance = currentChannelImportance(appCtx)
            val intents = mutableListOf<Intent>()
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O &&
                channelImportance < NotificationManager.IMPORTANCE_DEFAULT
            ) {
                intents += Intent(Settings.ACTION_CHANNEL_NOTIFICATION_SETTINGS).apply {
                    putExtra(Settings.EXTRA_APP_PACKAGE, appCtx.packageName)
                    putExtra(Settings.EXTRA_CHANNEL_ID, LOCK_NOTIFICATION_CHANNEL_ID)
                }
            }
            intents += Intent(Settings.ACTION_APP_NOTIFICATION_SETTINGS).apply {
                putExtra(Settings.EXTRA_APP_PACKAGE, appCtx.packageName)
            }
            intents += Intent(
                Settings.ACTION_APPLICATION_DETAILS_SETTINGS,
                Uri.parse("package:${appCtx.packageName}"),
            )
            for (intent in intents) {
                try {
                    intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                    appCtx.startActivity(intent)
                    return true
                } catch (_: Exception) {
                    // Thử intent dự phòng tiếp theo.
                }
            }
            return false
        }

        // --- Đăng lại khi máy đã khóa (bằng chứng A/B H4 trên MIUI) ---
        // MIUI 14 không hiện trên màn hình khóa thông báo được đăng lúc máy
        // đang mở khóa, nhưng hiện thông báo đăng trong lúc đã khóa. Vì vậy
        // khi màn hình tắt, ứng dụng kiểm tra hữu hạn vài mốc và chỉ đăng
        // lại một lần khi KeyguardManager xác nhận máy đã khóa thật
        // (SCREEN_OFF không đồng nghĩa đã khóa: còn thời gian chờ khóa và
        // Smart Lock). Không polling liên tục, không foreground service.
        //
        // Giới hạn: receiver đăng ký runtime trong tiến trình ứng dụng.
        // Khi tiến trình bị đóng (vuốt Recent Apps trên MIUI thường giết
        // tiến trình, force-stop, hệ thống thu hồi), cơ chế này không còn
        // hoạt động; thông báo đã đăng trước đó vẫn nằm trong shade.
        private const val LOCK_REPOST_LOG_TAG = "MedicalCardLock"
        private val lockCheckHandler = Handler(Looper.getMainLooper())
        private val lockCheckDelaysMs = longArrayOf(2_000, 8_000, 20_000, 45_000)
        private var lockReceiverRegistered = false
        private val lockCycle = MedicalLockCycleStateMachine()
        private val pendingLockChecks = mutableListOf<Runnable>()

        private val lockStateReceiver = object : BroadcastReceiver() {
            override fun onReceive(context: Context, intent: Intent) {
                when (intent.action) {
                    Intent.ACTION_SCREEN_OFF -> onScreenOff(context)
                    Intent.ACTION_SCREEN_ON -> onScreenOn(context)
                    Intent.ACTION_USER_PRESENT -> onUserPresent()
                }
            }
        }

        fun registerLockRepostReceiver(context: Context) {
            if (lockReceiverRegistered) return
            val appCtx = context.applicationContext
            val filter = IntentFilter().apply {
                addAction(Intent.ACTION_SCREEN_OFF)
                addAction(Intent.ACTION_SCREEN_ON)
                addAction(Intent.ACTION_USER_PRESENT)
            }
            try {
                appCtx.registerReceiver(lockStateReceiver, filter)
                lockReceiverRegistered = true
            } catch (_: Exception) {
                // Không đăng ký được thì giữ nguyên hành vi cũ: thông báo
                // vẫn đăng lúc opt-in và nằm trong shade.
            }
        }

        private fun unregisterLockRepostReceiver(context: Context) {
            if (!lockReceiverRegistered) return
            try {
                context.applicationContext.unregisterReceiver(lockStateReceiver)
            } catch (_: Exception) {
                // Receiver có thể đã bị hệ thống gỡ; bỏ qua an toàn.
            }
            lockReceiverRegistered = false
        }

        private fun isKeyguardLocked(context: Context): Boolean {
            val keyguard = context.getSystemService(Context.KEYGUARD_SERVICE)
                as? KeyguardManager
            return keyguard?.isKeyguardLocked == true
        }

        private fun onScreenOff(context: Context) {
            val appCtx = context.applicationContext
            val decision = lockCycle.onScreenOff(isLockScreenCardActive(appCtx))
            if (decision.action !=
                MedicalLockCycleStateMachine.Action.SCHEDULE_CHECKS
            ) {
                return
            }
            cancelPendingLockChecks()
            for (delayMs in lockCheckDelaysMs) {
                val check = Runnable {
                    val checkDecision = lockCycle.onScheduledCheck(
                        checkGeneration = decision.generation,
                        keyguardLocked = isKeyguardLocked(appCtx),
                        cacheActive = isLockScreenCardActive(appCtx),
                    )
                    if (checkDecision.action ==
                        MedicalLockCycleStateMachine.Action.REPOST_NOW
                    ) {
                        repostWhileLocked(appCtx)
                    }
                }
                pendingLockChecks += check
                lockCheckHandler.postDelayed(check, delayMs)
            }
        }

        private fun onScreenOn(context: Context) {
            val appCtx = context.applicationContext
            val decision = lockCycle.onScreenOn(
                keyguardLocked = isKeyguardLocked(appCtx),
                cacheActive = isLockScreenCardActive(appCtx),
            )
            when (decision.action) {
                MedicalLockCycleStateMachine.Action.REPOST_NOW ->
                    repostWhileLocked(appCtx)
                MedicalLockCycleStateMachine.Action.END_CYCLE ->
                    cancelPendingLockChecks()
                else -> Unit
            }
        }

        private fun onUserPresent() {
            lockCycle.onUserPresent()
            cancelPendingLockChecks()
        }

        private fun repostWhileLocked(appCtx: Context) {
            cancelPendingLockChecks()
            if (!isLockScreenCardActive(appCtx)) return
            val bloodType = readCachedBloodType(appCtx)
            NotificationManagerCompat.from(appCtx).cancel(LOCK_NOTIFICATION_ID)
            val status = postLockScreenNotification(appCtx, bloodType)
            Log.i(LOCK_REPOST_LOG_TAG, "repost while locked status=$status")
        }

        private fun cancelPendingLockChecks() {
            for (check in pendingLockChecks) {
                lockCheckHandler.removeCallbacks(check)
            }
            pendingLockChecks.clear()
        }

        /** Hủy mọi callback đăng lại đang chờ (tắt opt-in/wipe). */
        private fun cancelLockRepost(context: Context) {
            lockCycle.cancelAll()
            cancelPendingLockChecks()
            unregisterLockRepostReceiver(context)
        }

        /** Đọc nhóm máu từ cache mã hóa để tiêu đề thông báo không đổi. */
        private fun readCachedBloodType(context: Context): String {
            return try {
                val prefs = context.getSharedPreferences(
                    PREFS_LOCK_CACHE,
                    Context.MODE_PRIVATE,
                )
                val ivB64 = prefs.getString(KEY_IV_B64, null) ?: return ""
                val ctB64 = prefs.getString(KEY_CT_B64, null) ?: return ""
                val cipher = Cipher.getInstance(AES_GCM_TRANSFORMATION)
                cipher.init(
                    Cipher.DECRYPT_MODE,
                    getOrCreateKey(),
                    GCMParameterSpec(
                        GCM_TAG_BITS,
                        Base64.decode(ivB64, Base64.NO_WRAP),
                    ),
                )
                val plain = cipher.doFinal(Base64.decode(ctB64, Base64.NO_WRAP))
                JSONObject(String(plain, Charsets.UTF_8))
                    .optString("bloodType")
                    .trim()
            } catch (_: Exception) {
                ""
            }
        }

        fun clearLockScreenCard(context: Context): Boolean {
            val appCtx = context.applicationContext
            // Tắt opt-in/wipe phải hủy mọi callback đăng lại đang chờ và
            // ngăn thông báo xuất hiện lại.
            cancelLockRepost(appCtx)
            return try {
                val committed = appCtx
                    .getSharedPreferences(PREFS_LOCK_CACHE, Context.MODE_PRIVATE)
                    .edit()
                    .clear()
                    .commit()
                NotificationManagerCompat.from(appCtx).cancel(LOCK_NOTIFICATION_ID)
                deleteLegacyNotificationChannel(appCtx)
                committed
            } catch (_: Exception) {
                false
            }
        }

        fun isLockScreenCardActive(context: Context): Boolean {
            val prefs = context.applicationContext
                .getSharedPreferences(PREFS_LOCK_CACHE, Context.MODE_PRIVATE)
            val iv = prefs.getString(KEY_IV_B64, null)
            val ct = prefs.getString(KEY_CT_B64, null)
            return !iv.isNullOrBlank() && !ct.isNullOrBlank()
        }

        fun decryptLockScreenCard(context: Context): JSONObject? {
            val appCtx = context.applicationContext
            val prefs = appCtx.getSharedPreferences(PREFS_LOCK_CACHE, Context.MODE_PRIVATE)
            val ivB64 = prefs.getString(KEY_IV_B64, null) ?: return null
            val ctB64 = prefs.getString(KEY_CT_B64, null) ?: return null

            return try {
                val keyStore = KeyStore.getInstance(KEYSTORE_PROVIDER).apply { load(null) }
                val secretKey = keyStore.getKey(KEY_ALIAS, null) as? SecretKey ?: return null
                val iv = Base64.decode(ivB64, Base64.NO_WRAP)
                val ct = Base64.decode(ctB64, Base64.NO_WRAP)
                val cipher = Cipher.getInstance(AES_GCM_TRANSFORMATION)
                cipher.init(Cipher.DECRYPT_MODE, secretKey, GCMParameterSpec(GCM_TAG_BITS, iv))
                val plainBytes = cipher.doFinal(ct)
                JSONObject(String(plainBytes, Charsets.UTF_8))
            } catch (_: Exception) {
                null
            }
        }

        fun openDialer(context: Context, number: String, dryRun: Boolean): Map<String, Any> {
            val cleanNumber = number.trim()
            if (cleanNumber.isEmpty()) {
                return mapOf(
                    "ok" to false,
                    "mode" to "intent_dial",
                    "number" to cleanNumber,
                )
            }
            if (dryRun) {
                return mapOf(
                    "ok" to true,
                    "mode" to "dry_run",
                    "number" to cleanNumber,
                )
            }

            val intent = Intent(Intent.ACTION_DIAL, Uri.parse("tel:$cleanNumber")).apply {
                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            }
            return try {
                if (intent.resolveActivity(context.packageManager) == null) {
                    mapOf(
                        "ok" to false,
                        "mode" to "intent_dial",
                        "number" to cleanNumber,
                    )
                } else {
                    context.startActivity(intent)
                    mapOf(
                        "ok" to true,
                        "mode" to "intent_dial",
                        "number" to cleanNumber,
                    )
                }
            } catch (_: Exception) {
                mapOf(
                    "ok" to false,
                    "mode" to "intent_dial",
                    "number" to cleanNumber,
                )
            }
        }

        private fun getOrCreateKey(): SecretKey {
            val keyStore = KeyStore.getInstance(KEYSTORE_PROVIDER).apply { load(null) }
            val existing = keyStore.getKey(KEY_ALIAS, null) as? SecretKey
            if (existing != null) return existing

            val keyGen = KeyGenerator.getInstance(
                KeyProperties.KEY_ALGORITHM_AES,
                KEYSTORE_PROVIDER,
            )
            val spec = KeyGenParameterSpec.Builder(
                KEY_ALIAS,
                KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT,
            )
                .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
                .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
                .setKeySize(256)
                .build()
            keyGen.init(spec)
            return keyGen.generateKey()
        }

        private fun formatStringList(raw: Any?): String {
            return when (raw) {
                null -> ""
                is Iterable<*> -> raw
                    .mapNotNull { it?.toString()?.trim()?.takeIf(String::isNotEmpty) }
                    .joinToString(", ")

                is Array<*> -> raw
                    .mapNotNull { it?.toString()?.trim()?.takeIf(String::isNotEmpty) }
                    .joinToString(", ")

                is JSONArray -> {
                    val items = ArrayList<String>(raw.length())
                    for (i in 0 until raw.length()) {
                        val item = raw.opt(i)?.toString()?.trim().orEmpty()
                        if (item.isNotEmpty()) items.add(item)
                    }
                    items.joinToString(", ")
                }

                else -> {
                    val s = raw.toString().trim()
                    if (s == "[]") "" else s
                }
            }
        }

        private fun serializeContacts(raw: Any?): JSONArray {
            val out = JSONArray()
            if (raw is Iterable<*>) {
                for (item in raw) {
                    when (item) {
                        is Map<*, *> -> {
                            val obj = JSONObject().apply {
                                put("name", item["name"]?.toString()?.trim().orEmpty())
                                put("phone", item["phone"]?.toString()?.trim().orEmpty())
                            }
                            out.put(obj)
                        }

                        is String -> {
                            if (item.isNotBlank()) out.put(item.trim())
                        }
                    }
                }
            }
            return out
        }

        private fun deleteLegacyNotificationChannel(context: Context) {
            if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
            try {
                val manager =
                    context.getSystemService(Context.NOTIFICATION_SERVICE) as? NotificationManager
                manager?.deleteNotificationChannel(LEGACY_LOCK_NOTIFICATION_CHANNEL_ID)
            } catch (_: Exception) {
            }
        }

        /**
         * Đăng lối tắt Thẻ Y tế trên màn hình khóa và trả mã trạng thái:
         * `posted`, `posted_low_importance`, `permission_denied`,
         * `notifications_disabled`, `channel_blocked` hoặc `failed`.
         *
         * Chỉ gọi khi người dùng đã opt-in. Không dùng full-screen intent,
         * không vượt qua PIN: chạm vào thông báo mở [MedicalCardLockActivity]
         * (showWhenLocked) hiển thị đúng phần thẻ người dùng đã đồng ý chia sẻ.
         */
        private fun postLockScreenNotification(context: Context, bloodType: String): String {
            if (!hasPostNotificationPermission(context)) {
                return "permission_denied"
            }
            if (!NotificationManagerCompat.from(context).areNotificationsEnabled()) {
                return "notifications_disabled"
            }

            return try {
                val manager = context.getSystemService(Context.NOTIFICATION_SERVICE) as? NotificationManager
                    ?: return "failed"
                deleteLegacyNotificationChannel(context)
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                    // IMPORTANCE_DEFAULT để thông báo nằm ở khu vực chính của
                    // màn hình khóa thay vì nhóm im lặng như IMPORTANCE_LOW,
                    // nhưng tắt âm thanh/rung để không gây phiền và không
                    // hiện heads-up như IMPORTANCE_HIGH.
                    val channel = NotificationChannel(
                        LOCK_NOTIFICATION_CHANNEL_ID,
                        "Thẻ Y tế Khẩn cấp trên màn hình khóa",
                        NotificationManager.IMPORTANCE_DEFAULT,
                    ).apply {
                        description =
                            "Lối tắt mở Thẻ Y tế Khẩn cấp khi màn hình đang khóa"
                        lockscreenVisibility = NotificationCompat.VISIBILITY_PUBLIC
                        setSound(null, null as AudioAttributes?)
                        enableVibration(false)
                        setShowBadge(false)
                    }
                    manager.createNotificationChannel(channel)

                    // Người dùng có thể đã tự hạ/tắt channel trong Cài đặt;
                    // app không được tự nâng lại, chỉ báo đúng trạng thái.
                    val actualChannel =
                        manager.getNotificationChannel(LOCK_NOTIFICATION_CHANNEL_ID)
                    val importance =
                        actualChannel?.importance ?: NotificationManager.IMPORTANCE_NONE
                    if (importance == NotificationManager.IMPORTANCE_NONE) {
                        return "channel_blocked"
                    }
                }

                val launchIntent = Intent(context, MedicalCardLockActivity::class.java).apply {
                    addFlags(
                        Intent.FLAG_ACTIVITY_NEW_TASK or
                            Intent.FLAG_ACTIVITY_CLEAR_TOP or
                            Intent.FLAG_ACTIVITY_SINGLE_TOP,
                    )
                }
                val pendingIntent = PendingIntent.getActivity(
                    context,
                    LOCK_NOTIFICATION_ID,
                    launchIntent,
                    PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
                )

                val title = if (bloodType.isNotBlank()) {
                    "Thẻ Y tế Khẩn cấp • Nhóm máu $bloodType"
                } else {
                    "Thẻ Y tế Khẩn cấp"
                }
                val body = "Chạm để mở thẻ y tế khẩn cấp ngay trên màn hình khóa"

                val notification = NotificationCompat.Builder(context, LOCK_NOTIFICATION_CHANNEL_ID)
                    .setSmallIcon(android.R.drawable.ic_dialog_alert)
                    .setContentTitle(title)
                    .setContentText(body)
                    .setStyle(NotificationCompat.BigTextStyle().bigText(body))
                    .setOngoing(true)
                    .setAutoCancel(false)
                    .setOnlyAlertOnce(true)
                    .setShowWhen(false)
                    .setCategory(NotificationCompat.CATEGORY_STATUS)
                    .setPriority(NotificationCompat.PRIORITY_DEFAULT)
                    .setVisibility(NotificationCompat.VISIBILITY_PUBLIC)
                    .setContentIntent(pendingIntent)
                    .addAction(
                        android.R.drawable.ic_dialog_info,
                        "Mở thẻ y tế",
                        pendingIntent,
                    )
                    .build()

                NotificationManagerCompat.from(context).notify(LOCK_NOTIFICATION_ID, notification)

                if (currentChannelImportance(context) <
                    NotificationManager.IMPORTANCE_DEFAULT
                ) {
                    // Đã đăng nhưng người dùng hạ mức channel: thông báo có thể
                    // nằm trong nhóm im lặng, UI cần hướng dẫn bật lại.
                    return "posted_low_importance"
                }
                if (!isLockNotificationActive(context)) {
                    // notify() là IPC bất đồng bộ: kiểm tra ngay có thể đọc
                    // sớm trước khi hệ thống cập nhật (bằng chứng A/B: có
                    // lượt báo failed nhưng thông báo thực tế đã đăng).
                    // Trả trạng thái chờ để phía Dart xác nhận bất đồng bộ
                    // với thời gian chờ hữu hạn, không chặn main thread và
                    // không kết luận thất bại vội.
                    return "posted_pending"
                }
                "posted"
            } catch (_: Exception) {
                "failed"
            }
        }
    }
}
