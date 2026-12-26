import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:sos_safe_family/core/app_state.dart';
import 'package:sos_safe_family/core/theme/app_colors.dart';
import 'package:sos_safe_family/core/theme/app_ui_kit.dart';
import 'package:sos_safe_family/data/services/backend_api_client.dart';
import 'package:sos_safe_family/data/services/biometric_service.dart';
import 'package:sos_safe_family/data/services/dead_man_switch_service.dart';
import 'package:sos_safe_family/presentation/widgets/duress_pin_dialog.dart';

/// Màn hình **Dead Man's Switch (Hẹn giờ Check-in an toàn)** — "Tactile Timer Studio".
class DeadManSwitchScreen extends StatefulWidget {
  const DeadManSwitchScreen({super.key, this.appState});

  final AppState? appState;

  @override
  State<DeadManSwitchScreen> createState() => _DeadManSwitchScreenState();
}

class _DeadManSwitchScreenState extends State<DeadManSwitchScreen> {
  int _selectedMinutes = 15;
  bool _showCustomInput = false;
  final TextEditingController _customMinutesCtrl = TextEditingController();
  final TextEditingController _noteCtrl = TextEditingController();
  bool _isBusy = false;
  String? _error;

  AppState? get _appState => widget.appState ?? AppScope.maybeOf(context);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _appState?.deadManSwitchService.syncActiveTimer();
    });
  }

  @override
  void dispose() {
    _customMinutesCtrl.dispose();
    _noteCtrl.dispose();
    super.dispose();
  }

  String _formatCountdown(Duration d) {
    final totalSecs = math.max(0, d.inSeconds);
    final hours = totalSecs ~/ 3600;
    final mins = (totalSecs % 3600) ~/ 60;
    final secs = totalSecs % 60;
    final mm = mins.toString().padLeft(2, '0');
    final ss = secs.toString().padLeft(2, '0');
    if (hours > 0) {
      return '${hours.toString().padLeft(2, '0')}:$mm:$ss';
    }
    return '$mm:$ss';
  }

  int? _effectiveMinutes() {
    final customRaw = _customMinutesCtrl.text.trim();
    if (customRaw.isEmpty) return _selectedMinutes;
    final parsed = int.tryParse(customRaw);
    if (parsed == null || parsed < 1 || parsed > 1440) return null;
    return parsed;
  }

  String _estimatedCheckInLabel() {
    final minutes = _effectiveMinutes();
    if (minutes == null) {
      return 'Nhập từ 1 đến 1440 phút';
    }
    final deadline = DateTime.now().add(Duration(minutes: minutes));
    final hh = deadline.hour.toString().padLeft(2, '0');
    final mm = deadline.minute.toString().padLeft(2, '0');
    return 'Xác nhận trước $hh:$mm';
  }

  Future<void> _armTimer(DeadManSwitchService service) async {
    if (_isBusy || service.isOperationInFlight) return;
    final minutes = _effectiveMinutes();
    if (minutes == null) {
      setState(() => _error = 'Thời gian tùy chỉnh phải từ 1 đến 1440 phút.');
      return;
    }

    setState(() {
      _isBusy = true;
      _error = null;
    });
    try {
      await service.armTimer(
        duration: Duration(minutes: minutes),
        safetyNote: _noteCtrl.text.trim(),
      );
      if (!mounted) return;
      _noteCtrl.clear();
      _customMinutesCtrl.clear();
      _showCustomInput = false;
    } on DeadManRegistrationException catch (e) {
      if (!mounted) return;
      setState(() => _error = e.message);
    } on BackendApiException catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.code == 'FAMILY_REQUIRED'
            ? 'Hãy tạo hoặc tham gia gia đình trước khi bật hẹn giờ Check-in.'
            : 'Chưa thể đăng ký hẹn giờ với máy chủ. Vui lòng kiểm tra kết nối Internet.';
      });
    } catch (_) {
      if (!mounted) return;
      setState(
        () => _error = 'Chưa thể đăng ký hẹn giờ với máy chủ. Vui lòng kiểm tra kết nối Internet.',
      );
    } finally {
      if (mounted) setState(() => _isBusy = false);
    }
  }

  Future<void> _handleCheckIn(DeadManSwitchService service) async {
    if (_isBusy || service.isOperationInFlight) return;
    if (!service.isArmed || service.activeTimer == null) {
      setState(() => _error = DeadManSwitchService.noActiveTimerMessage);
      return;
    }
    setState(() {
      _isBusy = true;
      _error = null;
    });
    try {
      await service.checkInSafe();
      if (!mounted) return;
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        const SnackBar(
          backgroundColor: AppColors.safeGreen,
          content: Row(
            children: [
              Icon(Icons.check_circle_rounded, color: Colors.white, size: 18),
              SizedBox(width: 8),
              Expanded(
                child: Text('Đã xác nhận an toàn (Check-in thành công).'),
              ),
            ],
          ),
        ),
      );
    } on DeadManOperationException catch (e) {
      if (!mounted) return;
      setState(() => _error = e.message);
    } catch (_) {
      if (!mounted) return;
      setState(() => _error = DeadManSwitchService.checkInFailedMessage);
    } finally {
      if (mounted) setState(() => _isBusy = false);
    }
  }

  Future<void> _handleExtend(DeadManSwitchService service) async {
    if (_isBusy || service.isOperationInFlight) return;
    setState(() {
      _isBusy = true;
      _error = null;
    });
    try {
      final updated = await service.extendTimer(const Duration(minutes: 15));
      if (!mounted || updated == null) return;
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        const SnackBar(
          backgroundColor: AppColors.accentBlue,
          content: Row(
            children: [
              Icon(Icons.more_time_rounded, color: Colors.white, size: 18),
              SizedBox(width: 8),
              Expanded(child: Text('Đã gia hạn hẹn giờ thêm 15 phút.')),
            ],
          ),
        ),
      );
    } on DeadManOperationException catch (e) {
      if (!mounted) return;
      setState(() => _error = e.message);
    } catch (_) {
      if (!mounted) return;
      setState(() => _error = DeadManSwitchService.extendFailedMessage);
    } finally {
      if (mounted) setState(() => _isBusy = false);
    }
  }

  Future<void> _handleCancel(AppState appState) async {
    final service = appState.deadManSwitchService;
    if (_isBusy || service.isOperationInFlight) return;
    if (!service.isArmed || service.activeTimer == null) {
      setState(() => _error = DeadManSwitchService.noActiveTimerMessage);
      return;
    }

    final hasPin = await appState.biometricService.hasRegisteredPin();
    if (!mounted) return;
    if (!service.isArmed || service.activeTimer == null) {
      setState(() => _error = DeadManSwitchService.noActiveTimerMessage);
      return;
    }

    if (!hasPin) {
      setState(() {
        _isBusy = true;
        _error = null;
      });
      try {
        await service.cancelTimer();
        if (!mounted) return;
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(
          const SnackBar(
            backgroundColor: AppColors.safeGreen,
            content: Row(
              children: [
                Icon(Icons.check_circle_rounded, color: Colors.white, size: 18),
                SizedBox(width: 8),
                Expanded(child: Text('Đã hủy hẹn giờ Check-in.')),
              ],
            ),
          ),
        );
      } on DeadManOperationException catch (e) {
        if (!mounted) return;
        setState(() => _error = e.message);
      } catch (_) {
        if (!mounted) return;
        setState(() => _error = DeadManSwitchService.cancelFailedMessage);
      } finally {
        if (mounted) setState(() => _isBusy = false);
      }
      return;
    }

    final pin = await showSixDigitPinDialog(
      context,
      title: 'Hủy hẹn giờ Check-in',
      subtitle: 'Nhập mã PIN 6 số để xác nhận hủy hẹn giờ an toàn.',
      confirmLabel: 'Xác nhận hủy',
    );
    if (pin == null || !mounted) return;

    setState(() {
      _isBusy = true;
      _error = null;
    });
    try {
      final outcome = await service.cancelTimerWithPin(pin: pin);
      if (!mounted) return;
      if (outcome == PinVerificationOutcome.invalid) {
        setState(
          () => _error = 'Mã PIN không đúng. Hẹn giờ vẫn đang hoạt động.',
        );
      }
      // Khi outcome == PinVerificationOutcome.duress, TUYỆT ĐỐI không hiện SnackBar hay cảnh báo.
    } on DeadManOperationException catch (e) {
      if (!mounted) return;
      setState(() => _error = e.message);
    } catch (_) {
      if (!mounted) return;
      setState(() => _error = DeadManSwitchService.cancelFailedMessage);
    } finally {
      if (mounted) setState(() => _isBusy = false);
    }
  }

  Widget _buildPresetChips() {
    final isCustomSelected =
        _showCustomInput || _customMinutesCtrl.text.trim().isNotEmpty;
    Widget chip(String label, bool selected, VoidCallback onTap) {
      return Expanded(
        child: GestureDetector(
          onTap: onTap,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 200),
            curve: Curves.easeOutCubic,
            padding: const EdgeInsets.symmetric(vertical: 11, horizontal: 4),
            decoration: BoxDecoration(
              color: selected ? AppColors.surface : Colors.transparent,
              borderRadius: BorderRadius.circular(11),
              boxShadow: selected
                  ? const [
                      BoxShadow(
                        color: Color(0x140F172A),
                        blurRadius: 8,
                        offset: Offset(0, 2),
                      ),
                    ]
                  : null,
            ),
            alignment: Alignment.center,
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 12.5,
                fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                color: selected
                    ? AppColors.accentBlue
                    : AppColors.textSecondary,
              ),
            ),
          ),
        ),
      );
    }

    return Container(
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: const Color(0xFFE7ECF3),
        borderRadius: BorderRadius.circular(14),
      ),
      child: Row(
        children: [
          for (final mins in const [15, 30, 60])
            chip(
              '$mins phút',
              _selectedMinutes == mins && !isCustomSelected,
              () => setState(() {
                _selectedMinutes = mins;
                _showCustomInput = false;
                _customMinutesCtrl.clear();
                _error = null;
              }),
            ),
          chip(
            'Tùy chỉnh',
            isCustomSelected,
            () => setState(() {
              _showCustomInput = true;
              _error = null;
            }),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final appState = _appState;
    if (appState == null) {
      return const Scaffold(
        body: Center(child: Text('Không tìm thấy ngữ cảnh ứng dụng.')),
      );
    }

    final dmsService = appState.deadManSwitchService;

    return AnimatedBuilder(
      animation: dmsService,
      builder: (context, _) {
        final active = dmsService.activeTimer;
        final isArmed = dmsService.isArmed;
        final remaining = dmsService.remainingDuration;
        final inGrace = dmsService.isInGraceWindow;
        final effectiveMinutes = _effectiveMinutes();

        final bool urgentRed =
            isArmed && (inGrace || remaining.inSeconds <= 60);
        final Color ringColor = urgentRed
            ? AppColors.danger
            : (isArmed && remaining.inSeconds <= 180
                  ? AppColors.warningAmber
                  : AppColors.accentBlue);

        double progress = 1.0;
        if (isArmed && active != null) {
          final totalSec = math.max(1, active.durationSec);
          progress = (remaining.inSeconds / totalSec).clamp(0.0, 1.0);
        } else if (effectiveMinutes != null) {
          progress = (effectiveMinutes / 60.0).clamp(0.15, 1.0);
        }

        final String dialDisplay = isArmed
            ? _formatCountdown(remaining)
            : (effectiveMinutes != null
                  ? _formatCountdown(Duration(minutes: effectiveMinutes))
                  : '--:--');

        final isServerProtected = active?.isServerProtected ?? false;
        final isServerVerified = dmsService.isServerVerified;
        final String dialSub = isArmed
            ? (inGrace
                  ? 'SẮP HẾT GIỜ!'
                  : (!isServerProtected
                        ? 'Chỉ chạy cục bộ • Chưa đồng bộ máy chủ'
                        : (isServerVerified
                              ? 'Máy chủ đang bảo vệ • Báo động sau ${active?.gracePeriodSec ?? 30}s'
                              : 'Chưa xác minh với máy chủ • Cần kết nối để đồng bộ')))
            : _estimatedCheckInLabel();

        return Scaffold(
          appBar: AppBar(
            title: const Text(
              'Hẹn giờ Check-in an toàn',
              style: TextStyle(
                fontSize: 18,
                fontWeight: FontWeight.w700,
                color: AppColors.textPrimary,
              ),
            ),
            backgroundColor: AppColors.backgroundLight,
            foregroundColor: AppColors.textPrimary,
            surfaceTintColor: Colors.transparent,
            elevation: 0,
            scrolledUnderElevation: 0,
          ),
          body: ListView(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 36),
            children: [
              const Text(
                'Hệ thống sẽ tự động báo động cho gia đình nếu bạn không xác nhận đúng giờ, kể cả khi máy mất kết nối.',
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 13,
                  color: AppColors.textSecondary,
                  height: 1.4,
                ),
              ),
              const SizedBox(height: 18),

              if (_error != null) ...[
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: AppColors.dangerBg,
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: Row(
                    children: [
                      const Icon(
                        Icons.error_outline_rounded,
                        color: AppColors.danger,
                        size: 18,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          _error!,
                          style: const TextStyle(
                            fontSize: 12.5,
                            color: AppColors.sosDark,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 14),
              ],

              // Vòng tròn Đồng hồ Trung tâm 210x210 — Tactile Timer Studio
              Center(
                child: Container(
                  width: 230,
                  height: 230,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: AppColors.surface,
                    boxShadow: [
                      BoxShadow(
                        color: ringColor.withValues(
                          alpha: isArmed ? 0.16 : 0.08,
                        ),
                        blurRadius: 28,
                        offset: const Offset(0, 10),
                      ),
                      const BoxShadow(
                        color: Color(0x060F172A),
                        blurRadius: 6,
                        offset: Offset(0, 2),
                      ),
                    ],
                  ),
                  padding: const EdgeInsets.all(10),
                  child: CustomPaint(
                    painter: _TimerDialPainter(
                      progress: progress,
                      activeColor: ringColor,
                      trackColor: AppColors.surfaceSubtle,
                    ),
                    child: Center(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          StatusPill(
                            label: isArmed
                                ? (!isServerProtected
                                      ? 'CHỈ CỤC BỘ'
                                      : (!isServerVerified
                                            ? 'CHƯA XÁC MINH'
                                            : (inGrace
                                                  ? 'KHẨN CẤP'
                                                  : 'ĐANG GIÁM SÁT')))
                                : 'SẴN SÀNG',
                            foregroundColor: isArmed
                                ? ringColor
                                : AppColors.textSecondary,
                            backgroundColor: isArmed
                                ? ringColor.withValues(alpha: 0.12)
                                : AppColors.surfaceSubtle,
                            fontSize: 10.5,
                            padding: const EdgeInsets.symmetric(
                              horizontal: 9,
                              vertical: 3,
                            ),
                          ),
                          const SizedBox(height: 10),
                          Text(
                            dialDisplay,
                            style: TextStyle(
                              fontSize: 38,
                              fontWeight: FontWeight.w700,
                              letterSpacing: -1.0,
                              fontFeatures: const [
                                FontFeature.tabularFigures(),
                              ],
                              color: urgentRed
                                  ? AppColors.sosDark
                                  : AppColors.textPrimary,
                            ),
                          ),
                          const SizedBox(height: 6),
                          Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 20),
                            child: Text(
                              dialSub,
                              textAlign: TextAlign.center,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 11.5,
                                fontWeight: FontWeight.w500,
                                color: inGrace
                                    ? AppColors.danger
                                    : AppColors.textSecondary,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 24),

              if (isArmed && active != null) ...[
                BrandGradientButton(
                  label: 'Tôi an toàn (Check-in)',
                  icon: Icons.verified_user_rounded,
                  gradient: const LinearGradient(
                    colors: [Color(0xFF10B981), AppColors.safeGreen],
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                  ),
                  onPressed: (_isBusy || dmsService.isOperationInFlight)
                      ? null
                      : () => _handleCheckIn(dmsService),
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: (_isBusy || dmsService.isOperationInFlight)
                            ? null
                            : () => _handleExtend(dmsService),
                        icon: const Icon(Icons.more_time_rounded, size: 18),
                        label: const Text('+15 phút'),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: (_isBusy || dmsService.isOperationInFlight)
                            ? null
                            : () => _handleCancel(appState),
                        icon: const Icon(Icons.cancel_outlined, size: 18),
                        label: const Text('Hủy hẹn giờ'),
                        style: OutlinedButton.styleFrom(
                          foregroundColor: AppColors.sosDark,
                        ),
                      ),
                    ),
                  ],
                ),
              ] else ...[
                _buildPresetChips(),
                if (_showCustomInput || _customMinutesCtrl.text.isNotEmpty) ...[
                  const SizedBox(height: 14),
                  Container(
                    padding: const EdgeInsets.all(14),
                    decoration: AppColors.cardDecoration(radius: 18),
                    child: TextField(
                      controller: _customMinutesCtrl,
                      keyboardType: TextInputType.number,
                      inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                      decoration: const InputDecoration(
                        labelText: 'Số phút tùy chỉnh (1 - 1440)',
                        isDense: true,
                      ),
                      onChanged: (_) => setState(() => _error = null),
                    ),
                  ),
                ],
                const SizedBox(height: 16),
                Container(
                  padding: const EdgeInsets.all(16),
                  decoration: AppColors.cardDecoration(radius: 18),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Row(
                        children: [
                          Icon(
                            Icons.lock_outline_rounded,
                            size: 16,
                            color: AppColors.accentBlue,
                          ),
                          SizedBox(width: 6),
                          Expanded(
                            child: Text(
                              'Ghi chú hoàn cảnh (tùy chọn)',
                              style: TextStyle(
                                fontSize: 13.5,
                                fontWeight: FontWeight.w600,
                                color: AppColors.textPrimary,
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      TextField(
                        controller: _noteCtrl,
                        maxLines: 2,
                        decoration: const InputDecoration(
                          hintText: 'VD: Đang đi xe ôm về nhà qua đường X...',
                          helperText: 'Được mã hóa đầu cuối trên thiết bị trước khi gửi',
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 20),
                BrandGradientButton(
                  label: _isBusy
                      ? 'Đang kích hoạt hẹn giờ...'
                      : 'Bật hẹn giờ Check-in an toàn',
                  icon: Icons.timer_outlined,
                  isLoading: _isBusy,
                  onPressed: _isBusy ? null : () => _armTimer(dmsService),
                ),
              ],
            ],
          ),
        );
      },
    );
  }
}

class _TimerDialPainter extends CustomPainter {
  _TimerDialPainter({
    required this.progress,
    required this.activeColor,
    required this.trackColor,
  });

  final double progress;
  final Color activeColor;
  final Color trackColor;

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final radius = (math.min(size.width, size.height) / 2) - 10;
    const strokeWidth = 10.0;

    final trackPaint = Paint()
      ..color = trackColor
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeWidth
      ..strokeCap = StrokeCap.round;

    canvas.drawCircle(center, radius, trackPaint);

    final progressPaint = Paint()
      ..color = activeColor
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeWidth
      ..strokeCap = StrokeCap.round;

    final sweepAngle = 2 * math.pi * progress.clamp(0.0, 1.0);
    canvas.drawArc(
      Rect.fromCircle(center: center, radius: radius),
      -math.pi / 2,
      sweepAngle,
      false,
      progressPaint,
    );
  }

  @override
  bool shouldRepaint(covariant _TimerDialPainter oldDelegate) {
    return oldDelegate.progress != progress ||
        oldDelegate.activeColor != activeColor ||
        oldDelegate.trackColor != trackColor;
  }
}
