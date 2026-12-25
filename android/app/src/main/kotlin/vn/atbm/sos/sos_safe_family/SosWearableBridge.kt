package vn.atbm.sos.sos_safe_family

import android.Manifest
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Build
import androidx.core.app.NotificationCompat
import androidx.core.app.NotificationManagerCompat
import androidx.core.content.ContextCompat

/**
 * Cầu nối kích hoạt SOS từ Smartwatch / Wear OS (R3.1):
 * - Nhận broadcast `vn.atbm.sos.ACTION_WEARABLE_SOS` từ notification action phản chiếu lên đồng hồ
 *   hoặc từ dịch vụ Wear OS companion.
 * - Hiển thị notification bền vững dùng `NotificationCompat.WearableExtender` với nút
 *   `"PHÁT SOS KHẨN CẤP"` để người dùng kích hoạt ngay từ cổ tay.
 */
class SosWearableBridge : BroadcastReceiver() {

    override fun onReceive(context: Context, intent: Intent?) {
        if (intent?.action == ACTION_WEARABLE_SOS) {
            SosTriggerBridge.triggerFromBackground(context.applicationContext, "wearable")
        }
    }

    companion object {
        const val ACTION_WEARABLE_SOS = "vn.atbm.sos.ACTION_WEARABLE_SOS"
        private const val WEARABLE_CHANNEL_ID = "sos_wearable_mirror_v1"
        private const val WEARABLE_NOTIFICATION_ID = 4103

        fun showWatchMirroredNotification(context: Context): Boolean {
            return try {
                val appCtx = context.applicationContext
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU &&
                    ContextCompat.checkSelfPermission(
                        appCtx,
                        Manifest.permission.POST_NOTIFICATIONS,
                    ) != PackageManager.PERMISSION_GRANTED
                ) {
                    return false
                }

                val manager = appCtx.getSystemService(Context.NOTIFICATION_SERVICE) as? NotificationManager
                    ?: return false

                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                    val channel = NotificationChannel(
                        WEARABLE_CHANNEL_ID,
                        "Phím nhanh SOS trên đồng hồ",
                        NotificationManager.IMPORTANCE_LOW,
                    ).apply {
                        description = "Phản chiếu nút PHÁT SOS KHẨN CẤP lên đồng hồ thông minh"
                        lockscreenVisibility = NotificationCompat.VISIBILITY_PUBLIC
                    }
                    manager.createNotificationChannel(channel)
                }

                val actionIntent = Intent(appCtx, SosWearableBridge::class.java).apply {
                    action = ACTION_WEARABLE_SOS
                }
                val actionPendingIntent = PendingIntent.getBroadcast(
                    appCtx,
                    WEARABLE_NOTIFICATION_ID,
                    actionIntent,
                    PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
                )

                val wearAction = NotificationCompat.Action.Builder(
                    android.R.drawable.ic_dialog_alert,
                    "PHÁT SOS KHẨN CẤP",
                    actionPendingIntent,
                ).build()

                val launchAppIntent = Intent(appCtx, MainActivity::class.java).apply {
                    addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP)
                }
                val contentPendingIntent = PendingIntent.getActivity(
                    appCtx,
                    WEARABLE_NOTIFICATION_ID + 1,
                    launchAppIntent,
                    PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
                )

                val notification = NotificationCompat.Builder(appCtx, WEARABLE_CHANNEL_ID)
                    .setSmallIcon(android.R.drawable.ic_dialog_alert)
                    .setContentTitle("SOS An Toàn Gia Đình")
                    .setContentText("Sẵn sàng phát SOS nhanh từ đồng hồ")
                    .setOngoing(true)
                    .setPriority(NotificationCompat.PRIORITY_LOW)
                    .setVisibility(NotificationCompat.VISIBILITY_PUBLIC)
                    .setContentIntent(contentPendingIntent)
                    .addAction(wearAction)
                    .extend(
                        NotificationCompat.WearableExtender()
                            .addAction(wearAction),
                    )
                    .build()

                NotificationManagerCompat.from(appCtx).notify(WEARABLE_NOTIFICATION_ID, notification)
                true
            } catch (_: Exception) {
                false
            }
        }

        fun cancelWatchMirroredNotification(context: Context) {
            try {
                NotificationManagerCompat.from(context.applicationContext)
                    .cancel(WEARABLE_NOTIFICATION_ID)
            } catch (_: Exception) {
            }
        }
    }
}
