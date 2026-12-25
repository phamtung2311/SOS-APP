package vn.atbm.sos.sos_safe_family

import android.Manifest
import android.app.Activity
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.telephony.SmsManager
import androidx.core.app.ActivityCompat
import androidx.core.content.ContextCompat
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

/**
 * Xử lý gửi SMS SOS dự phòng ngoại tuyến (R3.2 — Default OFF, Play-Store & OS Compliant):
 * - Fail-closed: kiểm tra quyền `SEND_SMS` và phần cứng telephony trước khi gửi trực tiếp.
 * - `dryRun == true` không bao giờ gọi `SmsManager` hay mở Activity thật.
 * - Dự phòng `ACTION_SENDTO` (`smsto:`) khi chưa cấp `SEND_SMS` hoặc ở chế độ composer.
 */
class OfflineSmsHandler(private val activity: Activity) {

    private val appContext: Context = activity.applicationContext
    private var channel: MethodChannel? = null
    private var pendingPermissionResult: MethodChannel.Result? = null

    fun attach(flutterEngine: FlutterEngine) {
        channel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL_NAME).apply {
            setMethodCallHandler { call: MethodCall, result: MethodChannel.Result ->
                when (call.method) {
                    "getSmsCapabilities" -> {
                        result.success(getSmsCapabilities())
                    }

                    "requestSmsPermission" -> {
                        requestSmsPermission(result)
                    }

                    "sendDirectSms" -> {
                        val recipients = sanitizeRecipients(call.argument<List<*>>("recipients"))
                        val message = call.argument<String>("message")?.trim().orEmpty()
                        val dryRun = call.argument<Boolean>("dryRun") ?: false
                        result.success(sendDirectSms(recipients, message, dryRun))
                    }

                    "openSmsComposer" -> {
                        val recipients = sanitizeRecipients(call.argument<List<*>>("recipients"))
                        val message = call.argument<String>("message")?.trim().orEmpty()
                        val dryRun = call.argument<Boolean>("dryRun") ?: false
                        result.success(openSmsComposer(recipients, message, dryRun))
                    }

                    else -> result.notImplemented()
                }
            }
        }
    }

    fun detach() {
        channel?.setMethodCallHandler(null)
        channel = null
        pendingPermissionResult = null
    }

    fun onRequestPermissionsResult(
        requestCode: Int,
        grantResults: IntArray,
    ): Boolean {
        if (requestCode != REQUEST_CODE_SEND_SMS) return false
        val pending = pendingPermissionResult
        pendingPermissionResult = null
        val granted = (grantResults.isNotEmpty() &&
            grantResults[0] == PackageManager.PERMISSION_GRANTED) ||
            isSendSmsGranted()
        pending?.success(granted)
        return true
    }

    private fun isSendSmsGranted(): Boolean {
        return ContextCompat.checkSelfPermission(
            appContext,
            Manifest.permission.SEND_SMS,
        ) == PackageManager.PERMISSION_GRANTED
    }

    private fun hasTelephonyFeature(): Boolean {
        return appContext.packageManager.hasSystemFeature(PackageManager.FEATURE_TELEPHONY)
    }

    private fun getSmsCapabilities(): Map<String, Any> {
        val hasTelephony = hasTelephonyFeature()
        val granted = isSendSmsGranted()
        val canSendSilently = hasTelephony && granted
        return mapOf(
            "hasTelephony" to hasTelephony,
            "sendSmsPermissionGranted" to granted,
            "canSendSilently" to canSendSilently,
            "requiresUserComposer" to !canSendSilently,
            "platform" to "android",
        )
    }

    private fun requestSmsPermission(result: MethodChannel.Result) {
        if (isSendSmsGranted()) {
            result.success(true)
            return
        }
        pendingPermissionResult?.success(false)
        pendingPermissionResult = result
        ActivityCompat.requestPermissions(
            activity,
            arrayOf(Manifest.permission.SEND_SMS),
            REQUEST_CODE_SEND_SMS,
        )
    }

    private fun sendDirectSms(
        recipients: List<String>,
        message: String,
        dryRun: Boolean,
    ): Map<String, Any> {
        if (recipients.isEmpty() || message.isEmpty()) {
            return mapOf(
                "ok" to false,
                "sentCount" to 0,
                "mode" to "direct_sms",
                "reason" to "INVALID_ARGUMENTS",
            )
        }
        if (dryRun) {
            return mapOf(
                "ok" to true,
                "sentCount" to recipients.size,
                "mode" to "dry_run",
            )
        }
        if (!isSendSmsGranted()) {
            return mapOf(
                "ok" to false,
                "sentCount" to 0,
                "mode" to "direct_sms",
                "reason" to "SEND_SMS_DENIED",
            )
        }
        if (!hasTelephonyFeature()) {
            return mapOf(
                "ok" to false,
                "sentCount" to 0,
                "mode" to "direct_sms",
                "reason" to "NO_TELEPHONY",
            )
        }

        val smsManager: SmsManager = try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                appContext.getSystemService(SmsManager::class.java)
            } else {
                @Suppress("DEPRECATION")
                SmsManager.getDefault()
            }
        } catch (_: Exception) {
            null
        } ?: return mapOf(
            "ok" to false,
            "sentCount" to 0,
            "mode" to "direct_sms",
            "reason" to "SMS_MANAGER_UNAVAILABLE",
        )

        var sentCount = 0
        var lastErrorReason: String? = null
        for (phone in recipients) {
            try {
                val parts = smsManager.divideMessage(message)
                if (parts != null && parts.size > 1) {
                    smsManager.sendMultipartTextMessage(phone, null, parts, null, null)
                } else {
                    smsManager.sendTextMessage(phone, null, message, null, null)
                }
                sentCount += 1
            } catch (e: Exception) {
                lastErrorReason = e.message ?: "SMS_SEND_FAILED"
            }
        }

        val result = mutableMapOf<String, Any>(
            "ok" to (sentCount > 0),
            "sentCount" to sentCount,
            "mode" to "direct_sms",
        )
        if (sentCount == 0 && lastErrorReason != null) {
            result["reason"] = lastErrorReason
        }
        return result
    }

    private fun openSmsComposer(
        recipients: List<String>,
        message: String,
        dryRun: Boolean,
    ): Map<String, Any> {
        if (recipients.isEmpty() || message.isEmpty()) {
            return mapOf(
                "ok" to false,
                "sentCount" to 0,
                "mode" to "intent_composer",
                "reason" to "INVALID_ARGUMENTS",
            )
        }
        if (dryRun) {
            return mapOf(
                "ok" to true,
                "sentCount" to recipients.size,
                "mode" to "dry_run",
            )
        }

        val intent = Intent(
            Intent.ACTION_SENDTO,
            Uri.parse("smsto:${recipients.joinToString(";")}"),
        ).apply {
            putExtra("sms_body", message)
            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        }

        if (intent.resolveActivity(appContext.packageManager) == null) {
            return mapOf(
                "ok" to false,
                "sentCount" to 0,
                "mode" to "intent_composer",
                "reason" to "NO_SMS_APP",
            )
        }

        return try {
            appContext.startActivity(intent)
            mapOf(
                "ok" to true,
                "sentCount" to recipients.size,
                "mode" to "intent_composer",
            )
        } catch (e: Exception) {
            mapOf(
                "ok" to false,
                "sentCount" to 0,
                "mode" to "intent_composer",
                "reason" to (e.message ?: "COMPOSER_LAUNCH_FAILED"),
            )
        }
    }

    private fun sanitizeRecipients(raw: List<*>?): List<String> {
        if (raw == null) return emptyList()
        return raw.mapNotNull { item ->
            val trimmed = item?.toString()?.trim().orEmpty()
            trimmed.takeIf { it.isNotEmpty() }
        }.distinct()
    }

    companion object {
        const val CHANNEL_NAME = "vn.atbm.sos/sms"
        private const val REQUEST_CODE_SEND_SMS = 4201
    }
}
