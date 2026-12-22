import 'package:flutter/material.dart';
import 'package:sos_safe_family/core/app_state.dart';
import 'package:sos_safe_family/core/theme/app_colors.dart';

/// Giao diện bản đồ phong cách "bạn bè trên bản đồ" (lấy cảm hứng bố cục
/// từ các ứng dụng chia sẻ vị trí xã hội như Bump — không sao chép tài sản
/// hay nhận diện của ứng dụng đó):
///
/// - [BumpFriendRail]: hàng avatar thành viên nổi phía trên bản đồ, chạm để
///   bay tới vị trí của người đó.
/// - [BumpMemberCard]: thẻ thông tin thành viên nổi khi một thành viên được
///   chọn, hiển thị trạng thái chia sẻ, pin, khoảng cách và các hành động
///   nhanh (chỉ đường, nhắn tin, chi tiết).
class BumpFriendRail extends StatelessWidget {
  const BumpFriendRail({
    super.key,
    required this.members,
    required this.selectedMemberId,
    required this.onMemberTap,
    this.onMemberLongPress,
  });

  final List<FamilyMemberItem> members;
  final String? selectedMemberId;
  final ValueChanged<FamilyMemberItem> onMemberTap;
  final ValueChanged<FamilyMemberItem>? onMemberLongPress;

  static const Key railKey = Key('bump_friend_rail');

  @override
  Widget build(BuildContext context) {
    if (members.isEmpty) return const SizedBox.shrink();
    return SizedBox(
      key: railKey,
      height: 84,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 14),
        itemCount: members.length,
        separatorBuilder: (_, _) => const SizedBox(width: 10),
        itemBuilder: (context, index) {
          final member = members[index];
          final selected = member.id == selectedMemberId;
          return _BumpFriendChip(
            member: member,
            selected: selected,
            onTap: () => onMemberTap(member),
            onLongPress: onMemberLongPress == null
                ? null
                : () => onMemberLongPress!(member),
          );
        },
      ),
    );
  }
}

class _BumpFriendChip extends StatelessWidget {
  const _BumpFriendChip({
    required this.member,
    required this.selected,
    required this.onTap,
    this.onLongPress,
  });

  final FamilyMemberItem member;
  final bool selected;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      onLongPress: onLongPress,
      child: SizedBox(
        width: 62,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Stack(
              clipBehavior: Clip.none,
              children: [
                AnimatedContainer(
                  duration: const Duration(milliseconds: 200),
                  curve: Curves.easeOutCubic,
                  width: selected ? 56 : 50,
                  height: selected ? 56 : 50,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: member.avatarColor,
                    border: Border.all(
                      color: selected ? AppColors.primary : Colors.white,
                      width: selected ? 3.5 : 3,
                    ),
                    boxShadow: [
                      BoxShadow(
                        color: Colors.black.withValues(alpha: 0.22),
                        blurRadius: 10,
                        offset: const Offset(0, 4),
                      ),
                    ],
                  ),
                  child: ClipOval(
                    child:
                        (member.photoUrl != null && member.photoUrl!.isNotEmpty)
                        ? Image.network(
                            member.photoUrl!,
                            fit: BoxFit.cover,
                            errorBuilder: (_, _, _) => _initial(),
                          )
                        : _initial(),
                  ),
                ),
                // Chấm trạng thái đang chia sẻ vị trí.
                Positioned(
                  right: 0,
                  top: 0,
                  child: Container(
                    width: 14,
                    height: 14,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: member.isSharing
                          ? AppColors.safeGreen
                          : AppColors.iconInactive,
                      border: Border.all(color: Colors.white, width: 2.5),
                    ),
                  ),
                ),
                if (member.battery != null)
                  Positioned(
                    right: -4,
                    bottom: -4,
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 5,
                        vertical: 1.5,
                      ),
                      decoration: BoxDecoration(
                        color: member.battery! <= 20
                            ? AppColors.danger
                            : AppColors.primary,
                        borderRadius: BorderRadius.circular(9),
                        border: Border.all(color: Colors.white, width: 1.5),
                      ),
                      child: Text(
                        '${member.battery}%',
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 9,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 5),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
              decoration: BoxDecoration(
                color: selected
                    ? AppColors.primary
                    : Colors.white.withValues(alpha: 0.94),
                borderRadius: BorderRadius.circular(10),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: 0.10),
                    blurRadius: 5,
                    offset: const Offset(0, 2),
                  ),
                ],
              ),
              child: Text(
                member.displayName,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 10.5,
                  fontWeight: FontWeight.w700,
                  color: selected ? Colors.white : AppColors.textPrimary,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _initial() => Center(
    child: Text(
      member.initial,
      style: const TextStyle(
        color: Colors.white,
        fontWeight: FontWeight.w800,
        fontSize: 19,
      ),
    ),
  );
}

