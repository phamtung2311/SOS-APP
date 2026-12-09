import 'package:flutter/material.dart';
import 'package:sos_safe_family/core/theme/app_colors.dart';

/// Nút khẩn cấp SOS dạng "Radar" — vòng tròn 64dp với gradient đỏ sang trọng
/// và 2 vòng hào quang lan tỏa nhấp nhô (mô phỏng radar quét).
///
/// Widget này chỉ lo phần *hiển thị*. Toàn bộ logic tương tác khẩn cấp
/// (giữ 2 giây → đếm ngược → kích hoạt SOS) do parent điều khiển qua
/// các callback [onLongPressStart] / [onLongPressEnd] / [onLongPressCancel].
class RadarSosFab extends StatefulWidget {
  const RadarSosFab({
    super.key,
    required this.isActive,
    this.compact = false,
    this.onLongPressStart,
    this.onLongPressEnd,
    this.onLongPressCancel,
    this.onTap,
  });

  /// `true` khi đang có sự kiện SOS kích hoạt → hiển thị trạng thái khoá.
  final bool isActive;

  /// `true` để hiển thị dạng pill gọn gàng đặt trên thanh tiêu đề (AppBar).
  final bool compact;

  final GestureLongPressStartCallback? onLongPressStart;
  final GestureLongPressEndCallback? onLongPressEnd;

  /// [GestureLongPressCancelCallback] không được export từ `material.dart`,
  /// nên khai báo trực tiếp kiểu hàm tương đương.
  final void Function()? onLongPressCancel;
  final VoidCallback? onTap;

  @override
  State<RadarSosFab> createState() => _RadarSosFabState();
}

