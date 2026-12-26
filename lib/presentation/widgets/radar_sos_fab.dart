import 'package:flutter/material.dart';
import 'package:sos_safe_family/core/theme/app_colors.dart';

/// Nút khẩn cấp SOS trung tâm — phong cách "NGỌN ĐÈN NHÀ".
///
/// - Tròn đỏ `#E5383B` (màu đỏ chỉ dùng riêng cho SOS và nguy hiểm).
/// - To nhất trên màn hình (đường kính 72dp: lõi 64dp + viền 4dp), ghi rõ chữ "SOS".
/// - Giữ nguyên cơ chế kích hoạt (chạm mở bảng Công cụ an toàn / đếm ngược, nhấn giữ mở thẳng đếm ngược 3-2-1).
class RadarSosFab extends StatefulWidget {
  const RadarSosFab({
    super.key,
    required this.isActive,
    this.compact = false,
    this.hubMode = false,
    this.onLongPressStart,
    this.onLongPressEnd,
    this.onLongPressCancel,
    this.onTap,
  });

  final bool isActive;
  final bool compact;
  final bool hubMode;

  final GestureLongPressStartCallback? onLongPressStart;
  final GestureLongPressEndCallback? onLongPressEnd;
  final void Function()? onLongPressCancel;
  final VoidCallback? onTap;

  @override
  State<RadarSosFab> createState() => _RadarSosFabState();
}

class _RadarSosFabState extends State<RadarSosFab>
    with SingleTickerProviderStateMixin {
  bool _pressed = false;
  late final AnimationController _pulseCtrl;

  @override
  void initState() {
    super.initState();
    _pulseCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1600),
    );
    if (widget.isActive) {
      _pulseCtrl.repeat();
    }
  }

  @override
  void didUpdateWidget(covariant RadarSosFab oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.isActive && !_pulseCtrl.isAnimating) {
      _pulseCtrl.repeat();
    } else if (!widget.isActive && _pulseCtrl.isAnimating) {
      _pulseCtrl.stop();
      _pulseCtrl.reset();
    }
  }

  @override
  void dispose() {
    _pulseCtrl.dispose();
    super.dispose();
  }

  Widget _buildCompactPill(BuildContext context) {
    const double width = 82.0;
    const double height = 40.0;
    const double radius = 20.0;

    return SizedBox(
      key: radarSosFabKey,
      width: width,
      height: height,
      child: GestureDetector(
        key: sosFabButtonKey,
        behavior: HitTestBehavior.opaque,
        onTapDown: (_) => setState(() => _pressed = true),
        onTapUp: (_) => setState(() => _pressed = false),
        onTapCancel: () => setState(() => _pressed = false),
        onLongPressStart: widget.onLongPressStart,
        onLongPressEnd: widget.onLongPressEnd,
        onLongPressCancel: widget.onLongPressCancel,
        onTap: widget.onTap,
        child: AnimatedScale(
          scale: _pressed ? 0.94 : 1.0,
          duration: const Duration(milliseconds: 120),
          curve: Curves.easeOutCubic,
          child: Container(
            width: width,
            height: height,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              gradient: AppColors.sosGradient,
              borderRadius: BorderRadius.circular(radius),
              boxShadow: const [
                BoxShadow(
                  color: Color(0x55E5383B),
                  blurRadius: 12,
                  offset: Offset(0, 4),
                ),
              ],
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (widget.isActive) ...[
                  const Icon(Icons.sos, color: Colors.white, size: 20),
                ] else ...[
                  Container(
                    width: 6,
                    height: 6,
                    decoration: const BoxDecoration(
                      shape: BoxShape.circle,
                      color: Colors.white,
                    ),
                  ),
                  const SizedBox(width: 6),
                  const Text(
                    'SOS',
                    style: TextStyle(
                      color: Colors.white,
                      fontSize: 14,
                      fontWeight: FontWeight.w800,
                      letterSpacing: 1.0,
                      height: 1.0,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (widget.compact) {
      return _buildCompactPill(context);
    }

    final palette = AppPalette.of(context);
    const double coreSize = 64.0;
    const double borderWidth = 4.0;
    const double outerSize = coreSize + borderWidth * 2; // 72dp — to nhất

    return Semantics(
      button: true,
      label: widget.isActive
          ? 'Đang phát tín hiệu SOS khẩn cấp'
          : 'Nút SOS khẩn cấp. Chạm hoặc nhấn giữ để kích hoạt',
      child: SizedBox(
        key: radarSosFabKey,
        width: outerSize,
        height: outerSize,
        child: Stack(
          clipBehavior: Clip.none,
          alignment: Alignment.center,
          children: [
            if (widget.isActive)
              AnimatedBuilder(
                key: radarPulseKey,
                animation: _pulseCtrl,
                builder: (context, _) {
                  final t = _pulseCtrl.value;
                  final scale = 1.0 + t * 0.6;
                  final opacity = (1.0 - t) * 0.45;
                  return IgnorePointer(
                    child: Transform.scale(
                      scale: scale,
                      child: Container(
                        key: radarPulseRingKey,
                        width: outerSize,
                        height: outerSize,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: AppColors.danger.withValues(alpha: opacity),
                        ),
                      ),
                    ),
                  );
                },
              ),
            GestureDetector(
              key: sosFabButtonKey,
              behavior: HitTestBehavior.opaque,
              onTapDown: (_) => setState(() => _pressed = true),
              onTapUp: (_) => setState(() => _pressed = false),
              onTapCancel: () => setState(() => _pressed = false),
              onLongPressStart: widget.onLongPressStart,
              onLongPressEnd: widget.onLongPressEnd,
              onLongPressCancel: widget.onLongPressCancel,
              onTap: widget.onTap,
              child: AnimatedScale(
                scale: _pressed ? 0.93 : 1.0,
                duration: const Duration(milliseconds: 120),
                curve: Curves.easeOutCubic,
                child: Container(
                  width: outerSize,
                  height: outerSize,
                  padding: const EdgeInsets.all(borderWidth),
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: palette.surface,
                    boxShadow: AppColors.sosGlowShadow,
                  ),
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 220),
                    curve: Curves.easeOut,
                    width: coreSize,
                    height: coreSize,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      gradient: widget.isActive
                          ? const LinearGradient(
                              colors: [AppColors.danger, Color(0xFF991B1E)],
                              begin: Alignment.topLeft,
                              end: Alignment.bottomRight,
                            )
                          : AppColors.sosGradient,
                    ),
                    child: Center(
                      child: widget.isActive
                          ? const Icon(
                              Icons.sos,
                              color: Colors.white,
                              size: 32,
                            )
                          : const FittedBox(
                              fit: BoxFit.scaleDown,
                              child: Padding(
                                padding: EdgeInsets.symmetric(horizontal: 6),
                                child: Text(
                                  'SOS',
                                  textScaler: TextScaler.noScaling,
                                  style: TextStyle(
                                    color: Colors.white,
                                    fontSize: 18,
                                    fontWeight: FontWeight.w900,
                                    letterSpacing: 1.2,
                                    height: 1.0,
                                  ),
                                ),
                              ),
                            ),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Key của vùng chứa nút SOS (dùng cho test & truy cập từ bên ngoài).
const Key radarSosFabKey = Key('radar_sos_fab');

/// Key của chính nút bấm SOS (vùng nhận cảm ứng).
const Key sosFabButtonKey = Key('sos_fab_button');

/// Key vòng sóng radar khi SOS đang kích hoạt.
const Key radarPulseKey = Key('radar_pulse');

/// Key vòng pulse bên trong.
const Key radarPulseRingKey = Key('radar_pulse_ring');
