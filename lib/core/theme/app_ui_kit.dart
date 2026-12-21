import 'package:flutter/material.dart';
import 'package:sos_safe_family/core/theme/app_colors.dart';

/// Bộ thành phần giao diện & token tái sử dụng theo chuẩn "AURA SAFETY V2".
class AppUiKit {
  const AppUiKit._();

  /// Màu track bật duy nhất cho toàn bộ công tắc (`Switch`) trong ứng dụng.
  static const Color switchActiveColor = AppColors.safeGreen;

  /// `SwitchThemeData` thống nhất cho `AppTheme.lightTheme.switchTheme`.
  static SwitchThemeData get switchTheme => SwitchThemeData(
        thumbColor: const WidgetStatePropertyAll<Color>(Colors.white),
        trackColor: WidgetStateProperty.resolveWith<Color>((states) {
          if (states.contains(WidgetState.selected)) {
            return switchActiveColor;
          }
          return const Color(0xFFDDE3EC);
        }),
        trackOutlineColor:
            const WidgetStatePropertyAll<Color>(Colors.transparent),
      );

  /// Công tắc chuẩn thống nhất dùng [Switch.adaptive].
  static Widget adaptiveSwitch({
    Key? key,
    required bool value,
    required ValueChanged<bool>? onChanged,
    Color? activeTrackColor,
    MaterialTapTargetSize? materialTapTargetSize,
  }) {
    return Switch.adaptive(
      key: key,
      value: value,
      onChanged: onChanged,
      materialTapTargetSize: materialTapTargetSize,
      activeThumbColor: Colors.white,
      activeTrackColor: activeTrackColor ?? switchActiveColor,
      inactiveThumbColor: Colors.white,
      inactiveTrackColor: const Color(0xFFDDE3EC),
      trackOutlineColor: const WidgetStatePropertyAll<Color>(Colors.transparent),
    );
  }

