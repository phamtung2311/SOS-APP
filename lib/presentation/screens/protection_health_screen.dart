import 'dart:async';

import 'package:flutter/material.dart';
import 'package:sos_safe_family/core/app_state.dart';
import 'package:sos_safe_family/core/theme/app_colors.dart';
import 'package:sos_safe_family/core/theme/app_ui_kit.dart';
import 'package:sos_safe_family/data/models/family.dart';
import 'package:sos_safe_family/data/services/protection_health_service.dart';

/// Màn hình kiểm tra **"Sức khỏe bảo vệ" (R3.3)**:
/// - Đèn tín hiệu 3 mức (`An toàn` / `Cảnh báo` / `Nghiêm trọng`)
/// - Chi tiết 6 tín hiệu GPS, quyền, thông báo, tối ưu pin, dịch vụ nền kèm nút khắc phục 1 chạm
/// - Hướng dẫn chuyên biệt cho Xiaomi/MIUI, OPPO/ColorOS, Vivo, Huawei, Samsung
/// - Bảng sức khỏe bảo vệ của các thành viên trong gia đình
class ProtectionHealthScreen extends StatefulWidget {
  const ProtectionHealthScreen({
    super.key,
    this.service,
    this.familyId,
  });

  final ProtectionHealthService? service;
  final String? familyId;

  @override
  State<ProtectionHealthScreen> createState() => _ProtectionHealthScreenState();
}

class _ProtectionHealthScreenState extends State<ProtectionHealthScreen> {
  bool _initialized = false;
  bool _busy = false;

  ProtectionHealthService? get _resolvedService =>
      widget.service ?? AppScope.maybeOf(context)?.protectionHealthService;

