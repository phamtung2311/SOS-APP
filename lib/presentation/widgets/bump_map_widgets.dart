import 'dart:ui';

import 'package:sos_safe_family/core/backend_config.dart';

import 'package:flutter/material.dart';
import 'package:sos_safe_family/core/app_state.dart';
import 'package:sos_safe_family/core/theme/app_colors.dart';

/// Ngôn ngữ thiết kế "gia đình trên bản đồ" v2 (lấy cảm hứng bố cục từ các
/// ứng dụng chia sẻ vị trí xã hội như Bump — không sao chép tài sản hay
/// nhận diện của ứng dụng đó):
///
/// - Bản đồ sáng sạch toàn màn hình, mọi phần tử điều khiển đều là thẻ
///   kính mờ (glass) nổi trên bản đồ.
/// - Bảng màu đen/trắng + một màu nhấn xanh lá "đang chia sẻ"; avatar giữ
///   màu riêng của từng người nhưng viền trắng dày và đổ bóng mềm.
/// - [BumpMemberMarker]: ghim avatar có đuôi nhọn chỉ đúng vị trí.
/// - [BumpNearbyCarousel]: dải thẻ ngang "đang ở gần" ở thẻ đáy.
/// - [BumpMemberCard]: thẻ thành viên nổi khi chạm marker/thẻ.
class BumpStyle {
  const BumpStyle._();

  static const Color ink = Color(0xFF111318);
  static const Color inkSoft = Color(0xFF5B6472);
  static const Color live = Color(0xFF22C55E);
  static const Color danger = Color(0xFFEF4444);

  static const List<BoxShadow> floatShadow = [
    BoxShadow(color: Color(0x2A111318), blurRadius: 24, offset: Offset(0, 10)),
    BoxShadow(color: Color(0x14111318), blurRadius: 6, offset: Offset(0, 2)),
  ];
}

/// Thẻ kính mờ nổi trên bản đồ.
class BumpGlass extends StatelessWidget {
  const BumpGlass({
    super.key,
    required this.child,
    this.radius = 28,
    this.color = Colors.white,
    this.alpha = 0.88,
    this.borderAlpha = 0.65,
  });

  final Widget child;
  final double radius;
  final Color color;
  final double alpha;
  final double borderAlpha;

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(radius),
        boxShadow: BumpStyle.floatShadow,
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(radius),
        child: BackdropFilter(
          filter: ImageFilter.blur(sigmaX: 18, sigmaY: 18),
          child: Container(
            decoration: BoxDecoration(
              color: color.withValues(alpha: alpha),
              borderRadius: BorderRadius.circular(radius),
              border: Border.all(
                color: Colors.white.withValues(alpha: borderAlpha),
                width: 1,
              ),
            ),
            child: child,
          ),
        ),
      ),
    );
  }
}

/// Avatar tròn dùng chung: ảnh thật nếu có, không thì chữ cái đầu trên
/// màu riêng của thành viên; viền trắng dày, chấm trạng thái tinh tế.
class BumpAvatar extends StatelessWidget {
  const BumpAvatar({
    super.key,
    required this.member,
    this.size = 52,
    this.showStatusDot = true,
    this.ringColor,
  });

  final FamilyMemberItem member;
  final double size;
  final bool showStatusDot;
  final Color? ringColor;

