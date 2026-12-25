import 'package:flutter/material.dart';
import 'package:sos_safe_family/core/app_state.dart';
import 'package:sos_safe_family/core/theme/app_colors.dart';
import 'package:sos_safe_family/core/theme/app_ui_kit.dart';
import 'package:sos_safe_family/data/services/protection_health_service.dart';
import 'package:sos_safe_family/presentation/screens/dead_man_switch_screen.dart';
import 'package:sos_safe_family/presentation/screens/disaster_mode_screen.dart';
import 'package:sos_safe_family/presentation/screens/fall_crash_countdown_screen.dart';
import 'package:sos_safe_family/presentation/screens/family_tasks_screen.dart';
import 'package:sos_safe_family/presentation/screens/location_access_log_screen.dart';
import 'package:sos_safe_family/presentation/screens/medical_card_screen.dart';
import 'package:sos_safe_family/presentation/screens/offline_sms_settings_screen.dart';
import 'package:sos_safe_family/presentation/screens/protection_health_screen.dart';
import 'package:sos_safe_family/presentation/screens/quick_trigger_settings_screen.dart';
import 'package:sos_safe_family/presentation/screens/sos_drill_screen.dart';
import 'package:sos_safe_family/presentation/screens/trust_circle_screen.dart';

/// Mở bảng **Công cụ an toàn** khi người dùng chạm nút SOS hoặc nút mở bảng công cụ.
///
/// Gom toàn bộ hành động khẩn cấp (SOS, Thẻ y tế, Chế độ thiên tai) và toàn bộ
/// công cụ bản đồ + bảo vệ chủ động (Vùng an toàn, Hẹn giờ Check-in an toàn,
/// Việc nhà, Ai đã xem vị trí, Xem toàn bộ gia đình, Sức khỏe bảo vệ, SOS ngoài app,
/// SMS mất mạng, Phát hiện ngã, Vòng tin cậy, Diễn tập SOS).
Future<void> showSafetyHubSheet({
  required BuildContext context,
  required AppState appState,
  required VoidCallback onTriggerSos,
  VoidCallback? onOpenSafeZones,
  VoidCallback? onFitFamily,
}) {
  final palette = AppPalette.of(context);
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: palette.surface,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(AppRadii.xl)),
    ),
    builder: (sheetContext) => _SafetyHubSheet(
      rootContext: context,
      appState: appState,
      onTriggerSos: onTriggerSos,
      onOpenSafeZones: onOpenSafeZones,
      onFitFamily: onFitFamily,
    ),
  );
}

class _SafetyHubSheet extends StatelessWidget {
  const _SafetyHubSheet({
    required this.rootContext,
    required this.appState,
    required this.onTriggerSos,
    this.onOpenSafeZones,
    this.onFitFamily,
  });

