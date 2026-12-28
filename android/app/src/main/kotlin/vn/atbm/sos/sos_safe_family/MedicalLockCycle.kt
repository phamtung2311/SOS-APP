package vn.atbm.sos.sos_safe_family

/**
 * Quyết định trạng thái chu kỳ khóa cho lối tắt Thẻ Y tế.
 *
 * Lớp thuần Kotlin, không phụ thuộc Android/AndroidX, để test JVM trực tiếp.
 * Handler Android chỉ cung cấp sự kiện (màn hình tắt/bật, mở khóa) cùng
 * trạng thái keyguard/cache và thực thi quyết định trả về.
 *
 * Quy tắc:
 * - `SCREEN_OFF` khi chưa đăng lại trong chu kỳ: hẹn kiểm tra hữu hạn.
 * - `SCREEN_ON` mà máy vẫn khóa: đăng lại ngay một lần (MIUI chỉ hiện
 *   thông báo đăng trong lúc đã khóa), không hủy chu kỳ.
 * - Đã đăng lại trong chu kỳ mà màn hình khóa tắt/bật nhiều lần: giữ cờ,
 *   không đăng lại lặp dư thừa.
 * - Chỉ `USER_PRESENT` hoặc `SCREEN_ON` khi không còn khóa mới kết thúc
 *   chu kỳ và cho phép đăng lại ở lần khóa sau.
 */
class MedicalLockCycleStateMachine {

    enum class Action {
        NONE,
        SCHEDULE_CHECKS,
        REPOST_NOW,
        END_CYCLE,
    }

    data class Decision(val action: Action, val generation: Int)

    var generation: Int = 0
        private set

    var repostedThisCycle: Boolean = false
        private set

    fun onScreenOff(cacheActive: Boolean): Decision {
        if (!cacheActive) return Decision(Action.NONE, generation)
        // Vẫn cùng chu kỳ khóa và đã đăng lại: giữ cờ, không hẹn lại.
        if (repostedThisCycle) return Decision(Action.NONE, generation)
        generation++
        return Decision(Action.SCHEDULE_CHECKS, generation)
    }

    fun onScreenOn(keyguardLocked: Boolean, cacheActive: Boolean): Decision {
        if (!keyguardLocked) return endCycle()
        if (!cacheActive || repostedThisCycle) {
            return Decision(Action.NONE, generation)
        }
        repostedThisCycle = true
        return Decision(Action.REPOST_NOW, generation)
    }

    fun onUserPresent(): Decision = endCycle()

    fun onScheduledCheck(
        checkGeneration: Int,
        keyguardLocked: Boolean,
        cacheActive: Boolean,
    ): Decision {
        if (checkGeneration != generation ||
            repostedThisCycle ||
            !keyguardLocked ||
            !cacheActive
        ) {
            return Decision(Action.NONE, generation)
        }
        repostedThisCycle = true
        return Decision(Action.REPOST_NOW, generation)
    }

    /** Tắt opt-in/wipe: hủy mọi callback và đặt lại chu kỳ. */
    fun cancelAll() {
        generation++
        repostedThisCycle = false
    }

    private fun endCycle(): Decision {
        generation++
        repostedThisCycle = false
        return Decision(Action.END_CYCLE, generation)
    }
}
