import 'package:flutter/material.dart';

/// Design System V2 — "AURA SAFETY V2".
///
/// Lấy cảm hứng từ Apple Find My, Life360 & Apple Wallet:
/// - Nền canvas xám-lam lạnh `#F2F4F8` giúp thẻ trắng `#FFFFFF` nổi khối bằng đổ bóng mềm 2 tầng.
/// - Màu thương hiệu Deep Indigo-Blue `#2563EB -> #1D4ED8` kết hợp bề mặt Hero Midnight Slate `#0B132B -> #1C2541`.
/// - Màu đỏ san hô `#EF4444 -> #B91C1C` dành riêng cho SOS / Khẩn cấp / Thẻ y tế.
class AppColors {
  const AppColors._();

  // ---- Nền & Bề mặt (Background & Surface) ----

  /// Nền ứng dụng kiểu iOS 18 — xám-lam lạnh nhẹ giúp thẻ trắng bật khối.
  static const Color backgroundLight = Color(0xFFF2F4F8);

  /// Bề mặt thẻ / sheet / dock / dialog — trắng thuần.
  static const Color surface = Color(0xFFFFFFFF);

  /// Nền phụ cho input, icon box, segmented track.
  static const Color surfaceSubtle = Color(0xFFF1F5F9);

  // ---- Màu chủ đạo & Chữ (Primary & Typography) ----

  /// Slate 900 — tiêu đề sắc nét, độ tương phản cao.
  static const Color primary = Color(0xFF0F172A);

  /// Midnight Slate Hero — đầu/cuối gradient cho thẻ tổng quan bảo mật & profile.
  static const Color heroStart = Color(0xFF0B132B);
  static const Color heroEnd = Color(0xFF1C2541);
  static const Color heroMid = Color(0xFF1E3A5F);

  /// Màu chữ chính.
  static const Color textPrimary = primary;

  /// Màu chữ phụ.
  static const Color textSecondary = Color(0xFF64748B);

  /// Màu icon / nhãn chưa chọn (dock inactive).
  static const Color iconInactive = Color(0xFF94A3B8);

  /// Màu icon đơn sắc trung tính.
  static const Color iconNeutral = Color(0xFF334155);

  // ---- Viền & Đường kẻ (Borders & Dividers) ----

  /// Viền mảnh tinh tế (dùng cho dock nổi, input focus, chip đặc biệt).
  static const Color borderLight = Color(0xFFE2E8F0);

  /// Đường phân cách siêu mảnh trong thẻ nhóm.
  static const Color divider = Color(0xFFF1F5F9);

  // ---- Màu thương hiệu & Trạng thái (Brand Accent & Semantic) ----

  /// Deep Indigo-Blue — màu nhấn thương hiệu chính.
  static const Color accentBlue = Color(0xFF2563EB);
  static const Color accentBlueDark = Color(0xFF1D4ED8);

  /// Nền mềm cho tab active / badge info.
  static const Color accentBlueBg = Color(0xFFEFF6FF);

  /// Safe / Online — xanh ngọc lục bảo tươi sáng.
  static const Color safeGreen = Color(0xFF10B981);

  /// Alias tương thích ngược.
  static const Color emeraldGreen = safeGreen;

  /// Nền mềm Safe / Online.
  static const Color safeBg = Color(0xFFECFDF5);

  /// Warning / Cảnh báo.
  static const Color warningAmber = Color(0xFFF59E0B);
  static const Color warningBg = Color(0xFFFFFBEB);

  // ---- Màu khẩn cấp (Danger / SOS) ----

  /// Danger / SOS đỏ san hô sâu.
  static const Color danger = Color(0xFFEF4444);

  /// Alias cho [danger].
  static const Color sosRed = danger;

  /// Nền nhẹ cho hành động nguy hiểm / banner cảnh báo.
  static const Color dangerBg = Color(0xFFFEF2F2);

  /// Đỏ đậm cho chân gradient SOS / trạng thái nhấn giữ.
  static const Color sosDark = Color(0xFFB91C1C);

  // ---- Gradients ----

  /// Gradient thương hiệu chính cho nút CTA / bong bóng chat gửi đi.
  static const LinearGradient brandGradient = LinearGradient(
    colors: [Color(0xFF2563EB), Color(0xFF1D4ED8)],
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
  );

  /// Gradient Midnight Slate cho Hero Profile / Hero Location Sharing Card.
  static const LinearGradient heroGradient = LinearGradient(
    colors: [heroStart, heroEnd],
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
  );

  /// Gradient đỏ san hô sâu cho nút SOS & đầu Thẻ Y tế khẩn cấp.
  static const LinearGradient sosGradient = LinearGradient(
    colors: [Color(0xFFEF4444), Color(0xFFB91C1C)],
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
  );

  /// Alias tương thích cho các vùng cảnh báo SOS.
  static const LinearGradient sosGradientSoft = sosGradient;

  // ---- Thông số hình học & Đổ bóng môi trường 2 tầng ----

  /// Bo góc chuẩn cho Surface / Card V2 (22dp).
  static const double cardRadius = 22.0;

  /// Bo góc lớn cho Hero Card / Sheet V2 (24dp–28dp).
  static const double heroRadius = 24.0;
  static const double sheetRadius = 28.0;

  /// Độ dày viền tối thiểu (chỉ dùng cho thành phần nổi kính mờ).
  static const double cardBorderWidth = 1.0;

  /// Đổ bóng môi trường mềm 2 tầng chuẩn Aura Safety V2.
  static const List<BoxShadow> ambientShadow = [
    BoxShadow(
      color: Color(0x0A0F172A),
      blurRadius: 20,
      offset: Offset(0, 8),
    ),
    BoxShadow(
      color: Color(0x060F172A),
      blurRadius: 4,
      offset: Offset(0, 1),
    ),
  ];

  /// Alias mềm cho thẻ nhỏ & nút nổi.
  static const List<BoxShadow> softShadow = ambientShadow;

  /// Đổ bóng sâu cho Floating Pill Dock & Bottom Sheet.
  static const List<BoxShadow> dockShadow = [
    BoxShadow(
      color: Color(0x160F172A),
      blurRadius: 28,
      offset: Offset(0, 10),
    ),
    BoxShadow(
      color: Color(0x080F172A),
      blurRadius: 6,
      offset: Offset(0, 2),
    ),
  ];

  /// Hiệu ứng tỏa sáng đỏ san hô bán trong suốt cho nút SOS.
  static const List<BoxShadow> sosGlowShadow = [
    BoxShadow(
      color: Color(0x59EF4444),
      blurRadius: 18,
      offset: Offset(0, 6),
    ),
    BoxShadow(
      color: Color(0x28B91C1C),
      blurRadius: 6,
      offset: Offset(0, 2),
    ),
  ];

  /// Decoration chuẩn cho Card V2: trắng thuần `#FFFFFF`, bo góc 22dp, đổ bóng mềm 2 tầng.
  static BoxDecoration cardDecoration({
    Color color = surface,
    Color? borderColor,
    double radius = cardRadius,
    List<BoxShadow>? shadows = ambientShadow,
  }) =>
      BoxDecoration(
        color: color,
        borderRadius: BorderRadius.circular(radius),
        border: borderColor != null
            ? Border.all(color: borderColor, width: cardBorderWidth)
            : null,
        boxShadow: shadows,
      );
}
