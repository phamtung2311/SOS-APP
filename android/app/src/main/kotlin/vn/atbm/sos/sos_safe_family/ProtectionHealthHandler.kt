package vn.atbm.sos.sos_safe_family

import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.os.PowerManager
import android.provider.Settings
import androidx.core.app.NotificationManagerCompat
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

/**
 * Thu thập tín hiệu sức khỏe bảo vệ trên thiết bị Android (R3.3):
 * - Trạng thái thông báo (`NotificationManagerCompat.areNotificationsEnabled`)
 * - Miễn tối ưu hóa pin (`PowerManager.isIgnoringBatteryOptimizations`)
 * - Nhận diện hãng OEM (Xiaomi/MIUI, Oppo/Realme, Vivo, Huawei/Honor, Samsung, OnePlus)
 *   và mở đúng màn hình cài đặt AutoStart / pin / vị trí / quyền ứng dụng.
 */
class ProtectionHealthHandler(private val context: Context) {

    private val appContext: Context = context.applicationContext
    private var channel: MethodChannel? = null

    fun attach(flutterEngine: FlutterEngine) {
        channel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL_NAME).apply {
            setMethodCallHandler { call: MethodCall, result: MethodChannel.Result ->
                when (call.method) {
                    "getNativeHealthSignals" -> {
                        result.success(getNativeHealthSignals())
                    }

                    "openBatteryOptimizationSettings" -> {
                        result.success(openBatteryOptimizationSettings())
                    }

                    "openOemAutoStartSettings" -> {
                        result.success(openOemAutoStartSettings())
                    }

                    "openLocationSettings" -> {
                        result.success(openLocationSettings())
                    }

                    "openAppPermissionsSettings" -> {
                        result.success(openAppPermissionsSettings())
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

    private fun getNativeHealthSignals(): Map<String, Any> {
        val notificationsEnabled = try {
            NotificationManagerCompat.from(appContext).areNotificationsEnabled()
        } catch (_: Exception) {
            false
        }

        val batteryOptimizationExempt = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
            try {
                val pm = appContext.getSystemService(Context.POWER_SERVICE) as? PowerManager
                pm?.isIgnoringBatteryOptimizations(appContext.packageName) ?: false
            } catch (_: Exception) {
                false
            }
        } else {
            true
        }

        val oemManufacturer = (Build.MANUFACTURER ?: "").trim().lowercase()
        val deviceModel = "${Build.MANUFACTURER ?: ""} ${Build.MODEL ?: ""}".trim()
        val hasOemAutoStartSettings = findResolvableOemIntents(oemManufacturer).isNotEmpty()

        return mapOf(
            "notificationsEnabled" to notificationsEnabled,
            "batteryOptimizationExempt" to batteryOptimizationExempt,
            "oemManufacturer" to oemManufacturer,
            "deviceModel" to deviceModel,
            "sdkInt" to Build.VERSION.SDK_INT,
            "hasOemAutoStartSettings" to hasOemAutoStartSettings,
        )
    }

    private fun openBatteryOptimizationSettings(): Boolean {
        val intent = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
            Intent(Settings.ACTION_IGNORE_BATTERY_OPTIMIZATION_SETTINGS)
        } else {
            buildAppDetailsIntent()
        }
        return startIntentWithAppDetailsFallback(intent)
    }

    private fun openOemAutoStartSettings(): Boolean {
        val oem = (Build.MANUFACTURER ?: "").trim().lowercase()
        for (candidate in findResolvableOemIntents(oem)) {
            if (tryStartActivity(candidate)) {
                return true
            }
        }
        return tryStartActivity(buildAppDetailsIntent())
    }

    private fun openLocationSettings(): Boolean {
        val intent = Intent(Settings.ACTION_LOCATION_SOURCE_SETTINGS)
        if (tryStartActivity(intent)) return true
        return tryStartActivity(Intent(Settings.ACTION_SETTINGS))
    }

    private fun openAppPermissionsSettings(): Boolean {
        return tryStartActivity(buildAppDetailsIntent())
    }

    private fun findResolvableOemIntents(oemManufacturer: String): List<Intent> {
        val candidates = mutableListOf<ComponentName>()
        when {
            oemManufacturer.contains("xiaomi") ||
                oemManufacturer.contains("redmi") ||
                oemManufacturer.contains("poco") -> {
                candidates.add(
                    ComponentName(
                        "com.miui.securitycenter",
                        "com.miui.permcenter.autostart.AutoStartManagementActivity",
                    ),
                )
                candidates.add(
                    ComponentName(
                        "com.miui.securitycenter",
                        "com.miui.powercenter.PowerSettings",
                    ),
                )
            }

            oemManufacturer.contains("oppo") || oemManufacturer.contains("realme") -> {
                candidates.add(
                    ComponentName(
                        "com.coloros.safecenter",
                        "com.coloros.safecenter.permission.startup.StartupAppListActivity",
                    ),
                )
                candidates.add(
                    ComponentName(
                        "com.oppo.safe",
                        "com.oppo.safe.permission.startup.StartupAppListActivity",
                    ),
                )
                candidates.add(
                    ComponentName(
                        "com.coloros.safecenter",
                        "com.coloros.safecenter.startupapp.StartupAppListActivity",
                    ),
                )
                candidates.add(
                    ComponentName(
                        "com.oplus.battery",
                        "com.oplus.powermanager.fuelgaue.PowerUsageModelActivity",
                    ),
                )
            }

            oemManufacturer.contains("vivo") || oemManufacturer.contains("iqoo") -> {
                candidates.add(
                    ComponentName(
                        "com.vivo.permissionmanager",
                        "com.vivo.permissionmanager.activity.BgStartUpManagerActivity",
                    ),
                )
                candidates.add(
                    ComponentName(
                        "com.iqoo.secure",
                        "com.iqoo.secure.ui.phoneoptimize.AddWhiteListActivity",
                    ),
                )
                candidates.add(
                    ComponentName(
                        "com.iqoo.secure",
                        "com.iqoo.secure.ui.phoneoptimize.BgStartUpManagerActivity",
                    ),
                )
            }

            oemManufacturer.contains("huawei") || oemManufacturer.contains("honor") -> {
                candidates.add(
                    ComponentName(
                        "com.huawei.systemmanager",
                        "com.huawei.systemmanager.startupmgr.ui.StartupNormalAppListActivity",
                    ),
                )
                candidates.add(
                    ComponentName(
                        "com.huawei.systemmanager",
                        "com.huawei.systemmanager.optimize.process.ProtectActivity",
                    ),
                )
                candidates.add(
                    ComponentName(
                        "com.huawei.systemmanager",
                        "com.huawei.systemmanager.appcontrol.activity.StartupAppControlActivity",
                    ),
                )
            }

            oemManufacturer.contains("samsung") -> {
                candidates.add(
                    ComponentName(
                        "com.samsung.android.lool",
                        "com.samsung.android.sm.ui.battery.BatteryActivity",
                    ),
                )
                candidates.add(
                    ComponentName(
                        "com.samsung.android.sm",
                        "com.samsung.android.sm.ui.battery.BatteryActivity",
                    ),
                )
            }

            oemManufacturer.contains("oneplus") -> {
                candidates.add(
                    ComponentName(
                        "com.oneplus.security",
                        "com.oneplus.security.chainlaunch.view.ChainLaunchAppListActivity",
                    ),
                )
            }
        }

        val pm = appContext.packageManager
        return candidates.mapNotNull { component ->
            val intent = Intent().apply {
                this.component = component
                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            }
            if (intent.resolveActivity(pm) != null) intent else null
        }
    }

    private fun buildAppDetailsIntent(): Intent {
        return Intent(
            Settings.ACTION_APPLICATION_DETAILS_SETTINGS,
            Uri.fromParts("package", appContext.packageName, null),
        ).apply {
            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        }
    }

    private fun startIntentWithAppDetailsFallback(primary: Intent): Boolean {
        if (tryStartActivity(primary)) return true
        return tryStartActivity(buildAppDetailsIntent())
    }

    private fun tryStartActivity(intent: Intent): Boolean {
        return try {
            intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            if (intent.resolveActivity(appContext.packageManager) == null) {
                return false
            }
            appContext.startActivity(intent)
            true
        } catch (_: Exception) {
            false
        }
    }

    companion object {
        const val CHANNEL_NAME = "vn.atbm.sos/health"
    }
}
