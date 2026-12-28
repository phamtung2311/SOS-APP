package vn.atbm.sos.sos_safe_family

/**
 * Test JVM thuần cho chu kỳ khóa Thẻ Y tế (không phụ thuộc Android/JUnit).
 * Chạy: biên dịch cùng MedicalLockCycle.kt rồi chạy main().
 */
fun main() {
    val machine = MedicalLockCycleStateMachine()
    fun expect(action: MedicalLockCycleStateMachine.Action, actual: MedicalLockCycleStateMachine.Decision, label: String) {
        check(actual.action == action) { "$label: expected $action got ${actual.action}" }
    }

    // SCREEN_OFF: hẹn kiểm tra.
    val scheduled = machine.onScreenOff(cacheActive = true)
    expect(MedicalLockCycleStateMachine.Action.SCHEDULE_CHECKS, scheduled, "screen off")

    // SCREEN_ON khi vẫn đang khóa trước mốc kiểm tra: đăng lại ngay.
    expect(
        MedicalLockCycleStateMachine.Action.REPOST_NOW,
        machine.onScreenOn(keyguardLocked = true, cacheActive = true),
        "screen on while locked",
    )
    check(machine.repostedThisCycle) { "reposted flag set" }

    // Callback hẹn cũ không đăng lại lần nữa.
    expect(
        MedicalLockCycleStateMachine.Action.NONE,
        machine.onScheduledCheck(scheduled.generation, keyguardLocked = true, cacheActive = true),
        "stale scheduled check",
    )

    // SCREEN_OFF lần 2 khi vẫn khóa: giữ cờ, không hẹn/đăng lại lặp.
    expect(
        MedicalLockCycleStateMachine.Action.NONE,
        machine.onScreenOff(cacheActive = true),
        "second screen off same cycle",
    )
    expect(
        MedicalLockCycleStateMachine.Action.NONE,
        machine.onScreenOn(keyguardLocked = true, cacheActive = true),
        "screen on again same cycle",
    )

    // USER_PRESENT kết thúc chu kỳ; lần khóa sau đăng lại được.
    expect(
        MedicalLockCycleStateMachine.Action.END_CYCLE,
        machine.onUserPresent(),
        "user present",
    )
    check(!machine.repostedThisCycle) { "flag reset after unlock" }
    val nextCycle = machine.onScreenOff(cacheActive = true)
    expect(MedicalLockCycleStateMachine.Action.SCHEDULE_CHECKS, nextCycle, "next cycle")
    expect(
        MedicalLockCycleStateMachine.Action.REPOST_NOW,
        machine.onScheduledCheck(nextCycle.generation, keyguardLocked = true, cacheActive = true),
        "scheduled check locked",
    )

    // SCREEN_ON khi không còn khóa kết thúc chu kỳ.
    expect(
        MedicalLockCycleStateMachine.Action.END_CYCLE,
        machine.onScreenOn(keyguardLocked = false, cacheActive = true),
        "screen on unlocked",
    )

    // Chưa opt-in/cache: không hẹn, không đăng lại.
    expect(
        MedicalLockCycleStateMachine.Action.NONE,
        machine.onScreenOff(cacheActive = false),
        "screen off no cache",
    )
    expect(
        MedicalLockCycleStateMachine.Action.NONE,
        machine.onScreenOn(keyguardLocked = true, cacheActive = false),
        "screen on locked no cache",
    )

    println("MedicalLockCycleTest: ALL PASS")
}