  String? get _resolvedFamilyId =>
      widget.familyId ?? AppScope.maybeOf(context)?.myFamily?.id;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final svc = _resolvedService;
    if (svc != null && !_initialized) {
      _initialized = true;
      unawaited(_refreshAll(svc, forceSync: false));
    }
  }

  Future<void> _refreshAll(
    ProtectionHealthService svc, {
    bool forceSync = true,
  }) async {
    if (mounted) setState(() => _busy = true);
    try {
      await svc.checkHealth(forceSync: forceSync);
      final famId = _resolvedFamilyId;
      if (famId != null && famId.isNotEmpty) {
        await svc.fetchFamilyProtectionHealth(famId);
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  (Color, Color, IconData, String) _bannerColors(String status) =>
      switch (status) {
        ProtectionHealthStatus.critical => (
          AppColors.danger,
          AppColors.dangerBg,
          Icons.gpp_bad_rounded,
          'Bảo vệ ở mức Nghiêm trọng — SOS hoặc định vị có thể không hoạt động',
        ),
        ProtectionHealthStatus.degraded => (
          AppColors.warningAmber,
          AppColors.warningBg,
          Icons.gpp_maybe_rounded,
          'Cảnh báo bảo vệ — Nên khắc phục để không bị hệ thống tắt chạy nền',
        ),
        _ => (
          AppColors.safeGreen,
          AppColors.safeBg,
          Icons.verified_user_rounded,
          'Thiết bị đang bảo vệ tốt — Đủ GPS, quyền nền, thông báo & pin',
        ),
      };

  @override
  Widget build(BuildContext context) {
    final svc = _resolvedService;
    if (svc == null) {
      return Scaffold(
        appBar: AppBar(title: const Text('Sức Khỏe Bảo Vệ')),
        body: const Center(
          child: Text('Dịch vụ kiểm tra sức khỏe bảo vệ chưa sẵn sàng.'),
        ),
      );
    }

    return Scaffold(
      backgroundColor: AppColors.backgroundLight,
      appBar: AppBar(
        title: const Text(
          'Sức Khỏe Bảo Vệ',
          style: TextStyle(fontWeight: FontWeight.w700),
        ),
        backgroundColor: AppColors.backgroundLight,
        foregroundColor: AppColors.textPrimary,
        elevation: 0,
        actions: [
          IconButton(
            key: const Key('refresh_protection_health_btn'),
            tooltip: 'Kiểm tra lại',
            onPressed: _busy ? null : () => _refreshAll(svc, forceSync: true),
            icon: const Icon(Icons.refresh_rounded),
          ),
        ],
      ),
      body: ListenableBuilder(
        listenable: svc,
        builder: (context, _) {
          final snap = svc.snapshot;
          if (snap == null) {
            return const Center(child: CircularProgressIndicator());
          }
          final (fg, bg, icon, subtitle) = _bannerColors(snap.status);
          final guide = ProtectionHealthService.oemGuideFor(
            snap.oemManufacturer,
            hasAutoStartDeepLink: snap.hasOemAutoStartSettings,
          );
          final familyHealth = svc.familyMembersHealth;

          return ListView(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
            children: [
              // 1. Traffic-light banner
              Container(
                key: Key('protection_health_banner_${snap.status}'),
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  color: bg,
                  borderRadius: BorderRadius.circular(18),
                  border: Border.all(color: fg.withValues(alpha: 0.35)),
                ),
                child: Row(
                  children: [
                    Container(
                      width: 48,
                      height: 48,
                      decoration: BoxDecoration(
                        color: fg.withValues(alpha: 0.15),
                        shape: BoxShape.circle,
                      ),
                      child: Icon(icon, color: fg, size: 28),
                    ),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            ProtectionHealthStatus.label(snap.status),
                            style: TextStyle(
                              fontSize: 18,
                              fontWeight: FontWeight.w800,
                              color: fg,
                            ),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            subtitle,
                            style: const TextStyle(
                              fontSize: 12.5,
                              color: AppColors.textPrimary,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 18),

              // 2. 6-check breakdown list
              const SectionHeader('6 TIÊU CHÍ BẢO VỆ THIẾT BỊ'),
              GroupedSurfaceCard(
                children: snap.checks
                    .map(
                      (check) => ListTile(
                        leading: AppIconBox(
                          icon: check.passed
                              ? Icons.check_circle_rounded
                              : (check.isCritical
                                  ? Icons.error_rounded
                                  : Icons.warning_amber_rounded),
                          iconColor: check.passed
                              ? AppColors.safeGreen
                              : (check.isCritical
                                  ? AppColors.danger
                                  : AppColors.warningAmber),
                          backgroundColor: check.passed
                              ? AppColors.safeBg
                              : (check.isCritical
                                  ? AppColors.dangerBg
                                  : AppColors.warningBg),
                        ),
                        title: Text(
                          check.title,
                          style: const TextStyle(
                            fontWeight: FontWeight.w600,
                            fontSize: 14,
                          ),
                        ),
                        subtitle: Text(
                          check.description,
                          style: const TextStyle(
                            fontSize: 12,
                            color: AppColors.textSecondary,
                          ),
                        ),
                        trailing: check.passed
                            ? const StatusPill(
                                label: 'Đạt',
                                foregroundColor: AppColors.safeGreen,
                                backgroundColor: AppColors.safeBg,
                                fontSize: 11,
                              )
                            : TextButton(
                                key: Key('remediate_${check.code}_btn'),
                                onPressed: () => svc.remediateIssue(check.code),
                                child: const Text('Khắc phục ngay'),
                              ),
                      ),
                    )
                    .toList(growable: false),
              ),
              const SizedBox(height: 18),

              // 3. OEM Wizard Card (Xiaomi / Oppo / Vivo ...)
              const SectionHeader('TỐI ƯU HÃNG MÁY (CHỐNG TẮT CHẠY NỀN)'),
              GroupedSurfaceCard(
                children: [
                  Padding(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Row(
                          children: [
                            const Icon(
                              Icons.phone_android_rounded,
                              color: AppColors.accentBlue,
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                '${guide.oemDisplayName}${snap.deviceModel.isNotEmpty ? ' • ${snap.deviceModel}' : ''}',
                                style: const TextStyle(
                                  fontWeight: FontWeight.w700,
                                  fontSize: 14.5,
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 10),
                        for (final step in guide.steps) ...[
                          Text(
                            step,
                            style: const TextStyle(
                              fontSize: 12.5,
                              color: AppColors.textPrimary,
                              height: 1.35,
                            ),
                          ),
                          const SizedBox(height: 6),
                        ],
                        const SizedBox(height: 6),
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children: [
                            FilledButton.icon(
                              key: const Key('open_oem_autostart_btn'),
                              onPressed: svc.openOemAutoStartSettings,
                              icon: const Icon(Icons.rocket_launch_rounded),
                              label: const Text('Mở Tự khởi chạy (OEM)'),
                            ),
                            OutlinedButton.icon(
                              key: const Key('open_battery_opt_btn'),
                              onPressed: svc.openBatteryOptimizationSettings,
                              icon: const Icon(Icons.battery_saver_rounded),
                              label: const Text('Tắt tối ưu hóa pin'),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              if (familyHealth.isNotEmpty) ...[
                const SizedBox(height: 18),
                const SectionHeader('SỨC KHỎE BẢO VỆ CÁC THÀNH VIÊN'),
                GroupedSurfaceCard(
                  children: familyHealth
                      .map((m) => _familyHealthTile(m))
                      .toList(growable: false),
                ),
              ],
            ],
          );
        },
      ),
    );
  }

  Widget _familyHealthTile(FamilyMemberProtectionHealth m) {
    final Color color = m.isCritical
        ? AppColors.danger
        : (m.isDegraded ? AppColors.warningAmber : AppColors.safeGreen);
    final Color bg = m.isCritical
        ? AppColors.dangerBg
        : (m.isDegraded ? AppColors.warningBg : AppColors.safeBg);
    final String issuesText = m.issues.isEmpty
        ? 'GPS, quyền nền & thông báo ổn định'
        : m.issues.map(ProtectionIssueCode.label).join(' • ');

    return ListTile(
      key: Key('family_health_member_${m.uid}'),
      leading: AppIconBox(
        icon: m.isHealthy
            ? Icons.verified_user_rounded
            : Icons.health_and_safety_rounded,
        iconColor: color,
        backgroundColor: bg,
      ),
      title: Text(
        m.displayName,
        style: const TextStyle(fontWeight: FontWeight.w600),
      ),
      subtitle: Text(
        '${m.oemManufacturer?.isNotEmpty == true ? '${m.oemManufacturer} • ' : ''}$issuesText',
        style: const TextStyle(fontSize: 12, color: AppColors.textSecondary),
      ),
      trailing: StatusPill(
        label: m.statusLabel,
        foregroundColor: color,
        backgroundColor: bg,
        fontSize: 11,
      ),
    );
  }
}
