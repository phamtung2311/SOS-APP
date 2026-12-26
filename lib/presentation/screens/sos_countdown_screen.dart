import 'dart:async';

import 'package:flutter/material.dart';
import 'package:sos_safe_family/core/theme/app_colors.dart';

/// Màn hình đếm ngược trước khi kích hoạt SOS.
///
/// Hiển thị "3... 2... 1..." kèm hiệu ứng cảnh báo trực quan (vòng tròn
/// đồng hồ co lại, màu đỏ nhấp nháy) để người dùng nhận ra mình đang ấn nhầm
/// và có thể bấm **HỦY** kịp thời.
class SosCountdownScreen extends StatefulWidget {
  const SosCountdownScreen({
    super.key,
    required this.onConfirm,
    required this.onCancel,
    this.totalSeconds = 3,
  });

  /// Được gọi khi đếm ngược về 0 và người dùng không hủy.
  final VoidCallback onConfirm;

  /// Được gọi khi người dùng bấm nút HỦY.
  final VoidCallback onCancel;

  /// Tổng số giây đếm ngược.
  final int totalSeconds;

  @override
  State<SosCountdownScreen> createState() => _SosCountdownScreenState();
}

class _SosCountdownScreenState extends State<SosCountdownScreen>
    with SingleTickerProviderStateMixin {
  late int _remaining;
  Timer? _timer;
  late final AnimationController _pulse;

  /// Đã kết thúc (xác nhận hoặc huỷ) — ngăn callback hẹn giờ kích hoạt nhầm.
  bool _finished = false;

  @override
  void initState() {
    super.initState();
    _remaining = widget.totalSeconds;
    _pulse = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 900),
    )..repeat(reverse: true);

    _timer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (!mounted || _finished) return;
      setState(() {
        _remaining--;
      });
      if (_remaining <= 0) {
        timer.cancel();
        _finished = true;
        widget.onConfirm();
      }
    });
  }

  /// Dừng đếm ngược ngay lập tức rồi báo cho lời gọi bên ngoài.
  ///
  /// Phải huỷ timer *trước khi* đóng dialog, nếu không callback tới hạn sẽ
  /// kích hoạt SOS dù người dùng đã bấm HỦY.
  void _finish(VoidCallback action) {
    if (_finished) return;
    _finished = true;
    _timer?.cancel();
    _timer = null;
    action();
  }

  @override
  void dispose() {
    _finished = true;
    _timer?.cancel();
    _timer = null;
    _pulse.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final int display = _remaining < 0 ? 0 : _remaining;
    final double progress = display / widget.totalSeconds;

    return PopScope(
      canPop: true,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) {
          _finished = true;
          _timer?.cancel();
          _timer = null;
        }
      },
      child: Dialog(
      backgroundColor: AppColors.nightBlue,
      insetPadding: const EdgeInsets.symmetric(horizontal: 24),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(24, 28, 24, 20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(
              Icons.crisis_alert_rounded,
              color: AppColors.danger,
              size: 46,
            ),
            const SizedBox(height: 12),
            const Text(
              'CHẾ ĐỘ KHẨN CẤP SẮP KÍCH HOẠT',
              textAlign: TextAlign.center,
              style: TextStyle(
                color: Colors.white,
                fontWeight: FontWeight.w800,
                fontSize: 18,
                letterSpacing: 0.3,
              ),
            ),
            const SizedBox(height: 8),
            const Text(
              'Toạ độ của bạn sẽ được gửi tới các thành viên gia đình.\nNhấn HỦY nếu bạn ấn nhầm.',
              textAlign: TextAlign.center,
              style: TextStyle(
                color: Color(0xFFD9E4EE),
                fontSize: 14.5,
                height: 1.45,
              ),
            ),
            const SizedBox(height: 22),
            AnimatedBuilder(
              animation: _pulse,
              builder: (context, child) {
                final double scale = 0.92 + 0.08 * _pulse.value;
                return Transform.scale(scale: scale, child: child);
              },
              child: Stack(
                alignment: Alignment.center,
                children: [
                  SizedBox(
                    width: 150,
                    height: 150,
                    child: CircularProgressIndicator(
                      value: progress <= 0 ? 1 : progress,
                      strokeWidth: 10,
                      strokeCap: StrokeCap.round,
                      backgroundColor: Colors.white12,
                      valueColor: const AlwaysStoppedAnimation<Color>(
                        AppColors.danger,
                      ),
                    ),
                  ),
                  Text(
                    '$display',
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 76,
                      fontWeight: FontWeight.w900,
                      height: 1,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 22),
            SizedBox(
              width: double.infinity,
              child: OutlinedButton.icon(
                onPressed: () => _finish(widget.onCancel),
                icon: const Icon(Icons.close_rounded),
                label: const Text(
                  'HỦY',
                  style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w800,
                    letterSpacing: 1.2,
                  ),
                ),
                style: OutlinedButton.styleFrom(
                  backgroundColor: Colors.white,
                  foregroundColor: AppColors.nightBlue,
                  side: const BorderSide(
                    color: AppColors.lanternGold,
                    width: 1.6,
                  ),
                  padding: const EdgeInsets.symmetric(vertical: 15),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(16),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    ),
    );
  }
}
