import 'package:flutter/material.dart';
import 'package:sos_safe_family/core/theme/app_colors.dart';

/// Bộ thành phần giao diện & token tái sử dụng theo phong cách "NGỌN ĐÈN NHÀ".
/// Hỗ trợ đầy đủ Chế độ Sáng / Tối và cỡ chữ hệ thống lớn (tối thiểu 14sp).
class AppUiKit {
  const AppUiKit._();

  /// Màu track bật duy nhất cho công tắc (`Switch`) — xanh lá an toàn `#2E9E6B`.
  static const Color switchActiveColor = AppColors.safeGreen;

  static SwitchThemeData get switchTheme => SwitchThemeData(
        thumbColor: const WidgetStatePropertyAll<Color>(Colors.white),
        trackColor: WidgetStateProperty.resolveWith<Color>((states) {
          if (states.contains(WidgetState.selected)) {
            return switchActiveColor;
          }
          return const Color(0xFFCFDCE8);
        }),
        trackOutlineColor:
            const WidgetStatePropertyAll<Color>(Colors.transparent),
      );

  static SwitchThemeData get darkSwitchTheme => SwitchThemeData(
        thumbColor: const WidgetStatePropertyAll<Color>(Colors.white),
        trackColor: WidgetStateProperty.resolveWith<Color>((states) {
          if (states.contains(WidgetState.selected)) {
            return AppColors.darkSafeGreen;
          }
          return const Color(0xFF2D4866);
        }),
        trackOutlineColor:
            const WidgetStatePropertyAll<Color>(Colors.transparent),
      );

  static Widget adaptiveSwitch({
    Key? key,
    required bool value,
    required ValueChanged<bool>? onChanged,
    Color? activeTrackColor,
    MaterialTapTargetSize? materialTapTargetSize,
  }) {
    return Builder(
      builder: (context) {
        final palette = AppPalette.of(context);
        return Switch.adaptive(
          key: key,
          value: value,
          onChanged: onChanged,
          materialTapTargetSize: materialTapTargetSize,
          activeThumbColor: Colors.white,
          activeTrackColor: activeTrackColor ?? palette.safe,
          inactiveThumbColor: Colors.white,
          inactiveTrackColor: palette.isDark
              ? const Color(0xFF2D4866)
              : const Color(0xFFCFDCE8),
          trackOutlineColor:
              const WidgetStatePropertyAll<Color>(Colors.transparent),
        );
      },
    );
  }

  static BoxDecoration cleanAppBarDecoration({
    Color color = AppColors.mistWhite,
    Color? borderColor,
    double borderWidth = 0.0,
  }) {
    return BoxDecoration(
      color: color,
      border: (borderColor != null && borderWidth > 0)
          ? Border(
              bottom: BorderSide(color: borderColor, width: borderWidth),
            )
          : null,
    );
  }

  /// Khung header an toàn vùng tai thỏ (`SafeArea(bottom: false)`).
  /// Nếu không truyền `backgroundColor`, tự động dùng nền Sáng/Tối theo `AppPalette`.
  static Widget cleanHeaderBar({
    Key? key,
    required Widget child,
    Color? backgroundColor,
    Color? borderColor,
    EdgeInsetsGeometry? padding,
    bool safeTop = true,
  }) {
    return Builder(
      builder: (context) {
        final palette = AppPalette.of(context);
        final resolvedBg =
            (backgroundColor == null ||
                backgroundColor == AppColors.backgroundLight)
            ? palette.background
            : backgroundColor;
        return Container(
          key: key,
          decoration: cleanAppBarDecoration(
            color: resolvedBg,
            borderColor: borderColor,
          ),
          child: SafeArea(
            top: safeTop,
            bottom: false,
            child: padding != null
                ? Padding(padding: padding, child: child)
                : child,
          ),
        );
      },
    );
  }

