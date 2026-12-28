import 'dart:ui';

import 'package:flutter/material.dart';
import 'package:sos_safe_family/core/app_state.dart';
import 'package:sos_safe_family/core/backend_config.dart';
import 'package:sos_safe_family/core/theme/app_colors.dart';

/// Token bản đồ theo phong cách "NGỌN ĐÈN NHÀ":
/// - Xanh đêm `#17324D`, trắng sương `#F5F8FA`, vàng đèn `#F2B544`,
///   xanh lá an toàn `#2E9E6B`, đỏ `#E5383B` chỉ cho SOS/nguy hiểm.
/// - Thích ứng đầy đủ Sáng / Tối và cỡ chữ lớn.
class BumpStyle {
  const BumpStyle._();

  static const Color ink = AppColors.nightBlue;
  static const Color inkSoft = AppColors.textSecondary;
  static const Color live = AppColors.safeGreen;
  static const Color gold = AppColors.lanternGold;
  static const Color danger = AppColors.danger;

  static const List<BoxShadow> floatShadow = [
    BoxShadow(color: Color(0x2617324D), blurRadius: 20, offset: Offset(0, 8)),
    BoxShadow(color: Color(0x1217324D), blurRadius: 5, offset: Offset(0, 2)),
  ];
}

/// Thẻ kính mờ nổi trên bản đồ, tự thích ứng Chế độ Sáng / Tối.
class BumpGlass extends StatelessWidget {
  const BumpGlass({
    super.key,
    required this.child,
    this.radius = 24,
    this.color,
    this.alpha = 0.92,
    this.borderAlpha = 0.85,
  });

  final Widget child;
  final double radius;
  final Color? color;
  final double alpha;
  final double borderAlpha;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final resolvedBg = (color ?? palette.surface).withValues(alpha: alpha);
    final resolvedBorder = palette.border.withValues(alpha: borderAlpha);

    return Container(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(radius),
        boxShadow: palette.cardShadow,
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(radius),
        child: BackdropFilter(
          filter: ImageFilter.blur(sigmaX: 16, sigmaY: 16),
          child: Container(
            decoration: BoxDecoration(
              color: resolvedBg,
              borderRadius: BorderRadius.circular(radius),
              border: Border.all(color: resolvedBorder, width: 1.1),
            ),
            child: child,
          ),
        ),
      ),
    );
  }
}

/// Mô tả trạng thái thành viên kèm cả MÀU + ICON + CHỮ (không chỉ phân biệt bằng màu).
class MemberStatusVisual {
  const MemberStatusVisual({
    required this.ringColor,
    required this.badgeBg,
    required this.badgeFg,
    required this.icon,
    required this.label,
  });

  final Color ringColor;
  final Color badgeBg;
  final Color badgeFg;
  final IconData icon;
  final String label;

  static MemberStatusVisual resolve(
    BuildContext context,
    FamilyMemberItem member, {
    bool isSosMember = false,
  }) {
    final palette = AppPalette.of(context);
    if (isSosMember) {
      return MemberStatusVisual(
        ringColor: AppColors.danger,
        badgeBg: palette.dangerBg,
        badgeFg: AppColors.danger,
        icon: Icons.sos_rounded,
        label: 'SOS',
      );
    }
    if (member.isMocked) {
      return MemberStatusVisual(
        ringColor: AppColors.lanternGold,
        badgeBg: palette.goldBg,
        badgeFg: palette.goldText,
        icon: Icons.warning_amber_rounded,
        label: 'GPS giả',
      );
    }
    if (member.isGhost) {
      return MemberStatusVisual(
        ringColor: AppColors.lanternGold,
        badgeBg: palette.goldBg,
        badgeFg: palette.goldText,
        icon: Icons.visibility_off_rounded,
        label: 'Đang ẩn',
      );
    }
    if (!member.isSharing) {
      return MemberStatusVisual(
        ringColor: palette.iconInactive,
        badgeBg: palette.surfaceSubtle,
        badgeFg: palette.textSecondary,
        icon: Icons.pause_circle_outline_rounded,
        label: 'Tạm dừng',
      );
    }
    if (member.battery != null && member.battery! <= 20) {
      return MemberStatusVisual(
        ringColor: AppColors.lanternGold,
        badgeBg: palette.goldBg,
        badgeFg: palette.goldText,
        icon: Icons.battery_alert_rounded,
        label: 'Pin ${member.battery}%',
      );
    }
    return MemberStatusVisual(
      ringColor: palette.safe,
      badgeBg: palette.safeBg,
      badgeFg: palette.safe,
      icon: Icons.check_circle_rounded,
      label: 'An toàn',
    );
  }
}