  @override
  Widget build(BuildContext context) {
    final dot = size * 0.26;
    return Opacity(
      opacity: member.isGhost ? 0.45 : 1,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          Container(
            width: size,
            height: size,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: member.avatarColor,
              border: Border.all(color: ringColor ?? Colors.white, width: 3),
              boxShadow: [
                BoxShadow(
                  color: member.avatarColor.withValues(alpha: 0.45),
                  blurRadius: 14,
                  offset: const Offset(0, 5),
                ),
              ],
            ),
            child: ClipOval(
              child: (member.photoUrl != null && member.photoUrl!.isNotEmpty)
                  ? Image.network(
                      BackendConfig.resolvePhotoUrl(member.photoUrl!),
                      fit: BoxFit.cover,
                      // Đang tải ảnh: giữ chữ cái trên màu riêng, ảnh về thì
                      // hiện dần; tải lỗi cũng quay về chữ cái.
                      loadingBuilder: (_, child, progress) =>
                          progress == null ? child : _initial(),
                      frameBuilder: (_, child, frame, wasSynchronouslyLoaded) =>
                          wasSynchronouslyLoaded || frame != null
                          ? child
                          : _initial(),
                      errorBuilder: (_, _, _) => _initial(),
                    )
                  : _initial(),
            ),
          ),
          if (showStatusDot)
            Positioned(
              right: -1,
              bottom: -1,
              child: Container(
                width: dot,
                height: dot,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: member.isGhost
                      ? const Color(0xFF8A93A3)
                      : member.isSharing
                      ? BumpStyle.live
                      : const Color(0xFFC3CAD4),
                  border: Border.all(color: Colors.white, width: 2.5),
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

/// Ghim vị trí thành viên trên bản đồ: avatar tròn, đuôi nhọn chỉ vị trí,
/// nhãn tên nhỏ gọn phía dưới. Pin yếu hiện chấm đỏ nhỏ thay vì nhãn %.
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
                  color: BumpStyle.ink.withValues(alpha: 0.10),
                  border: Border.all(
                    color: BumpStyle.ink.withValues(alpha: 0.55),
                    width: 1.6,
                  ),
                ),
              ),
            BumpAvatar(
              member: member,
              size: avatarSize,
              ringColor: member.isMocked
                  ? const Color(0xFFF59E0B)
                  : Colors.white,
            ),
            if (member.battery != null && member.battery! <= 20)
              Positioned(
                top: -3,
                right: -3,
                child: Container(
                  width: 20,
                  height: 20,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: BumpStyle.danger,
                    border: Border.all(color: Colors.white, width: 2),
                  ),
                  child: const Icon(
                    Icons.battery_alert_rounded,
                    size: 11,
                    color: Colors.white,
                  ),
                ),
              ),
          ],
        ),
        // Đuôi ghim nhọn chỉ xuống đúng tọa độ.
        CustomPaint(
          size: const Size(18, 11),
          painter: _PinTailPainter(
            color: member.isMocked ? const Color(0xFFF59E0B) : Colors.white,
          ),
        ),
        const SizedBox(height: 3),
        Container(
          constraints: const BoxConstraints(maxWidth: 110),
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2.5),
          decoration: BoxDecoration(
            color: selected
                ? BumpStyle.ink
                : Colors.white.withValues(alpha: 0.94),
            borderRadius: BorderRadius.circular(999),
            boxShadow: const [
              BoxShadow(
                color: Color(0x24111318),
                blurRadius: 8,
                offset: Offset(0, 3),
              ),
            ],
          ),
          child: Text(
            member.isGhost
                ? '${member.displayName} · Đang ẩn'
                : member.isMocked
                ? '${member.displayName} · GPS giả'
                : member.displayName,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w800,
              color: selected ? Colors.white : BumpStyle.ink,
              height: 1.1,
            ),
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
    canvas.drawShadow(path, Colors.black.withValues(alpha: 0.35), 3, false);
    canvas.drawPath(path, Paint()..color = color);
  }

  @override
  bool shouldRepaint(_PinTailPainter oldDelegate) => oldDelegate.color != color;
}

