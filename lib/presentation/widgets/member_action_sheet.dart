import 'dart:async';

import 'package:sos_safe_family/core/backend_config.dart';

import 'dart:ui';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:sos_safe_family/core/app_state.dart';
import 'package:sos_safe_family/data/models/geofence.dart';
import 'package:sos_safe_family/data/services/directions_service.dart';
import 'package:sos_safe_family/presentation/screens/call_screen.dart';
import 'package:sos_safe_family/presentation/screens/family_chat_screen.dart';
import 'package:sos_safe_family/presentation/widgets/direction_choice_modal.dart';
import 'package:sos_safe_family/presentation/widgets/nickname_dialog.dart';
import 'package:sos_safe_family/presentation/widgets/safe_zone_picker_sheet.dart';

/// ModalBottomSheet hành động cho một thành viên trong "Vòng tròn" theo phong cách Apple iOS Native.
///
/// Thiết kế chuẩn Apple Contacts Action Sheet:
///  1. Frosted glass backdrop blur 20, bo góc 24dp, viền siêu mỏng 0.5dp.
///  2. Header — Avatar 60dp viền trắng bóng nhẹ + chấm online xanh lá iOS, displayName,
///     (Tên thật: ...) nếu có nickname, relation, thời gian cập nhật.
///  3. Quick Actions Row — 4 phím tắt tròn chuẩn iOS Contacts:
///     [💬 Nhắn tin], [📞 Gọi thoại], [📍 Định vị], [🏷️ Biệt danh].
///  4. Inset Grouped Section (bo góc 16dp, nền trắng, phong cách iOS Settings):
///     - Bật/Tắt chia sẻ vị trí 2 chiều qua [CupertinoSwitch] (xanh lá).
///     - Thông tin thiết bị & GPS Anti-Spoofing (hiển thị trạng thái [member.isMocked]).
///     - Ngắt kết nối bảo mật ([CupertinoColors.destructiveRed], có hộp thoại xác nhận).
Future<void> showMemberActionSheet({
  required BuildContext context,
  required AppState appState,
  required FamilyMemberItem member,
}) {
  return showModalBottomSheet<void>(
    context: context,
    backgroundColor: Colors.transparent,
    isScrollControlled: true,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
    ),
    builder: (sheetContext) => _MemberActionSheet(
      appState: appState,
      member: member,
      // Giữ lại context của người gọi (còn mounted sau khi sheet đóng) để
      // mở các hộp thoại tiếp theo mà không bị lỗi "context đã dispose".
      rootContext: context,
    ),
  );
}

/// Nội dung của [showMemberActionSheet] theo phong cách Apple iOS Native.
class _MemberActionSheet extends StatelessWidget {
  const _MemberActionSheet({
    required this.appState,
    required this.member,
    required this.rootContext,
  });

  final AppState appState;
  final FamilyMemberItem member;
  final BuildContext rootContext;

