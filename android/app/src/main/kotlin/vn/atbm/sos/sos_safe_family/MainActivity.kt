package vn.atbm.sos.sos_safe_family

import android.Manifest
import android.content.pm.PackageManager
import android.media.AudioManager
import android.media.MediaPlayer
import android.media.MediaRecorder
import android.media.ToneGenerator
import android.os.Build
import android.view.WindowManager
import androidx.core.content.ContextCompat
import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File

/**
 * Activity chính của ứng dụng SOS An Toàn Gia Đình.
 *
 * Kế thừa [FlutterFragmentActivity] (thay vì `FlutterActivity`) vì plugin
 * `local_auth` cần FragmentActivity để hiển thị `BiometricPrompt` của Android.
 *
 * Cài đặt 3 MethodChannel bảo mật & nghiệp vụ native:
 * - `vn.atbm.sos/security`: FLAG_SECURE chống chụp màn hình + kiểm tra toàn vẹn thiết bị (root).
 * - `vn.atbm.sos/audio`: Âm báo gọi đi + ghi âm khẩn cấp SOS (tự xóa file tạm sau khi đọc bytes).
 * - `vn.atbm.sos/local_db`: Cơ sở dữ liệu SQLite cục bộ lưu trữ bản ghi đã mã hóa AES-256-GCM.
 */
class MainActivity : FlutterFragmentActivity() {

    private val securityChannelName = "vn.atbm.sos/security"
    private val audioChannelName = "vn.atbm.sos/audio"
    private val localDbChannelName = "vn.atbm.sos/local_db"

