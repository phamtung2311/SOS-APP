import 'package:flutter/material.dart';
import 'package:sos_safe_family/core/app_state.dart';
import 'package:sos_safe_family/core/theme/app_colors.dart';
import 'package:sos_safe_family/core/theme/app_ui_kit.dart';
import 'package:sos_safe_family/data/services/protection_health_service.dart';
import 'package:sos_safe_family/presentation/screens/dead_man_switch_screen.dart';
import 'package:sos_safe_family/presentation/screens/disaster_mode_screen.dart';
import 'package:sos_safe_family/presentation/screens/fall_crash_countdown_screen.dart';
import 'package:sos_safe_family/presentation/screens/location_access_log_screen.dart';
import 'package:sos_safe_family/presentation/screens/medical_card_screen.dart';
import 'package:sos_safe_family/presentation/screens/offline_sms_settings_screen.dart';
import 'package:sos_safe_family/presentation/screens/protection_health_screen.dart';
import 'package:sos_safe_family/presentation/screens/quick_trigger_settings_screen.dart';
import 'package:sos_safe_family/presentation/screens/sos_drill_screen.dart';
import 'package:sos_safe_family/presentation/screens/trust_circle_screen.dart';

/// Mở bảng **Trung tâm An toàn** khi người dùng chạm nút khiên ở thanh điều hướng.
///
/// Gom toàn bộ hành động khẩn cấp (SOS, Đón con với, Thẻ y tế, Thiên tai) và
/// các công cụ bảo vệ chủ động (Sức khỏe bảo vệ, SOS ngoài app, SMS mất mạng,
/// Phát hiện ngã, Dead Man's Switch, Vòng tin cậy, Diễn tập SOS, Nhật ký xem vị trí).
Future<void> showSafetyHubSheet({
  required BuildContext context,
  required AppState appState,
  required VoidCallback onTriggerSos,
}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: AppColors.surface,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
    ),
    builder: (sheetContext) => _SafetyHubSheet(
      rootContext: context,
      appState: appState,
      onTriggerSos: onTriggerSos,
    ),
  );
}

class _SafetyHubSheet extends StatelessWidget {
  const _SafetyHubSheet({
    required this.rootContext,
    required this.appState,
    required this.onTriggerSos,
  });

  final BuildContext rootContext;
  final AppState appState;
  final VoidCallback onTriggerSos;