  @override
  Widget build(BuildContext context) {
    final hasNickname =
        member.nickname != null && member.nickname!.trim().isNotEmpty;

    return ClipRRect(
      borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 20, sigmaY: 20),
        child: Container(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.of(context).size.height * 0.90,
          ),
          decoration: BoxDecoration(
            color: const Color(0xFFF2F2F7).withValues(alpha: 0.94),
            borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
            border: Border.all(color: const Color(0x1F000000), width: 0.5),
          ),
          padding: const EdgeInsets.fromLTRB(16, 10, 16, 28),
          child: SafeArea(
            top: false,
            child: SingleChildScrollView(
              padding: EdgeInsets.zero,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  // Thanh kéo nhỏ iOS Grabber Handle
                  Container(
                    width: 36,
                    height: 5,
                    decoration: BoxDecoration(
                      color: const Color(0xFFD1D1D6),
                      borderRadius: BorderRadius.circular(2.5),
                    ),
                  ),
                  const SizedBox(height: 10),

                  // Header vẫn cuộn cùng nội dung; nút đóng cố định nằm ở trên.
                  Row(
                    children: [
                      const SizedBox(width: 64),
                      const Expanded(
                        child: Center(
                          child: Text(
                            'Tùy chọn thành viên',
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                              color: Color(0xFF8E8E93),
                            ),
                          ),
                        ),
                      ),
                      SizedBox(
                        width: 64,
                        child: CupertinoButton(
                          key: const Key('member_action_sheet_close_btn'),
                          padding: EdgeInsets.zero,
                          onPressed: () => Navigator.of(context).pop(),
                          child: const Icon(
                            CupertinoIcons.xmark_circle_fill,
                            color: Color(0xFF007AFF),
                            size: 28,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 14),

                  // ---------- 1. HEADER (60dp Avatar + Info) ----------
                  AnimatedBuilder(
                    animation: appState,
                    builder: (context, _) {
                      final found = appState.findMemberById(member.id);
                      final live = found == null
                          ? member
                          : found.copyWith(
                              nickname: found.nickname ?? member.nickname,
                              battery: found.battery ?? member.battery,
                              location:
                                  found.location ??
                                  (found.isSharing ? member.location : null),
                            );
                      return _CupertinoMemberHeader(member: live);
                    },
                  ),
                  const SizedBox(height: 18),

                  // ---------- 2. QUICK ACTIONS ROW (4 circular buttons) ----------
                  _CupertinoQuickActionsRow(
                    member: member,
                    hasNickname: hasNickname,
                    onChat: () {
                      Navigator.of(context).pop();
                      WidgetsBinding.instance.addPostFrameCallback((_) {
                        if (!rootContext.mounted) return;
                        Navigator.of(rootContext).push(
                          MaterialPageRoute(
                            builder: (_) => FamilyChatScreen(
                              memberName: member.displayName,
                              peerEmail: member.email,
                              memberId: member.id,
                              peerPhotoUrl: member.photoUrl,
                            ),
                          ),
                        );
                      });
                    },
                    onCall: () {
                      Navigator.of(context).pop();
                      WidgetsBinding.instance.addPostFrameCallback((_) {
                        if (!rootContext.mounted) return;
                        _startSecureCall(rootContext, appState, member);
                      });
                    },
                    onLocate: (member.location != null && member.isSharing)
                        ? () {
                            Navigator.of(context).pop();
                            appState.focusLocation(
                              member.location!,
                              memberId: member.id,
                              isolateMember: true,
                            );
                          }
                        : () {
                            ScaffoldMessenger.of(rootContext).showSnackBar(
                              SnackBar(
                                content: Text(
                                  !member.isSharing
                                      ? '${member.displayName} đang tạm dừng chia sẻ vị trí'
                                      : '${member.displayName} chưa có dữ liệu vị trí',
                                ),
                              ),
                            );
                          },
                    onNickname: () {
                      Navigator.of(context).pop();
                      WidgetsBinding.instance.addPostFrameCallback((_) {
                        if (!rootContext.mounted) return;
                        showMemberNicknameDialog(rootContext, appState, member);
                      });
                    },
                  ),
                  const SizedBox(height: 18),

                  // ---------- 3. INSET GROUPED SECTION (iOS Settings Style) ----------
                  _CupertinoInsetGroupedSection(
                    member: member,
                    appState: appState,
                    rootContext: rootContext,
                  ),
                  const SizedBox(height: 10),
                  _GuardianSafeZoneSection(
                    member: member,
                    appState: appState,
                    rootContext: rootContext,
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

/// Header Action Sheet: Avatar 60dp viền trắng có bóng nhẹ + Chấm online + Thông tin thành viên.
class _CupertinoMemberHeader extends StatelessWidget {
  const _CupertinoMemberHeader({required this.member});

  final FamilyMemberItem member;

  @override
  Widget build(BuildContext context) {
    final hasNickname =
        member.nickname != null && member.nickname!.trim().isNotEmpty;

    return Row(
      children: [
        Stack(
          clipBehavior: Clip.none,
          children: [
            Container(
              width: 60,
              height: 60,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                border: Border.all(color: Colors.white, width: 2.5),
                boxShadow: const [
                  BoxShadow(
                    color: Color(0x14000000),
                    blurRadius: 6,
                    offset: Offset(0, 2),
                  ),
                ],
              ),
              child: CircleAvatar(
                radius: 28,
                backgroundColor: member.avatarColor,
                foregroundColor: Colors.white,
                backgroundImage:
                    (member.photoUrl != null && member.photoUrl!.isNotEmpty)
                    ? NetworkImage(
                        BackendConfig.resolvePhotoUrl(member.photoUrl!),
                      )
                    : null,
                onBackgroundImageError:
                    (member.photoUrl != null && member.photoUrl!.isNotEmpty)
                    ? (e, s) {}
                    : null,
                child: (member.photoUrl != null && member.photoUrl!.isNotEmpty)
                    ? null
                    : Text(
                        member.initial,
                        style: const TextStyle(
                          fontWeight: FontWeight.w700,
                          fontSize: 24,
                        ),
                      ),
              ),
            ),
            Positioned(
              right: 0,
              bottom: 0,
              child: Container(
                width: 15,
                height: 15,
                decoration: BoxDecoration(
                  color: member.isAccepted
                      ? const Color(0xFF34C759) // iOS System Green
                      : const Color(0xFF94A3B8),
                  shape: BoxShape.circle,
                  border: Border.all(color: Colors.white, width: 2.5),
                ),
              ),
            ),
          ],
        ),
        const SizedBox(width: 14),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  Flexible(
                    child: Text(
                      member.displayName,
                      style: const TextStyle(
                        fontWeight: FontWeight.w700,
                        fontSize: 18,
                        letterSpacing: -0.4,
                        color: Color(0xFF1C1C1E),
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  const SizedBox(width: 5),
                  Flexible(
                    child: Text(
                      '(${member.relationLabel})',
                      style: const TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        color: Color(0xFF007AFF),
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ],
              ),
              if (hasNickname)
                Text(
                  '(Tên thật: ${member.name})',
                  style: const TextStyle(
                    fontSize: 12,
                    color: Color(0xFF8E8E93),
                    fontWeight: FontWeight.w400,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              const SizedBox(height: 2),
              Text(
                member.relation,
                style: const TextStyle(
                  fontSize: 12.5,
                  color: Color(0xFF8E8E93),
                  fontWeight: FontWeight.w500,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                member.lastUpdated != null && member.lastUpdated!.isNotEmpty
                    ? 'Cập nhật: ${member.lastUpdated}'
                    : 'Chưa có thông tin cập nhật',
                style: const TextStyle(fontSize: 11, color: Color(0xFFAEC0D0)),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ],
          ),
        ),
      ],
    );
  }
}

/// Hàng 4 phím tắt tròn chuẩn Apple iOS Contacts: [Nhắn tin], [Gọi thoại], [Định vị], [Biệt danh].
class _CupertinoQuickActionsRow extends StatelessWidget {
  const _CupertinoQuickActionsRow({
    required this.member,
    required this.hasNickname,
    required this.onChat,
    required this.onCall,
    required this.onLocate,
    required this.onNickname,
  });

  final FamilyMemberItem member;
  final bool hasNickname;
  final VoidCallback onChat;
  final VoidCallback onCall;
  final VoidCallback? onLocate;
  final VoidCallback onNickname;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceEvenly,
      children: [
        _QuickActionItem(
          icon: CupertinoIcons.chat_bubble_fill,
          label: 'Nhắn tin',
          tooltip: 'Nhắn tin E2EE',
          onTap: onChat,
        ),
        _QuickActionItem(
          icon: CupertinoIcons.phone_fill,
          label: 'Gọi thoại',
          tooltip: 'Gọi thoại bảo mật',
          onTap: onCall,
        ),
        _QuickActionItem(
          icon: CupertinoIcons.location_fill,
          label: 'Định vị',
          tooltip: 'Xem trên bản đồ',
          enabled: onLocate != null,
          onTap: onLocate,
        ),
        _QuickActionItem(
          icon: CupertinoIcons.tag_fill,
          label: hasNickname ? 'Đổi biệt danh' : 'Đặt biệt danh',
          tooltip: hasNickname ? 'Đổi biệt danh' : 'Đặt biệt danh',
          onTap: onNickname,
        ),
      ],
    );
  }
}

/// Một nút phím tắt tròn trong hàng Quick Actions.
class _QuickActionItem extends StatelessWidget {
  const _QuickActionItem({
    required this.icon,
    required this.label,
    required this.onTap,
    this.tooltip,
    this.enabled = true,
  });

  final IconData icon;
  final String label;
  final VoidCallback? onTap;
  final String? tooltip;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final activeColor = enabled
        ? const Color(0xFF007AFF)
        : const Color(0xFFC7C7CC);
    final bgColor = enabled ? Colors.white : const Color(0xFFE5E5EA);

    return Expanded(
      child: Tooltip(
        message: tooltip ?? label,
        child: CupertinoButton(
          padding: EdgeInsets.zero,
          onPressed: enabled ? onTap : null,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 46,
                height: 46,
                decoration: BoxDecoration(
                  color: bgColor,
                  shape: BoxShape.circle,
                  border: Border.all(
                    color: const Color(0xFFE5E5EA),
                    width: 0.8,
                  ),
                  boxShadow: enabled
                      ? const [
                          BoxShadow(
                            color: Color(0x0A000000),
                            blurRadius: 4,
                            offset: Offset(0, 1),
                          ),
                        ]
                      : null,
                ),
                child: Icon(icon, color: activeColor, size: 20),
              ),
              const SizedBox(height: 6),
              Text(
                label,
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                  color: enabled
                      ? const Color(0xFF007AFF)
                      : const Color(0xFF8E8E93),
                  letterSpacing: -0.2,
                ),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.center,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Inset Grouped Section phong cách iOS Settings (bo góc 16dp, nền trắng phẳng).
class _CupertinoInsetGroupedSection extends StatelessWidget {
  const _CupertinoInsetGroupedSection({
    required this.member,
    required this.appState,
    required this.rootContext,
  });

  final FamilyMemberItem member;
  final AppState appState;
  final BuildContext rootContext;

  String _deviceSubtitle() {
    final battery = member.battery;
    final location = member.location;
    if (battery == null && location == null) {
      return 'Chưa có dữ liệu GPS & pin';
    }
    final parts = <String>[];
    if (location != null) {
      parts.add(
        '${location.latitude.toStringAsFixed(4)}, ${location.longitude.toStringAsFixed(4)}',
      );
    }
    if (battery != null) parts.add('Pin $battery%');
    return parts.join(' • ');
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: appState,
      builder: (context, _) {
        final found = appState.findMemberById(member.id);
        final liveMember = found == null
            ? member
            : found.copyWith(
                battery: found.battery ?? member.battery,
                location:
                    found.location ??
                    (found.isSharing ? member.location : null),
              );
        final isGuardedByMember = liveMember.isGuardedByMember;
        return Container(
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: const Color(0xFFE5E5EA), width: 0.8),
            boxShadow: const [
              BoxShadow(
                color: Color(0x06000000),
                blurRadius: 4,
                offset: Offset(0, 1),
              ),
            ],
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              // 1. Quyền xem vị trí (khóa cứng nếu thành viên này là Phụ huynh giám hộ)
              _CupertinoListRow(
                leadingIcon: isGuardedByMember
                    ? CupertinoIcons.lock_shield_fill
                    : CupertinoIcons.location_north_fill,
                iconBgColor: isGuardedByMember
                    ? const Color(0xFF007AFF)
                    : const Color(0xFF34C759),
                title: 'Cho phép xem vị trí của tôi',
                subtitle: isGuardedByMember
                    ? '🔒 Bắt buộc chia sẻ (Đang được Bố/Mẹ giám hộ)'
                    : (liveMember.canViewMyLocation
                          ? 'Thành viên này có thể xem vị trí của bạn'
                          : 'Đã chặn thành viên này xem vị trí của bạn'),
                trailing: CupertinoSwitch(
                  value: isGuardedByMember
                      ? true
                      : liveMember.canViewMyLocation,
                  activeTrackColor: isGuardedByMember
                      ? const Color(0xFF007AFF)
                      : const Color(0xFF34C759),
                  onChanged: (value) async {
                    if (isGuardedByMember && !value) {
                      if (context.mounted) {
                        ScaffoldMessenger.maybeOf(context)?.showSnackBar(
                          const SnackBar(
                            content: Text(
                              '🔒 Không thể tắt chia sẻ vị trí với Phụ huynh đang giám hộ',
                            ),
                            backgroundColor: Color(0xFFD97706),
                          ),
                        );
                      }
                      return;
                    }
                    final ok = await appState.toggleMemberSharing(
                      liveMember.id,
                      value,
                    );
                    if (!ok && context.mounted) {
                      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
                        const SnackBar(
                          content: Text(
                            'Không thể thay đổi quyền chia sẻ với thành viên này',
                          ),
                          backgroundColor: Color(0xFFD32F2F),
                        ),
                      );
                    }
                  },
                ),
              ),
              const _CupertinoRowDivider(),

              // Chỉ đường tới vị trí
              _CupertinoListRow(
                leadingIcon: CupertinoIcons.arrow_up_right_diamond_fill,
                iconBgColor: const Color(0xFF007AFF),
                title: 'Chỉ đường tới vị trí',
                subtitle: (liveMember.location != null && liveMember.isSharing)
                    ? 'Dẫn đường trong app hoặc mở Google Maps'
                    : 'Chưa có vị trí khả dụng',
                trailing: const Icon(
                  CupertinoIcons.chevron_forward,
                  size: 16,
                  color: Color(0xFFC7C7CC),
                ),
                onTap: () {
                  Navigator.of(context).pop();
                  if (liveMember.location == null || !liveMember.isSharing) {
                    if (rootContext.mounted) {
                      ScaffoldMessenger.maybeOf(rootContext)?.showSnackBar(
                        SnackBar(
                          content: Text(
                            !liveMember.isSharing
                                ? '${liveMember.displayName} đang tạm dừng chia sẻ vị trí'
                                : '${liveMember.displayName} chưa có dữ liệu vị trí',
                          ),
                        ),
                      );
                    }
                    return;
                  }
                  if (!rootContext.mounted) return;
                  showDirectionChoiceModal(
                    context: rootContext,
                    member: liveMember,
                    myLocation: appState.currentLocation,
                    onInAppDirections: () async {
                      if (appState.currentLocation == null) {
                        if (rootContext.mounted) {
                          ScaffoldMessenger.maybeOf(rootContext)?.showSnackBar(
                            const SnackBar(
                              content: Text(
                                'Vui lòng bật quyền truy cập vị trí để chỉ đường',
                              ),
                            ),
                          );
                        }
                        return;
                      }
                      final directionsService = DirectionsService();
                      final route = await directionsService.getRoute(
                        start: appState.currentLocation!,
                        destination: liveMember.location!,
                        targetMemberId: liveMember.id,
                        targetMemberName: liveMember.displayName,
                      );
                      appState.setDirectionRoute(route);
                      if (rootContext.mounted) {
                        Navigator.of(rootContext).popUntil((r) => r.isFirst);
                      }
                    },
                    onGoogleMapsDirections: () {
                      final directionsService = DirectionsService();
                      directionsService.openGoogleMaps(
                        destination: liveMember.location!,
                        origin: appState.currentLocation,
                        label: liveMember.displayName,
                      );
                    },
                  );
                },
              ),
              const _CupertinoRowDivider(),

              // 2. Thông tin thiết bị & GPS Anti-Spoofing
              _CupertinoListRow(
                leadingIcon: CupertinoIcons.device_phone_portrait,
                iconBgColor: const Color(0xFF007AFF),
                title: 'Thông tin thiết bị',
                subtitle: liveMember.isMocked
                    ? '⚠️ Phát hiện Fake GPS / Mock Location'
                    : _deviceSubtitle(),
                trailing: const Icon(
                  CupertinoIcons.chevron_forward,
                  size: 16,
                  color: Color(0xFFC7C7CC),
                ),
                onTap: () {
                  Navigator.of(context).pop();
                  WidgetsBinding.instance.addPostFrameCallback((_) {
                    if (!rootContext.mounted) return;
                    _showDeviceDetails(rootContext, liveMember);
                  });
                },
              ),
              const _CupertinoRowDivider(),

              // 3. Ngắt kết nối bảo mật (khóa nếu đang bị Phụ huynh giám hộ)
              _CupertinoListRow(
                leadingIcon: CupertinoIcons.person_badge_minus,
                iconBgColor: isGuardedByMember
                    ? const Color(0xFF94A3B8)
                    : const Color(0xFFFF3B30),
                title: 'Ngắt kết nối bảo mật',
                titleColor: isGuardedByMember
                    ? const Color(0xFF94A3B8)
                    : const Color(0xFFFF3B30),
                subtitle: isGuardedByMember
                    ? '🔒 Bị khóa khi đang được Bố/Mẹ giám hộ'
                    : 'Thu hồi khóa vị trí & kênh chat E2EE',
                trailing: const Icon(
                  CupertinoIcons.chevron_forward,
                  size: 16,
                  color: Color(0xFFC7C7CC),
                ),
                onTap: () {
                  if (isGuardedByMember) {
                    ScaffoldMessenger.maybeOf(context)?.showSnackBar(
                      const SnackBar(
                        content: Text(
                          '🔒 Không thể tự ngắt kết nối với Phụ huynh đang giám hộ',
                        ),
                        backgroundColor: Color(0xFFD97706),
                      ),
                    );
                    return;
                  }
                  Navigator.of(context).pop();
                  WidgetsBinding.instance.addPostFrameCallback((_) {
                    if (!rootContext.mounted) return;
                    _confirmDisconnect(rootContext, appState, liveMember);
                  });
                },
              ),
            ],
          ),
        );
      },
    );
  }
}

/// Dòng cấu hình quan hệ, giám hộ và vùng an toàn E2EE.
class _GuardianSafeZoneSection extends StatefulWidget {
  const _GuardianSafeZoneSection({
    required this.member,
    required this.appState,
    required this.rootContext,
  });
  final FamilyMemberItem member;
  final AppState appState;
  final BuildContext rootContext;

  @override
  State<_GuardianSafeZoneSection> createState() =>
      _GuardianSafeZoneSectionState();
}

class _GuardianSafeZoneSectionState extends State<_GuardianSafeZoneSection> {
  static const _relations = [
    'Người thân',
    'Con',
    'Con trai',
    'Con gái',
    'Bố',
    'Mẹ',
    'Bố/Mẹ',
    'Ông',
    'Bà',
    'Ông/Bà',
    'Cháu',
    'Vợ',
    'Chồng',
    'Anh',
    'Chị',
    'Anh/Chị',
    'Em',
    'Khác',
  ];

  static bool _isNonGuardianRelation(String rel) =>
      rel == 'Người thân' || rel == 'Khác';

  static bool _isChildRelation(String rel) =>
      rel == 'Con' || rel == 'Con trai' || rel == 'Con gái';

  late String _relation =
      (widget.member.relation.isNotEmpty &&
          widget.member.relation != 'Bạn bè' &&
          widget.member.relation != 'Bạn thân')
      ? widget.member.relation
      : 'Người thân';
  late bool _isGuardian = widget.member.isGuardian;
  late bool _alertEnabled = widget.member.alertEnabled;
  bool _saving = false;
  bool _requestingGuardian = false;
  bool _revokingGuardian = false;
  String? _lastError;
  String? _lastSuccess;
  Timer? _successTimer;

  @override
  void initState() {
    super.initState();
    final live =
        widget.appState.findMemberById(widget.member.id) ?? widget.member;
    _relation =
        (live.relation.isNotEmpty &&
            live.relation != 'Bạn bè' &&
            live.relation != 'Bạn thân')
        ? live.relation
        : 'Người thân';
    _isGuardian = live.isGuardian;
    _alertEnabled = live.alertEnabled;
  }

  @override
  void dispose() {
    _successTimer?.cancel();
    super.dispose();
  }

  void _showInlineSuccess(String msg) {
    if (!mounted) return;
    setState(() {
      _lastSuccess = msg;
      _lastError = null;
    });
    _successTimer?.cancel();
    _successTimer = Timer(const Duration(seconds: 4), () {
      if (!mounted) return;
      setState(() {
        _lastSuccess = null;
      });
    });
  }

  void _clearInlineSuccess() {
    _successTimer?.cancel();
    _lastSuccess = null;
  }

  void _showSafeSnackBar(SnackBar snackBar) {
    if (mounted) {
      final messenger = ScaffoldMessenger.maybeOf(context);
      if (messenger != null) {
        messenger.showSnackBar(snackBar);
        return;
      }
    }
    if (widget.rootContext.mounted) {
      ScaffoldMessenger.maybeOf(widget.rootContext)?.showSnackBar(snackBar);
    }
  }

  Future<void> _saveRelationAndSettings() async {
    final api = widget.appState.apiClient;
    if (api == null) {
      if (!mounted) return;
      setState(() => _lastError = 'Chưa kết nối backend, không thể đồng bộ.');
      return;
    }
    setState(() {
      _saving = true;
      _lastError = null;
    });
    final effectiveGuardian = _isNonGuardianRelation(_relation)
        ? false
        : _isGuardian;
    final effectiveAlert = effectiveGuardian ? _alertEnabled : false;
    try {
      await widget.appState.updateMemberRelationSettings(
        memberUid: widget.member.id,
        relation: _relation,
        isGuardian: effectiveGuardian,
        alertEnabled: effectiveAlert,
      );
      if (!mounted) return;
      setState(() {
        _saving = false;
        _isGuardian = effectiveGuardian;
        _alertEnabled = effectiveAlert;
        _lastError = null;
      });
      _showInlineSuccess('Đã lưu mối quan hệ "$_relation" thành công!');
      _showSafeSnackBar(
        SnackBar(
          content: Text('Đã lưu mối quan hệ "$_relation"'),
          backgroundColor: const Color(0xFF2E7D32),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _lastError = 'Lỗi lưu cấu hình: $e';
      });
    }
  }

  Future<void> _openAddOrEditZone(
    FamilyMemberItem liveMember, {
    String initialZoneType = 'home',
    Geofence? existingZone,
  }) async {
    final picked = await showSafeZonePickerSheet(
      context: context,
      targetName: liveMember.displayName,
      initialCenter: existingZone?.center,
      targetMemberLocation: liveMember.location,
      myLocation: widget.appState.currentLocation,
      initialName: existingZone?.name ?? '',
      initialZoneType: existingZone?.zoneType ?? initialZoneType,
      initialRadiusKm: existingZone?.effectiveRadiusKm ?? 1.0,
    );
    if (picked == null || !mounted) return;
    setState(() {
      _saving = true;
      _lastError = null;
    });
    try {
      if (!_isGuardian) {
        _isGuardian = true;
        _alertEnabled = true;
        await widget.appState.updateMemberRelationSettings(
          memberUid: liveMember.id,
          relation: _relation,
          isGuardian: true,
          alertEnabled: true,
        );
      }
      await widget.appState.saveGuardianSafeZone(
        targetUid: liveMember.id,
        zoneName: picked.name,
        zoneType: picked.zoneType,
        lat: picked.center.latitude,
        lng: picked.center.longitude,
        radiusKm: picked.radiusKm,
        maxOutsideMinutes: picked.maxOutsideMinutes,
        zoneId: existingZone?.id,
        isActive: existingZone?.isEnabled ?? true,
      );
      if (!mounted) return;
      setState(() => _saving = false);
      _showInlineSuccess(
        'Đã lưu vùng an toàn "${picked.name}" (${picked.radiusKm.toStringAsFixed(1)} km)!',
      );
      _showSafeSnackBar(
        SnackBar(
          content: Text(
            '✅ Đã lưu vùng "${picked.name}" (${picked.radiusKm.toStringAsFixed(1)} km) mã hóa E2EE',
          ),
          backgroundColor: const Color(0xFF2E7D32),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _lastError = 'Không thể lưu vùng an toàn: $e';
      });
    }
  }

  Future<void> _sendGuardianRequest(FamilyMemberItem liveMember) async {
    if (liveMember.isGuardedByMember) {
      setState(() {
        _lastError =
            'Không thể gửi yêu cầu giám hộ ngược lại cho ${liveMember.displayName} khi người này đang giám hộ bạn.';
      });
      return;
    }
    setState(() {
      _requestingGuardian = true;
      _lastError = null;
    });
    try {
      await widget.appState.updateMemberRelationSettings(
        memberUid: liveMember.id,
        relation: _relation,
        isGuardian: true,
        alertEnabled: _alertEnabled,
      );
      await widget.appState.requestGuardianRole(liveMember.id);
      if (!mounted) return;
      setState(() {
        _requestingGuardian = false;
        _isGuardian = true;
        _lastError = null;
      });
      _showInlineSuccess(
        'Đã gửi yêu cầu khóa giám hộ tới ${liveMember.displayName}!',
      );
      _showSafeSnackBar(
        SnackBar(
          content: Text(
            'Đã gửi yêu cầu khóa Giám hộ tới ${liveMember.displayName}. Hãy bấm "Chấp nhận giám hộ" trên máy ${liveMember.displayName}.',
          ),
          backgroundColor: const Color(0xFF007AFF),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _requestingGuardian = false;
        _lastError = 'Gửi yêu cầu thất bại: $e';
      });
    }
  }

  Future<void> _confirmAndRevokeGuardian(FamilyMemberItem liveMember) async {
    final isPending =
        !liveMember.outgoingGuardianLocked &&
        liveMember.outgoingGuardianStatus == 'pending';
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(
          isPending ? 'Hủy yêu cầu giám hộ?' : 'Hủy tư cách người giám hộ?',
        ),
        content: Text(
          isPending
              ? 'Bạn muốn hủy yêu cầu khóa giám hộ đã gửi tới ${liveMember.displayName}?'
              : 'Bạn sẽ ngừng làm người giám hộ của ${liveMember.displayName}. '
                    'Khóa vị trí và các vùng an toàn bạn đã thiết lập cho ${liveMember.displayName} '
                    'sẽ được gỡ bỏ để ${liveMember.displayName} tự quản lý quyền chia sẻ vị trí.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('Giữ nguyên'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: const Color(0xFFDC2626),
            ),
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: Text(isPending ? 'Hủy yêu cầu' : 'Xác nhận hủy'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;

    setState(() {
      _revokingGuardian = true;
      _lastError = null;
    });
    try {
      await widget.appState.revokeGuardianRole(liveMember.id);
      if (!mounted) return;
      setState(() {
        _revokingGuardian = false;
        _isGuardian = false;
        _alertEnabled = false;
        _lastError = null;
      });
      final msg = isPending
          ? 'Đã hủy yêu cầu giám hộ gửi tới ${liveMember.displayName}.'
          : 'Đã hủy tư cách người giám hộ cho ${liveMember.displayName}.';
      _showInlineSuccess(msg);
      _showSafeSnackBar(
        SnackBar(content: Text(msg), backgroundColor: const Color(0xFF2E7D32)),
      );
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _revokingGuardian = false;
        _lastError = 'Không thể hủy tư cách người giám hộ: $e';
      });
    }
  }

  IconData _zoneIcon(String zoneType) => switch (zoneType) {
    'home' => Icons.home_rounded,
    'school' => Icons.school_rounded,
    _ => Icons.location_on_rounded,
  };

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: widget.appState,
      builder: (context, _) {
        final liveMember =
            widget.appState.findMemberById(widget.member.id) ?? widget.member;
        final isRelativeMode = _isNonGuardianRelation(_relation);
        final myUid = widget.appState.currentUserUid;
        final memberZones = widget.appState.safeZonesForMember(liveMember.id);
        final zonesForMeByThisParent = widget.appState.guardianSafeZones
            .where(
              (z) => z.targetUid == myUid && z.guardianUid == liveMember.id,
            )
            .toList();

        return Padding(
          padding: const EdgeInsets.only(top: 10),
          child: Material(
            color: Colors.white,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(16),
              side: const BorderSide(color: Color(0xFFE5E5EA)),
            ),
            clipBehavior: Clip.antiAlias,
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Center(
                    child: Text(
                      'Mối quan hệ & Vùng an toàn',
                      style: TextStyle(
                        fontWeight: FontWeight.w700,
                        fontSize: 15,
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),
                  DropdownButtonFormField<String>(
                    initialValue: _relations.contains(_relation)
                        ? _relation
                        : 'Người thân',
                    decoration: const InputDecoration(
                      labelText: 'Mối quan hệ với tôi',
                      border: OutlineInputBorder(),
                      isDense: true,
                    ),
                    items: _relations
                        .map((r) => DropdownMenuItem(value: r, child: Text(r)))
                        .toList(),
                    onChanged: (v) {
                      _clearInlineSuccess();
                      final next = v ?? 'Người thân';
                      setState(() {
                        _relation = next;
                        if (_isNonGuardianRelation(next)) {
                          _isGuardian = false;
                          _alertEnabled = false;
                        } else if (_isChildRelation(next)) {
                          _isGuardian = true;
                          _alertEnabled = true;
                        }
                      });
                    },
                  ),
                  const SizedBox(height: 10),

                  if (isRelativeMode) ...[
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: const Color(0xFFF8FAFC),
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: const Color(0xFFE2E8F0)),
                      ),
                      child: const Row(
                        children: [
                          Icon(
                            Icons.info_outline_rounded,
                            size: 18,
                            color: Color(0xFF64748B),
                          ),
                          SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              'Quan hệ người thân không cần kiểm soát vùng an toàn. Đôi bên có thể bật/tắt quyền xem vị trí ở mục phía trên.',
                              style: TextStyle(
                                fontSize: 12,
                                color: Color(0xFF475569),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ] else ...[
                    if (liveMember.isGuardedByMember &&
                        zonesForMeByThisParent.isNotEmpty) ...[
                      Container(
                        width: double.infinity,
                        margin: const EdgeInsets.only(bottom: 10),
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(
                          color: const Color(0xFFEFF6FF),
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(color: const Color(0xFFBFDBFE)),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              '🔒 Vùng an toàn do ${liveMember.displayName} thiết lập cho bạn:',
                              style: const TextStyle(
                                fontSize: 12.5,
                                fontWeight: FontWeight.w700,
                                color: Color(0xFF1D4ED8),
                              ),
                            ),
                            const SizedBox(height: 6),
                            ...zonesForMeByThisParent.map(
                              (z) => Padding(
                                padding: const EdgeInsets.only(bottom: 4),
                                child: Row(
                                  children: [
                                    Icon(
                                      _zoneIcon(z.zoneType),
                                      size: 16,
                                      color: const Color(0xFF2563EB),
                                    ),
                                    const SizedBox(width: 6),
                                    Expanded(
                                      child: Text(
                                        '${z.name} • Bán kính ${z.effectiveRadiusKm.toStringAsFixed(1)} km',
                                        style: const TextStyle(fontSize: 12.5),
                                      ),
                                    ),
                                    Text(
                                      z.isInside ? 'Trong vùng' : 'Ngoài vùng',
                                      style: TextStyle(
                                        fontSize: 11.5,
                                        fontWeight: FontWeight.w600,
                                        color: z.isInside
                                            ? const Color(0xFF16A34A)
                                            : const Color(0xFFD97706),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],

                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      title: const Text('Tôi là người giám hộ'),
                      subtitle: const Text(
                        'Nhận cảnh báo khi rời khỏi vùng an toàn (km)',
                      ),
                      value: _isGuardian,
                      onChanged: (v) {
                        _clearInlineSuccess();
                        setState(() {
                          _isGuardian = v;
                          if (v) _alertEnabled = true;
                        });
                      },
                      activeThumbColor: const Color(0xFF34C759),
                    ),

                    if (_isGuardian) ...[
                      SwitchListTile(
                        contentPadding: EdgeInsets.zero,
                        title: const Text('Bật cảnh báo rời vùng'),
                        value: _alertEnabled,
                        onChanged: (v) {
                          _clearInlineSuccess();
                          setState(() => _alertEnabled = v);
                        },
                        activeThumbColor: const Color(0xFF007AFF),
                      ),

                      // Trạng thái khóa giám hộ (chống Con tự tắt chia sẻ vị trí)
                      Container(
                        width: double.infinity,
                        padding: const EdgeInsets.all(10),
                        margin: const EdgeInsets.only(bottom: 10),
                        decoration: BoxDecoration(
                          color: liveMember.outgoingGuardianLocked
                              ? const Color(0xFFECFDF5)
                              : const Color(0xFFFFFBEB),
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(
                            color: liveMember.outgoingGuardianLocked
                                ? const Color(0xFFA7F3D0)
                                : const Color(0xFFFDE68A),
                          ),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Icon(
                                  liveMember.outgoingGuardianLocked
                                      ? Icons.verified_user_rounded
                                      : Icons.lock_clock_rounded,
                                  size: 18,
                                  color: liveMember.outgoingGuardianLocked
                                      ? const Color(0xFF059669)
                                      : const Color(0xFFD97706),
                                ),
                                const SizedBox(width: 6),
                                Expanded(
                                  child: Text(
                                    liveMember.outgoingGuardianLocked
                                        ? 'Đã khóa giám hộ (${liveMember.displayName} không thể tắt chia sẻ vị trí hoặc tự hủy giám hộ)'
                                        : (liveMember.outgoingGuardianStatus ==
                                                  'pending'
                                              ? 'Đang chờ ${liveMember.displayName} xác nhận giám hộ'
                                              : 'Chưa khóa quyền giám hộ trên máy ${liveMember.displayName}'),
                                    style: TextStyle(
                                      fontSize: 12,
                                      fontWeight: FontWeight.w600,
                                      color: liveMember.outgoingGuardianLocked
                                          ? const Color(0xFF065F46)
                                          : const Color(0xFF92400E),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                            if (!liveMember.outgoingGuardianLocked) ...[
                              const SizedBox(height: 8),
                              SizedBox(
                                width: double.infinity,
                                child: OutlinedButton.icon(
                                  icon: const Icon(
                                    Icons.lock_outline_rounded,
                                    size: 16,
                                  ),
                                  label: Text(
                                    _requestingGuardian
                                        ? 'Đang gửi yêu cầu...'
                                        : (liveMember.outgoingGuardianStatus ==
                                                  'pending'
                                              ? 'Gửi lại yêu cầu khóa giám hộ'
                                              : 'Gửi yêu cầu khóa giám hộ'),
                                    style: const TextStyle(
                                      fontSize: 12.5,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                  onPressed:
                                      (_requestingGuardian ||
                                          liveMember.isGuardedByMember)
                                      ? null
                                      : () => _sendGuardianRequest(liveMember),
                                ),
                              ),
                              if (liveMember.outgoingGuardianStatus ==
                                  'pending') ...[
                                const SizedBox(height: 6),
                                SizedBox(
                                  width: double.infinity,
                                  child: OutlinedButton.icon(
                                    icon: const Icon(
                                      Icons.close_rounded,
                                      size: 16,
                                    ),
                                    label: Text(
                                      _revokingGuardian
                                          ? 'Đang hủy yêu cầu...'
                                          : 'Hủy yêu cầu giám hộ',
                                      style: const TextStyle(
                                        fontSize: 12.5,
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                    style: OutlinedButton.styleFrom(
                                      foregroundColor: const Color(0xFFDC2626),
                                      side: const BorderSide(
                                        color: Color(0xFFFCA5A5),
                                      ),
                                    ),
                                    onPressed: _revokingGuardian
                                        ? null
                                        : () => _confirmAndRevokeGuardian(
                                            liveMember,
                                          ),
                                  ),
                                ),
                              ],
                            ] else ...[
                              const SizedBox(height: 8),
                              SizedBox(
                                width: double.infinity,
                                child: OutlinedButton.icon(
                                  icon: const Icon(
                                    Icons.lock_open_rounded,
                                    size: 16,
                                  ),
                                  label: Text(
                                    _revokingGuardian
                                        ? 'Đang hủy tư cách giám hộ...'
                                        : 'Hủy tư cách người giám hộ',
                                    style: const TextStyle(
                                      fontSize: 12.5,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                  style: OutlinedButton.styleFrom(
                                    foregroundColor: const Color(0xFFDC2626),
                                    side: const BorderSide(
                                      color: Color(0xFFFCA5A5),
                                    ),
                                  ),
                                  onPressed: _revokingGuardian
                                      ? null
                                      : () => _confirmAndRevokeGuardian(
                                          liveMember,
                                        ),
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),

                      // Danh sách các vùng an toàn đã cấu hình cho thành viên này (Nhà, Trường học...)
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Text(
                            'Vị trí an toàn (${memberZones.length})',
                            style: const TextStyle(
                              fontWeight: FontWeight.w700,
                              fontSize: 13.5,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      Wrap(
                        spacing: 6,
                        runSpacing: 6,
                        children: [
                          ActionChip(
                            avatar: const Icon(
                              Icons.home_rounded,
                              size: 16,
                              color: Color(0xFF007AFF),
                            ),
                            label: const Text(
                              '+ Nhà',
                              style: TextStyle(fontSize: 12),
                            ),
                            onPressed: _saving
                                ? null
                                : () => _openAddOrEditZone(
                                    liveMember,
                                    initialZoneType: 'home',
                                  ),
                          ),
                          ActionChip(
                            avatar: const Icon(
                              Icons.school_rounded,
                              size: 16,
                              color: Color(0xFF2563EB),
                            ),
                            label: const Text(
                              '+ Trường học',
                              style: TextStyle(fontSize: 12),
                            ),
                            onPressed: _saving
                                ? null
                                : () => _openAddOrEditZone(
                                    liveMember,
                                    initialZoneType: 'school',
                                  ),
                          ),
                          ActionChip(
                            avatar: const Icon(
                              Icons.add_location_alt_rounded,
                              size: 16,
                              color: Color(0xFF34C759),
                            ),
                            label: const Text(
                              '+ Thêm vị trí',
                              style: TextStyle(fontSize: 12),
                            ),
                            onPressed: _saving
                                ? null
                                : () => _openAddOrEditZone(
                                    liveMember,
                                    initialZoneType: 'custom',
                                  ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      if (memberZones.isEmpty)
                        const Padding(
                          padding: EdgeInsets.symmetric(vertical: 6),
                          child: Text(
                            'Chưa có vùng an toàn nào. Nhấn "+ Nhà" hoặc "+ Trường học" để chọn trên bản đồ.',
                            style: TextStyle(
                              fontSize: 12,
                              color: Color(0xFF8E8E93),
                            ),
                          ),
                        )
                      else
                        ...memberZones.map(
                          (z) => Container(
                            margin: const EdgeInsets.only(bottom: 6),
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 6,
                            ),
                            decoration: BoxDecoration(
                              color: const Color(0xFFF8FAFC),
                              borderRadius: BorderRadius.circular(12),
                              border: Border.all(
                                color: const Color(0xFFE2E8F0),
                              ),
                            ),
                            child: Row(
                              children: [
                                Icon(
                                  _zoneIcon(z.zoneType),
                                  size: 18,
                                  color: const Color(0xFF007AFF),
                                ),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: InkWell(
                                    onTap: () => _openAddOrEditZone(
                                      liveMember,
                                      existingZone: z,
                                    ),
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          z.name,
                                          style: const TextStyle(
                                            fontWeight: FontWeight.w600,
                                            fontSize: 13,
                                          ),
                                        ),
                                        Text(
                                          'Bán kính ${z.effectiveRadiusKm.toStringAsFixed(1)} km • Nhấn để sửa',
                                          style: const TextStyle(
                                            fontSize: 11.5,
                                            color: Color(0xFF64748B),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                                Switch.adaptive(
                                  value: z.isEnabled,
                                  onChanged: (v) => widget.appState
                                      .toggleGuardianSafeZoneActive(z.id, v),
                                ),
                                IconButton(
                                  tooltip: 'Xóa vùng',
                                  icon: const Icon(
                                    CupertinoIcons.trash,
                                    size: 17,
                                    color: Color(0xFFFF3B30),
                                  ),
                                  onPressed: () => widget.appState
                                      .deleteGuardianSafeZone(z.id),
                                ),
                              ],
                            ),
                          ),
                        ),
                    ],
                  ],

                  if (_lastSuccess != null)
                    Container(
                      width: double.infinity,
                      margin: const EdgeInsets.only(bottom: 6),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 10,
                      ),
                      decoration: BoxDecoration(
                        color: const Color(0xFFECFDF5),
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: const Color(0xFF6EE7B7)),
                      ),
                      child: Row(
                        children: [
                          const Icon(
                            Icons.check_circle_rounded,
                            color: Color(0xFF059669),
                            size: 18,
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              _lastSuccess!,
                              style: const TextStyle(
                                color: Color(0xFF065F46),
                                fontSize: 12.5,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  if (_lastError != null) ...[
                    const SizedBox(height: 6),
                    Text(
                      _lastError!,
                      style: const TextStyle(
                        color: Color(0xFFFF3B30),
                        fontSize: 12,
                      ),
                    ),
                  ],
                  const SizedBox(height: 12),
                  SizedBox(
                    width: double.infinity,
                    child: FilledButton(
                      onPressed: _saving ? null : _saveRelationAndSettings,
                      style: FilledButton.styleFrom(
                        backgroundColor: const Color(0xFF007AFF),
                      ),
                      child: Text(
                        _saving ? 'Đang lưu…' : 'Lưu mối quan hệ & cài đặt',
                      ),
                    ),
                  ),
                  const SizedBox(height: 8),
                  Center(
                    child: TextButton(
                      key: const Key('member_action_sheet_close_secondary'),
                      onPressed: () => Navigator.of(context).pop(),
                      child: const Text('Đóng cửa sổ'),
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

/// Một dòng trong bảng Inset Grouped chuẩn iOS.
class _CupertinoListRow extends StatelessWidget {
  const _CupertinoListRow({
    required this.leadingIcon,
    required this.iconBgColor,
    required this.title,
    required this.subtitle,
    required this.trailing,
    this.titleColor,
    this.onTap,
  });

  final IconData leadingIcon;
  final Color iconBgColor;
  final String title;
  final String subtitle;
  final Widget trailing;
  final Color? titleColor;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final content = Padding(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      child: Row(
        children: [
          Container(
            width: 30,
            height: 30,
            decoration: BoxDecoration(
              color: iconBgColor,
              borderRadius: BorderRadius.circular(7),
            ),
            child: Icon(leadingIcon, color: Colors.white, size: 17),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  title,
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w600,
                    color: titleColor ?? const Color(0xFF1C1C1E),
                    letterSpacing: -0.3,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  subtitle,
                  style: const TextStyle(
                    fontSize: 12,
                    color: Color(0xFF8E8E93),
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          trailing,
        ],
      ),
    );

    if (onTap != null) {
      return CupertinoButton(
        padding: EdgeInsets.zero,
        onPressed: onTap,
        child: content,
      );
    }
    return content;
  }
}

/// Đường kẻ phân cách thụt lề chuẩn iOS (56dp indent).
class _CupertinoRowDivider extends StatelessWidget {
  const _CupertinoRowDivider();

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.only(left: 56),
      height: 0.5,
      color: const Color(0xFFE5E5EA),
    );
  }
}

/// Khởi tạo cuộc gọi thoại E2EE với thành viên rồi mở [CallScreen].
Future<void> _startSecureCall(
  BuildContext context,
  AppState appState,
  FamilyMemberItem member,
) async {
  final peerUid = member.id.trim();
  if (peerUid.isEmpty || !AppState.isUidLike(peerUid)) {
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text(
          'Chưa xác định được định danh bảo mật của thành viên này — '
          'không thể gọi thoại E2EE.',
        ),
        duration: Duration(seconds: 3),
      ),
    );
    return;
  }

  final session = await appState.startVoiceCall(
    receiverUid: peerUid,
    receiverName: member.displayName,
    receiverPhotoUrl: member.photoUrl,
  );

  if (session == null || !context.mounted) return;

  await Navigator.of(context).push(
    MaterialPageRoute(
      builder: (_) => CallScreen(session: session, isIncoming: false),
    ),
  );
}

/// Hộp thoại chi tiết GPS & pin theo phong cách [CupertinoAlertDialog].
Future<void> _showDeviceDetails(BuildContext context, FamilyMemberItem member) {
  final location = member.location;
  final battery = member.battery;

  return showCupertinoDialog<void>(
    context: context,
    builder: (dialogContext) => CupertinoAlertDialog(
      title: const Text('Thông tin thiết bị'),
      content: Padding(
        padding: const EdgeInsets.only(top: 12),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _DetailRow(
              label: 'Tọa độ GPS',
              value: location != null
                  ? '${location.latitude.toStringAsFixed(6)}, '
                        '${location.longitude.toStringAsFixed(6)}'
                  : 'Chưa có dữ liệu vị trí',
            ),
            _DetailRow(
              label: 'Mức pin',
              value: battery != null ? '$battery%' : 'Chưa có dữ liệu pin',
            ),
            _DetailRow(
              label: 'Xác thực GPS',
              value: member.isMocked
                  ? '⚠️ Phát hiện Fake GPS / Mock Location'
                  : '✅ GPS thực tế (Hợp lệ)',
            ),
            _DetailRow(
              label: 'Trạng thái',
              value: member.isAccepted
                  ? 'Đã kết nối bảo mật'
                  : 'Đang chờ phê duyệt',
            ),
            _DetailRow(label: 'Mã hóa', value: '🔒 E2EE X25519 / AES-256-GCM'),
          ],
        ),
      ),
      actions: [
        CupertinoDialogAction(
          onPressed: () => Navigator.of(dialogContext).pop(),
          child: const Text('Đóng'),
        ),
      ],
    ),
  );
}

class _DetailRow extends StatelessWidget {
  const _DetailRow({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 104,
            child: Text(
              label,
              style: const TextStyle(fontSize: 12.5, color: Color(0xFF8E8E93)),
            ),
          ),
          Expanded(
            child: Text(
              value,
              style: const TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w600,
                color: Color(0xFF1C1C1E),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Xác nhận ngắt kết nối bảo mật bằng [CupertinoAlertDialog].
Future<void> _confirmDisconnect(
  BuildContext context,
  AppState appState,
  FamilyMemberItem member,
) {
  return showCupertinoDialog<void>(
    context: context,
    builder: (dialogContext) => CupertinoAlertDialog(
      title: const Text('Ngắt kết nối thành viên'),
      content: Padding(
        padding: const EdgeInsets.only(top: 8),
        child: Text(
          'Bạn có chắc muốn xóa "${member.displayName}" (${member.relation}) '
          'khỏi vòng tròn gia đình?\n\n'
          'Sau khi xóa, ứng dụng sẽ thu hồi khóa chia sẻ vị trí và kênh chat '
          'bảo mật E2EE.',
        ),
      ),
      actions: [
        CupertinoDialogAction(
          onPressed: () => Navigator.of(dialogContext).pop(),
          child: const Text('Hủy'),
        ),
        CupertinoDialogAction(
          isDestructiveAction: true,
          onPressed: () {
            appState.removeFamilyMember(member.id);
            Navigator.of(dialogContext).pop();
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(
                content: Text('Đã ngắt kết nối với "${member.displayName}"'),
              ),
            );
          },
          child: const Text('Xác nhận xóa'),
        ),
      ],
    ),
  );
}
