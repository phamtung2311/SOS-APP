package vn.atbm.sos.sos_safe_family

import android.app.KeyguardManager
import android.content.Context
import android.content.Intent
import android.graphics.Color
import android.graphics.Typeface
import android.graphics.drawable.GradientDrawable
import android.os.Build
import android.os.Bundle
import android.os.CountDownTimer
import android.view.Gravity
import android.view.WindowManager
import android.widget.Button
import android.widget.LinearLayout
import android.widget.TextView
import androidx.appcompat.app.AppCompatActivity
import java.util.UUID

/**
 * Màn hình xác nhận nhanh SOS trên màn hình khóa / màn hình chính (R3.1).
 *
 * - Hiển thị trên màn hình khóa (`showWhenLocked`, `turnScreenOn`), không lưu vào Recents.
 * - Đếm ngược 3 giây có nút HỦY để tránh chạm nhầm Widget / Quick Tile, hoặc bấm "GỬI SOS NGAY".
 */
class SosQuickTriggerActivity : AppCompatActivity() {

    private var countDownTimer: CountDownTimer? = null
    private var completed: Boolean = false

    private lateinit var source: String
    private lateinit var requestId: String
    private var triggeredAtMs: Long = 0L
    private var alreadyDispatched: Boolean = false

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        configureLockScreenFlags()
        renderFromIntent(intent)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        countDownTimer?.cancel()
        countDownTimer = null
        completed = false
        renderFromIntent(intent)
    }

    private fun renderFromIntent(launchIntent: Intent?) {
        source = SosTriggerBridge.normalizeSource(
            launchIntent?.getStringExtra(SosTriggerBridge.EXTRA_SOURCE),
        )
        requestId = launchIntent?.getStringExtra(SosTriggerBridge.EXTRA_REQUEST_ID)
            ?.takeIf { it.isNotBlank() }
            ?: UUID.randomUUID().toString()
        triggeredAtMs = launchIntent?.getLongExtra(
            SosTriggerBridge.EXTRA_TRIGGERED_AT_MS,
            System.currentTimeMillis(),
        ) ?: System.currentTimeMillis()
        alreadyDispatched = launchIntent?.getBooleanExtra(
            SosTriggerBridge.EXTRA_ALREADY_DISPATCHED,
            false,
        ) ?: false

        val sourceLabel = when (source) {
            "quick_tile" -> "Ô Quick Settings"
            "wearable" -> "Đồng hồ thông minh"
            "bluetooth_button" -> "Nút Bluetooth"
            else -> "Tiện ích màn hình"
        }

        val root = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            gravity = Gravity.CENTER
            setBackgroundColor(Color.parseColor("#FF1A0E0E"))
            setPadding(56, 64, 56, 64)
        }

        val card = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            gravity = Gravity.CENTER_HORIZONTAL
            setPadding(48, 56, 48, 56)
            background = GradientDrawable().apply {
                setColor(Color.parseColor("#FFB71C1C"))
                cornerRadius = 36f
            }
        }

        val titleView = TextView(this).apply {
            text = if (alreadyDispatched) "SOS ĐÃ ĐƯỢC PHÁT" else "KHẨN CẤP SOS"
            setTextColor(Color.WHITE)
            textSize = 26f
            setTypeface(null, Typeface.BOLD)
            gravity = Gravity.CENTER
        }

        val sourceView = TextView(this).apply {
            text = "Nguồn kích hoạt: $sourceLabel"
            setTextColor(Color.parseColor("#FFFFCDD2"))
            textSize = 15f
            gravity = Gravity.CENTER
            setPadding(0, 16, 0, 24)
        }

        val countdownView = TextView(this).apply {
            text = if (alreadyDispatched) {
                "Tín hiệu khẩn cấp đã được gửi đi."
            } else {
                "Tự động phát SOS sau 3 giây..."
            }
            setTextColor(Color.WHITE)
            textSize = 18f
            setTypeface(null, Typeface.BOLD)
            gravity = Gravity.CENTER
            setPadding(0, 8, 0, 36)
        }

        val primaryButton = Button(this).apply {
            text = if (alreadyDispatched) "MỞ ỨNG DỤNG" else "GỬI SOS NGAY"
            setTextColor(Color.parseColor("#FFB71C1C"))
            textSize = 16f
            setTypeface(null, Typeface.BOLD)
            setPadding(32, 24, 32, 24)
            background = GradientDrawable().apply {
                setColor(Color.WHITE)
                cornerRadius = 24f
            }
            setOnClickListener {
                if (alreadyDispatched) {
                    openMainAppWithoutRedispatch()
                } else {
                    confirmAndDispatchSos()
                }
            }
        }

        val secondaryButton = Button(this).apply {
            text = if (alreadyDispatched) "ĐÓNG" else "HỦY BỎ"
            setTextColor(Color.WHITE)
            textSize = 15f
            setPadding(32, 20, 32, 20)
            background = GradientDrawable().apply {
                setColor(Color.parseColor("#FF7F0000"))
                cornerRadius = 24f
            }
            setOnClickListener {
                cancelAndFinish()
            }
        }

        val buttonParams = LinearLayout.LayoutParams(
            LinearLayout.LayoutParams.MATCH_PARENT,
            LinearLayout.LayoutParams.WRAP_CONTENT,
        ).apply {
            topMargin = 20
        }

        card.addView(titleView)
        card.addView(sourceView)
        card.addView(countdownView)
        card.addView(primaryButton, buttonParams)
        card.addView(secondaryButton, buttonParams)

        root.addView(
            card,
            LinearLayout.LayoutParams(
                LinearLayout.LayoutParams.MATCH_PARENT,
                LinearLayout.LayoutParams.WRAP_CONTENT,
            ),
        )
        setContentView(root)

        if (!alreadyDispatched) {
            SosTriggerBridge.emitTripleHaptic(applicationContext)
            SosTriggerBridge.acquireBriefWakeLock(applicationContext)

            countDownTimer = object : CountDownTimer(3000L, 250L) {
                override fun onTick(millisUntilFinished: Long) {
                    val sec = ((millisUntilFinished + 999L) / 1000L).coerceAtLeast(1L)
                    countdownView.text = "Tự động phát SOS sau $sec giây..."
                }

                override fun onFinish() {
                    confirmAndDispatchSos()
                }
            }.start()
        }
    }

    private fun configureLockScreenFlags() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O_MR1) {
            setShowWhenLocked(true)
            setTurnScreenOn(true)
            val km = getSystemService(Context.KEYGUARD_SERVICE) as? KeyguardManager
            km?.requestDismissKeyguard(this, null)
        } else {
            @Suppress("DEPRECATION")
            window.addFlags(
                WindowManager.LayoutParams.FLAG_SHOW_WHEN_LOCKED or
                    WindowManager.LayoutParams.FLAG_TURN_SCREEN_ON or
                    WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON,
            )
        }
    }

    private fun confirmAndDispatchSos() {
        if (completed) return
        completed = true
        countDownTimer?.cancel()
        countDownTimer = null

        SosTriggerBridge.dispatchTrigger(
            applicationContext,
            rawSource = source,
            requestId = requestId,
            triggeredAtMs = triggeredAtMs,
        )

        openMainAppWithoutRedispatch()
    }

    private fun openMainAppWithoutRedispatch() {
        completed = true
        countDownTimer?.cancel()
        countDownTimer = null
        val mainIntent = Intent(this, MainActivity::class.java).apply {
            addFlags(
                Intent.FLAG_ACTIVITY_NEW_TASK or
                    Intent.FLAG_ACTIVITY_SINGLE_TOP or
                    Intent.FLAG_ACTIVITY_CLEAR_TOP,
            )
            putExtra(SosTriggerBridge.EXTRA_SOURCE, source)
            putExtra(SosTriggerBridge.EXTRA_REQUEST_ID, requestId)
            putExtra(SosTriggerBridge.EXTRA_TRIGGERED_AT_MS, triggeredAtMs)
        }
        startActivity(mainIntent)
        finish()
    }

    private fun cancelAndFinish() {
        if (completed) return
        completed = true
        countDownTimer?.cancel()
        countDownTimer = null
        finish()
    }

    override fun onDestroy() {
        countDownTimer?.cancel()
        countDownTimer = null
        super.onDestroy()
    }
}