  /// Nút tròn nổi thoáng dễ bấm (mặc định 48×48dp chuẩn tiếp cận).
  static Widget floatingCircleButton({
    Key? key,
    required IconData icon,
    required VoidCallback? onTap,
    String? tooltip,
    double size = 48,
    double iconSize = 22,
    Color? backgroundColor,
    Color? iconColor,
    bool showDot = false,
    Color dotColor = AppColors.lanternGold,
  }) {
    return Builder(
      builder: (context) {
        final palette = AppPalette.of(context);
        final resolvedBg = backgroundColor ?? palette.surface;
        final resolvedIcon = iconColor ?? palette.textPrimary;

        final btn = Material(
          color: resolvedBg,
          shape: const CircleBorder(),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            key: key,
            onTap: onTap,
            customBorder: const CircleBorder(),
            child: SizedBox(
              width: size,
              height: size,
              child: Stack(
                alignment: Alignment.center,
                children: [
                  Icon(icon, size: iconSize, color: resolvedIcon),
                  if (showDot)
                    Positioned(
                      top: size * 0.2,
                      right: size * 0.2,
                      child: Container(
                        width: 9,
                        height: 9,
                        decoration: BoxDecoration(
                          color: dotColor,
                          shape: BoxShape.circle,
                          border: Border.all(color: resolvedBg, width: 1.6),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
        );

        final decorated = Container(
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            border: Border.all(color: palette.border, width: 1),
            boxShadow: palette.cardShadow,
          ),
          child: btn,
        );

        if (tooltip != null && tooltip.isNotEmpty) {
          return Tooltip(message: tooltip, child: decorated);
        }
        return decorated;
      },
    );
  }
}

/// Tiêu đề phân nhóm chuẩn "Ngọn đèn nhà" — chữ >= 14sp, rõ ràng cho mọi lứa tuổi.
class SectionHeader extends StatelessWidget {
  const SectionHeader(
    this.title, {
    super.key,
    this.trailing,
    this.padding = const EdgeInsets.fromLTRB(4, 0, 4, 10),
  });

  final String title;
  final Widget? trailing;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final titleWidget = Text(
      title,
      style: TextStyle(
        fontSize: 16,
        fontWeight: FontWeight.w800,
        letterSpacing: -0.2,
        color: palette.textPrimary,
      ),
    );

    return Padding(
      padding: padding,
      child: trailing == null
          ? titleWidget
          : Row(
              children: [
                Expanded(child: titleWidget),
                trailing!,
              ],
            ),
    );
  }
}

/// Thẻ nhóm bề mặt tự thích ứng Sáng / Tối, bo góc 22dp, đổ bóng mềm.
class GroupedSurfaceCard extends StatelessWidget {
  const GroupedSurfaceCard({
    super.key,
    required this.children,
    this.padding,
    this.margin,
    this.showDividers = true,
    this.dividerIndent = 64.0,
    this.borderRadius = AppColors.cardRadius,
    this.backgroundColor,
    this.borderColor,
    this.shadows,
  });

  final List<Widget> children;
  final EdgeInsetsGeometry? padding;
  final EdgeInsetsGeometry? margin;
  final bool showDividers;
  final double dividerIndent;
  final double borderRadius;
  final Color? backgroundColor;
  final Color? borderColor;
  final List<BoxShadow>? shadows;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final resolvedBg =
        (backgroundColor == null || backgroundColor == AppColors.surface)
        ? palette.surface
        : backgroundColor!;
    final resolvedBorder = borderColor ??
        (palette.isDark ? palette.border : null);
    final resolvedShadows = shadows ?? palette.cardShadow;

    final List<Widget> items;
    if (!showDividers || children.length <= 1) {
      items = children;
    } else {
      items = <Widget>[];
      for (int i = 0; i < children.length; i++) {
        items.add(children[i]);
        if (i < children.length - 1) {
          items.add(
            Divider(
              height: 1,
              thickness: 1,
              indent: dividerIndent,
              color: palette.divider,
            ),
          );
        }
      }
    }

    final content = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: items,
    );

    return Container(
      margin: margin,
      decoration: BoxDecoration(
        color: resolvedBg,
        borderRadius: BorderRadius.circular(borderRadius),
        border: resolvedBorder != null
            ? Border.all(
                color: resolvedBorder,
                width: AppColors.cardBorderWidth,
              )
            : null,
        boxShadow: resolvedShadows,
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(borderRadius),
        child: Material(
          color: Colors.transparent,
          child: padding != null
              ? Padding(padding: padding!, child: content)
              : content,
        ),
      ),
    );
  }
}

/// Nhãn trạng thái bo tròn gọn gàng kèm icon (không chỉ phân biệt bằng màu).
class StatusPill extends StatelessWidget {
  const StatusPill({
    super.key,
    required this.label,
    this.icon,
    this.foregroundColor = AppColors.safeGreen,
    this.backgroundColor = AppColors.safeBg,
    this.borderColor,
    this.padding = const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
    this.iconSize = 15,
    this.fontSize = 14,
    this.fontWeight = FontWeight.w700,
  });

  final String label;
  final IconData? icon;
  final Color foregroundColor;
  final Color backgroundColor;
  final Color? borderColor;
  final EdgeInsetsGeometry padding;
  final double iconSize;
  final double fontSize;
  final FontWeight fontWeight;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    Color fg = foregroundColor;
    Color bg = backgroundColor;
    if (palette.isDark) {
      if (bg == AppColors.safeBg) {
        bg = palette.safeBg;
        if (fg == AppColors.safeGreen) fg = palette.safe;
      } else if (bg == AppColors.dangerBg) {
        bg = palette.dangerBg;
      } else if (bg == AppColors.warningBg || bg == AppColors.lanternGoldBg) {
        bg = palette.goldBg;
        fg = palette.gold;
      } else if (bg == AppColors.accentBlueBg) {
        bg = palette.accentBg;
        fg = palette.accent;
      } else if (bg == AppColors.surfaceSubtle) {
        bg = palette.surfaceSubtle;
        fg = palette.textSecondary;
      }
    }

    return Container(
      padding: padding,
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(999),
        border: borderColor != null
            ? Border.all(color: borderColor!, width: 1)
            : null,
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[
            Icon(icon, size: iconSize, color: fg),
            const SizedBox(width: 5),
          ],
          Flexible(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: fontSize,
                fontWeight: fontWeight,
                color: fg,
                height: 1.2,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Hộp icon squircle `42×42` bo góc `13dp` ấm áp, thích ứng Sáng / Tối.
class AppIconSquircle extends StatelessWidget {
  const AppIconSquircle({
    super.key,
    required this.icon,
    this.iconColor = AppColors.nightBlue,
    this.gradientStart = AppColors.accentBlueBg,
    this.gradientEnd = const Color(0xFFD6E5F2),
    this.size = 42,
    this.iconSize = 21,
    this.borderRadius = 13,
  });

  final IconData icon;
  final Color iconColor;
  final Color gradientStart;
  final Color gradientEnd;
  final double size;
  final double iconSize;
  final double borderRadius;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final start = palette.isDark
        ? iconColor.withValues(alpha: 0.22)
        : gradientStart;
    final end = palette.isDark
        ? iconColor.withValues(alpha: 0.14)
        : gradientEnd;
    final resolvedIcon = palette.isDark && iconColor == AppColors.nightBlue
        ? palette.gold
        : iconColor;

    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        gradient: LinearGradient(
          colors: [start, end],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        borderRadius: BorderRadius.circular(borderRadius),
      ),
      alignment: Alignment.center,
      child: Icon(icon, size: iconSize, color: resolvedIcon),
    );
  }
}

/// Hộp icon chuẩn thích ứng Sáng / Tối.
class AppIconBox extends StatelessWidget {
  const AppIconBox({
    super.key,
    required this.icon,
    this.iconColor = AppColors.nightBlue,
    this.backgroundColor = AppColors.surfaceSubtle,
    this.size = 42,
    this.iconSize = 21,
    this.borderRadius = 13,
  });

  final IconData icon;
  final Color iconColor;
  final Color backgroundColor;
  final double size;
  final double iconSize;
  final double borderRadius;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    Color resolvedIcon = iconColor;
    Color resolvedBg = backgroundColor;

    if (palette.isDark) {
      if (resolvedIcon == AppColors.nightBlue ||
          resolvedIcon == AppColors.accentBlue ||
          resolvedIcon == AppColors.accentBlueDark) {
        resolvedIcon = palette.gold;
        resolvedBg = palette.goldBg;
      } else if (resolvedBg == AppColors.safeBg) {
        resolvedIcon = palette.safe;
        resolvedBg = palette.safeBg;
      } else if (resolvedBg == AppColors.dangerBg) {
        resolvedBg = palette.dangerBg;
      } else if (resolvedBg == AppColors.warningBg ||
          resolvedBg == AppColors.lanternGoldBg) {
        resolvedIcon = palette.gold;
        resolvedBg = palette.goldBg;
      } else {
        resolvedBg = resolvedIcon.withValues(alpha: 0.20);
      }
    }

    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: resolvedBg,
        borderRadius: BorderRadius.circular(borderRadius),
      ),
      alignment: Alignment.center,
      child: Icon(icon, size: iconSize, color: resolvedIcon),
    );
  }
}