/// Ghim vị trí của chính người dùng: vòng sóng xanh + ảnh đại diện thật
/// nếu có, không thì avatar đen biểu tượng người.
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
              width: 66,
              height: 66,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: AppColors.accentBlue.withValues(alpha: 0.14),
                border: Border.all(
                  color: AppColors.accentBlue.withValues(alpha: 0.35),
                  width: 1.4,
                ),
              ),
            ),
            Container(
              width: 46,
              height: 46,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: BumpStyle.ink,
                border: Border.all(color: Colors.white, width: 3.5),
                boxShadow: const [
                  BoxShadow(
                    color: Color(0x40111318),
                    blurRadius: 14,
                    offset: Offset(0, 5),
                  ),
                ],
              ),
              child: ClipOval(
                child: (photoUrl != null && photoUrl!.isNotEmpty)
                    ? Image.network(
                        BackendConfig.resolvePhotoUrl(photoUrl!),
                        fit: BoxFit.cover,
                        loadingBuilder: (_, child, progress) =>
                            progress == null ? child : _fallback(),
                        errorBuilder: (_, _, _) => _fallback(),
                      )
                    : _fallback(),
              ),
            ),
          ],
        ),
        CustomPaint(
          size: const Size(16, 10),
          painter: const _PinTailPainter(color: Colors.white),
        ),
        const SizedBox(height: 3),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 2.5),
          decoration: BoxDecoration(
            color: BumpStyle.ink,
            borderRadius: BorderRadius.circular(999),
            boxShadow: const [
              BoxShadow(
                color: Color(0x30111318),
                blurRadius: 8,
                offset: Offset(0, 3),
              ),
            ],
          ),
          child: Text(
            isGhost ? 'Bạn · Đang ẩn' : 'Bạn',
            style: TextStyle(
              fontSize: 11,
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

/// Dải thẻ ngang các thành viên "đang ở gần" trong thẻ đáy: avatar, tên,
/// khoảng cách và pin. Chạm để bay tới vị trí và mở thẻ thành viên.
class BumpNearbyCarousel extends StatelessWidget {
  const BumpNearbyCarousel({
    super.key,
    required this.members,
    required this.selectedMemberId,
    required this.distanceLabelOf,
    required this.onMemberTap,
    this.onMemberLongPress,
  });

  final List<FamilyMemberItem> members;
  final String? selectedMemberId;
  final String? Function(FamilyMemberItem member) distanceLabelOf;
  final ValueChanged<FamilyMemberItem> onMemberTap;
  final ValueChanged<FamilyMemberItem>? onMemberLongPress;

  static const Key carouselKey = Key('bump_nearby_carousel');

  @override
  Widget build(BuildContext context) {
    if (members.isEmpty) return const SizedBox.shrink();
    return SizedBox(
      key: carouselKey,
      height: 62,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 2),
        itemCount: members.length,
        separatorBuilder: (_, _) => const SizedBox(width: 8),
        itemBuilder: (context, index) {
          final member = members[index];
          final selected = member.id == selectedMemberId;
          final distance = member.isGhost ? 'Đang ẩn' : distanceLabelOf(member);
          final lowBattery = member.battery != null && member.battery! <= 20;
          return GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () => onMemberTap(member),
            onLongPress: onMemberLongPress == null
                ? null
                : () => onMemberLongPress!(member),
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 200),
              curve: Curves.easeOutCubic,
              padding: const EdgeInsets.fromLTRB(8, 8, 14, 8),
              decoration: BoxDecoration(
                color: selected
                    ? BumpStyle.ink
                    : Colors.white.withValues(alpha: 0.75),
                borderRadius: BorderRadius.circular(22),
                border: Border.all(
                  color: selected
                      ? BumpStyle.ink
                      : Colors.white.withValues(alpha: 0.9),
                ),
                boxShadow: selected
                    ? const [
                        BoxShadow(
                          color: Color(0x33111318),
                          blurRadius: 14,
                          offset: Offset(0, 6),
                        ),
                      ]
                    : null,
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  BumpAvatar(member: member, size: 42),
                  const SizedBox(width: 9),
                  Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        member.displayName,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 13.5,
                          fontWeight: FontWeight.w800,
                          color: selected ? Colors.white : BumpStyle.ink,
                          height: 1.15,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (member.familyRoleLabel != null) ...[
                            Text(
                              member.familyRoleLabel!,
                              style: TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.w800,
                                color: selected
                                    ? Colors.white70
                                    : const Color(0xFF059669),
                              ),
                            ),
                            const SizedBox(width: 7),
                          ],
                          if (distance != null) ...[
                            Icon(
                              Icons.near_me_rounded,
                              size: 11,
                              color: selected
                                  ? Colors.white70
                                  : BumpStyle.inkSoft,
                            ),
                            const SizedBox(width: 3),
                            Text(
                              distance,
                              style: TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.w700,
                                color: selected
                                    ? Colors.white70
                                    : BumpStyle.inkSoft,
                              ),
                            ),
                          ],
                          if (member.battery != null) ...[
                            if (distance != null) const SizedBox(width: 7),
                            Icon(
                              lowBattery
                                  ? Icons.battery_alert_rounded
                                  : Icons.battery_full_rounded,
                              size: 12,
                              color: lowBattery
                                  ? BumpStyle.danger
                                  : (selected
                                        ? Colors.white70
                                        : BumpStyle.inkSoft),
                            ),
                            const SizedBox(width: 2),
                            Text(
                              '${member.battery}%',
                              style: TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.w700,
                                color: lowBattery
                                    ? BumpStyle.danger
                                    : (selected
                                          ? Colors.white70
                                          : BumpStyle.inkSoft),
                              ),
                            ),
                          ],
                        ],
                      ),
                    ],
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}