/// Avatar tròn dùng chung với vòng sáng trạng thái và huy hiệu biểu tượng.
class BumpAvatar extends StatelessWidget {
  const BumpAvatar({
    super.key,
    required this.member,
    this.size = 52,
    this.showStatusDot = true,
    this.ringColor,
    this.glowRing = false,
    this.statusIcon,
  });

  final FamilyMemberItem member;
  final double size;
  final bool showStatusDot;
  final Color? ringColor;
  final bool glowRing;
  final IconData? statusIcon;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final status = MemberStatusVisual.resolve(context, member);
    final effectiveRing = ringColor ??
        (glowRing ? status.ringColor : palette.surface);
    final double badgeSize = (size * 0.36).clamp(16.0, 22.0);

    return Opacity(
      opacity: member.isGhost ? 0.68 : 1,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          Container(
            width: size,
            height: size,
            padding: glowRing ? const EdgeInsets.all(2.5) : EdgeInsets.zero,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: glowRing ? palette.surface : member.avatarColor,
              border: Border.all(
                color: effectiveRing,
                width: glowRing ? 3.0 : 2.8,
              ),
              boxShadow: [
                BoxShadow(
                  color: (glowRing ? effectiveRing : member.avatarColor)
                      .withValues(alpha: glowRing ? 0.42 : 0.30),
                  blurRadius: glowRing ? 14 : 10,
                  spreadRadius: glowRing ? 1.5 : 0,
                  offset: const Offset(0, 3),
                ),
              ],
            ),
            child: ClipOval(
              child: Container(
                color: member.avatarColor,
                child: Builder(
                  builder: (context) {
                    final resolvedPhoto = BackendConfig.resolvePhotoUrl(
                      member.photoUrl,
                    );
                    if (resolvedPhoto.isEmpty) return _initial();
                    return Image.network(
                      resolvedPhoto,
                      fit: BoxFit.cover,
                      loadingBuilder: (_, child, progress) =>
                          progress == null ? child : _initial(),
                      frameBuilder:
                          (_, child, frame, wasSynchronouslyLoaded) =>
                              wasSynchronouslyLoaded || frame != null
                              ? child
                              : _initial(),
                      errorBuilder: (_, _, _) => _initial(),
                    );
                  },
                ),
              ),
            ),
          ),
          if (showStatusDot)
            Positioned(
              right: -2,
              bottom: -2,
              child: Container(
                width: badgeSize,
                height: badgeSize,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: status.ringColor,
                  border: Border.all(color: palette.surface, width: 2),
                ),
                alignment: Alignment.center,
                child: Icon(
                  statusIcon ?? status.icon,
                  size: badgeSize * 0.62,
                  color: Colors.white,
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _initial() => Center(
    child: Text(
      member.initial,
      style: TextStyle(
        color: Colors.white,
        fontWeight: FontWeight.w800,
        fontSize: size * 0.38,
        height: 1,
      ),
    ),
  );
}

/// Ghim vị trí thành viên trên bản đồ: avatar có vòng sáng trạng thái, đuôi nhọn,
/// nhãn tên rõ ràng kèm biểu tượng trạng thái.
class BumpMemberMarker extends StatelessWidget {
  const BumpMemberMarker({
    super.key,
    required this.member,
    required this.selected,
  });

  final FamilyMemberItem member;
  final bool selected;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final status = MemberStatusVisual.resolve(context, member);
    final double avatarSize = selected ? 62 : 54;

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Stack(
          clipBehavior: Clip.none,
          alignment: Alignment.center,
          children: [
            if (selected)
              Container(
                width: avatarSize + 14,
                height: avatarSize + 14,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: AppColors.lanternGold.withValues(alpha: 0.22),
                  border: Border.all(
                    color: AppColors.lanternGold,
                    width: 2.0,
                  ),
                ),
              ),
            BumpAvatar(
              member: member,
              size: avatarSize,
              glowRing: true,
              ringColor: status.ringColor,
            ),
          ],
        ),
        CustomPaint(
          size: const Size(18, 10),
          painter: _PinTailPainter(color: status.ringColor),
        ),
        const SizedBox(height: 3),
        Container(
          constraints: const BoxConstraints(maxWidth: 168),
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
          decoration: BoxDecoration(
            color: selected ? AppColors.nightBlue : palette.surface,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(
              color: selected ? AppColors.lanternGold : palette.border,
              width: selected ? 1.4 : 1.0,
            ),
            boxShadow: palette.cardShadow,
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                status.icon,
                size: 13,
                color: selected ? AppColors.lanternGold : status.badgeFg,
              ),
              const SizedBox(width: 4),
              Flexible(
                child: Text(
                  member.displayName,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  textScaler: TextScaler.noScaling,
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w800,
                    color: selected ? Colors.white : palette.textPrimary,
                    height: 1.15,
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _PinTailPainter extends CustomPainter {
  const _PinTailPainter({required this.color});

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final path = Path()
      ..moveTo(0, 0)
      ..lineTo(size.width, 0)
      ..lineTo(size.width / 2, size.height)
      ..close();
    canvas.drawShadow(path, Colors.black.withValues(alpha: 0.3), 3, false);
    canvas.drawPath(path, Paint()..color = color);
  }

  @override
  bool shouldRepaint(_PinTailPainter oldDelegate) => oldDelegate.color != color;
}

/// Ghim vị trí của chính người dùng: vòng sáng vàng đèn ấm + avatar.
class BumpOwnMarker extends StatelessWidget {
  const BumpOwnMarker({
    super.key,
    this.photoUrl,
    this.initial,
    this.isGhost = false,
  });

  final String? photoUrl;
  final String? initial;
  final bool isGhost;

  Widget _fallback() => Center(
    child: (initial != null && initial!.isNotEmpty)
        ? Text(
            initial!,
            style: const TextStyle(
              color: Colors.white,
              fontWeight: FontWeight.w800,
              fontSize: 18,
              height: 1,
            ),
          )
        : const Icon(Icons.person_rounded, color: Colors.white, size: 24),
  );

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Stack(
          alignment: Alignment.center,
          children: [
            Container(
              width: 64,
              height: 64,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: AppColors.lanternGold.withValues(alpha: 0.20),
                border: Border.all(
                  color: AppColors.lanternGold.withValues(alpha: 0.70),
                  width: 1.6,
                ),
              ),
            ),
            Container(
              width: 46,
              height: 46,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: AppColors.nightBlue,
                border: Border.all(color: Colors.white, width: 3.0),
                boxShadow: BumpStyle.floatShadow,
              ),
              child: ClipOval(
                child: Builder(
                  builder: (context) {
                    final resolvedPhoto = BackendConfig.resolvePhotoUrl(
                      photoUrl,
                    );
                    if (resolvedPhoto.isEmpty) return _fallback();
                    return Image.network(
                      resolvedPhoto,
                      fit: BoxFit.cover,
                      loadingBuilder: (_, child, progress) =>
                          progress == null ? child : _fallback(),
                      errorBuilder: (_, _, _) => _fallback(),
                    );
                  },
                ),
              ),
            ),
          ],
        ),
        CustomPaint(
          size: const Size(16, 9),
          painter: const _PinTailPainter(color: AppColors.nightBlue),
        ),
        const SizedBox(height: 3),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
          decoration: BoxDecoration(
            color: AppColors.nightBlue,
            borderRadius: BorderRadius.circular(999),
            border: Border.all(color: AppColors.lanternGold, width: 1.2),
            boxShadow: BumpStyle.floatShadow,
          ),
          child: Text(
            isGhost ? 'Bạn · Ẩn' : 'Bạn',
            textScaler: TextScaler.noScaling,
            style: const TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w800,
              color: Colors.white,
              height: 1.1,
            ),
          ),
        ),
      ],
    );
  }
}