/// Thanh Sliding Segmented Control chuẩn "Ngọn đèn nhà" — dễ đọc >= 14sp,
/// thích ứng Sáng / Tối và không cắt chữ khi cỡ chữ hệ thống lớn.
class SlidingSegmentedControl extends StatelessWidget {
  const SlidingSegmentedControl({
    super.key,
    required this.labels,
    required this.selectedIndex,
    required this.onChanged,
    this.keys,
  });

  final List<String> labels;
  final int selectedIndex;
  final ValueChanged<int> onChanged;
  final List<Key?>? keys;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    return Container(
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: palette.surfaceSubtle,
        borderRadius: BorderRadius.circular(16),
      ),
      child: Row(
        children: List.generate(labels.length, (i) {
          final isSelected = i == selectedIndex;
          return Expanded(
            child: GestureDetector(
              key: (keys != null && i < keys!.length) ? keys![i] : null,
              onTap: () => onChanged(i),
              behavior: HitTestBehavior.opaque,
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 220),
                curve: Curves.easeOutCubic,
                padding: const EdgeInsets.symmetric(
                  vertical: 10,
                  horizontal: 6,
                ),
                decoration: BoxDecoration(
                  color: isSelected ? palette.surface : Colors.transparent,
                  borderRadius: BorderRadius.circular(12),
                  border: isSelected
                      ? Border.all(
                          color: palette.gold.withValues(alpha: 0.55),
                          width: 1,
                        )
                      : null,
                  boxShadow: isSelected ? palette.cardShadow : null,
                ),
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(
                    labels[i],
                    textAlign: TextAlign.center,
                    maxLines: 1,
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: isSelected
                          ? FontWeight.w700
                          : FontWeight.w600,
                      color: isSelected
                          ? palette.textPrimary
                          : palette.textSecondary,
                    ),
                  ),
                ),
              ),
            ),
          );
        }),
      ),
    );
  }
}