  /// Decoration cho Header editorial V2 (nền canvas `#F2F4F8` hoặc trắng sạch).
  static BoxDecoration cleanAppBarDecoration({
    Color color = AppColors.backgroundLight,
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
  static Widget cleanHeaderBar({
    Key? key,
    required Widget child,
    Color backgroundColor = AppColors.backgroundLight,
    Color? borderColor,
    EdgeInsetsGeometry? padding,
    bool safeTop = true,
  }) {
    return Container(
      key: key,
      decoration: cleanAppBarDecoration(
        color: backgroundColor,
        borderColor: borderColor,
      ),
      child: SafeArea(
        top: safeTop,
        bottom: false,
        child: padding != null ? Padding(padding: padding, child: child) : child,
      ),
    );
  }

  /// Nút tròn nổi tinh tế trên header hoặc bản đồ (40×40 hoặc 42×42).
  static Widget floatingCircleButton({
    Key? key,
    required IconData icon,
    required VoidCallback? onTap,
    String? tooltip,
    double size = 40,
    double iconSize = 20,
    Color backgroundColor = AppColors.surface,
    Color iconColor = AppColors.primary,
    bool showDot = false,
    Color dotColor = AppColors.danger,
  }) {
    final btn = Material(
      color: backgroundColor,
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
              Icon(icon, size: iconSize, color: iconColor),
              if (showDot)
                Positioned(
                  top: size * 0.2,
                  right: size * 0.2,
                  child: Container(
                    width: 8,
                    height: 8,
                    decoration: BoxDecoration(
                      color: dotColor,
                      shape: BoxShape.circle,
                      border: Border.all(color: Colors.white, width: 1.5),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );

    final decorated = Container(
      decoration: const BoxDecoration(
        shape: BoxShape.circle,
        boxShadow: [
          BoxShadow(
            color: Color(0x140F172A),
            blurRadius: 12,
            offset: Offset(0, 4),
          ),
        ],
      ),
      child: btn,
    );

    if (tooltip != null && tooltip.isNotEmpty) {
      return Tooltip(message: tooltip, child: decorated);
    }
    return decorated;
  }
}

/// Tiêu đề phân nhóm chuẩn Aura Safety V2:
/// `13sp`, `FontWeight.w700`, `letterSpacing: 0.4`, [AppColors.textSecondary].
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
    final titleWidget = Text(
      title,
      style: const TextStyle(
        fontSize: 13,
        fontWeight: FontWeight.w700,
        letterSpacing: 0.4,
        color: AppColors.textSecondary,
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

/// Thẻ nhóm bề mặt trắng `#FFFFFF`, bo góc lớn `22dp`, không viền xám dày,
/// sử dụng đổ bóng môi trường mềm 2 tầng ([AppColors.ambientShadow]).
class GroupedSurfaceCard extends StatelessWidget {
  const GroupedSurfaceCard({
    super.key,
    required this.children,
    this.padding,
    this.margin,
    this.showDividers = true,
    this.dividerIndent = 64.0,
    this.borderRadius = AppColors.cardRadius,
    this.backgroundColor = AppColors.surface,
    this.borderColor,
    this.shadows = AppColors.ambientShadow,
  });

  final List<Widget> children;
  final EdgeInsetsGeometry? padding;
  final EdgeInsetsGeometry? margin;
  final bool showDividers;
  final double dividerIndent;
  final double borderRadius;
  final Color backgroundColor;
  final Color? borderColor;
  final List<BoxShadow>? shadows;

  @override
  Widget build(BuildContext context) {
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
              color: AppColors.divider,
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
        color: backgroundColor,
        borderRadius: BorderRadius.circular(borderRadius),
        border: borderColor != null
            ? Border.all(
                color: borderColor!,
                width: AppColors.cardBorderWidth,
              )
            : null,
        boxShadow: shadows,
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

/// Nhãn trạng thái bo tròn gọn gàng kèm icon vector tùy chọn.
class StatusPill extends StatelessWidget {
  const StatusPill({
    super.key,
    required this.label,
    this.icon,
    this.foregroundColor = AppColors.safeGreen,
    this.backgroundColor = AppColors.safeBg,
    this.borderColor,
    this.padding = const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
    this.iconSize = 14,
    this.fontSize = 12,
    this.fontWeight = FontWeight.w600,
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
    return Container(
      padding: padding,
      decoration: BoxDecoration(
        color: backgroundColor,
        borderRadius: BorderRadius.circular(999),
        border: borderColor != null
            ? Border.all(color: borderColor!, width: 1)
            : null,
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[
            Icon(icon, size: iconSize, color: foregroundColor),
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
                color: foregroundColor,
                height: 1.2,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Hộp icon squircle `40×40` bo góc `13dp` với nền gradient pastel mềm — Aura Safety V2.
class AppIconSquircle extends StatelessWidget {
  const AppIconSquircle({
    super.key,
    required this.icon,
    this.iconColor = AppColors.accentBlue,
    this.gradientStart = const Color(0xFFEFF6FF),
    this.gradientEnd = const Color(0xFFDBEAFE),
    this.size = 40,
    this.iconSize = 20,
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
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        gradient: LinearGradient(
          colors: [gradientStart, gradientEnd],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        borderRadius: BorderRadius.circular(borderRadius),
      ),
      alignment: Alignment.center,
      child: Icon(icon, size: iconSize, color: iconColor),
    );
  }
}

/// Hộp icon chuẩn tương thích ngược (dùng `AppIconSquircle` bên trong).
class AppIconBox extends StatelessWidget {
  const AppIconBox({
    super.key,
    required this.icon,
    this.iconColor = AppColors.primary,
    this.backgroundColor = AppColors.surfaceSubtle,
    this.size = 40,
    this.iconSize = 19,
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
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        gradient: LinearGradient(
          colors: [
            backgroundColor,
            Color.lerp(backgroundColor, iconColor, 0.08) ?? backgroundColor,
          ],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        borderRadius: BorderRadius.circular(borderRadius),
      ),
      alignment: Alignment.center,
      child: Icon(icon, size: iconSize, color: iconColor),
    );
  }
}

/// Thanh Sliding Segmented Control chuẩn V2 (nền `#F1F5F9` bo `14dp`,
/// khối chọn trắng nổi đổ bóng mềm).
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
    return Container(
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: AppColors.surfaceSubtle,
        borderRadius: BorderRadius.circular(14),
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
                padding: const EdgeInsets.symmetric(vertical: 9, horizontal: 6),
                decoration: BoxDecoration(
                  color: isSelected ? AppColors.surface : Colors.transparent,
                  borderRadius: BorderRadius.circular(11),
                  boxShadow: isSelected
                      ? const [
                          BoxShadow(
                            color: Color(0x120F172A),
                            blurRadius: 8,
                            offset: Offset(0, 2),
                          ),
                        ]
                      : null,
                ),
                child: Text(
                  labels[i],
                  textAlign: TextAlign.center,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: isSelected ? FontWeight.w700 : FontWeight.w500,
                    color: isSelected
                        ? AppColors.textPrimary
                        : AppColors.textSecondary,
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

/// Nút CTA thương hiệu gradient Deep Indigo-Blue `#2563EB -> #1D4ED8`, cao 52-54dp, bo 16-18dp.
class BrandGradientButton extends StatelessWidget {
  const BrandGradientButton({
    super.key,
    required this.label,
    required this.onPressed,
    this.icon,
    this.height = 54,
    this.borderRadius = 18,
    this.gradient = AppColors.brandGradient,
    this.isLoading = false,
  });

  final String label;
  final VoidCallback? onPressed;
  final IconData? icon;
  final double height;
  final double borderRadius;
  final LinearGradient gradient;
  final bool isLoading;

  @override
  Widget build(BuildContext context) {
    final enabled = onPressed != null && !isLoading;
    return Opacity(
      opacity: enabled ? 1.0 : 0.55,
      child: Container(
        height: height,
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
            child: Center(
              child: isLoading
                  ? const SizedBox(
                      width: 22,
                      height: 22,
                      child: CircularProgressIndicator(
                        strokeWidth: 2.5,
                        color: Colors.white,
                      ),
                    )
                  : Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (icon != null) ...[
                          Icon(icon, color: Colors.white, size: 20),
                          const SizedBox(width: 8),
                        ],
                        Text(
                          label,
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 15.5,
                            fontWeight: FontWeight.w700,
                            letterSpacing: -0.2,
                          ),
                        ),
                      ],
                    ),
            ),
          ),
        ),
      ),
    );
  }
}