/// Thẻ thành viên nổi kiểu Bump, hiện khi chạm avatar trên bản đồ hoặc
/// trên hàng avatar. Các hành động dùng lại logic sẵn có của màn hình bản đồ.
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
    return Material(
      key: cardKey,
      color: Colors.white.withValues(alpha: 0.97),
      elevation: 10,
      shadowColor: Colors.black.withValues(alpha: 0.25),
      borderRadius: BorderRadius.circular(26),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 14, 12, 14),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Container(
                  width: 54,
                  height: 54,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: member.avatarColor,
                    border: Border.all(color: Colors.white, width: 3),
                    boxShadow: [
                      BoxShadow(
                        color: member.avatarColor.withValues(alpha: 0.45),
                        blurRadius: 12,
                        offset: const Offset(0, 4),
                      ),
                    ],
                  ),
                  child: ClipOval(
                    child:
                        (member.photoUrl != null && member.photoUrl!.isNotEmpty)
                        ? Image.network(
                            member.photoUrl!,
                            fit: BoxFit.cover,
                            errorBuilder: (_, _, _) => _initial(),
                          )
                        : _initial(),
                  ),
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
                        style: const TextStyle(
                          fontSize: 17,
                          fontWeight: FontWeight.w800,
                          color: AppColors.textPrimary,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        '${member.relationLabel} • $_distanceLabel',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w600,
                          color: AppColors.textSecondary,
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
                    color: AppColors.textSecondary,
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
                  icon: member.isSharing
                      ? Icons.location_on_rounded
                      : Icons.location_off_rounded,
                  label: member.isSharing
                      ? 'Đang chia sẻ vị trí'
                      : 'Đã tắt chia sẻ',
                  color: member.isSharing
                      ? AppColors.safeGreen
                      : AppColors.iconInactive,
                ),
                if (member.battery != null)
                  _statusChip(
                    icon: member.battery! <= 20
                        ? Icons.battery_alert_rounded
                        : Icons.battery_full_rounded,
                    label: 'Pin ${member.battery}%',
                    color: member.battery! <= 20
                        ? AppColors.danger
                        : AppColors.accentBlue,
                  ),
                if (member.lastUpdated != null &&
                    member.lastUpdated!.isNotEmpty)
                  _statusChip(
                    icon: Icons.schedule_rounded,
                    label: member.lastUpdated!,
                    color: AppColors.textSecondary,
                  ),
                if (member.isMocked)
                  _statusChip(
                    icon: Icons.warning_amber_rounded,
                    label: 'GPS giả lập',
                    color: AppColors.warningAmber,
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
                      backgroundColor: AppColors.primary,
                      foregroundColor: Colors.white,
                      padding: const EdgeInsets.symmetric(vertical: 12),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(16),
                      ),
                      textStyle: const TextStyle(
                        fontFamily: 'AppSans',
                        fontWeight: FontWeight.w700,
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
                      backgroundColor: AppColors.accentBlueBg,
                      foregroundColor: AppColors.accentBlueDark,
                      padding: const EdgeInsets.symmetric(vertical: 12),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(16),
                      ),
                      textStyle: const TextStyle(
                        fontFamily: 'AppSans',
                        fontWeight: FontWeight.w700,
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
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(16),
                    ),
                    minimumSize: const Size(46, 46),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _initial() => Center(
    child: Text(
      member.initial,
      style: const TextStyle(
        color: Colors.white,
        fontWeight: FontWeight.w800,
        fontSize: 21,
      ),
    ),
  );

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
