package vn.atbm.sos.sos_safe_family

import android.app.PendingIntent
import android.os.Build
import android.service.quicksettings.Tile
import android.service.quicksettings.TileService
import androidx.annotation.RequiresApi

/**
 * Ô Quick Settings SOS (API 24+), hoạt động cả từ màn hình khóa (R3.1).
 * Tuân thủ Android 14+ (API 34+): sử dụng `startActivityAndCollapse(PendingIntent)`
 * thay cho `startActivityAndCollapse(Intent)` đã deprecated.
 */
@RequiresApi(Build.VERSION_CODES.N)
class SosTileService : TileService() {

    override fun onStartListening() {
        super.onStartListening()
        val tile = qsTile ?: return
        tile.state = Tile.STATE_INACTIVE
        tile.label = "SOS Khẩn cấp"
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            tile.subtitle = "Chạm để phát SOS"
        }
        tile.updateTile()
    }

    override fun onClick() {
        super.onClick()
        SosTriggerBridge.emitTripleHaptic(applicationContext)
        val launchIntent = SosTriggerBridge.buildQuickTriggerIntent(
            this,
            source = "quick_tile",
        )
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE) {
            val pendingIntent = PendingIntent.getActivity(
                this,
                TILE_REQUEST_CODE,
                launchIntent,
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
            )
            startActivityAndCollapse(pendingIntent)
        } else {
            @Suppress("DEPRECATION")
            startActivityAndCollapse(launchIntent)
        }
    }

    companion object {
        private const val TILE_REQUEST_CODE = 4102
    }
}
