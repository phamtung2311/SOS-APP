package vn.atbm.sos.sos_safe_family

import android.content.Intent
import android.graphics.Color
import android.graphics.Typeface
import android.graphics.drawable.GradientDrawable
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.view.Gravity
import android.view.WindowManager
import android.widget.Button
import android.widget.LinearLayout
import android.widget.ScrollView
import android.widget.TextView
import androidx.appcompat.app.AppCompatActivity
import org.json.JSONArray
import org.json.JSONObject

/**
 * Màn hình hiển thị Thẻ Y Tế Khẩn Cấp trên màn hình khóa (R4.2).
 *
 * Chỉ giải mã từ `SharedPreferences("sos_medical_lock_cache")` qua AndroidKeyStore
 * (`sos_medical_lock_key`); nếu cache không tồn tại hoặc đã bị tắt, đóng ngay lập tức.
 */
class MedicalCardLockActivity : AppCompatActivity() {

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        configureLockScreenFlags()

        val cardJson = MedicalCardHandler.decryptLockScreenCard(applicationContext)
        if (cardJson == null) {
            finish()
            return
        }

        setContentView(buildContentView(cardJson))
    }

    private fun configureLockScreenFlags() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O_MR1) {
            setShowWhenLocked(true)
            setTurnScreenOn(true)
        } else {
            @Suppress("DEPRECATION")
            window.addFlags(
                WindowManager.LayoutParams.FLAG_SHOW_WHEN_LOCKED or
                    WindowManager.LayoutParams.FLAG_TURN_SCREEN_ON,
            )
        }
    }

    private fun buildContentView(card: JSONObject): ScrollView {
        val scroll = ScrollView(this).apply {
            setBackgroundColor(Color.parseColor("#FF121212"))
        }

        val container = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            setPadding(40, 48, 40, 48)
        }

        val header = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            setPadding(36, 36, 36, 36)
            background = GradientDrawable().apply {
                setColor(Color.parseColor("#FFB71C1C"))
                cornerRadius = 28f
            }
        }

        val badgeTitle = TextView(this).apply {
            text = "THẺ Y TẾ KHẨN CẤP"
            setTextColor(Color.parseColor("#FFFFCDD2"))
            textSize = 14f
            setTypeface(null, Typeface.BOLD)
        }

        val fullName = card.optString("fullName").ifBlank { "Chưa cập nhật họ tên" }
        val nameView = TextView(this).apply {
            text = fullName
            setTextColor(Color.WHITE)
            textSize = 24f
            setTypeface(null, Typeface.BOLD)
            setPadding(0, 8, 0, 8)
        }

        val bloodType = card.optString("bloodType").ifBlank { "Chưa rõ" }
        val bloodView = TextView(this).apply {
            text = "Nhóm máu: $bloodType"
            setTextColor(Color.WHITE)
            textSize = 18f
            setTypeface(null, Typeface.BOLD)
        }

        header.addView(badgeTitle)
        header.addView(nameView)
        header.addView(bloodView)
        container.addView(header)

        addInfoSection(container, "Dị ứng", card.optString("allergies").ifBlank { "Không có ghi nhận" })
        addInfoSection(
            container,
            "Bệnh nền / Mãn tính",
            card.optString("chronicConditions").ifBlank { "Không có ghi nhận" },
        )
        addInfoSection(
            container,
            "Thuốc đang sử dụng",
            card.optString("medications").ifBlank { "Không có ghi nhận" },
        )
        addContactsSection(container, card.optJSONArray("emergencyContacts"))
        val notes = card.optString("notes")
        if (notes.isNotBlank()) {
            addInfoSection(container, "Ghi chú y tế", notes)
        }

        val quickDialTitle = TextView(this).apply {
            text = "GỌI KHẨN CẤP NHANH (MỞ BÀN PHÍM QUAY SỐ)"
            setTextColor(Color.parseColor("#FFFF8A80"))
            textSize = 14f
            setTypeface(null, Typeface.BOLD)
            setPadding(0, 36, 0, 16)
        }
        container.addView(quickDialTitle)

        val row1 = createDialButtonRow(
            "112" to "112 • Cứu nạn",
            "113" to "113 • Công an",
        )
        val row2 = createDialButtonRow(
            "114" to "114 • Cứu hỏa",
            "115" to "115 • Cấp cứu Y tế",
        )
        container.addView(row1)
        container.addView(row2)

        val closeBtn = Button(this).apply {
            text = "ĐÓNG MÀN HÌNH NÀY"
            setTextColor(Color.WHITE)
            textSize = 15f
            setTypeface(null, Typeface.BOLD)
            setPadding(24, 24, 24, 24)
            background = GradientDrawable().apply {
                setColor(Color.parseColor("#FF333333"))
                cornerRadius = 20f
            }
            setOnClickListener { finish() }
        }
        val closeParams = LinearLayout.LayoutParams(
            LinearLayout.LayoutParams.MATCH_PARENT,
            LinearLayout.LayoutParams.WRAP_CONTENT,
        ).apply {
            topMargin = 32
        }
        container.addView(closeBtn, closeParams)

        scroll.addView(container)
        return scroll
    }

    private fun addInfoSection(parent: LinearLayout, label: String, value: String) {
        val card = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            setPadding(28, 22, 28, 22)
            background = GradientDrawable().apply {
                setColor(Color.parseColor("#FF1E1E1E"))
                cornerRadius = 20f
            }
        }
        val params = LinearLayout.LayoutParams(
            LinearLayout.LayoutParams.MATCH_PARENT,
            LinearLayout.LayoutParams.WRAP_CONTENT,
        ).apply {
            topMargin = 20
        }

        val labelView = TextView(this).apply {
            text = label
            setTextColor(Color.parseColor("#FFB0BEC5"))
            textSize = 13f
            setTypeface(null, Typeface.BOLD)
        }
        val valueView = TextView(this).apply {
            text = value
            setTextColor(Color.WHITE)
            textSize = 17f
            setPadding(0, 6, 0, 0)
        }

        card.addView(labelView)
        card.addView(valueView)
        parent.addView(card, params)
    }

    private fun addContactsSection(parent: LinearLayout, contacts: JSONArray?) {
        val card = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            setPadding(28, 22, 28, 22)
            background = GradientDrawable().apply {
                setColor(Color.parseColor("#FF1E1E1E"))
                cornerRadius = 20f
            }
        }
        val params = LinearLayout.LayoutParams(
            LinearLayout.LayoutParams.MATCH_PARENT,
            LinearLayout.LayoutParams.WRAP_CONTENT,
        ).apply {
            topMargin = 20
        }

        val labelView = TextView(this).apply {
            text = "Liên hệ khẩn cấp"
            setTextColor(Color.parseColor("#FFB0BEC5"))
            textSize = 13f
            setTypeface(null, Typeface.BOLD)
        }
        card.addView(labelView)

        if (contacts == null || contacts.length() == 0) {
            val emptyView = TextView(this).apply {
                text = "Chưa có liên hệ khẩn cấp"
                setTextColor(Color.WHITE)
                textSize = 16f
                setPadding(0, 8, 0, 0)
            }
            card.addView(emptyView)
        } else {
            for (i in 0 until contacts.length()) {
                val raw = contacts.opt(i)
                var name = ""
                var phone = ""
                if (raw is JSONObject) {
                    name = raw.optString("name")
                    phone = raw.optString("phone")
                } else if (raw is String) {
                    phone = raw
                }
                if (name.isBlank() && phone.isBlank()) continue

                val rowBtn = Button(this).apply {
                    text = if (name.isNotBlank() && phone.isNotBlank()) {
                        "$name • $phone"
                    } else {
                        name.ifBlank { phone }
                    }
                    setTextColor(Color.WHITE)
                    gravity = Gravity.START or Gravity.CENTER_VERTICAL
                    textSize = 16f
                    setPadding(24, 18, 24, 18)
                    background = GradientDrawable().apply {
                        setColor(Color.parseColor("#FF2C2C2C"))
                        cornerRadius = 16f
                    }
                    isEnabled = phone.isNotBlank()
                    setOnClickListener {
                        if (phone.isNotBlank()) {
                            openDialIntent(phone)
                        }
                    }
                }
                val rowParams = LinearLayout.LayoutParams(
                    LinearLayout.LayoutParams.MATCH_PARENT,
                    LinearLayout.LayoutParams.WRAP_CONTENT,
                ).apply {
                    topMargin = 12
                }
                card.addView(rowBtn, rowParams)
            }
        }
        parent.addView(card, params)
    }

    private fun createDialButtonRow(
        left: Pair<String, String>,
        right: Pair<String, String>,
    ): LinearLayout {
        val row = LinearLayout(this).apply {
            orientation = LinearLayout.HORIZONTAL
        }
        val rowParams = LinearLayout.LayoutParams(
            LinearLayout.LayoutParams.MATCH_PARENT,
            LinearLayout.LayoutParams.WRAP_CONTENT,
        ).apply {
            topMargin = 14
        }
        row.layoutParams = rowParams

        val leftBtn = createQuickDialButton(left.first, left.second, addEndMargin = true)
        val rightBtn = createQuickDialButton(right.first, right.second, addEndMargin = false)
        row.addView(leftBtn)
        row.addView(rightBtn)
        return row
    }

    private fun createQuickDialButton(
        number: String,
        label: String,
        addEndMargin: Boolean,
    ): Button {
        return Button(this).apply {
            text = label
            setTextColor(Color.WHITE)
            textSize = 15f
            setTypeface(null, Typeface.BOLD)
            setPadding(16, 28, 16, 28)
            background = GradientDrawable().apply {
                setColor(Color.parseColor("#FFD32F2F"))
                cornerRadius = 20f
            }
            layoutParams = LinearLayout.LayoutParams(
                0,
                LinearLayout.LayoutParams.WRAP_CONTENT,
                1f,
            ).apply {
                if (addEndMargin) marginEnd = 12
            }
            setOnClickListener { openDialIntent(number) }
        }
    }

    private fun openDialIntent(number: String) {
        try {
            val intent = Intent(Intent.ACTION_DIAL, Uri.parse("tel:${number.trim()}"))
            startActivity(intent)
        } catch (_: Exception) {
        }
    }
}
