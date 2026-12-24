package vn.atbm.sos.sos_safe_family

import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProvider
import android.content.Context
import android.content.Intent
import android.widget.RemoteViews

/**
 * Widget SOS trên màn hình chính / màn hình khóa (R3.1).
 * Chạm vào widget mở [SosQuickTriggerActivity] (xác nhận 3 giây trước khi phát SOS).
 */
class SosAppWidgetProvider : AppWidgetProvider() {

    override fun onUpdate(
        context: Context,
        appWidgetManager: AppWidgetManager,
        appWidgetIds: IntArray,
    ) {
        for (widgetId in appWidgetIds) {
            updateWidget(context, appWidgetManager, widgetId)
        }
    }

    override fun onReceive(context: Context, intent: Intent) {
        super.onReceive(context, intent)
        if (intent.action == ACTION_WIDGET_SOS) {
            val launchIntent = SosTriggerBridge.buildQuickTriggerIntent(
                context,
                source = "widget",
            )
            context.startActivity(launchIntent)
        }
    }

    companion object {
        const val ACTION_WIDGET_SOS = "vn.atbm.sos.ACTION_WIDGET_SOS"

        fun updateWidget(
            context: Context,
            appWidgetManager: AppWidgetManager,
            appWidgetId: Int,
        ) {
            val views = RemoteViews(context.packageName, R.layout.sos_app_widget)
            val launchIntent = SosTriggerBridge.buildQuickTriggerIntent(
                context,
                source = "widget",
            )
            val pendingIntent = PendingIntent.getActivity(
                context,
                appWidgetId,
                launchIntent,
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
            )
            views.setOnClickPendingIntent(R.id.sos_widget_root, pendingIntent)
            appWidgetManager.updateAppWidget(appWidgetId, views)
        }
    }
}
