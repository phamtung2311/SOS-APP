package vn.atbm.sos.sos_safe_family

import android.content.Context
import android.hardware.Sensor
import android.hardware.SensorEvent
import android.hardware.SensorEventListener
import android.hardware.SensorManager
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.VibrationEffect
import android.os.Vibrator
import android.os.VibratorManager
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

/**
 * Luồng cảm biến gia tốc + con quay hồi chuyển 50 Hz cho phát hiện té ngã & tai nạn xe máy (R3.4).
 *
 * - `EventChannel("vn.atbm.sos/sensors")`: phát gói `{timestampMs, ax, ay, az, gx, gy, gz}`
 *   theo đơn vị SI (m/s², rad/s); nếu thiết bị không có gyroscope vẫn phát `0.0` cho `gx, gy, gz`.
 * - `MethodChannel("vn.atbm.sos/sensors_control")`: kiểm tra phần cứng cảm biến và rung cảnh báo.
 */
class SensorStreamHandler(private val context: Context) {

    private val appContext: Context = context.applicationContext
    private val mainHandler = Handler(Looper.getMainLooper())
    private val sensorManager: SensorManager? =
        appContext.getSystemService(Context.SENSOR_SERVICE) as? SensorManager
    private val accelerometer: Sensor? =
        sensorManager?.getDefaultSensor(Sensor.TYPE_ACCELEROMETER)
    private val gyroscope: Sensor? =
        sensorManager?.getDefaultSensor(Sensor.TYPE_GYROSCOPE)

    private var eventChannel: EventChannel? = null
    private var controlChannel: MethodChannel? = null

    @Volatile
    private var eventSink: EventChannel.EventSink? = null

    @Volatile
    private var lastGx: Double = 0.0

    @Volatile
    private var lastGy: Double = 0.0

    @Volatile
    private var lastGz: Double = 0.0

    @Volatile
    private var isListening: Boolean = false

    private val sensorListener = object : SensorEventListener {
        override fun onSensorChanged(event: SensorEvent) {
            when (event.sensor.type) {
                Sensor.TYPE_GYROSCOPE -> {
                    if (event.values.size >= 3) {
                        lastGx = event.values[0].toDouble()
                        lastGy = event.values[1].toDouble()
                        lastGz = event.values[2].toDouble()
                    }
                    if (accelerometer == null) {
                        emitSample(0.0, 0.0, 0.0, lastGx, lastGy, lastGz)
                    }
                }

                Sensor.TYPE_ACCELEROMETER -> {
                    if (event.values.size >= 3) {
                        emitSample(
                            ax = event.values[0].toDouble(),
                            ay = event.values[1].toDouble(),
                            az = event.values[2].toDouble(),
                            gx = lastGx,
                            gy = lastGy,
                            gz = lastGz,
                        )
                    }
                }
            }
        }

        override fun onAccuracyChanged(sensor: Sensor?, accuracy: Int) {
            // Không cần xử lý thay đổi độ chính xác
        }
    }

    fun attach(flutterEngine: FlutterEngine) {
        val messenger = flutterEngine.dartExecutor.binaryMessenger

        eventChannel = EventChannel(messenger, SENSOR_EVENT_CHANNEL).apply {
            setStreamHandler(
                object : EventChannel.StreamHandler {
                    override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
                        eventSink = events
                        startSensorListening()
                    }

                    override fun onCancel(arguments: Any?) {
                        stopSensorListening()
                        eventSink = null
                    }
                },
            )
        }

        controlChannel = MethodChannel(messenger, CONTROL_METHOD_CHANNEL).apply {
            setMethodCallHandler { call: MethodCall, result: MethodChannel.Result ->
                when (call.method) {
                    "getSensorCapabilities" -> {
                        result.success(getSensorCapabilities())
                    }

                    "triggerHapticAlert" -> {
                        result.success(triggerHapticAlert())
                    }

                    "stopHapticAlert" -> {
                        result.success(stopHapticAlert())
                    }

                    else -> result.notImplemented()
                }
            }
        }
    }

    fun detach() {
        stopSensorListening()
        stopHapticAlert()
        eventSink = null
        eventChannel?.setStreamHandler(null)
        eventChannel = null
        controlChannel?.setMethodCallHandler(null)
        controlChannel = null
    }

    private fun startSensorListening() {
        if (isListening) return
        val mgr = sensorManager ?: return
        lastGx = 0.0
        lastGy = 0.0
        lastGz = 0.0

        var registered = false
        if (accelerometer != null) {
            registered = mgr.registerListener(
                sensorListener,
                accelerometer,
                SAMPLING_PERIOD_US,
                mainHandler,
            ) || registered
        }
        if (gyroscope != null) {
            registered = mgr.registerListener(
                sensorListener,
                gyroscope,
                SAMPLING_PERIOD_US,
                mainHandler,
            ) || registered
        }
        isListening = registered
    }

    private fun stopSensorListening() {
        if (!isListening) return
        isListening = false
        try {
            sensorManager?.unregisterListener(sensorListener)
        } catch (_: Exception) {
        }
    }

    private fun emitSample(
        ax: Double,
        ay: Double,
        az: Double,
        gx: Double,
        gy: Double,
        gz: Double,
    ) {
        val sink = eventSink ?: return
        val payload = mapOf<String, Any>(
            "timestampMs" to System.currentTimeMillis(),
            "ax" to ax,
            "ay" to ay,
            "az" to az,
            "gx" to gx,
            "gy" to gy,
            "gz" to gz,
        )
        if (Looper.myLooper() == Looper.getMainLooper()) {
            try {
                sink.success(payload)
            } catch (_: Exception) {
            }
        } else {
            mainHandler.post {
                try {
                    eventSink?.success(payload)
                } catch (_: Exception) {
                }
            }
        }
    }

    private fun getSensorCapabilities(): Map<String, Any> {
        return mapOf(
            "hasAccelerometer" to (accelerometer != null),
            "hasGyroscope" to (gyroscope != null),
            "samplingHz" to SAMPLING_HZ,
        )
    }

    private fun getVibrator(): Vibrator? {
        return try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                val vm = appContext.getSystemService(Context.VIBRATOR_MANAGER_SERVICE) as? VibratorManager
                vm?.defaultVibrator
            } else {
                @Suppress("DEPRECATION")
                appContext.getSystemService(Context.VIBRATOR_SERVICE) as? Vibrator
            }
        } catch (_: Exception) {
            null
        }
    }

    private fun triggerHapticAlert(): Boolean {
        val vibrator = getVibrator() ?: return false
        return try {
            if (!vibrator.hasVibrator()) return false
            val pattern = longArrayOf(0L, 450L, 200L, 450L, 200L)
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                vibrator.vibrate(VibrationEffect.createWaveform(pattern, 1))
            } else {
                @Suppress("DEPRECATION")
                vibrator.vibrate(pattern, 1)
            }
            true
        } catch (_: Exception) {
            false
        }
    }

    private fun stopHapticAlert(): Boolean {
        val vibrator = getVibrator() ?: return false
        return try {
            vibrator.cancel()
            true
        } catch (_: Exception) {
            false
        }
    }

    companion object {
        const val SENSOR_EVENT_CHANNEL = "vn.atbm.sos/sensors"
        const val CONTROL_METHOD_CHANNEL = "vn.atbm.sos/sensors_control"
        private const val SAMPLING_HZ = 50
        private const val SAMPLING_PERIOD_US = 20_000
    }
}