class _RadarSosFabState extends State<RadarSosFab>
    with SingleTickerProviderStateMixin {
  late final AnimationController _radarController;
  bool _pressed = false;

  @override
  void initState() {
    super.initState();
    _radarController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 2400),
    )..repeat();
  }

  @override
  void dispose() {
    _radarController.dispose();
    super.dispose();
  }

  Widget _buildCompactPill(BuildContext context) {
    const double width = 72.0;
    const double height = 36.0;
    const double radius = 18.0;

    return SizedBox(
      key: radarSosFabKey,
      width: width,
      height: height,
      child: Stack(
        alignment: Alignment.center,
        clipBehavior: Clip.none,
        children: [
          if (!widget.isActive)
            _CompactPillPulse(
              key: radarPulseKey,
              controller: _radarController,
              height: height,
              radius: radius,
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
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 220),
                curve: Curves.easeOut,
                width: width,
                height: height,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(radius),
                  gradient: widget.isActive
                      ? const LinearGradient(
                          colors: [Color(0xFF8E1B1B), Color(0xFF681010)],
                          begin: Alignment.topLeft,
                          end: Alignment.bottomRight,
                        )
                      : const LinearGradient(
                          colors: [
                            Color(0xFFFF4D58),
                            Color(0xFFE11D2E),
                            Color(0xFFC00E20),
                          ],
                          begin: Alignment.topLeft,
                          end: Alignment.bottomRight,
                        ),
                  border: Border.all(
                    color: Colors.white.withValues(alpha: 0.35),
                    width: 1.2,
                  ),
                  boxShadow: [
                    BoxShadow(
                      color: (widget.isActive
                              ? const Color(0xFF8E1B1B)
                              : const Color(0xFFE11D2E))
                          .withValues(alpha: 0.32),
                      blurRadius: 10,
                      offset: const Offset(0, 3),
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
                        width: 7,
                        height: 7,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: Colors.white,
                          boxShadow: [
                            BoxShadow(
                              color: Colors.white.withValues(alpha: 0.7),
                              blurRadius: 4,
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 6),
                      const Text(
                        'SOS',
                        style: TextStyle(
                          color: Colors.white,
                          fontSize: 13.5,
                          fontWeight: FontWeight.w800,
                          letterSpacing: 1.1,
                          height: 1.0,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (widget.compact) {
      return _buildCompactPill(context);
    }

    final size = 64.0;

    // SizedBox đúng 64x64 để khớp với notch của thanh đài (dock);
    // các vòng radar tràn ra ngoài bằng Clip.none mà không làm phình layout.
    return SizedBox(
      key: radarSosFabKey,
      width: size,
      height: size,
      child: Stack(
        alignment: Alignment.center,
        clipBehavior: Clip.none,
        children: [
          // Hai vòng hào quang lan tỏa nhấp nhô (hiệu ứng radar).
          if (!widget.isActive) ...[
            _RadarPulse(
              key: radarPulseKey,
              controller: _radarController,
              size: size,
              begin: 0.0,
              end: 0.55,
              maxRadius: size * 0.78,
            ),
            // Vòng thứ hai KHÔNG gán cùng key (tránh vi phạm "duplicate key"
            // vì cả hai là con trực tiếp của cùng một Stack).
            _RadarPulse(
              controller: _radarController,
              size: size,
              begin: 0.45,
              end: 1.0,
              maxRadius: size * 0.78,
            ),
          ],
          // Nút chính.
          GestureDetector(
            key: sosFabButtonKey,
            behavior: HitTestBehavior.opaque,
            onLongPressStart: widget.onLongPressStart,
            onLongPressEnd: widget.onLongPressEnd,
            onLongPressCancel: widget.onLongPressCancel,
            onTap: widget.onTap,
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 220),
              curve: Curves.easeOut,
              width: size,
              height: size,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                gradient: widget.isActive
                    ? const LinearGradient(
                        colors: [Color(0xFF8E1B1B), Color(0xFF6E1010)],
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                      )
                    : AppColors.sosGradient,
                boxShadow: widget.isActive
                    ? const [
                        BoxShadow(
                          color: Color(0x558E1B1B),
                          blurRadius: 16,
                          offset: Offset(0, 6),
                        ),
                      ]
                    : AppColors.sosGlowShadow,
                border: Border.all(
                  color: Colors.white.withValues(alpha: 0.35),
                  width: 1.5,
                ),
              ),
              child: Center(
                child: widget.isActive
                    ? const Icon(
                        Icons.sos,
                        color: Colors.white,
                        size: 30,
                      )
                    : const Text(
                        'SOS',
                        style: TextStyle(
                          color: Colors.white,
                          fontSize: 19,
                          fontWeight: FontWeight.w900,
                          letterSpacing: 1.2,
                          height: 1.0,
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

/// Key của các vòng hào quang radar (dùng để kiểm thử hiệu ứng lan tỏa).
const Key radarPulseKey = Key('radar_pulse');

/// Key của riêng vòng tròn hào quang (dùng để đo kích thước thay đổi).
const Key radarPulseRingKey = Key('radar_pulse_ring');

/// Một vòng hào quang lan tỏa & mờ dần theo tiến trình [controller].
class _RadarPulse extends StatelessWidget {
  const _RadarPulse({
    super.key,
    required this.controller,
    required this.size,
    required this.begin,
    required this.end,
    required this.maxRadius,
  });

  final AnimationController controller;
  final double size;
  final double begin;
  final double end;
  final double maxRadius;

  @override
  Widget build(BuildContext context) {
    final animation = CurvedAnimation(
      parent: controller,
      curve: Interval(begin, end, curve: Curves.easeOutCubic),
    );

    // Vòng hào quang phải tràn ra ngoài khung 64dp:
    //  - `Positioned.fill` để nó không chiếm chỗ trong layout của Stack;
    //  - `OverflowBox` cho phép vẽ vượt ra ngoài mà KHÔNG báo lỗi overflow
    //    (khác với `UnconstrainedBox`).
    return Positioned.fill(
      child: IgnorePointer(
        child: AnimatedBuilder(
          animation: animation,
          builder: (context, _) {
            final t = animation.value;
            final radius = size / 2 + (maxRadius - size / 2) * t;
            final opacity = (1.0 - t) * 0.55;
            final diameter = radius * 2;

            return OverflowBox(
              maxWidth: diameter,
              maxHeight: diameter,
              alignment: Alignment.center,
              child: SizedBox(
                key: radarPulseRingKey,
                width: diameter,
                height: diameter,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    border: Border.all(
                      color: AppColors.sosRed.withValues(alpha: opacity),
                      width: 2,
                    ),
                    color: AppColors.sosRed.withValues(alpha: opacity * 0.14),
                  ),
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}

/// Vòng hào quang gọn dạng pill cho nút SOS đặt trên thanh tiêu đề.
class _CompactPillPulse extends StatelessWidget {
  const _CompactPillPulse({
    super.key,
    required this.controller,
    required this.height,
    required this.radius,
  });

  final AnimationController controller;
  final double height;
  final double radius;

  @override
  Widget build(BuildContext context) {
    final animation = CurvedAnimation(
      parent: controller,
      curve: const Interval(0.0, 0.72, curve: Curves.easeOutCubic),
    );

    return Positioned.fill(
      child: IgnorePointer(
        child: AnimatedBuilder(
          animation: animation,
          builder: (context, _) {
            final t = animation.value;
            final spread = 5.5 * t;
            final opacity = (1.0 - t) * 0.42;

            return OverflowBox(
              maxWidth: 110,
              maxHeight: height + 16,
              alignment: Alignment.center,
              child: Transform.scale(
                scaleX: 1.0 + (spread * 2) / 72.0,
                scaleY: 1.0 + (spread * 2) / height,
                child: SizedBox(
                  key: radarPulseRingKey,
                  width: 72,
                  height: height,
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(radius + spread),
                      border: Border.all(
                        color: AppColors.sosRed.withValues(alpha: opacity),
                        width: 1.5,
                      ),
                    ),
                  ),
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}
