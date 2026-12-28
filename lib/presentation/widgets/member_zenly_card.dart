import 'package:flutter/cupertino.dart';
import 'package:sos_safe_family/core/backend_config.dart';
import 'package:flutter/material.dart';
import 'package:sos_safe_family/core/app_state.dart';
import 'package:sos_safe_family/core/theme/app_colors.dart';
import 'package:sos_safe_family/data/models/geofence.dart';

/// Thẻ thành viên phong cách Zalo tối giản (cao ~68-72dp).
class MemberZenlyCard extends StatelessWidget {
  const MemberZenlyCard({
    super.key,
    required this.member,
    required this.onChat,
    required this.onMenu,
    this.onCall,
    this.onLocate,
    this.geofences,
  });

  final FamilyMemberItem member;
  final VoidCallback onChat;
  final VoidCallback onMenu;
  final VoidCallback? onCall;
  final VoidCallback? onLocate;
  final List<Geofence>? geofences;

  /// Màu chip pin theo mức pin (giữ nguyên để không gãy test).
  static Color batteryColor(int? battery) {
    if (battery == null) return const Color(0xFFA5A5C3);
    if (battery > 50) return AppColors.emeraldGreen;
    if (battery > 20) return const Color(0xFFF59E0B);
    return const Color(0xFFEF4444);
  }

  /// Icon pin tương ứng theo dung lượng (giữ nguyên để không gãy test).
  static IconData batteryIcon(int? battery) {
    if (battery == null) return Icons.battery_unknown_rounded;
    if (battery <= 20) return Icons.battery_alert_rounded;
    if (battery <= 50) return Icons.battery_3_bar_rounded;
    if (battery <= 80) return Icons.battery_5_bar_rounded;
    return Icons.battery_full_rounded;
  }