/// Nút CTA nổi bật phong cách "Ngọn đèn nhà".
class BrandGradientButton extends StatelessWidget {
  const BrandGradientButton({
    super.key,
    required this.label,
    required this.onPressed,
    this.icon,
    this.height = 54,
    this.borderRadius = 18,
    this.gradient = AppColors.brandGradient,
    this.foregroundColor = Colors.white,
    this.isLoading = false,
  });

  final String label;
  final VoidCallback? onPressed;
  final IconData? icon;
  final double height;
  final double borderRadius;
  final LinearGradient gradient;
  final Color foregroundColor;
  final bool isLoading;

  @override
  Widget build(BuildContext context) {
    final enabled = onPressed != null && !isLoading;
    return Opacity(
      opacity: enabled ? 1.0 : 0.55,
      child: Container(
        constraints: BoxConstraints(minHeight: height),
        decoration: BoxDecoration(
          gradient: gradient,
          borderRadius: BorderRadius.circular(borderRadius),
          boxShadow: enabled
              ? [
                  BoxShadow(
                    color: gradient.colors.first.withValues(alpha: 0.28),
                    blurRadius: 16,
                    offset: const Offset(0, 6),
                  ),
                ]
              : null,
        ),
        child: Material(
          color: Colors.transparent,
          child: InkWell(
            onTap: enabled ? onPressed : null,
            borderRadius: BorderRadius.circular(borderRadius),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
              child: Center(
                child: isLoading
                    ? SizedBox(
                        width: 22,
                        height: 22,
                        child: CircularProgressIndicator(
                          strokeWidth: 2.5,
                          color: foregroundColor,
                        ),
                      )
                    : Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (icon != null) ...[
                            Icon(icon, color: foregroundColor, size: 21),
                            const SizedBox(width: 8),
                          ],
                          Flexible(
                            child: Text(
                              label,
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                color: foregroundColor,
                                fontSize: 16,
                                fontWeight: FontWeight.w700,
                                letterSpacing: -0.1,
                              ),
                            ),
                          ),
                        ],
                      ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Compact titles retain space for back and action buttons on smaller phones.
class SafetyTitle extends StatelessWidget {
  const SafetyTitle(this.label, this.icon, {super.key});

  final String label;
  final IconData icon;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    return LayoutBuilder(
      builder: (context, constraints) {
        final wide = constraints.maxWidth >= 260;
        return Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (wide) ...[
              DecoratedBox(
                decoration: BoxDecoration(
                  color: palette.accentBg,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Padding(
                  padding: const EdgeInsets.all(8),
                  child: Icon(icon, color: palette.accent, size: 20),
                ),
              ),
              const SizedBox(width: 10),
            ],
            Flexible(
              child: Text(
                label,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: wide ? 18 : 16,
                  fontWeight: FontWeight.w800,
                  height: 1.2,
                  color: palette.textPrimary,
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}
