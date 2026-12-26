import 'package:flutter/material.dart';

import 'app_colors.dart';

/// A small constellation of family members around a shared place.
class FamilyOrbit extends StatelessWidget {
  const FamilyOrbit({super.key, required this.icon});
  final IconData icon;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    return SizedBox(
      height: 100,
      width: double.infinity,
      child: CustomPaint(
        painter: _OrbitPainter(palette.accent),
        child: Center(
          child: DecoratedBox(
            decoration: BoxDecoration(
              gradient: AppColors.heroGradient,
              borderRadius: BorderRadius.circular(23),
              boxShadow: AppColors.ambientShadow,
            ),
            child: Padding(
              padding: const EdgeInsets.all(15),
              child: Icon(icon, color: Colors.white, size: 34),
            ),
          ),
        ),
      ),
    );
  }
}

class _OrbitPainter extends CustomPainter {
  const _OrbitPainter(this.tint);
  final Color tint;

  @override
  void paint(Canvas canvas, Size size) {
    final center = size.center(Offset.zero);
    final radius = (size.width / 2 - 10).clamp(0.0, 114.0);
    final line = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.5
      ..color = tint.withValues(alpha: 0.24);
    canvas.translate(center.dx, center.dy);
    for (final tilt in [-0.22, 0.22]) {
      canvas.save();
      canvas.rotate(tilt);
      canvas.drawOval(
        Rect.fromCenter(center: Offset.zero, width: radius * 2, height: 64),
        line,
      );
      canvas.drawCircle(
        Offset(radius, 0),
        6,
        Paint()..color = tilt < 0 ? AppColors.lanternGold : tint,
      );
      canvas.drawCircle(
        Offset(-radius, 0),
        5,
        Paint()..color = tilt < 0 ? tint : AppColors.darkSafeGreen,
      );
      canvas.restore();
    }
  }

  @override
  bool shouldRepaint(_OrbitPainter oldDelegate) => tint != oldDelegate.tint;
}

/// Decorative contour lines behind account and group information.
class PulseContours extends CustomPainter {
  const PulseContours();

  @override
  void paint(Canvas canvas, Size size) {
    final stroke = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.2
      ..color = const Color(0x21FFFFFF);
    canvas.save();
    canvas.clipRect(Offset.zero & size);
    canvas.translate(size.width, 0);
    canvas.rotate(-0.65);
    for (var i = 1; i <= 9; i++) {
      canvas.drawOval(
        Rect.fromCenter(
          center: Offset.zero,
          width: 110 + i * 24.0,
          height: 66 + i * 34.0,
        ),
        stroke,
      );
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(PulseContours oldDelegate) => false;
}
