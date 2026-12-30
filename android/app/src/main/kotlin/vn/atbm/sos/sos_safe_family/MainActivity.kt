package vn.atbm.sos.sos_safe_family

import android.Manifest
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.pm.PackageManager
import android.media.AudioManager
import android.media.MediaPlayer
import android.media.MediaRecorder
import android.media.ToneGenerator
import android.os.BatteryManager
import android.os.Build
import android.os.Bundle
import android.os.Debug
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyInfo
import android.security.keystore.KeyProperties
import android.util.Base64
import android.view.WindowManager
import androidx.core.content.ContextCompat
import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.security.KeyFactory
import java.security.KeyPairGenerator
import java.security.KeyStore
import java.security.MessageDigest
import java.security.PrivateKey
import java.security.Signature
import java.security.spec.ECGenParameterSpec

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
    private var audioChannel: MethodChannel? = null
    private lateinit var encryptedDbHelper: EncryptedLocalDatabaseHelper
    private var sosTriggerBridge: SosTriggerBridge? = null
    private var offlineSmsHandler: OfflineSmsHandler? = null
    private var protectionHealthHandler: ProtectionHealthHandler? = null
    private var sensorStreamHandler: SensorStreamHandler? = null
    private var medicalCardHandler: MedicalCardHandler? = null

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        // Áp FLAG_SECURE sớm trước splash/nội dung đầu tiên và khi recreate.
        // Release luôn bật ngay tại onCreate để mirror/lựa chọn cũ (có thể
        // lệch do app bị đóng giữa hai lần ghi) không tạo khoảng hở lúc lạnh
        // khởi động; Dart áp lựa chọn đã lưu (kể cả OFF chủ ý) trước runApp.
        // Debug giữ mirror/mặc định tắt để chụp ảnh kiểm thử.
        val prefs = getSharedPreferences("flag_secure_mirror", Context.MODE_PRIVATE)
        val desired = if (BuildConfig.DEBUG) {
            if (prefs.contains("enabled")) {
                prefs.getBoolean("enabled", false)
            } else {
                false
            }
        } else {
            true
        }
        applyFlagSecure(desired)
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        encryptedDbHelper = EncryptedLocalDatabaseHelper(applicationContext)
        sosTriggerBridge = SosTriggerBridge(this).apply {
            attach(flutterEngine)
        }
        offlineSmsHandler = OfflineSmsHandler(this).apply {
            attach(flutterEngine)
        }
        protectionHealthHandler = ProtectionHealthHandler(applicationContext).apply {
            attach(flutterEngine)
        }
        sensorStreamHandler = SensorStreamHandler(applicationContext).apply {
            attach(flutterEngine)
        }
        medicalCardHandler = MedicalCardHandler(applicationContext).apply {
            attach(flutterEngine)
        }

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, securityChannelName)
            .setMethodCallHandler { call: MethodCall, result: MethodChannel.Result ->
                when (call.method) {
                    "setFlagSecure" -> {
                        val enabled = call.argument<Boolean>("enabled") ?: false
                        getSharedPreferences("flag_secure_mirror", Context.MODE_PRIVATE)
                            .edit().putBoolean("enabled", enabled).apply()
                        result.success(applyFlagSecure(enabled))
                    }

                    "checkDeviceIntegrity" -> {
                        val expectedSha256 = call.argument<String>("expectedApkSha256")
                        result.success(checkDeviceIntegrity(expectedSha256))
                    }

                    "getDeviceInfo" -> {
                        result.success(getDeviceInfo())
                    }

                    "getBatteryLevel" -> {
                        result.success(getBatteryLevel())
                    }

                    "ensureSigningKeyPair" -> {
                        val alias = call.argument<String>("alias")?.takeIf { it.isNotBlank() }
                            ?: DEFAULT_SIGNING_KEY_ALIAS
                        try {
                            result.success(ensureSigningKeyPair(alias))
                        } catch (e: Exception) {
                            result.error("KEYSTORE_SIGNING_KEY_ERROR", e.message, null)
                        }
                    }

                    "signEvidenceHash" -> {
                        val alias = call.argument<String>("alias")?.takeIf { it.isNotBlank() }
                            ?: DEFAULT_SIGNING_KEY_ALIAS
                        val entryHashHex = call.argument<String>("entryHashHex") ?: ""
                        if (entryHashHex.isBlank()) {
                            result.error("INVALID_ARGUMENTS", "entryHashHex is required", null)
                        } else {
                            try {
                                result.success(signEvidenceHash(alias, entryHashHex))
                            } catch (e: Exception) {
                                result.error("KEYSTORE_SIGN_ERROR", e.message, null)
                            }
                        }
                    }

                    "deleteSigningKeyPair" -> {
                        val alias = call.argument<String>("alias")?.takeIf { it.isNotBlank() }
                            ?: DEFAULT_SIGNING_KEY_ALIAS
                        try {
                            result.success(deleteSigningKeyPair(alias))
                        } catch (e: Exception) {
                            result.error("KEYSTORE_DELETE_ERROR", e.message, null)
                        }
                    }

                    else -> result.notImplemented()
                }
            }

        audioChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, audioChannelName).apply {
            setMethodCallHandler { call: MethodCall, result: MethodChannel.Result ->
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
        }

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "vn.atbm.sos/storage")
            .setMethodCallHandler { call: MethodCall, result: MethodChannel.Result ->
                when (call.method) {
                    "getOfflineTileDirectory" -> {
                        try {
                            val dir = File(applicationContext.filesDir, "offline_tiles").apply {
                                mkdirs()
                            }
                            result.success(dir.absolutePath)
                        } catch (e: Exception) {
                            result.error("STORAGE_ERROR", e.message, null)
                        }
                    }

                    else -> result.notImplemented()
                }
            }

        val messenger = flutterEngine.dartExecutor.binaryMessenger
        MethodChannel(messenger, localDbChannelName, io.flutter.plugin.common.StandardMethodCodec.INSTANCE,
            messenger.makeBackgroundTaskQueue())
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
                    result.error("LOCAL_DB_ERROR", "Không thể truy cập dữ liệu cục bộ được mã hóa.", null)
                } catch (e: LinkageError) {
                    result.error("LOCAL_DB_ERROR", "Không tải được thư viện SQLCipher.", null)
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
            recordingFile = tempFile
            val recorder = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                MediaRecorder(this)
            } else {
                @Suppress("DEPRECATION")
                MediaRecorder()
            }
            mediaRecorder = recorder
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
            playbackFile = tempFile
            tempFile.writeBytes(bytes)
            val player = MediaPlayer()
            mediaPlayer = player
            player.apply {
                setDataSource(tempFile.absolutePath)
                setOnCompletionListener {
                    stopSosAudio()
                    notifySosAudioCompleted()
                }
                setOnErrorListener { _, _, _ ->
                    stopSosAudio()
                    notifySosAudioCompleted()
                    true
                }
                prepare()
                start()
            }
            true
        } catch (_: Exception) {
            stopSosAudio()
            false
        }
    }

    private fun notifySosAudioCompleted() {
        runOnUiThread {
            audioChannel?.invokeMethod("onSosAudioCompleted", null)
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

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray
    ) {
        if (sosTriggerBridge?.onRequestPermissionsResult(requestCode, grantResults) == true) {
            return
        }
        if (offlineSmsHandler?.onRequestPermissionsResult(requestCode, grantResults) == true) {
            return
        }
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
    }

    override fun onDestroy() {
        stopDialTone()
        cleanupRecorder(deleteTemp = true)
        stopSosAudio()
        audioChannel?.setMethodCallHandler(null)
        audioChannel = null
        sosTriggerBridge?.detach()
        sosTriggerBridge = null
        offlineSmsHandler?.detach()
        offlineSmsHandler = null
        protectionHealthHandler?.detach()
        protectionHealthHandler = null
        sensorStreamHandler?.detach()
        sensorStreamHandler = null
        medicalCardHandler?.detach()
        medicalCardHandler = null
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
    private fun applyFlagSecure(enabled: Boolean): Boolean {
        if (enabled) {
            window.addFlags(WindowManager.LayoutParams.FLAG_SECURE)
        } else {
            window.clearFlags(WindowManager.LayoutParams.FLAG_SECURE)
        }
        val applied =
            (window.attributes.flags and WindowManager.LayoutParams.FLAG_SECURE) != 0
        return applied == enabled
    }

    companion object {
        // Có thể nạp từ BuildConfig hoặc truyền qua MethodChannel (--dart-define=EXPECTED_APK_SHA256=...)
        private const val EXPECTED_APK_SHA256: String = ""
        private const val ANDROID_KEYSTORE_PROVIDER: String = "AndroidKeyStore"
        private const val DEFAULT_SIGNING_KEY_ALIAS: String = "sos_evidence_signing_ec_p256_v1"
    }

    /**
     * Task 3.2: Khởi tạo hoặc đọc cặp khóa ký số phần cứng ECDSA P-256 (`secp256r1`)
     * trong Android Keystore (khóa riêng non-exportable, tách biệt hoàn toàn với X25519 E2EE).
     */
    private fun ensureSigningKeyPair(alias: String): Map<String, Any> {
        val keyStore = KeyStore.getInstance(ANDROID_KEYSTORE_PROVIDER).apply { load(null) }
        if (!keyStore.containsAlias(alias)) {
            val kpg = KeyPairGenerator.getInstance(
                KeyProperties.KEY_ALGORITHM_EC,
                ANDROID_KEYSTORE_PROVIDER
            )
            val spec = KeyGenParameterSpec.Builder(
                alias,
                KeyProperties.PURPOSE_SIGN
            )
                .setAlgorithmParameterSpec(ECGenParameterSpec("secp256r1"))
                .setDigests(KeyProperties.DIGEST_SHA256)
                .build()
            kpg.initialize(spec)
            kpg.generateKeyPair()
        }

        val cert = keyStore.getCertificate(alias)
            ?: throw IllegalStateException("Signing key certificate not found for alias: $alias")
        val spkiBytes = cert.publicKey.encoded
        val spkiBase64 = Base64.encodeToString(spkiBytes, Base64.NO_WRAP)
        val fingerprint = MessageDigest.getInstance("SHA-256")
            .digest(spkiBytes)
            .joinToString("") { "%02x".format(it) }

        var hardwareBacked = false
        try {
            val privateKey = keyStore.getKey(alias, null) as? PrivateKey
            if (privateKey != null) {
                val factory = KeyFactory.getInstance(privateKey.algorithm, ANDROID_KEYSTORE_PROVIDER)
                val keyInfo = factory.getKeySpec(privateKey, KeyInfo::class.java)
                hardwareBacked = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                    keyInfo.securityLevel == KeyProperties.SECURITY_LEVEL_TRUSTED_ENVIRONMENT ||
                        keyInfo.securityLevel == KeyProperties.SECURITY_LEVEL_STRONGBOX
                } else {
                    @Suppress("DEPRECATION")
                    keyInfo.isInsideSecureHardware
                }
            }
        } catch (_: Exception) {
            hardwareBacked = false
        }

        return mapOf(
            "alias" to alias,
            "publicKeySpkiBase64" to spkiBase64,
            "fingerprintSha256" to fingerprint,
            "algorithm" to "ECDSA_P256_SHA256",
            "hardwareBacked" to hardwareBacked
        )
    }

    /**
     * Task 3.2: Ký chuỗi `entryHashHex` (64 bytes UTF-8 ASCII hex) bằng khóa riêng ECDSA P-256
     * trong Android Keystore và chuyển đổi ASN.1 DER -> IEEE P1363 raw 64 bytes (`r[32] || s[32]`).
     */
    private fun signEvidenceHash(alias: String, entryHashHex: String): String {
        val keyStore = KeyStore.getInstance(ANDROID_KEYSTORE_PROVIDER).apply { load(null) }
        if (!keyStore.containsAlias(alias)) {
            ensureSigningKeyPair(alias)
            keyStore.load(null)
        }
        val privateKey = keyStore.getKey(alias, null) as? PrivateKey
            ?: throw IllegalStateException("Private key not found in AndroidKeyStore for alias: $alias")

        val signature = Signature.getInstance("SHA256withECDSA")
        signature.initSign(privateKey)
        signature.update(entryHashHex.toByteArray(Charsets.UTF_8))
        val derBytes = signature.sign()
        val p1363Bytes = convertEcdsaDerToP1363(derBytes, componentLength = 32)
        return Base64.encodeToString(p1363Bytes, Base64.NO_WRAP)
    }

    /**
     * Task 3.2: Xóa cặp khóa ký số ECDSA P-256 trong Android Keystore khi thực thi REMOTE_WIPE.
     */
    private fun deleteSigningKeyPair(alias: String): Boolean {
        val keyStore = KeyStore.getInstance(ANDROID_KEYSTORE_PROVIDER).apply { load(null) }
        if (keyStore.containsAlias(alias)) {
            keyStore.deleteEntry(alias)
        }
        return true
    }

    /**
     * Chuyển đổi chữ ký ECDSA từ ASN.1 DER (`SEQUENCE { INTEGER r, INTEGER s }`)
     * sang định dạng chuẩn IEEE P1363 raw 64 bytes (`r[32] || s[32]`) tương thích Web Crypto API.
     */
    private fun convertEcdsaDerToP1363(der: ByteArray, componentLength: Int = 32): ByteArray {
        if (der.size < 8 || der[0].toInt() != 0x30) {
            throw IllegalArgumentException("Invalid ECDSA DER signature header")
        }
        var offset = 1
        val seqLenByte = der[offset].toInt() and 0xFF
        offset += 1
        if (seqLenByte and 0x80 != 0) {
            val lenBytes = seqLenByte and 0x7F
            offset += lenBytes
        }

        if (offset >= der.size || der[offset].toInt() != 0x02) {
            throw IllegalArgumentException("Missing ASN.1 INTEGER tag for r")
        }
        offset += 1
        val rLen = der[offset].toInt() and 0xFF
        offset += 1
        val rBytes = der.copyOfRange(offset, offset + rLen)
        offset += rLen

        if (offset >= der.size || der[offset].toInt() != 0x02) {
            throw IllegalArgumentException("Missing ASN.1 INTEGER tag for s")
        }
        offset += 1
        val sLen = der[offset].toInt() and 0xFF
        offset += 1
        val sBytes = der.copyOfRange(offset, offset + sLen)

        val out = ByteArray(componentLength * 2)
        copyUnsignedBigIntPadded(rBytes, out, 0, componentLength)
        copyUnsignedBigIntPadded(sBytes, out, componentLength, componentLength)
        return out
    }

    private fun copyUnsignedBigIntPadded(
        src: ByteArray,
        dst: ByteArray,
        dstOffset: Int,
        targetLength: Int
    ) {
        var start = 0
        while (start < src.size - 1 && src[start].toInt() == 0) {
            start += 1
        }
        val cleanLen = src.size - start
        if (cleanLen > targetLength) {
            throw IllegalArgumentException("ECDSA coordinate exceeds $targetLength bytes: $cleanLen")
        }
        val padOffset = dstOffset + (targetLength - cleanLen)
        System.arraycopy(src, start, dst, padOffset, cleanLen)
    }

    /**
     * Kiểm tra toàn vẹn thiết bị & RASP nâng cao:
     * Root/Magisk, Frida/Xposed (/proc/self/maps + /proc/net/tcp*), Debugger, APK Signature, Emulator.
     */
    private fun checkDeviceIntegrity(expectedApkSha256Arg: String? = null): Map<String, Any> {
        val rooted = detectRootOrMagisk()
        val frida = detectFridaOrHooking()
        val debugger = Debug.isDebuggerConnected() || Debug.waitingForDebugger()
        val apkSha256 = getApkSignatureSha256()
        val effectiveExpected = (expectedApkSha256Arg?.takeIf { it.isNotBlank() } ?: EXPECTED_APK_SHA256)
            .replace(":", "")
            .replace(" ", "")
            .trim()
        val tampered = effectiveExpected.isNotEmpty() &&
            (apkSha256.isEmpty() || !apkSha256.equals(effectiveExpected, ignoreCase = true))
        val emulator = detectEmulator()
        val deviceModel = "${Build.MANUFACTURER ?: ""} ${Build.MODEL ?: ""}".trim()
        val osVersion = "Android ${Build.VERSION.RELEASE ?: "unknown"} (API ${Build.VERSION.SDK_INT})"

        return mapOf(
            "rooted" to rooted,
            "frida" to frida,
            "debugger" to debugger,
            "tampered" to tampered,
            "emulator" to emulator,
            "apkSignatureSha256" to apkSha256,
            "deviceModel" to deviceModel,
            "osVersion" to osVersion
        )
    }

    private fun getDeviceInfo(): Map<String, Any> {
        return mapOf(
            "deviceModel" to (Build.MODEL ?: "unknown"),
            "manufacturer" to (Build.MANUFACTURER ?: "unknown"),
            "osVersion" to (Build.VERSION.RELEASE ?: "unknown"),
            "sdkInt" to Build.VERSION.SDK_INT
        )
    }

    private fun detectRootOrMagisk(): Boolean {
        val rootPaths = arrayOf(
            "/system/bin/su",
            "/system/xbin/su",
            "/sbin/su",
            "/system/sbin/su",
            "/system/app/Superuser.apk",
            "/data/local/xbin/su",
            "/data/local/bin/su",
            "/su/bin/su",
            "/sbin/.magisk",
            "/data/adb/magisk",
            "/data/adb/modules",
            "/data/adb/ksu"
        )
        for (path in rootPaths) {
            try {
                if (File(path).exists()) {
                    return true
                }
            } catch (_: Exception) {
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

    private fun detectFridaOrHooking(): Boolean {
        val suspiciousTokens = arrayOf(
            "frida-agent",
            "frida-gadget",
            "re.frida.server",
            "xposedbridge.jar"
        )
        try {
            val mapsFile = File("/proc/self/maps")
            if (mapsFile.exists() && mapsFile.canRead()) {
                mapsFile.bufferedReader().useLines { lines ->
                    for (line in lines) {
                        val lower = line.lowercase()
                        for (token in suspiciousTokens) {
                            if (lower.contains(token)) {
                                return true
                            }
                        }
                    }
                }
            }
        } catch (_: Exception) {
        }

        // Kiểm tra không đồng bộ (non-blocking) các cổng hex mặc định của Frida (27042 = 69A2, 27043 = 69A3)
        val fridaHexPorts = setOf("69A2", "69A3")
        for (tcpPath in arrayOf("/proc/net/tcp", "/proc/net/tcp6")) {
            try {
                val tcpFile = File(tcpPath)
                if (!tcpFile.exists() || !tcpFile.canRead()) continue
                tcpFile.bufferedReader().useLines { lines ->
                    for (line in lines.drop(1)) {
                        val parts = line.trim().split(Regex("\\s+"))
                        if (parts.size < 4) continue
                        val localAddr = parts[1]
                        val colonIdx = localAddr.lastIndexOf(':')
                        if (colonIdx <= 0 || colonIdx >= localAddr.length - 1) continue
                        val portHex = localAddr.substring(colonIdx + 1).uppercase()
                        // state 0A = TCP_LISTEN
                        if (fridaHexPorts.contains(portHex)) {
                            return true
                        }
                    }
                }
            } catch (_: Exception) {
            }
        }
        return false
    }

    @Suppress("DEPRECATION")
    private fun getApkSignatureSha256(): String {
        return try {
            val signatures = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
                val info = packageManager.getPackageInfo(
                    packageName,
                    PackageManager.GET_SIGNING_CERTIFICATES
                )
                val signingInfo = info.signingInfo
                when {
                    signingInfo == null -> emptyArray()
                    signingInfo.hasMultipleSigners() -> signingInfo.apkContentsSigners
                    else -> signingInfo.signingCertificateHistory
                }
            } else {
                packageManager.getPackageInfo(
                    packageName,
                    PackageManager.GET_SIGNATURES
                ).signatures ?: emptyArray()
            }
            val certBytes = signatures.firstOrNull()?.toByteArray() ?: return ""
            val digest = MessageDigest.getInstance("SHA-256").digest(certBytes)
            digest.joinToString("") { "%02X".format(it) }
        } catch (_: Exception) {
            ""
        }
    }

    private fun detectEmulator(): Boolean {
        val fingerprint = (Build.FINGERPRINT ?: "").lowercase()
        val model = (Build.MODEL ?: "").lowercase()
        val manufacturer = (Build.MANUFACTURER ?: "").lowercase()
        val hardware = (Build.HARDWARE ?: "").lowercase()
        val product = (Build.PRODUCT ?: "").lowercase()

        return fingerprint.startsWith("generic") ||
            fingerprint.startsWith("unknown") ||
            fingerprint.contains("emulator") ||
            model.contains("google_sdk") ||
            model.contains("emulator") ||
            model.contains("android sdk built for") ||
            manufacturer.contains("genymotion") ||
            hardware.contains("goldfish") ||
            hardware.contains("ranchu") ||
            product.contains("sdk_gphone") ||
            product.contains("emulator") ||
            product.contains("simulator")
    }

    /**
     * Đọc phần trăm pin hiện tại của thiết bị (0..100), trả về `null` nếu không đọc được.
     */
    private fun getBatteryLevel(): Int? {
        return try {
            val batteryManager = getSystemService(Context.BATTERY_SERVICE) as? BatteryManager
            val capacity = batteryManager?.getIntProperty(BatteryManager.BATTERY_PROPERTY_CAPACITY)
            if (capacity != null && capacity in 0..100) {
                capacity
            } else {
                val batteryIntent = registerReceiver(null, IntentFilter(Intent.ACTION_BATTERY_CHANGED))
                val level = batteryIntent?.getIntExtra(BatteryManager.EXTRA_LEVEL, -1) ?: -1
                val scale = batteryIntent?.getIntExtra(BatteryManager.EXTRA_SCALE, -1) ?: -1
                if (level >= 0 && scale > 0) {
                    ((level * 100) / scale).coerceIn(0, 100)
                } else {
                    null
                }
            }
        } catch (_: Exception) {
            null
        }
    }
}
