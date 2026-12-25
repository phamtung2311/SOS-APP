import 'package:flutter/material.dart';

/// Design System "NGỌN ĐÈN NHÀ" (Home Lantern) cho SOS Safe Family.
///
/// Ấm áp, thoáng đãng, tương phản rõ ràng, dễ dùng cho cả trẻ em và ông bà:
/// - Xanh đêm `#17324D`: chữ chính, thanh điều hướng, điểm tựa thị giác.
/// - Trắng sương `#F5F8FA`: nền sáng dịu mắt.
/// - Vàng đèn `#F2B544`: điểm nhấn ấm áp như ánh đèn nhà.
/// - Xanh lá `#2E9E6B`: trạng thái an toàn.
/// - Đỏ `#E5383B`: CHỈ dùng cho SOS và nguy hiểm.
class AppColors {
  const AppColors._();

  // ---- Bảng màu cốt lõi "Ngọn đèn nhà" ----

  /// Xanh đêm — chữ chính, thanh điều hướng, nút hành động chính.
  static const Color nightBlue = Color(0xFF17324D);

  /// Trắng sương — nền ứng dụng sáng dịu mắt.
  static const Color mistWhite = Color(0xFFF5F8FA);

  /// Vàng đèn — điểm nhấn ấm áp.
  static const Color lanternGold = Color(0xFFF2B544);

  /// Vàng hổ phách đậm — dùng cho chữ/icon điểm nhấn trên nền sáng (tương phản >= 4.5:1).
  static const Color lanternGoldText = Color(0xFF9E6B0C);

  /// Nền vàng đèn dịu.
  static const Color lanternGoldBg = Color(0xFFFEF6E4);

  /// Xanh lá — trạng thái an toàn.
  static const Color safeGreen = Color(0xFF2E9E6B);

  /// Alias tương thích ngược.
  static const Color emeraldGreen = safeGreen;

  /// Nền xanh lá dịu (an toàn).
  static const Color safeBg = Color(0xFFEAF7F1);

  /// Đỏ — CHỈ dùng cho SOS và nguy hiểm.
  static const Color danger = Color(0xFFE5383B);

  /// Alias cho [danger].
  static const Color sosRed = danger;

  /// Đỏ đậm cho chân gradient SOS / trạng thái nhấn giữ.
  static const Color sosDark = Color(0xFFB82427);

  /// Nền nhẹ cho cảnh báo nguy hiểm / SOS.
  static const Color dangerBg = Color(0xFFFDECEC);

  // ---- Nền & Bề mặt Sáng (Light Mode) ----

  static const Color backgroundLight = mistWhite;
  static const Color surface = Color(0xFFFFFFFF);
  static const Color surfaceSubtle = Color(0xFFEBF1F6);

  // ---- Chữ & Icon Sáng ----

  static const Color primary = nightBlue;
  static const Color textPrimary = nightBlue;

  /// Xanh đêm nhạt — độ tương phản > 5.5:1 trên nền trắng & trắng sương.
  static const Color textSecondary = Color(0xFF4D6680);
  static const Color iconInactive = Color(0xFF738BA3);
  static const Color iconNeutral = Color(0xFF2A4866);

  // ---- Viền & Đường kẻ Sáng ----

  static const Color borderLight = Color(0xFFD8E3EC);
  static const Color divider = Color(0xFFE8EFF5);

  // ---- Hero & Thương hiệu ----

  static const Color heroStart = Color(0xFF17324D);
  static const Color heroMid = Color(0xFF204468);
  static const Color heroEnd = Color(0xFF102438);

  /// Màu tương tác chính (xanh đêm hài hòa bảng màu Ngọn đèn nhà).
  static const Color accentBlue = Color(0xFF1E4870);
  static const Color accentBlueDark = nightBlue;
  static const Color accentBlueBg = Color(0xFFE7EFF6);

  /// Cảnh báo nhẹ / điểm nhấn dùng vàng đèn.
  static const Color warningAmber = lanternGold;
  static const Color warningBg = lanternGoldBg;

  // ---- Bảng màu Chế độ tối (Dark Mode — Đêm ấm Ngọn đèn nhà) ----

  static const Color darkBackground = Color(0xFF0D1C2B);
  static const Color darkSurface = Color(0xFF15293E);
  static const Color darkSurfaceSubtle = Color(0xFF1E3752);
  static const Color darkNavBar = Color(0xFF0F2133);
  static const Color darkTextPrimary = mistWhite;
  static const Color darkTextSecondary = Color(0xFFB2C5D8);
  static const Color darkIconInactive = Color(0xFF839CB5);
  static const Color darkBorder = Color(0xFF284562);
  static const Color darkDivider = Color(0xFF203952);
  static const Color darkSafeGreen = Color(0xFF39B87E);
  static const Color darkSafeBg = Color(0xFF15382A);
  static const Color darkGoldBg = Color(0xFF382C16);
  static const Color darkDangerBg = Color(0xFF3D191E);
  static const Color darkAccentBg = Color(0xFF1D3A57);

  // ---- Gradients ----

  static const LinearGradient brandGradient = LinearGradient(
    colors: [Color(0xFF1E4870), nightBlue],
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
  );

  static const LinearGradient lanternGradient = LinearGradient(
    colors: [Color(0xFFF6C45E), lanternGold],
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
  );

  static const LinearGradient heroGradient = LinearGradient(
    colors: [heroStart, heroEnd],
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
  );

  /// Gradient đỏ dành riêng cho nút SOS và cảnh báo khẩn cấp.
  static const LinearGradient sosGradient = LinearGradient(
    colors: [danger, sosDark],
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
  );

  static const LinearGradient sosGradientSoft = sosGradient;