  final BuildContext rootContext;
  final AppState appState;
  final VoidCallback onTriggerSos;
  final VoidCallback? onOpenSafeZones;
  final VoidCallback? onFitFamily;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    return AnimatedBuilder(
      animation: appState,
      builder: (sheetContext, _) {
        return DraggableScrollableSheet(
          expand: false,
          initialChildSize: 0.82,
          minChildSize: 0.50,
          maxChildSize: 0.94,
          builder: (sheetContext, scrollController) => ListView(
            key: const Key('safety_hub_sheet'),
            controller: scrollController,
            padding: const EdgeInsets.fromLTRB(18, 10, 18, 30),
            children: [
              Center(
                child: Container(
                  width: 44,
                  height: 4.5,
                  decoration: BoxDecoration(
                    color: palette.border,
                    borderRadius: BorderRadius.circular(999),
                  ),
                ),
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Container(
                    width: 42,
                    height: 42,
                    decoration: BoxDecoration(
                      color: palette.goldBg,
                      borderRadius: BorderRadius.circular(13),
                      border: Border.all(
                        color: palette.gold.withValues(alpha: 0.5),
                      ),
                    ),
                    child: Icon(
                      Icons.wb_incandescent_rounded,
                      color: palette.goldText,
                      size: 22,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Công cụ an toàn',
                          style: TextStyle(
                            fontSize: 19,
                            fontWeight: FontWeight.w800,
                            color: palette.textPrimary,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          'Mẹo: Nhấn giữ nút SOS để bật đếm ngược ngay',
                          style: TextStyle(
                            fontSize: 14,
                            color: palette.textSecondary,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),

              // Nút phát SOS khẩn cấp — màu đỏ chỉ dùng cho SOS.
              FilledButton.icon(
                key: const Key('safety_hub_sos_btn'),
                onPressed: appState.isSosActive
                    ? null
                    : () {
                        Navigator.of(sheetContext).pop();
                        onTriggerSos();
                      },
                icon: const Icon(Icons.sos_rounded, size: 24),
                label: Text(
                  appState.isSosActive
                      ? 'Đang phát tín hiệu SOS'
                      : 'Phát SOS khẩn cấp (3-2-1)',
                  style: const TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                style: FilledButton.styleFrom(
                  backgroundColor: AppColors.danger,
                  foregroundColor: Colors.white,
                  padding: const EdgeInsets.symmetric(
                    vertical: 16,
                    horizontal: 16,
                  ),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(18),
                  ),
                ),
              ),
              const SizedBox(height: 18),

              SafetyToolsCatalog(
                appState: appState,
                navigatorContext: rootContext,
                closeBeforeNavigate: () => Navigator.of(sheetContext).pop(),
                onOpenSafeZones: onOpenSafeZones,
                onFitFamily: onFitFamily,
              ),
            ],
          ),
        );
      },
    );
  }
}

/// Danh sách **Công cụ an toàn** dùng chung cho cả bảng kéo từ dưới lên trên Màn bản đồ
/// và bảng modal mở từ nút SOS. Mỗi mục đều có icon rõ ràng và tên đầy đủ (>= 14sp).
class SafetyToolsCatalog extends StatelessWidget {
  const SafetyToolsCatalog({
    super.key,
    required this.appState,
    required this.navigatorContext,
    this.closeBeforeNavigate,
    this.onOpenSafeZones,
    this.onFitFamily,
  });

  final AppState appState;
  final BuildContext navigatorContext;
  final VoidCallback? closeBeforeNavigate;
  final VoidCallback? onOpenSafeZones;
  final VoidCallback? onFitFamily;

  void _openScreen(Widget screen) {
    closeBeforeNavigate?.call();
    Navigator.of(
      navigatorContext,
    ).push(MaterialPageRoute<void>(builder: (_) => screen));
  }

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final family = appState.myFamily;
    final disasterActive = appState.activeDisasterSession?.isActive == true;
    final dmsArmed = appState.deadManSwitchService.isArmed;
    final healthStatus =
        appState.protectionHealthSnapshot?.status ??
        ProtectionHealthStatus.healthy;

    final Color healthFg = healthStatus == ProtectionHealthStatus.critical
        ? AppColors.danger
        : (healthStatus == ProtectionHealthStatus.degraded
              ? palette.goldText
              : palette.safe);
    final Color healthBg = healthStatus == ProtectionHealthStatus.critical
        ? palette.dangerBg
        : (healthStatus == ProtectionHealthStatus.degraded
              ? palette.goldBg
              : palette.safeBg);

    final quickTools = <_SafetyToolSpec>[
      _SafetyToolSpec(
        key: const Key('map_location_access_log_btn'),
        icon: Icons.visibility_rounded,
        iconColor: palette.isDark ? palette.gold : AppColors.nightBlue,
        iconBg: palette.isDark ? palette.goldBg : palette.accentBg,
        label: 'Ai đã xem vị trí',
        subtitle: 'Nhật ký xem vị trí',
        onTap: () => _openScreen(const LocationAccessLogScreen()),
      ),
      _SafetyToolSpec(
        key: const Key('disaster_mode_button'),
        icon: Icons.thunderstorm_rounded,
        iconColor: disasterActive ? AppColors.danger : palette.goldText,
        iconBg: disasterActive ? palette.dangerBg : palette.goldBg,
        label: 'Chế độ thiên tai',
        subtitle: disasterActive ? 'Đang bật' : 'Tôi ổn / Điểm hẹn',
        highlightBorder: disasterActive ? AppColors.danger : null,
        onTap: () => _openScreen(
          DisasterModeScreen(
            familyId: family?.id,
            isParent: family?.iAmParent ?? true,
          ),
        ),
      ),
      if (onOpenSafeZones != null)
        _SafetyToolSpec(
          key: const Key('safety_tool_safe_zones'),
          icon: Icons.shield_outlined,
          iconColor: palette.safe,
          iconBg: palette.safeBg,
          label: 'Vùng an toàn',
          subtitle: 'Nhà, trường học',
          onTap: () {
            closeBeforeNavigate?.call();
            onOpenSafeZones!.call();
          },
        ),
      _SafetyToolSpec(
        key: const Key('dead_man_switch_btn'),
        icon: Icons.timer_outlined,
        iconColor: dmsArmed ? AppColors.danger : palette.goldText,
        iconBg: dmsArmed ? palette.dangerBg : palette.goldBg,
        label: 'Hẹn giờ Check-in',
        subtitle: dmsArmed ? 'Đang hẹn giờ' : 'Quá hạn tự SOS',
        highlightBorder: dmsArmed ? AppColors.danger : null,
        onTap: () => _openScreen(DeadManSwitchScreen(appState: appState)),
      ),
      _SafetyToolSpec(
        key: const Key('family_tasks_btn'),
        icon: Icons.checklist_rounded,
        iconColor: palette.safe,
        iconBg: palette.safeBg,
        label: 'Việc nhà',
        subtitle: 'Nhắc việc gia đình',
        onTap: () => _openScreen(const FamilyTasksScreen()),
      ),
      _SafetyToolSpec(
        key: const Key('safety_hub_medical_btn'),
        icon: Icons.medical_information_rounded,
        iconColor: palette.isDark ? palette.gold : AppColors.nightBlue,
        iconBg: palette.isDark ? palette.goldBg : palette.accentBg,
        label: 'Thẻ y tế khẩn cấp',
        subtitle: 'Gọi 112 • 113 • 114 • 115',
        onTap: () => _openScreen(const MedicalCardScreen()),
      ),
      if (onFitFamily != null)
        _SafetyToolSpec(
          key: const Key('fit_family_btn'),
          icon: Icons.groups_rounded,
          iconColor: palette.isDark ? palette.gold : AppColors.nightBlue,
          iconBg: palette.isDark ? palette.goldBg : palette.accentBg,
          label: 'Xem cả nhà',
          subtitle: 'Thu phóng bản đồ',
          onTap: () {
            closeBeforeNavigate?.call();
            onFitFamily!.call();
          },
        ),
    ];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        const SectionHeader(
          'CÔNG CỤ NHANH',
          padding: EdgeInsets.fromLTRB(4, 0, 4, 10),
        ),
        // Bố cục 2 cột thoáng, tự giãn theo cỡ chữ hệ thống (không cắt chữ khi font lớn).
        LayoutBuilder(
          builder: (context, constraints) {
            final textScale = MediaQuery.textScalerOf(context).scale(1.0);
            final singleColumn =
                constraints.maxWidth < 310 || textScale >= 1.5;
            if (singleColumn) {
              return Column(
                children: [
                  for (int i = 0; i < quickTools.length; i++) ...[
                    _SafetyToolCard(spec: quickTools[i]),
                    if (i < quickTools.length - 1) const SizedBox(height: 10),
                  ],
                ],
              );
            }
            final rows = <Widget>[];
            for (int i = 0; i < quickTools.length; i += 2) {
              final left = quickTools[i];
              final right = (i + 1 < quickTools.length)
                  ? quickTools[i + 1]
                  : null;
              rows.add(
                IntrinsicHeight(
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Expanded(child: _SafetyToolCard(spec: left)),
                      const SizedBox(width: 10),
                      Expanded(
                        child: right != null
                            ? _SafetyToolCard(spec: right)
                            : const SizedBox.shrink(),
                      ),
                    ],
                  ),
                ),
              );
              if (i + 2 < quickTools.length) {
                rows.add(const SizedBox(height: 10));
              }
            }
            return Column(children: rows);
          },
        ),
        const SizedBox(height: 20),

        const SectionHeader(
          'BẢO VỆ CHỦ ĐỘNG & MINH BẠCH',
          padding: EdgeInsets.fromLTRB(4, 0, 4, 10),
        ),
        GroupedSurfaceCard(
          backgroundColor: palette.background,
          borderColor: palette.border,
          shadows: const [],
          children: [
            _buildToolListTile(
              context: context,
              tileKey: const Key('safety_hub_protection_health_tile'),
              icon: Icons.health_and_safety_rounded,
              iconColor: healthFg,
              iconBg: healthBg,
              title: 'Sức khỏe bảo vệ',
              subtitle: 'GPS, quyền chạy nền & tối ưu pin',
              trailing: StatusPill(
                label: ProtectionHealthStatus.label(healthStatus),
                foregroundColor: healthFg,
                backgroundColor: healthBg,
                fontSize: 13.5,
              ),
              onTap: () => _openScreen(const ProtectionHealthScreen()),
            ),
            _buildToolListTile(
              context: context,
              tileKey: const Key('safety_hub_quick_trigger_tile'),
              icon: Icons.bolt_rounded,
              iconColor: palette.goldText,
              iconBg: palette.goldBg,
              title: 'SOS không cần mở app',
              subtitle: 'Widget, Ô Cài đặt nhanh, Đồng hồ & Bluetooth',
              onTap: () => _openScreen(const QuickTriggerSettingsScreen()),
            ),
            _buildToolListTile(
              context: context,
              tileKey: const Key('safety_hub_offline_sms_tile'),
              icon: Icons.sms_failed_rounded,
              iconColor: palette.goldText,
              iconBg: palette.goldBg,
              title: 'SMS dự phòng khi mất mạng',
              subtitle: appState.offlineSmsService.isEnabled
                  ? 'Đang bật • Gửi tọa độ & pin qua SMS'
                  : 'Đang tắt • Chọn người nhận dự phòng',
              onTap: () => _openScreen(const OfflineSmsSettingsScreen()),
            ),
            _buildToolListTile(
              context: context,
              tileKey: const Key('safety_hub_fall_crash_tile'),
              icon: Icons.sensors_rounded,
              iconColor: palette.isDark ? palette.gold : AppColors.nightBlue,
              iconBg: palette.isDark ? palette.goldBg : palette.accentBg,
              title: 'Phát hiện ngã & va chạm xe',
              subtitle: appState.fallCrashService.isEnabled
                  ? 'Đang bật • Đếm ngược ${appState.fallCrashService.countdownSeconds}s'
                  : 'Đang tắt • Tự rung & đếm ngược SOS',
              trailing: StatusPill(
                label: appState.fallCrashService.isEnabled ? 'Bật' : 'Tắt',
                foregroundColor: appState.fallCrashService.isEnabled
                    ? palette.safe
                    : palette.textSecondary,
                backgroundColor: appState.fallCrashService.isEnabled
                    ? palette.safeBg
                    : palette.surfaceSubtle,
                fontSize: 13.5,
              ),
              onTap: () => _openScreen(const FallCrashSettingsScreen()),
            ),
            _buildToolListTile(
              context: context,
              tileKey: const Key('safety_hub_dead_man_tile'),
              icon: Icons.timer_outlined,
              iconColor: palette.goldText,
              iconBg: palette.goldBg,
              title: 'Hẹn giờ Check-in an toàn',
              subtitle: 'Hẹn giờ trên server, quá hạn tự phát SOS',
              onTap: () => _openScreen(DeadManSwitchScreen(appState: appState)),
            ),
            _buildToolListTile(
              context: context,
              tileKey: const Key('safety_hub_trust_circle_tile'),
              icon: Icons.volunteer_activism_rounded,
              iconColor: palette.safe,
              iconBg: palette.safeBg,
              title: 'Vòng tin cậy',
              subtitle: 'Hàng xóm/họ hàng chỉ xem vị trí khi có SOS',
              onTap: () => _openScreen(const TrustCircleScreen()),
            ),
            _buildToolListTile(
              context: context,
              tileKey: const Key('safety_hub_sos_drill_tile'),
              icon: Icons.campaign_rounded,
              iconColor: palette.isDark ? palette.gold : AppColors.nightBlue,
              iconBg: palette.isDark ? palette.goldBg : palette.accentBg,
              title: 'Diễn tập SOS hằng tháng',
              subtitle: 'Báo động thử để kiểm tra máy cả nhà',
              onTap: () => _openScreen(const SosDrillScreen()),
            ),
            _buildToolListTile(
              context: context,
              tileKey: const Key('safety_hub_location_access_log_tile'),
              icon: Icons.visibility_rounded,
              iconColor: palette.isDark ? palette.gold : AppColors.nightBlue,
              iconBg: palette.isDark ? palette.goldBg : palette.accentBg,
              title: 'Ai đã xem vị trí của tôi',
              subtitle: 'Nhật ký minh bạch các lượt xem vị trí & SOS',
              onTap: () => _openScreen(const LocationAccessLogScreen()),
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildToolListTile({
    required BuildContext context,
    required Key tileKey,
    required IconData icon,
    required Color iconColor,
    required Color iconBg,
    required String title,
    required String subtitle,
    Widget? trailing,
    required VoidCallback onTap,
  }) {
    final palette = AppPalette.of(context);
    return ListTile(
      key: tileKey,
      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
      leading: AppIconBox(
        icon: icon,
        iconColor: iconColor,
        backgroundColor: iconBg,
      ),
      title: Text(
        title,
        style: TextStyle(
          fontSize: 15,
          fontWeight: FontWeight.w700,
          color: palette.textPrimary,
        ),
      ),
      subtitle: Padding(
        padding: const EdgeInsets.only(top: 2),
        child: Text(
          subtitle,
          style: TextStyle(
            fontSize: 14,
            color: palette.textSecondary,
            height: 1.35,
          ),
        ),
      ),
      trailing:
          trailing ??
          Icon(Icons.chevron_right_rounded, color: palette.textSecondary),
      onTap: onTap,
    );
  }
}

class _SafetyToolSpec {
  const _SafetyToolSpec({
    required this.key,
    required this.icon,
    required this.iconColor,
    required this.iconBg,
    required this.label,
    required this.subtitle,
    required this.onTap,
    this.highlightBorder,
  });

  final Key key;
  final IconData icon;
  final Color iconColor;
  final Color iconBg;
  final String label;
  final String subtitle;
  final VoidCallback onTap;
  final Color? highlightBorder;
}

class _SafetyToolCard extends StatelessWidget {
  const _SafetyToolCard({required this.spec});

  final _SafetyToolSpec spec;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    return Material(
      color: palette.background,
      borderRadius: BorderRadius.circular(18),
      child: InkWell(
        key: spec.key,
        onTap: spec.onTap,
        borderRadius: BorderRadius.circular(18),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 14),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(18),
            border: Border.all(
              color: spec.highlightBorder ?? palette.border,
              width: spec.highlightBorder != null ? 1.5 : 1.0,
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 44,
                height: 44,
                decoration: BoxDecoration(
                  color: spec.iconBg,
                  borderRadius: BorderRadius.circular(13),
                ),
                child: Icon(spec.icon, color: spec.iconColor, size: 23),
              ),
              const SizedBox(height: 10),
              Text(
                spec.label,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w700,
                  color: palette.textPrimary,
                  height: 1.25,
                ),
              ),
              const SizedBox(height: 3),
              Text(
                spec.subtitle,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 14,
                  color: palette.textSecondary,
                  height: 1.3,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
