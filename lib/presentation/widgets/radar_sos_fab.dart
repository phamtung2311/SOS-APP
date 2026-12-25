import 'package:flutter/material.dart';
import 'package:sos_safe_family/core/theme/app_colors.dart';

/// Nút khẩn cấp SOS trung tâm — "AURA SAFETY V2".
///
/// - Đường kính tổng 64dp (lõi 56dp gradient đỏ san hô `#EF4444 -> #B91C1C` + viền trắng 4dp tạo notch tự nhiên).
/// - Hiệu ứng tỏa sáng đỏ bán trong suốt mềm mại.
/// - Khi `isActive == true`, hiển thị vòng sóng radar nhịp thở mượt mà.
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
    const double width = 76.0;
    const double height = 36.0;
    const double radius = 18.0;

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
                  color: Color(0x44EF4444),
                  blurRadius: 10,
                  offset: Offset(0, 3),
                ),
              ],
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (widget.isActive) ...[
                  const Icon(
                    Icons.sos,
                    color: Colors.white,
                    size: 18,
                  ),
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
                      fontSize: 13,
                      fontWeight: FontWeight.w800,
                      letterSpacing: 0.9,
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

    final double coreSize = widget.hubMode && !widget.isActive ? 46.0 : 56.0;
    final double borderWidth = widget.hubMode && !widget.isActive ? 3.0 : 4.0;
    final double outerSize = coreSize + borderWidth * 2;

    return SizedBox(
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
                final scale = 1.0 + t * 0.65;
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
                padding: EdgeInsets.all(borderWidth),
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: Colors.white,
                  boxShadow: widget.hubMode && !widget.isActive
                      ? const [
                          BoxShadow(
                            color: Color(0x282563EB),
                            blurRadius: 14,
                            offset: Offset(0, 4),
                          ),
                        ]
                      : AppColors.sosGlowShadow,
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
                            colors: [Color(0xFFDC2626), Color(0xFF991B1B)],
                            begin: Alignment.topLeft,
                            end: Alignment.bottomRight,
                          )
                        : (widget.hubMode
                              ? const LinearGradient(
                                  colors: [
                                    Color(0xFF2563EB),
                                    Color(0xFF1D4ED8),
                                  ],
                                  begin: Alignment.topLeft,
                                  end: Alignment.bottomRight,
                                )
                              : AppColors.sosGradient),
                  ),
                  child: Center(
                    child: widget.isActive
                        ? const Icon(
                            Icons.sos,
                            color: Colors.white,
                            size: 28,
                          )
                        : (widget.hubMode
                              ? const Icon(
                                  Icons.shield_rounded,
                                  color: Colors.white,
                                  size: 26,
                                )
                              : const Text(
                                  'SOS',
                                  style: TextStyle(
                                    color: Colors.white,
                                    fontSize: 16,
                                    fontWeight: FontWeight.w800,
                                    letterSpacing: 1.0,
                                    height: 1.0,
                                  ),
                                )),
                  ),
                ),
              ),
            ),
          ),
        ],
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