/// Thẻ thành viên nổi khi chạm marker hoặc thẻ "đang ở gần".
/// Các hành động dùng lại logic sẵn có của màn hình bản đồ.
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
    return BumpGlass(
      key: cardKey,
      radius: 30,
      alpha: 0.92,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 14, 12, 14),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                BumpAvatar(member: member, size: 56),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        member.displayName,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.w800,
                          color: BumpStyle.ink,
                          letterSpacing: -0.2,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        member.familyRoleLabel != null &&
                                member.familyRoleLabel != member.relationLabel
                            ? '${member.relationLabel} · ${member.familyRoleLabel} • $_distanceLabel'
                            : '${member.relationLabel} • $_distanceLabel',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w600,
                          color: BumpStyle.inkSoft,
                        ),
                      ),
                    ],
                  ),
                ),
                IconButton(
                  visualDensity: VisualDensity.compact,
                  icon: const Icon(
                    Icons.close_rounded,
                    size: 20,
                    color: BumpStyle.inkSoft,
                  ),
                  onPressed: onClose,
                ),
              ],
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                _statusChip(
                  icon: member.isGhost
                      ? Icons.visibility_off_rounded
                      : member.isSharing
                      ? Icons.location_on_rounded
                      : Icons.location_off_rounded,
                  label: member.isGhost
                      ? 'Đang ẩn vị trí'
                      : member.isSharing
                      ? 'Đang chia sẻ vị trí'
                      : 'Đã tắt chia sẻ',
                  color: member.isGhost
                      ? const Color(0xFF7C3AED)
                      : member.isSharing
                      ? const Color(0xFF16A34A)
                      : BumpStyle.inkSoft,
                ),
                if (member.battery != null)
                  _statusChip(
                    icon: member.battery! <= 20
                        ? Icons.battery_alert_rounded
                        : Icons.battery_full_rounded,
                    label: 'Pin ${member.battery}%',
                    color: member.battery! <= 20
                        ? BumpStyle.danger
                        : BumpStyle.inkSoft,
                  ),
                if (member.lastUpdated != null &&
                    member.lastUpdated!.isNotEmpty)
                  _statusChip(
                    icon: Icons.schedule_rounded,
                    label: member.lastUpdated!,
                    color: BumpStyle.inkSoft,
                  ),
                if (member.isMocked)
                  _statusChip(
                    icon: Icons.warning_amber_rounded,
                    label: 'GPS giả lập',
                    color: const Color(0xFFD97706),
                  ),
              ],
            ),
            const SizedBox(height: 14),
            Row(
              children: [
                Expanded(
                  child: FilledButton.icon(
                    onPressed: onDirection,
                    icon: const Icon(Icons.directions_rounded, size: 18),
                    label: const Text('Chỉ đường'),
                    style: FilledButton.styleFrom(
                      backgroundColor: BumpStyle.ink,
                      foregroundColor: Colors.white,
                      padding: const EdgeInsets.symmetric(vertical: 13),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(18),
                      ),
                      textStyle: const TextStyle(
                        fontFamily: 'AppSans',
                        fontWeight: FontWeight.w800,
                        fontSize: 13.5,
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: FilledButton.icon(
                    onPressed: onChat,
                    icon: const Icon(Icons.chat_bubble_rounded, size: 18),
                    label: const Text('Nhắn tin'),
                    style: FilledButton.styleFrom(
                      backgroundColor: Colors.white.withValues(alpha: 0.85),
                      foregroundColor: BumpStyle.ink,
                      padding: const EdgeInsets.symmetric(vertical: 13),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(18),
                        side: const BorderSide(color: Color(0xFFE4E8EE)),
                      ),
                      textStyle: const TextStyle(
                        fontFamily: 'AppSans',
                        fontWeight: FontWeight.w800,
                        fontSize: 13.5,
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
                    backgroundColor: Colors.white.withValues(alpha: 0.85),
                    foregroundColor: BumpStyle.ink,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(18),
                      side: const BorderSide(color: Color(0xFFE4E8EE)),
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

  Widget _statusChip({
    required IconData icon,
    required String label,
    required Color color,
  }) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(999),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 14, color: color),
          const SizedBox(width: 5),
          Text(
            label,
            style: TextStyle(
              fontSize: 11.5,
              fontWeight: FontWeight.w700,
              color: color,
            ),
          ),
        ],
      ),
    );
  }
}