  void _openScreen(BuildContext sheetContext, Widget screen) {
    Navigator.of(sheetContext).pop();
    Navigator.of(
      rootContext,
    ).push(MaterialPageRoute<void>(builder: (_) => screen));
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: appState,
      builder: (sheetContext, _) {
        final family = appState.myFamily;
        final healthStatus =
            appState.protectionHealthSnapshot?.status ??
            ProtectionHealthStatus.healthy;
        final healthFg = healthStatus == ProtectionHealthStatus.critical
            ? AppColors.danger
            : (healthStatus == ProtectionHealthStatus.degraded
                  ? AppColors.warningAmber
                  : AppColors.safeGreen);
        final healthBg = healthStatus == ProtectionHealthStatus.critical
            ? AppColors.dangerBg
            : (healthStatus == ProtectionHealthStatus.degraded
                  ? AppColors.warningBg
                  : AppColors.safeBg);

        return DraggableScrollableSheet(
          expand: false,
          initialChildSize: 0.78,
          minChildSize: 0.52,
          maxChildSize: 0.94,
          builder: (sheetContext, scrollController) => ListView(
            key: const Key('safety_hub_sheet'),
            controller: scrollController,
            padding: const EdgeInsets.fromLTRB(18, 12, 18, 28),
            children: [
              Center(
                child: Container(
                  width: 40,
                  height: 4,
                  decoration: BoxDecoration(
                    color: AppColors.borderLight,
                    borderRadius: BorderRadius.circular(999),
                  ),
                ),
              ),
              const SizedBox(height: 14),
              Row(
                children: [
                  Container(
                    width: 42,
                    height: 42,
                    decoration: BoxDecoration(
                      color: AppColors.accentBlueBg,
                      borderRadius: BorderRadius.circular(14),
                    ),
                    child: const Icon(
                      Icons.shield_rounded,
                      color: AppColors.accentBlueDark,
                      size: 24,
                    ),
                  ),
                  const SizedBox(width: 12),
                  const Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Trung tâm An toàn',
                          style: TextStyle(
                            fontSize: 18,
                            fontWeight: FontWeight.w800,
                            color: AppColors.textPrimary,
                          ),
                        ),
                        SizedBox(height: 2),
                        Text(
                          'Mẹo: Nhấn giữ nút giữa 1.5s để phát SOS ngay',
                          style: TextStyle(
                            fontSize: 12.5,
                            color: AppColors.textSecondary,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 16),

              // Nút phát SOS khẩn cấp rõ ràng, có chủ đích (tránh chạm nhầm).
              FilledButton.icon(
                key: const Key('safety_hub_sos_btn'),
                onPressed: appState.isSosActive
                    ? null
                    : () {
                        Navigator.of(sheetContext).pop();
                        onTriggerSos();
                      },
                icon: const Icon(Icons.sos_rounded, size: 22),
                label: Text(
                  appState.isSosActive
                      ? 'Đang phát tín hiệu SOS'
                      : 'Phát SOS khẩn cấp (Đếm ngược 3-2-1)',
                  style: const TextStyle(
                    fontSize: 14.5,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                style: FilledButton.styleFrom(
                  backgroundColor: AppColors.danger,
                  foregroundColor: Colors.white,
                  padding: const EdgeInsets.symmetric(vertical: 14),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(16),
                  ),
                ),
              ),
              const SizedBox(height: 12),

              // 2 nút hành động nhanh 1 chạm
              Row(
                children: [
                  Expanded(
                    child: _QuickActionCard(
                      key: const Key('safety_hub_medical_btn'),
                      icon: Icons.medical_information_rounded,
                      color: AppColors.danger,
                      bgColor: AppColors.dangerBg,
                      label: 'Thẻ y tế',
                      subtitle: 'Gọi 112–115',
                      onTap: () =>
                          _openScreen(sheetContext, const MedicalCardScreen()),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: _QuickActionCard(
                      key: const Key('safety_hub_disaster_btn'),
                      icon: Icons.flood_rounded,
                      color: const Color(0xFF0284C7),
                      bgColor: const Color(0xFFE0F2FE),
                      label: 'Thiên tai',
                      subtitle: 'Tôi ổn / Điểm hẹn',
                      onTap: () => _openScreen(
                        sheetContext,
                        DisasterModeScreen(
                          familyId: family?.id,
                          isParent: family?.iAmParent ?? true,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 20),

              const Padding(
                padding: EdgeInsets.only(left: 4, bottom: 8),
                child: Text(
                  'BẢO VỆ CHỦ ĐỘNG & MINH BẠCH',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w800,
                    letterSpacing: 0.6,
                    color: AppColors.textSecondary,
                  ),
                ),
              ),

              Container(
                decoration: BoxDecoration(
                  color: AppColors.backgroundLight,
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(color: AppColors.borderLight),
                ),
                child: Column(
                  children: [
                    ListTile(
                      key: const Key('safety_hub_protection_health_tile'),
                      leading: AppIconBox(
                        icon: Icons.health_and_safety_rounded,
                        iconColor: healthFg,
                        backgroundColor: healthBg,
                      ),
                      title: const Text(
                        'Sức khỏe bảo vệ',
                        style: TextStyle(fontWeight: FontWeight.w700),
                      ),
                      subtitle: const Text(
                        'GPS, quyền chạy nền & tối ưu pin OEM',
                        style: TextStyle(fontSize: 12.5),
                      ),
                      trailing: StatusPill(
                        label: ProtectionHealthStatus.label(healthStatus),
                        foregroundColor: healthFg,
                        backgroundColor: healthBg,
                        fontSize: 11,
                      ),
                      onTap: () => _openScreen(
                        sheetContext,
                        const ProtectionHealthScreen(),
                      ),
                    ),
                    const Divider(height: 1, indent: 64),
                    ListTile(
                      key: const Key('safety_hub_quick_trigger_tile'),
                      leading: const AppIconBox(
                        icon: Icons.bolt_rounded,
                        iconColor: AppColors.danger,
                        backgroundColor: AppColors.dangerBg,
                      ),
                      title: const Text(
                        'SOS không cần mở app',
                        style: TextStyle(fontWeight: FontWeight.w700),
                      ),
                      subtitle: const Text(
                        'Widget, Ô Cài đặt nhanh, Đồng hồ & Bluetooth',
                        style: TextStyle(fontSize: 12.5),
                      ),
                      trailing: const Icon(Icons.chevron_right_rounded),
                      onTap: () => _openScreen(
                        sheetContext,
                        const QuickTriggerSettingsScreen(),
                      ),
                    ),
                    const Divider(height: 1, indent: 64),
                    ListTile(
                      key: const Key('safety_hub_offline_sms_tile'),
                      leading: const AppIconBox(
                        icon: Icons.sms_failed_rounded,
                        iconColor: AppColors.warningAmber,
                        backgroundColor: AppColors.warningBg,
                      ),
                      title: const Text(
                        'SMS dự phòng khi mất mạng',
                        style: TextStyle(fontWeight: FontWeight.w700),
                      ),
                      subtitle: Text(
                        appState.offlineSmsService.isEnabled
                            ? 'Đang bật • Gửi tọa độ & % pin qua SMS'
                            : 'Đang tắt mặc định • Chọn người nhận dự phòng',
                        style: const TextStyle(fontSize: 12.5),
                      ),
                      trailing: const Icon(Icons.chevron_right_rounded),
                      onTap: () => _openScreen(
                        sheetContext,
                        const OfflineSmsSettingsScreen(),
                      ),
                    ),
                    const Divider(height: 1, indent: 64),
                    ListTile(
                      key: const Key('safety_hub_fall_crash_tile'),
                      leading: const AppIconBox(
                        icon: Icons.sensors_rounded,
                        iconColor: AppColors.danger,
                        backgroundColor: AppColors.dangerBg,
                      ),
                      title: const Text(
                        'Phát hiện ngã & va chạm xe máy',
                        style: TextStyle(fontWeight: FontWeight.w700),
                      ),
                      subtitle: Text(
                        appState.fallCrashService.isEnabled
                            ? 'Đang bật • Đếm ngược ${appState.fallCrashService.countdownSeconds}s'
                            : 'Đang tắt • Tự rung & đếm ngược phát SOS',
                        style: const TextStyle(fontSize: 12.5),
                      ),
                      trailing: StatusPill(
                        label: appState.fallCrashService.isEnabled
                            ? 'Đang bật'
                            : 'Tắt',
                        foregroundColor: appState.fallCrashService.isEnabled
                            ? AppColors.safeGreen
                            : AppColors.textSecondary,
                        backgroundColor: appState.fallCrashService.isEnabled
                            ? AppColors.safeBg
                            : AppColors.surfaceSubtle,
                        fontSize: 11,
                      ),
                      onTap: () => _openScreen(
                        sheetContext,
                        const FallCrashSettingsScreen(),
                      ),
                    ),
                    const Divider(height: 1, indent: 64),
                    ListTile(
                      key: const Key('safety_hub_dead_man_tile'),
                      leading: const AppIconBox(
                        icon: Icons.timer_outlined,
                        iconColor: Color(0xFFD97706),
                        backgroundColor: Color(0xFFFEF3C7),
                      ),
                      title: const Text(
                        'Công tắc người chết',
                        style: TextStyle(fontWeight: FontWeight.w700),
                      ),
                      subtitle: const Text(
                        'Hẹn giờ an toàn trên server, quá hạn tự phát SOS',
                        style: TextStyle(fontSize: 12.5),
                      ),
                      trailing: const Icon(Icons.chevron_right_rounded),
                      onTap: () => _openScreen(
                        sheetContext,
                        DeadManSwitchScreen(appState: appState),
                      ),
                    ),
                    const Divider(height: 1, indent: 64),
                    ListTile(
                      key: const Key('safety_hub_trust_circle_tile'),
                      leading: const AppIconBox(
                        icon: Icons.volunteer_activism_rounded,
                        iconColor: Color(0xFF059669),
                        backgroundColor: Color(0xFFD1FAE5),
                      ),
                      title: const Text(
                        'Vòng tin cậy',
                        style: TextStyle(fontWeight: FontWeight.w700),
                      ),
                      subtitle: const Text(
                        'Hàng xóm/họ hàng chỉ xem vị trí khi có SOS',
                        style: TextStyle(fontSize: 12.5),
                      ),
                      trailing: const Icon(Icons.chevron_right_rounded),
                      onTap: () => _openScreen(
                        sheetContext,
                        const TrustCircleScreen(),
                      ),
                    ),
                    const Divider(height: 1, indent: 64),
                    ListTile(
                      key: const Key('safety_hub_sos_drill_tile'),
                      leading: const AppIconBox(
                        icon: Icons.campaign_rounded,
                        iconColor: Color(0xFF2563EB),
                        backgroundColor: Color(0xFFDBEAFE),
                      ),
                      title: const Text(
                        'Diễn tập SOS hằng tháng',
                        style: TextStyle(fontWeight: FontWeight.w700),
                      ),
                      subtitle: const Text(
                        'Báo động thử để kiểm tra thiết bị cả nhà',
                        style: TextStyle(fontSize: 12.5),
                      ),
                      trailing: const Icon(Icons.chevron_right_rounded),
                      onTap: () =>
                          _openScreen(sheetContext, const SosDrillScreen()),
                    ),
                    const Divider(height: 1, indent: 64),
                    ListTile(
                      key: const Key('safety_hub_location_access_log_tile'),
                      leading: const AppIconBox(
                        icon: Icons.visibility_rounded,
                        iconColor: AppColors.accentBlue,
                        backgroundColor: AppColors.accentBlueBg,
                      ),
                      title: const Text(
                        'Ai đã xem vị trí của tôi',
                        style: TextStyle(fontWeight: FontWeight.w700),
                      ),
                      subtitle: const Text(
                        'Nhật ký minh bạch các lượt xem vị trí & SOS',
                        style: TextStyle(fontSize: 12.5),
                      ),
                      trailing: const Icon(Icons.chevron_right_rounded),
                      onTap: () => _openScreen(
                        sheetContext,
                        const LocationAccessLogScreen(),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

class _QuickActionCard extends StatelessWidget {
  const _QuickActionCard({
    super.key,
    required this.icon,
    required this.color,
    required this.bgColor,
    required this.label,
    required this.subtitle,
    required this.onTap,
  });

  final IconData icon;
  final Color color;
  final Color bgColor;
  final String label;
  final String subtitle;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: AppColors.backgroundLight,
      borderRadius: BorderRadius.circular(18),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(18),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 12),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(18),
            border: Border.all(color: AppColors.borderLight),
          ),
          child: Column(
            children: [
              Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(
                  color: bgColor,
                  borderRadius: BorderRadius.circular(13),
                ),
                child: Icon(icon, color: color, size: 22),
              ),
              const SizedBox(height: 8),
              Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w800,
                  color: AppColors.textPrimary,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                subtitle,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 11,
                  color: AppColors.textSecondary,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