  @override
  Widget build(BuildContext context) {
    final state = context
        .dependOnInheritedWidgetOfExactType<AppScope>()
        ?.notifier;
    final preview = state?.getChatPreview(member.id);
    final unreadCount = preview?.unreadCount ?? 0;
    final lastMessage = preview?.lastMessageText ?? '${member.relationLabel} · Nhấn để nhắn tin';
    final isUnread = unreadCount > 0;
    final isFromMe = preview?.isFromMe ?? false;
    
    String timeStr = '';
    if (preview != null) {
      final now = DateTime.now();
      final diff = now.difference(preview.timestamp);
      if (diff.inDays > 0) {
        timeStr = '${diff.inDays}d';
      } else {
        timeStr = '${preview.timestamp.hour.toString().padLeft(2, '0')}:${preview.timestamp.minute.toString().padLeft(2, '0')}';
      }
    }

    return Container(
      color: Colors.white,
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: onChat,
          child: Container(
            height: 72,
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Row(
              children: [
                _Avatar(member: member, unreadCount: unreadCount),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              member.displayName,
                              style: TextStyle(
                                fontWeight: isUnread ? FontWeight.w700 : FontWeight.w500,
                                fontSize: 16,
                                color: isUnread ? const Color(0xFF111827) : const Color(0xFF272745),
                                letterSpacing: -0.2,
                              ),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          if (timeStr.isNotEmpty) ...[
                            const SizedBox(width: 8),
                            Text(
                              timeStr,
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: isUnread ? FontWeight.w600 : FontWeight.w400,
                                color: isUnread ? AppColors.accentBlue : const Color(0xFFA5A5C3),
                              ),
                            ),
                          ],
                        ],
                      ),
                      const SizedBox(height: 4),
                      Text(
                        isFromMe ? 'Bạn: $lastMessage' : lastMessage,
                        style: TextStyle(
                          fontSize: 14,
                          fontWeight: isUnread ? FontWeight.w700 : FontWeight.w400,
                          color: isUnread ? const Color(0xFF111827) : const Color(0xFFA5A5C3),
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                Material(
                  color: Colors.transparent,
                  child: IconButton(
                    key: memberMenuButtonKey(member.id),
                    icon: const Icon(Icons.more_horiz_rounded, color: Color(0xFFA5A5C3)),
                    onPressed: () {
                      showModalBottomSheet(
                        context: context,
                        backgroundColor: Colors.transparent,
                        builder: (ctx) => _ZaloMenuSheet(
                          member: member,
                          onInfo: onMenu,
                          onMap: onLocate,
                          onCall: onCall,
                        ),
                      );
                    },
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _ZaloMenuSheet extends StatelessWidget {
  const _ZaloMenuSheet({required this.member, required this.onInfo, this.onMap, this.onCall});
  final FamilyMemberItem member;
  final VoidCallback onInfo;
  final VoidCallback? onMap;
  final VoidCallback? onCall;

  Widget _buildActionItem({
    required IconData icon,
    required Color iconColor,
    required Color iconBg,
    required String title,
    required String subtitle,
    required VoidCallback onTap,
  }) {
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          child: Row(
            children: [
              Container(
                width: 38,
                height: 38,
                decoration: BoxDecoration(
                  color: iconBg,
                  borderRadius: BorderRadius.circular(11),
                ),
                alignment: Alignment.center,
                child: Icon(icon, color: iconColor, size: 20),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      title,
                      style: const TextStyle(
                        fontSize: 15.5,
                        fontWeight: FontWeight.w600,
                        color: Color(0xFF272745),
                        letterSpacing: -0.2,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      subtitle,
                      style: const TextStyle(
                        fontSize: 12.5,
                        color: Color(0xFF656681),
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              const Icon(CupertinoIcons.chevron_right, size: 16, color: Color(0xFFCBD5E1)),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final liveMember =
        AppScope.maybeOf(context)?.findMemberById(member.id) ?? member;
    return Container(
      decoration: const BoxDecoration(
        color: Color(0xFFF2F4F8),
        borderRadius: BorderRadius.vertical(top: Radius.circular(26)),
      ),
      child: SafeArea(
        top: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            // Grabber handle
            Container(
              margin: const EdgeInsets.only(top: 10, bottom: 6),
              width: 36,
              height: 4.5,
              decoration: BoxDecoration(
                color: const Color(0xFFCBD5E1),
                borderRadius: BorderRadius.circular(2.25),
              ),
            ),
            
            // Header thông tin
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
              child: Row(
                children: [
                  _Avatar(member: liveMember, radius: 23),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          liveMember.displayName,
                          style: const TextStyle(
                            fontSize: 16.5,
                            fontWeight: FontWeight.w700,
                            color: Color(0xFF171730),
                            letterSpacing: -0.2,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        const SizedBox(height: 4),
                        Row(
                          children: [
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                              decoration: BoxDecoration(
                                color: AppColors.accentBlueBg,
                                borderRadius: BorderRadius.circular(6),
                              ),
                              child: Text(
                                liveMember.relationLabel,
                                style: const TextStyle(
                                  color: AppColors.accentBlue,
                                  fontSize: 12,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                            const Padding(
                              padding: EdgeInsets.symmetric(horizontal: 6),
                              child: Text('•', style: TextStyle(color: Color(0xFFA5A5C3), fontSize: 10, fontWeight: FontWeight.bold)),
                            ),
                            Expanded(
                              child: Text(
                                liveMember.isSharing ? 'Đang chia sẻ vị trí' : 'Tạm dừng vị trí',
                                style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w500,
                                  color: liveMember.isSharing ? const Color(0xFF10B981) : const Color(0xFFA5A5C3),
                                ),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 10),
                  Material(
                    color: AppColors.borderLight,
                    shape: const CircleBorder(),
                    child: InkWell(
                      onTap: () => Navigator.pop(context),
                      customBorder: const CircleBorder(),
                      child: Container(
                        width: 30,
                        height: 30,
                        alignment: Alignment.center,
                        child: const Icon(CupertinoIcons.xmark, size: 15, color: Color(0xFF535471)),
                      ),
                    ),
                  ),
                ],
              ),
            ),
            
            // Inset Grouped Actions
            Container(
              margin: const EdgeInsets.fromLTRB(16, 6, 16, 14),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(18),
                boxShadow: const [
                  BoxShadow(
                    color: Color(0x0A000000),
                    blurRadius: 12,
                    offset: Offset(0, 4),
                  ),
                ],
              ),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(18),
                child: Column(
                  children: [
                    _buildActionItem(
                      icon: CupertinoIcons.person_crop_circle_fill,
                      iconColor: AppColors.accentBlue,
                      iconBg: AppColors.accentBlueBg,
                      title: 'Xem thông tin',
                      subtitle: 'Hồ sơ, mối quan hệ, vùng an toàn & cài đặt',
                      onTap: () {
                        Navigator.pop(context);
                        onInfo();
                      },
                    ),
                    const Divider(height: 1, thickness: 0.7, indent: 66, endIndent: 16, color: Color(0xFFF1F5F9)),
                    _buildActionItem(
                      icon: CupertinoIcons.location_fill,
                      iconColor: const Color(0xFF10B981),
                      iconBg: const Color(0xFFECFDF5),
                      title: 'Xem vị trí trên bản đồ',
                      subtitle: 'Định vị trực tiếp & dẫn đường',
                      onTap: () {
                        Navigator.pop(context);
                        if (onMap != null) onMap!();
                      },
                    ),
                    const Divider(height: 1, thickness: 0.7, indent: 66, endIndent: 16, color: Color(0xFFF1F5F9)),
                    _buildActionItem(
                      icon: CupertinoIcons.phone_fill,
                      iconColor: const Color(0xFF4F46E5),
                      iconBg: const Color(0xFFEEF2FF),
                      title: 'Gọi thoại bảo mật',
                      subtitle: 'Cuộc gọi âm thanh mã hóa đầu cuối E2EE',
                      onTap: () {
                        Navigator.pop(context);
                        if (onCall != null) onCall!();
                      },
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Nút menu 3 chấm của thành viên (dùng cho widget tests và trợ năng).
Key memberMenuButtonKey(String memberId) => Key('member_menu_$memberId');

class _Avatar extends StatelessWidget {
  const _Avatar({required this.member, this.unreadCount = 0, this.radius = 24});
  final FamilyMemberItem member;
  final int unreadCount;
  final double radius;

  @override
  Widget build(BuildContext context) {
    final resolvedPhoto = BackendConfig.resolvePhotoUrl(member.photoUrl);
    final hasPhoto = resolvedPhoto.isNotEmpty;

    return Stack(
      clipBehavior: Clip.none,
      children: [
        CircleAvatar(
          radius: radius,
          backgroundColor: member.avatarColor,
          foregroundColor: Colors.white,
          backgroundImage: hasPhoto ? NetworkImage(resolvedPhoto) : null,
          onBackgroundImageError: hasPhoto ? (e, s) {} : null,
          child: hasPhoto
              ? null
              : Text(
                  member.initial,
                  style: TextStyle(
                    fontWeight: FontWeight.w700,
                    fontSize: radius * 0.83, // Scale font theo radius
                  ),
                ),
        ),
        Positioned(
          right: -1,
          bottom: -1,
          child: Container(
            width: 14,
            height: 14,
            decoration: BoxDecoration(
              color: member.isSharing
                  ? const Color(0xFF34C759)
                  : const Color(0xFFA5A5C3),
              shape: BoxShape.circle,
              border: Border.all(color: Colors.white, width: 2.2),
            ),
          ),
        ),
        if (unreadCount > 0)
          Positioned(
            right: -4,
            top: -4,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
              decoration: BoxDecoration(
                color: const Color(0xFFFF3B30),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: Colors.white, width: 1.5),
              ),
              constraints: const BoxConstraints(minWidth: 20),
              child: Text(
                unreadCount > 9 ? '9+' : unreadCount.toString(),
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 11,
                  fontWeight: FontWeight.w700,
                  height: 1.1,
                ),
                textAlign: TextAlign.center,
              ),
            ),
          ),
      ],
    );
  }
}
