import 'package:flutter/material.dart';
import 'package:sos_safe_family/core/app_state.dart';
import 'package:sos_safe_family/core/theme/app_colors.dart';
import 'package:sos_safe_family/core/theme/app_ui_kit.dart';
import 'package:sos_safe_family/data/services/fall_crash_detector.dart';
import 'package:sos_safe_family/data/services/fall_crash_service.dart';

/// Màn hình đếm ngược cảnh báo **Phát hiện Ngã & Va chạm xe máy (R3.4)**.
///
/// Cho phép người dùng bấm `"TÔI ỔN — HỦY"` để hủy phát SOS hoặc `"GỬI SOS NGAY"`;
/// nếu không phản hồi khi hết đếm ngược sẽ tự động kích hoạt SOS.
class FallCrashCountdownScreen extends StatelessWidget {
  const FallCrashCountdownScreen({
    super.key,
    this.service,
    this.onCancelTapped,
    this.onSendNowTapped,
  });

  final FallCrashService? service;
  final VoidCallback? onCancelTapped;
  final VoidCallback? onSendNowTapped;

  @override
  Widget build(BuildContext context) {
    final svc =
        service ?? AppScope.maybeOf(context)?.fallCrashService;
    if (svc == null) {
      return const Scaffold(
        body: Center(child: Text('Dịch vụ phát hiện ngã chưa sẵn sàng.')),
      );
    }

    return Scaffold(
      backgroundColor: const Color(0xFF140D12),
      body: SafeArea(
        child: ListenableBuilder(
          listenable: svc,
          builder: (context, _) {
            final event = svc.activeEvent ?? svc.lastDetectedEvent;
            final isCrash = event?.isCrash ?? false;
            final total = svc.countdownSeconds > 0 ? svc.countdownSeconds : 20;
            final remaining = svc.remainingSeconds.clamp(0, total);
            final progress = remaining / total;

            return Padding(
              padding: const EdgeInsets.fromLTRB(24, 24, 24, 28),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Column(
                    children: [
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 8,
                        ),
                        decoration: BoxDecoration(
                          color: AppColors.danger.withValues(alpha: 0.2),
                          borderRadius: BorderRadius.circular(999),
                          border: Border.all(
                            color: AppColors.danger.withValues(alpha: 0.6),
                          ),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: const [
                            Icon(
                              Icons.vibration_rounded,
                              color: Colors.redAccent,
                              size: 18,
                            ),
                            SizedBox(width: 8),
                            Text(
                              'ĐANG RUNG & BÁO ĐỘNG KHẨN CẤP',
                              style: TextStyle(
                                color: Colors.white,
                                fontSize: 12,
                                fontWeight: FontWeight.w700,
                                letterSpacing: 0.5,
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 20),
                      Text(
                        isCrash
                            ? 'PHÁT HIỆN VA CHẠM XE MÁY'
                            : 'PHÁT HIỆN NGÃ BẤT THƯỜNG',
                        textAlign: TextAlign.center,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 24,
                          fontWeight: FontWeight.w900,
                          letterSpacing: 0.4,
                        ),
                      ),
                      const SizedBox(height: 10),
                      Text(
                        event != null
                            ? 'Lực tác động ${event.peakG.toStringAsFixed(1)}g • Xoay ${event.peakOmegaRadS.toStringAsFixed(1)} rad/s.\nNếu bạn ổn, hãy bấm nút HỦY trước khi hết giờ.'
                            : 'Hệ thống sẽ tự động gửi SOS mã hóa tới gia đình nếu bạn không phản hồi.',
                        textAlign: TextAlign.center,
                        style: const TextStyle(
                          color: Colors.white70,
                          fontSize: 14,
                          height: 1.4,
                        ),
                      ),
                    ],
                  ),
                  Stack(
                    alignment: Alignment.center,
                    children: [
                      SizedBox(
                        width: 190,
                        height: 190,
                        child: CircularProgressIndicator(
                          value: progress,
                          strokeWidth: 10,
                          backgroundColor: Colors.white12,
                          valueColor: const AlwaysStoppedAnimation<Color>(
                            Colors.redAccent,
                          ),
                        ),
                      ),
                      Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            '$remaining',
                            key: const Key('fall_crash_countdown_seconds'),
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 72,
                              fontWeight: FontWeight.w900,
                              height: 1,
                            ),
                          ),
                          const SizedBox(height: 4),
                          const Text(
                            'GIÂY',
                            style: TextStyle(
                              color: Colors.white60,
                              fontSize: 12,
                              fontWeight: FontWeight.w700,
                              letterSpacing: 1.6,
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      SizedBox(
                        height: 58,
                        child: FilledButton.icon(
                          key: const Key('fall_crash_cancel_btn'),
                          onPressed: () async {
                            await svc.cancelCountdown();
                            onCancelTapped?.call();
                            if (context.mounted && Navigator.of(context).canPop()) {
                              Navigator.of(context).pop();
                            }
                          },
                          icon: const Icon(Icons.check_circle_outline_rounded),
                          label: const Text(
                            'TÔI ỔN — HỦY',
                            style: TextStyle(
                              fontSize: 17,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                          style: FilledButton.styleFrom(
                            backgroundColor: AppColors.safeGreen,
                            foregroundColor: Colors.white,
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(16),
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(height: 12),
                      SizedBox(
                        height: 54,
                        child: OutlinedButton.icon(
                          key: const Key('fall_crash_send_now_btn'),
                          onPressed: () async {
                            await svc.triggerNow();
                            onSendNowTapped?.call();
                            if (context.mounted && Navigator.of(context).canPop()) {
                              Navigator.of(context).pop();
                            }
                          },
                          icon: const Icon(Icons.sos_rounded),
                          label: const Text(
                            'GỬI SOS NGAY',
                            style: TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                          style: OutlinedButton.styleFrom(
                            foregroundColor: Colors.redAccent,
                            side: const BorderSide(
                              color: Colors.redAccent,
                              width: 1.6,
                            ),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(16),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            );
          },
        ),
      ),
    );
  }
}

/// Màn hình cài đặt **Phát hiện Ngã & Va chạm xe máy (R3.4)**:
/// công bố ngưỡng áp dụng, chỉnh đếm ngược `10..30s` và xem trước đếm ngược an toàn.
class FallCrashSettingsScreen extends StatelessWidget {
  const FallCrashSettingsScreen({super.key, this.service});

  final FallCrashService? service;

  @override
  Widget build(BuildContext context) {
    final svc =
        service ?? AppScope.maybeOf(context)?.fallCrashService;
    if (svc == null) {
      return Scaffold(
        appBar: AppBar(title: const Text('Phát Hiện Ngã & Va Chạm')),
        body: const Center(
          child: Text('Dịch vụ phát hiện ngã chưa sẵn sàng.'),
        ),
      );
    }

    return Scaffold(
      backgroundColor: AppColors.backgroundLight,
      appBar: AppBar(
        title: const Text(
          'Phát Hiện Ngã & Va Chạm',
          style: TextStyle(fontWeight: FontWeight.w700),
        ),
        backgroundColor: AppColors.backgroundLight,
        foregroundColor: AppColors.textPrimary,
        elevation: 0,
      ),
      body: ListenableBuilder(
        listenable: svc,
        builder: (context, _) {
          return ListView(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
            children: [
              const SectionHeader('CÀI ĐẶT TỰ ĐỘNG PHÁT HIỆN'),
              GroupedSurfaceCard(
                children: [
                  SwitchListTile.adaptive(
                    key: const Key('fall_crash_enable_switch'),
                    secondary: const AppIconBox(
                      icon: Icons.sensors_rounded,
                      iconColor: AppColors.danger,
                      backgroundColor: AppColors.dangerBg,
                    ),
                    title: const Text(
                      'Bật phát hiện ngã & va chạm xe máy',
                      style: TextStyle(fontWeight: FontWeight.w600),
                    ),
                    subtitle: Text(
                      svc.isEnabled
                          ? 'Đang giám sát 50 Hz (lọc rơi điện thoại & ổ gà).'
                          : 'Đang tắt • Bật để rung & đếm ngược tự phát SOS khi gặp nạn.',
                      style: const TextStyle(
                        fontSize: 12.5,
                        color: AppColors.textSecondary,
                      ),
                    ),
                    value: svc.isEnabled,
                    onChanged: (val) => svc.setEnabled(val),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 4, 16, 14),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            const Text(
                              'Thời gian đếm ngược trước khi phát SOS:',
                              style: TextStyle(
                                fontWeight: FontWeight.w600,
                                fontSize: 13,
                              ),
                            ),
                            StatusPill(
                              label: '${svc.countdownSeconds} giây',
                              foregroundColor: AppColors.accentBlue,
                              backgroundColor: AppColors.accentBlueBg,
                              fontSize: 11.5,
                            ),
                          ],
                        ),
                        Slider(
                          key: const Key('fall_crash_countdown_slider'),
                          min: FallCrashService.minCountdownSec.toDouble(),
                          max: FallCrashService.maxCountdownSec.toDouble(),
                          divisions:
                              FallCrashService.maxCountdownSec -
                              FallCrashService.minCountdownSec,
                          value: svc.countdownSeconds.toDouble(),
                          label: '${svc.countdownSeconds}s',
                          onChanged: (val) =>
                              svc.setCountdownSeconds(val.round()),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 18),

              const SectionHeader('NGƯỠNG PHÁT HIỆN & BỘ LỌC CÔNG BỐ'),
              GroupedSurfaceCard(
                children: const [
                  ListTile(
                    title: Text(
                      'Cảm biến 50 Hz & Ngã cơ thể người',
                      style: TextStyle(fontWeight: FontWeight.w600, fontSize: 14),
                    ),
                    subtitle: Text(
                      'Rơi tự do < ${FallCrashThresholds.freeFallMaxG}g (≥ ${FallCrashThresholds.freeFallMinDurationMs}ms) • Va chạm ≥ ${FallCrashThresholds.fallImpactMinG}g & xoay ≥ ${FallCrashThresholds.fallImpactMinOmegaRadS} rad/s (bề rộng xung ≥ ${FallCrashThresholds.fallMinPulseWidthMs}ms) • Bất động ≥ 2,5s.',
                      style: TextStyle(fontSize: 12, color: AppColors.textSecondary),
                    ),
                  ),
                  ListTile(
                    title: Text(
                      'Va chạm xe máy & Lọc ổ gà',
                      style: TextStyle(fontWeight: FontWeight.w600, fontSize: 14),
                    ),
                    subtitle: Text(
                      'Va chạm ≥ ${FallCrashThresholds.crashImpactMinG}g (hoặc ≥ ${FallCrashThresholds.crashAssistedMinG}g kèm giảm tốc ≥ 12 km/h về ≤ 4 km/h) • Bỏ qua ổ gà nếu xe chạy tiếp > 8 km/h • Ngoại lệ va chạm cực mạnh ≥ ${FallCrashThresholds.severeCrashOverrideMinG}g.',
                      style: TextStyle(fontSize: 12, color: AppColors.textSecondary),
                    ),
                  ),
                  ListTile(
                    title: Text(
                      'Chống báo nhầm rơi điện thoại',
                      style: TextStyle(fontWeight: FontWeight.w600, fontSize: 14),
                    ),
                    subtitle: Text(
                      'Loại bỏ cả trường hợp nhặt máy lên (≥ 0,8s) lẫn máy rơi xuống sàn gạch nằm yên 5s (xung cứng hẹp < 60ms / nảy đàn hồi & xoay trước rơi thấp).',
                      style: TextStyle(fontSize: 12, color: AppColors.textSecondary),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 18),

              const SectionHeader('XEM TRƯỚC MÀN HÌNH ĐẾM NGƯỢC (AN TOÀN)'),
              GroupedSurfaceCard(
                children: [
                  Padding(
                    padding: const EdgeInsets.all(16),
                    child: OutlinedButton.icon(
                      key: const Key('fall_crash_preview_countdown_btn'),
                      onPressed: () {
                        final previewSvc = FallCrashService(
                          onAutoSos: (_) async {},
                        )..startCountdownForEvent(
                            FallCrashDetectionEvent(
                              kind: 'fall_detection',
                              detectedAtMs:
                                  DateTime.now().millisecondsSinceEpoch,
                              peakG: 3.2,
                              peakOmegaRadS: 2.9,
                              reason: 'preview_dry_run',
                            ),
                          );
                        Navigator.of(context).push(
                          MaterialPageRoute(
                            builder: (_) =>
                                FallCrashCountdownScreen(service: previewSvc),
                          ),
                        ).whenComplete(previewSvc.dispose);
                      },
                      icon: const Icon(Icons.visibility_rounded),
                      label: const Text(
                        'Mở thử màn hình đếm ngược (Không phát SOS thật)',
                      ),
                    ),
                  ),
                ],
              ),
            ],
          );
        },
      ),
    );
  }
}