  // ---- Thông số hình học & Đổ bóng ----

  static const double cardRadius = 22.0;
  static const double heroRadius = 24.0;
  static const double sheetRadius = 28.0;
  static const double cardBorderWidth = 1.0;

  static const List<BoxShadow> ambientShadow = [
    BoxShadow(
      color: Color(0x0F17324D),
      blurRadius: 18,
      offset: Offset(0, 6),
    ),
    BoxShadow(
      color: Color(0x0817324D),
      blurRadius: 4,
      offset: Offset(0, 1),
    ),
  ];

  static const List<BoxShadow> darkAmbientShadow = [
    BoxShadow(
      color: Color(0x40050C14),
      blurRadius: 18,
      offset: Offset(0, 6),
    ),
  ];

  static const List<BoxShadow> softShadow = ambientShadow;

  static const List<BoxShadow> dockShadow = [
    BoxShadow(
      color: Color(0x2E17324D),
      blurRadius: 24,
      offset: Offset(0, 10),
    ),
    BoxShadow(
      color: Color(0x1417324D),
      blurRadius: 6,
      offset: Offset(0, 2),
    ),
  ];

  static const List<BoxShadow> sosGlowShadow = [
    BoxShadow(
      color: Color(0x66E5383B),
      blurRadius: 20,
      offset: Offset(0, 6),
    ),
    BoxShadow(
      color: Color(0x33B82427),
      blurRadius: 6,
      offset: Offset(0, 2),
    ),
  ];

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

/// Hệ khoảng cách thống nhất — thoáng, dễ chạm cho trẻ em & ông bà.
class AppSpacing {
  const AppSpacing._();

  static const double xs = 4.0;
  static const double sm = 8.0;
  static const double md = 12.0;
  static const double lg = 16.0;
  static const double xl = 20.0;
  static const double xxl = 24.0;
  static const double xxxl = 32.0;

  /// Vùng chạm tối thiểu chuẩn dễ tiếp cận (48×48dp).
  static const double minTouchTarget = 48.0;
}

/// Hệ bo góc thống nhất.
class AppRadii {
  const AppRadii._();

  static const double sm = 12.0;
  static const double md = 16.0;
  static const double lg = 22.0;
  static const double xl = 28.0;
  static const double pill = 999.0;
}

/// Bảng màu ngữ nghĩa tự động theo chế độ Sáng / Tối.
class AppPalette {
  const AppPalette._({
    required this.isDark,
    required this.background,
    required this.surface,
    required this.surfaceSubtle,
    required this.navBar,
    required this.textPrimary,
    required this.textSecondary,
    required this.iconInactive,
    required this.border,
    required this.divider,
    required this.gold,
    required this.goldText,
    required this.goldBg,
    required this.safe,
    required this.safeBg,
    required this.danger,
    required this.dangerBg,
    required this.accent,
    required this.accentBg,
    required this.glassBg,
    required this.glassBorder,
    required this.cardShadow,
  });

  final bool isDark;
  final Color background;
  final Color surface;
  final Color surfaceSubtle;
  final Color navBar;
  final Color textPrimary;
  final Color textSecondary;
  final Color iconInactive;
  final Color border;
  final Color divider;
  final Color gold;
  final Color goldText;
  final Color goldBg;
  final Color safe;
  final Color safeBg;
  final Color danger;
  final Color dangerBg;
  final Color accent;
  final Color accentBg;
  final Color glassBg;
  final Color glassBorder;
  final List<BoxShadow> cardShadow;

  static const AppPalette light = AppPalette._(
    isDark: false,
    background: AppColors.mistWhite,
    surface: AppColors.surface,
    surfaceSubtle: AppColors.surfaceSubtle,
    navBar: AppColors.nightBlue,
    textPrimary: AppColors.nightBlue,
    textSecondary: AppColors.textSecondary,
    iconInactive: AppColors.iconInactive,
    border: AppColors.borderLight,
    divider: AppColors.divider,
    gold: AppColors.lanternGold,
    goldText: AppColors.lanternGoldText,
    goldBg: AppColors.lanternGoldBg,
    safe: AppColors.safeGreen,
    safeBg: AppColors.safeBg,
    danger: AppColors.danger,
    dangerBg: AppColors.dangerBg,
    accent: AppColors.accentBlue,
    accentBg: AppColors.accentBlueBg,
    glassBg: Color(0xF0FFFFFF),
    glassBorder: Color(0xFFD8E3EC),
    cardShadow: AppColors.ambientShadow,
  );

  static const AppPalette dark = AppPalette._(
    isDark: true,
    background: AppColors.darkBackground,
    surface: AppColors.darkSurface,
    surfaceSubtle: AppColors.darkSurfaceSubtle,
    navBar: AppColors.darkNavBar,
    textPrimary: AppColors.darkTextPrimary,
    textSecondary: AppColors.darkTextSecondary,
    iconInactive: AppColors.darkIconInactive,
    border: AppColors.darkBorder,
    divider: AppColors.darkDivider,
    gold: AppColors.lanternGold,
    goldText: AppColors.lanternGold,
    goldBg: AppColors.darkGoldBg,
    safe: AppColors.darkSafeGreen,
    safeBg: AppColors.darkSafeBg,
    danger: AppColors.danger,
    dangerBg: AppColors.darkDangerBg,
    accent: Color(0xFF7FB3E6),
    accentBg: AppColors.darkAccentBg,
    glassBg: Color(0xEC15293E),
    glassBorder: Color(0xFF2C4A68),
    cardShadow: AppColors.darkAmbientShadow,
  );

  static AppPalette of(BuildContext context) {
    return Theme.of(context).brightness == Brightness.dark ? dark : light;
  }
}
