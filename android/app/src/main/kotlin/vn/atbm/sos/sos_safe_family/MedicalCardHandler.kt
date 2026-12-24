package vn.atbm.sos.sos_safe_family

import android.Manifest
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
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

        const val LOCK_NOTIFICATION_CHANNEL_ID = "sos_medical_lock"
        const val LOCK_NOTIFICATION_ID = 4209

        fun syncLockScreenCard(context: Context, args: Map<*, *>): Boolean {
            val appCtx = context.applicationContext
            val showOnLockScreen = args["showOnLockScreen"] == true
            if (!showOnLockScreen) {
                clearLockScreenCard(appCtx)
                return false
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
                prefs.edit()
                    .putString(KEY_IV_B64, Base64.encodeToString(iv, Base64.NO_WRAP))
                    .putString(KEY_CT_B64, Base64.encodeToString(ciphertext, Base64.NO_WRAP))
                    .commit()

                postLockScreenNotification(appCtx, json.optString("bloodType"))
                true
            } catch (_: Exception) {
                clearLockScreenCard(appCtx)
                false
            }
        }

        fun clearLockScreenCard(context: Context): Boolean {
            val appCtx = context.applicationContext
            return try {
                appCtx.getSharedPreferences(PREFS_LOCK_CACHE, Context.MODE_PRIVATE)
                    .edit()
                    .clear()
                    .commit()
                NotificationManagerCompat.from(appCtx).cancel(LOCK_NOTIFICATION_ID)
                true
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

        private fun postLockScreenNotification(context: Context, bloodType: String) {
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
                        LOCK_NOTIFICATION_CHANNEL_ID,
                        "Thẻ Y tế Khẩn cấp trên màn hình khóa",
                        NotificationManager.IMPORTANCE_LOW,
                    ).apply {
                        description = "Hiển thị lối tắt xem Thẻ Y tế Khẩn cấp khi màn hình khóa"
                        lockscreenVisibility = NotificationCompat.VISIBILITY_PUBLIC
                    }
                    manager.createNotificationChannel(channel)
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

                val notification = NotificationCompat.Builder(context, LOCK_NOTIFICATION_CHANNEL_ID)
                    .setSmallIcon(android.R.drawable.ic_dialog_alert)
                    .setContentTitle(title)
                    .setContentText("Chạm để xem thông tin y tế & gọi cấp cứu 112/113/114/115")
                    .setOngoing(true)
                    .setPriority(NotificationCompat.PRIORITY_LOW)
                    .setVisibility(NotificationCompat.VISIBILITY_PUBLIC)
                    .setContentIntent(pendingIntent)
                    .build()

                NotificationManagerCompat.from(context).notify(LOCK_NOTIFICATION_ID, notification)
            } catch (_: Exception) {
            }
        }
    }
}