/// Hàng avatar thành viên gia đình có vòng sáng trạng thái + icon & chữ trạng thái
/// (không chỉ phân biệt bằng màu), tự giãn theo cỡ chữ hệ thống, không bao giờ cắt chữ.
class BumpNearbyCarousel extends StatelessWidget {
  const BumpNearbyCarousel({
    super.key,
    required this.members,
    required this.selectedMemberId,
    required this.distanceLabelOf,
    required this.onMemberTap,
    this.onMemberLongPress,
    this.sosSenderName,
  });

  final List<FamilyMemberItem> members;
  final String? selectedMemberId;
  final String? Function(FamilyMemberItem member) distanceLabelOf;
  final ValueChanged<FamilyMemberItem> onMemberTap;
  final ValueChanged<FamilyMemberItem>? onMemberLongPress;
  final String? sosSenderName;

  static const Key carouselKey = Key('bump_nearby_carousel');

  @override
  Widget build(BuildContext context) {
    if (members.isEmpty) return const SizedBox.shrink();
    final palette = AppPalette.of(context);

    return SingleChildScrollView(
      key: carouselKey,
      scrollDirection: Axis.horizontal,
      padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: List.generate(members.length, (index) {
          final member = members[index];
          final selected = member.id == selectedMemberId;
          final isSosMember =
              sosSenderName != null &&
              (member.displayName.toLowerCase() ==
                      sosSenderName!.toLowerCase() ||
                  member.name.toLowerCase() == sosSenderName!.toLowerCase());
          final status = MemberStatusVisual.resolve(
            context,
            member,
            isSosMember: isSosMember,
          );
          final distance = member.isGhost ? null : distanceLabelOf(member);

          return Padding(
            padding: EdgeInsets.only(right: index < members.length - 1 ? 10 : 0),
            child: Material(
              color: selected
                  ? AppColors.nightBlue
                  : palette.background,
              borderRadius: BorderRadius.circular(20),
              child: InkWell(
                borderRadius: BorderRadius.circular(20),
                onTap: () => onMemberTap(member),
                onLongPress: onMemberLongPress == null
                    ? null
                    : () => onMemberLongPress!(member),
                child: Container(
                  constraints: const BoxConstraints(minWidth: 108, maxWidth: 146),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 10,
                  ),
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(20),
                    border: Border.all(
                      color: selected
                          ? AppColors.lanternGold
                          : status.ringColor.withValues(alpha: 0.45),
                      width: selected ? 1.8 : 1.2,
                    ),
                  ),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      BumpAvatar(
                        member: member,
                        size: 52,
                        glowRing: true,
                        ringColor: status.ringColor,
                        statusIcon: status.icon,
                      ),
                      const SizedBox(height: 8),
                      Text(
                        member.displayName,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w700,
                          color: selected ? Colors.white : palette.textPrimary,
                          height: 1.2,
                        ),
                      ),
                      const SizedBox(height: 4),
                      // Nhãn trạng thái có CẢ icon + chữ để không chỉ phân biệt bằng màu.
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 3,
                        ),
                        decoration: BoxDecoration(
                          color: selected
                              ? Colors.white.withValues(alpha: 0.16)
                              : status.badgeBg,
                          borderRadius: BorderRadius.circular(999),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              status.icon,
                              size: 14,
                              color: selected
                                  ? AppColors.lanternGold
                                  : status.badgeFg,
                            ),
                            const SizedBox(width: 4),
                            Flexible(
                              child: Text(
                                status.label,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 13.5,
                                  fontWeight: FontWeight.w700,
                                  color: selected
                                      ? Colors.white
                                      : status.badgeFg,
                                  height: 1.15,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                      if (distance != null) ...[
                        const SizedBox(height: 3),
                        Text(
                          distance,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                            color: selected
                                ? Colors.white70
                                : palette.textSecondary,
                          ),
                        ),
                      ],
                    ],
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

/// Thẻ thành viên nổi khi chạm marker hoặc avatar trên bản đồ.
class BumpMemberCard extends StatelessWidget {
  const BumpMemberCard({
    super.key,
    required this.member,
    required this.onClose,
    required this.onDirection,
    required this.onChat,
    required this.onDetail,
    this.distanceMeters,
  });

  final FamilyMemberItem member;
  final double? distanceMeters;
  final VoidCallback onClose;
  final VoidCallback onDirection;
  final VoidCallback onChat;
  final VoidCallback onDetail;

  static const Key cardKey = Key('bump_member_card');

  String get _distanceLabel {
    final d = distanceMeters;
    if (d == null) return 'Chưa rõ khoảng cách';
    if (d < 1000) return 'Cách bạn ${d.round()} m';
    return 'Cách bạn ${(d / 1000).toStringAsFixed(1)} km';
  }

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final status = MemberStatusVisual.resolve(context, member);
    final metaParts = <String>[
      status.label,
      if (member.battery != null) 'Pin ${member.battery}%',
      if (member.lastUpdated != null && member.lastUpdated!.isNotEmpty)
        member.lastUpdated!,
    ];

    return BumpGlass(
      key: cardKey,
      radius: 24,
      alpha: 0.96,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 14, 12, 14),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                BumpAvatar(
                  member: member,
                  size: 50,
                  glowRing: true,
                  ringColor: status.ringColor,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        member.displayName,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 17,
                          fontWeight: FontWeight.w800,
                          color: palette.textPrimary,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        '${member.relationLabel} • $_distanceLabel',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                          color: palette.textSecondary,
                        ),
                      ),
                      const SizedBox(height: 3),
                      Row(
                        children: [
                          Icon(status.icon, size: 15, color: status.badgeFg),
                          const SizedBox(width: 5),
                          Expanded(
                            child: Text(
                              metaParts.join(' · '),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 14,
                                fontWeight: FontWeight.w700,
                                color: status.badgeFg,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
                IconButton(
                  icon: Icon(
                    Icons.close_rounded,
                    size: 22,
                    color: palette.textSecondary,
                  ),
                  onPressed: onClose,
                ),
              ],
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: FilledButton.icon(
                    onPressed: onDirection,
                    icon: const Icon(Icons.directions_rounded, size: 18),
                    label: const Text(
                      'Chỉ đường',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    style: FilledButton.styleFrom(
                      backgroundColor: AppColors.nightBlue,
                      foregroundColor: Colors.white,
                      minimumSize: const Size(0, 48),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(16),
                      ),
                      textStyle: const TextStyle(
                        fontFamily: 'AppSans',
                        fontWeight: FontWeight.w700,
                        fontSize: 14.5,
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: onChat,
                    icon: const Icon(Icons.chat_bubble_rounded, size: 18),
                    label: const Text(
                      'Nhắn tin',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    style: OutlinedButton.styleFrom(
                      foregroundColor: palette.textPrimary,
                      backgroundColor: palette.background,
                      minimumSize: const Size(0, 48),
                      side: BorderSide(color: palette.border),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(16),
                      ),
                      textStyle: const TextStyle(
                        fontFamily: 'AppSans',
                        fontWeight: FontWeight.w700,
                        fontSize: 14.5,
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                IconButton.filledTonal(
                  onPressed: onDetail,
                  icon: const Icon(Icons.more_horiz_rounded),
                  tooltip: 'Chi tiết thành viên',
                  style: IconButton.styleFrom(
                    backgroundColor: palette.surfaceSubtle,
                    foregroundColor: palette.textPrimary,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(16),
                    ),
                    minimumSize: const Size(48, 48),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
