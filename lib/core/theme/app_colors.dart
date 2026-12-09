import 'package:flutter/material.dart';

/// Design System — Bảng màu & phong cách dùng chung cho toàn bộ ứng dụng.
///
/// Mục tiêu: giao diện hiện đại, tương phản cao, dễ đọc dưới ánh sáng mạnh
/// (tình huống khẩn cấp ngoài trời) và nhất quán giữa các màn hình.
class AppColors {
  const AppColors._();

  // ---- Màu khẩn cấp SOS ----

  /// Đỏ SOS chủ đạo — dùng cho nút khẩn cấp, banner khẩn cấp, cảnh báo.
  static const Color sosRed = Color(0xFFFF3B30);

  /// Đỏ SOS đậm — dùng cho gradient đáy, trạng thái "đang kích hoạt".
  static const Color sosDark = Color(0xFFD32F2F);

  /// Gradient đỏ sang trọng cho nút SOS (đa tầng: sáng → đậm).
  static const LinearGradient sosGradient = LinearGradient(
    colors: [Color(0xFFFF5252), Color(0xFFD32F2F)],
    begin: Alignment.topCenter,
    end: Alignment.bottomCenter,
  );

  /// Gradient nhẹ hơn cho các vùng cảnh báo / nền SOS.
  static const LinearGradient sosGradientSoft = LinearGradient(
    colors: [Color(0xFFFF5252), Color(0xFFD32F2F)],
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
  );

  // ---- Màu bảo vệ / an toàn ----

  /// Xanh lá — tín hiệu "an toàn", GPS hợp lệ, kết nối thành công.
  static const Color emeraldGreen = Color(0xFF10B981);

  /// Xanh dương — màu nhấn thương hiệu cho hành động chính (Bản đồ, Chat).
  static const Color accentBlue = Color(0xFF2563EB);

  // ---- Màu giao diện ----

  /// Nền ứng dụng.
  static const Color backgroundLight = Color(0xFFF8FAFC);

  /// Viền thẻ / đường kẻ mảnh.
  static const Color borderLight = Color(0xFFE2E8F0);

  /// Màu chữ chính.
  static const Color textPrimary = Color(0xFF0F172A);

  /// Màu chữ phụ (chú thích, nhãn nhỏ).
  static const Color textSecondary = Color(0xFF475569);

  // ---- Hiệu ứng ----

  /// Đổ bóng mượt mà dùng chung cho thẻ & dock nổi.
  static const List<BoxShadow> softShadow = [
    BoxShadow(
      color: Color(0x140F172A),
      blurRadius: 20,
      offset: Offset(0, 8),
    ),
  ];

  /// Đổ bóng đậm hơn cho dock nổi (thả bóng sâu, mềm mại).
  static const List<BoxShadow> dockShadow = [
    BoxShadow(
      color: Color(0x1A0F172A),
      blurRadius: 28,
      offset: Offset(0, 12),
    ),
  ];

  /// Đổ bóng phát sáng màu đỏ cho nút SOS.
  static const List<BoxShadow> sosGlowShadow = [
    BoxShadow(
      color: Color(0x66FF3B30),
      blurRadius: 22,
      offset: Offset(0, 8),
    ),
  ];
}