    private var toneGenerator: ToneGenerator? = null
    private var mediaRecorder: MediaRecorder? = null
    private var recordingFile: File? = null
    private var mediaPlayer: MediaPlayer? = null
    private var playbackFile: File? = null
    private lateinit var encryptedDbHelper: EncryptedLocalDatabaseHelper

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        encryptedDbHelper = EncryptedLocalDatabaseHelper(applicationContext)

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, securityChannelName)
            .setMethodCallHandler { call: MethodCall, result: MethodChannel.Result ->
                when (call.method) {
                    "setFlagSecure" -> {
                        val enabled = call.argument<Boolean>("enabled") ?: false
                        applyFlagSecure(enabled)
                        result.success(enabled)
                    }

                    "checkDeviceIntegrity" -> {
                        result.success(checkDeviceIntegrity())
                    }

                    else -> result.notImplemented()
                }
            }

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, audioChannelName)
            .setMethodCallHandler { call: MethodCall, result: MethodChannel.Result ->
                when (call.method) {
                    "startDialTone" -> {
                        startDialTone()
                        result.success(true)
                    }

                    "stopDialTone" -> {
                        stopDialTone()
                        result.success(true)
                    }

                    "startSosRecording" -> {
                        val maxSeconds = (call.argument<Int>("maxSeconds") ?: 15).coerceIn(1, 60)
                        result.success(startSosRecording(maxSeconds))
                    }

                    "stopSosRecording" -> {
                        result.success(stopSosRecording())
                    }

                    "playSosAudio" -> {
                        val bytes = call.argument<ByteArray>("bytes")
                        if (bytes == null || bytes.isEmpty()) {
                            result.success(false)
                        } else {
                            result.success(playSosAudio(bytes))
                        }
                    }

                    "stopSosAudio" -> {
                        stopSosAudio()
                        result.success(true)
                    }

                    else -> result.notImplemented()
                }
            }

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, localDbChannelName)
            .setMethodCallHandler { call: MethodCall, result: MethodChannel.Result ->
                try {
                    when (call.method) {
                        "upsertRecord" -> {
                            val table = call.argument<String>("table") ?: ""
                            val recordId = call.argument<String>("recordId") ?: ""
                            val ownerUid = call.argument<String>("ownerUid") ?: ""
                            val encryptedBlob = call.argument<String>("encryptedBlob") ?: ""
                            val updatedAt = (call.argument<Number>("updatedAt") ?: System.currentTimeMillis()).toLong()
                            encryptedDbHelper.upsertRecord(table, recordId, ownerUid, encryptedBlob, updatedAt)
                            result.success(true)
                        }

                        "queryRecords" -> {
                            val table = call.argument<String>("table") ?: ""
                            val ownerUid = call.argument<String>("ownerUid") ?: ""
                            val limit = call.argument<Int>("limit") ?: 100
                            result.success(encryptedDbHelper.queryRecords(table, ownerUid, limit))
                        }

                        "getRawBlob" -> {
                            val table = call.argument<String>("table") ?: ""
                            val recordId = call.argument<String>("recordId") ?: ""
                            result.success(encryptedDbHelper.getRawBlob(table, recordId))
                        }

                        "deleteOwnerData" -> {
                            val ownerUid = call.argument<String>("ownerUid") ?: ""
                            result.success(encryptedDbHelper.deleteOwnerData(ownerUid))
                        }

                        "wipeAll" -> {
                            encryptedDbHelper.wipeAll()
                            result.success(true)
                        }

                        "getStats" -> {
                            result.success(encryptedDbHelper.getStats(applicationContext))
                        }

                        else -> result.notImplemented()
                    }
                } catch (e: Exception) {
                    result.error("LOCAL_DB_ERROR", e.message, null)
                }
            }
    }

    /**
     * Bắt đầu ghi âm khẩn cấp SOS (AAC/M4A) ra tệp tạm nội bộ `cacheDir`.
     * Tệp tạm sẽ bị xóa ngay sau khi `stopSosRecording()` đọc bytes để mã hóa AES-256-GCM.
     */
    private fun startSosRecording(maxSeconds: Int): Boolean {
        val hasPermission = ContextCompat.checkSelfPermission(
            this,
            Manifest.permission.RECORD_AUDIO
        ) == PackageManager.PERMISSION_GRANTED
        if (!hasPermission) {
            return false
        }
        return try {
            cleanupRecorder(deleteTemp = true)
            val tempFile = File(cacheDir, "sos_rec_${System.currentTimeMillis()}.m4a")
            val recorder = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                MediaRecorder(this)
            } else {
                @Suppress("DEPRECATION")
                MediaRecorder()
            }
            recorder.apply {
                setAudioSource(MediaRecorder.AudioSource.MIC)
                setOutputFormat(MediaRecorder.OutputFormat.MPEG_4)
                setAudioEncoder(MediaRecorder.AudioEncoder.AAC)
                setAudioEncodingBitRate(64000)
                setAudioSamplingRate(22050)
                setMaxDuration(maxSeconds * 1000)
                setOutputFile(tempFile.absolutePath)
                prepare()
                start()
            }
            mediaRecorder = recorder
            recordingFile = tempFile
            true
        } catch (e: Exception) {
            cleanupRecorder(deleteTemp = true)
            false
        }
    }

    /**
     * Dừng ghi âm SOS, đọc toàn bộ byte để trả về Flutter mã hóa E2EE và xóa sạch tệp tạm.
     */
    private fun stopSosRecording(): ByteArray? {
        val file = recordingFile
        try {
            mediaRecorder?.stop()
        } catch (_: Exception) {
            // Có thể xảy ra nếu thời lượng ghi < 300ms hoặc đã tự dừng khi đạt maxDuration.
        } finally {
            cleanupRecorder(deleteTemp = false)
        }
        if (file == null || !file.exists()) {
            return null
        }
        return try {
            val bytes = file.readBytes()
            if (bytes.isEmpty()) null else bytes
        } catch (_: Exception) {
            null
        } finally {
            try {
                file.delete()
            } catch (_: Exception) {
            }
            recordingFile = null
        }
    }

    private fun cleanupRecorder(deleteTemp: Boolean) {
        try {
            mediaRecorder?.reset()
            mediaRecorder?.release()
        } catch (_: Exception) {
        } finally {
            mediaRecorder = null
        }
        if (deleteTemp) {
            try {
                recordingFile?.delete()
            } catch (_: Exception) {
            }
            recordingFile = null
        }
    }

    /**
     * Phát lại đoạn ghi âm SOS sau khi đã giải mã E2EE trên bộ nhớ và tự xóa tệp tạm ngay khi kết thúc.
     */
    private fun playSosAudio(bytes: ByteArray): Boolean {
        return try {
            stopSosAudio()
            val tempFile = File(cacheDir, "sos_play_${System.currentTimeMillis()}.m4a")
            tempFile.writeBytes(bytes)
            val player = MediaPlayer().apply {
                setDataSource(tempFile.absolutePath)
                setOnCompletionListener {
                    stopSosAudio()
                }
                setOnErrorListener { _, _, _ ->
                    stopSosAudio()
                    true
                }
                prepare()
                start()
            }
            mediaPlayer = player
            playbackFile = tempFile
            true
        } catch (_: Exception) {
            stopSosAudio()
            false
        }
    }

    private fun stopSosAudio() {
        try {
            mediaPlayer?.stop()
        } catch (_: Exception) {
        }
        try {
            mediaPlayer?.release()
        } catch (_: Exception) {
        } finally {
            mediaPlayer = null
        }
        try {
            playbackFile?.delete()
        } catch (_: Exception) {
        } finally {
            playbackFile = null
        }
    }

    /**
     * Phát âm báo chuông gọi đi (tút... tút...) chuẩn viễn thông
     * bằng Android ToneGenerator gốc (không tốn RAM, không cần file âm thanh ngoài).
     */
    private fun startDialTone() {
        runOnUiThread {
            try {
                stopDialTone()
                toneGenerator = ToneGenerator(AudioManager.STREAM_VOICE_CALL, 90)
                toneGenerator?.startTone(ToneGenerator.TONE_SUP_RINGTONE)
            } catch (e: Exception) {
                try {
                    toneGenerator = ToneGenerator(AudioManager.STREAM_MUSIC, 90)
                    toneGenerator?.startTone(ToneGenerator.TONE_SUP_RINGTONE)
                } catch (e2: Exception) {
                    e2.printStackTrace()
                }
            }
        }
    }

    /**
     * Dừng âm báo gọi đi và giải phóng tài nguyên synthesizer.
     */
    private fun stopDialTone() {
        runOnUiThread {
            try {
                toneGenerator?.stopTone()
                toneGenerator?.release()
                toneGenerator = null
            } catch (e: Exception) {
                e.printStackTrace()
            }
        }
    }

    override fun onDestroy() {
        stopDialTone()
        cleanupRecorder(deleteTemp = true)
        stopSosAudio()
        if (::encryptedDbHelper.isInitialized) {
            encryptedDbHelper.close()
        }
        super.onDestroy()
    }

    /**
     * Bật hoặc xoá cờ FLAG_SECURE của cửa sổ Activity hiện tại.
     *
     * @param enabled true để chống chụp/quay màn hình, false để cho phép.
     */
    private fun applyFlagSecure(enabled: Boolean) {
        runOnUiThread {
            if (enabled) {
                window.addFlags(WindowManager.LayoutParams.FLAG_SECURE)
            } else {
                window.clearFlags(WindowManager.LayoutParams.FLAG_SECURE)
            }
        }
    }

    /**
     * Kiểm tra toàn vẹn thiết bị ở mức cơ bản.
     */
    private fun checkDeviceIntegrity(): Boolean {
        val suPaths = arrayOf(
            "/system/bin/su",
            "/system/xbin/su",
            "/sbin/su",
            "/system/sbin/su",
            "/system/app/Superuser.apk",
            "/data/local/xbin/su",
            "/data/local/bin/su",
            "/su/bin/su"
        )
        for (path in suPaths) {
            if (File(path).exists()) {
                return true
            }
        }

        val buildTags = Build.TAGS ?: return false
        if (buildTags.contains("test-keys") ||
            buildTags.contains("dev-keys") ||
            buildTags.contains("debug-keys")
        ) {
            return true
        }

        return false
    }
}
