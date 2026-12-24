import 'dart:async';

import 'package:sos_safe_family/core/backend_config.dart';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:sos_safe_family/core/app_state.dart';
import 'package:sos_safe_family/core/theme/app_colors.dart';
import 'package:sos_safe_family/core/theme/app_ui_kit.dart';
import 'package:sos_safe_family/data/models/geofence.dart';
import 'package:sos_safe_family/data/services/directions_service.dart';
import 'package:sos_safe_family/data/services/geofence_service.dart';
import 'package:sos_safe_family/presentation/screens/call_screen.dart';
import 'package:sos_safe_family/presentation/screens/family_chat_screen.dart';
import 'package:sos_safe_family/presentation/widgets/direction_choice_modal.dart';
import 'package:sos_safe_family/presentation/widgets/nickname_dialog.dart';
import 'package:sos_safe_family/presentation/widgets/safe_zone_picker_sheet.dart';

/// Màn hình Chi tiết thành viên, thiết kế theo phong cách tối giản.
class MemberDetailScreen extends StatefulWidget {
  const MemberDetailScreen({super.key, required this.member});

  final FamilyMemberItem member;

  @override
  State<MemberDetailScreen> createState() => _MemberDetailScreenState();
}

class _MemberDetailScreenState extends State<MemberDetailScreen> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final appState = AppScope.maybeOf(context);
      if (appState != null &&
          widget.member.id.isNotEmpty &&
          widget.member.id != appState.currentUserUid) {
        unawaited(
          appState.recordLocationView(
            widget.member.id,
            accessType: 'map_view',
          ),
        );
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final member = widget.member;
    final appState = AppScope.of(context);
    final hasNickname =
        member.nickname != null && member.nickname!.trim().isNotEmpty;

    return Scaffold(
      backgroundColor: const Color(0xFFF2F2F7),
      appBar: AppBar(
        backgroundColor: const Color(0xFFF2F2F7),
        elevation: 0,
        scrolledUnderElevation: 0,
        leading: const BackButton(color: Color(0xFF007AFF)),
        title: const Text(
          'Thông tin thành viên',
          style: TextStyle(
            fontSize: 17,
            fontWeight: FontWeight.w600,
            color: Colors.black,
          ),
        ),
      ),
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 40),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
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
                  return Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      _CupertinoMemberHeader(member: live),
                      _OutsideSafeZoneAlertBanner(
                        appState: appState,
                        member: live,
                      ),
                    ],
                  );
                },
              ),
              const SizedBox(height: 18),

              // ---------- 2. QUICK ACTIONS ROW (4 circular buttons) ----------
              _CupertinoQuickActionsRow(
                member: member,
                hasNickname: hasNickname,
                onChat: () {
                  Navigator.of(context).push(
                    MaterialPageRoute(
                      builder: (_) => FamilyChatScreen(
                        memberName: member.displayName,
                        peerEmail: member.email,
                        memberId: member.id,
                        peerPhotoUrl: member.photoUrl,
                      ),
                    ),
                  );
                },
                onCall: () {
                  _startSecureCall(context, appState, member);
                },
                onLocate: (member.location != null && member.isSharing)
                    ? () {
                        Navigator.of(context).pop(); // Back to main screen
                        appState.focusLocation(
                          member.location!,
                          memberId: member.id,
                          isolateMember: true,
                        );
                      }
                    : () {
                        ScaffoldMessenger.of(context).showSnackBar(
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
                  showMemberNicknameDialog(context, appState, member);
                },
              ),
              const SizedBox(height: 18),

              // ---------- 3. INSET GROUPED SECTION (iOS Settings Style) ----------
              _CupertinoInsetGroupedSection(
                member: member,
                appState: appState,
                rootContext: context,
              ),
              const SizedBox(height: 10),
              _GuardianSafeZoneSection(
                member: member,
                appState: appState,
                rootContext: context,
              ),
            ],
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

/// Banner cảnh báo ngay đầu màn hình Thông tin thành viên khi Con/người được giám hộ
/// đang ở ngoài tất cả vùng an toàn đã kích hoạt.
class _OutsideSafeZoneAlertBanner extends StatelessWidget {
  const _OutsideSafeZoneAlertBanner({
    required this.appState,
    required this.member,
  });

  final AppState appState;
  final FamilyMemberItem member;

  @override
  Widget build(BuildContext context) {
    final loc = member.location;
    if (loc == null) return const SizedBox.shrink();
    final activeZones = appState
        .safeZonesForMember(member.id)
        .where((z) => z.isEnabled)
        .toList();
    if (activeZones.isEmpty) return const SizedBox.shrink();

    Geofence? nearestZone;
    double nearestDistKm = double.infinity;
    for (final z in activeZones) {
      final d = GeofenceService.distanceKm(loc, z);
      if (d <= z.effectiveRadiusKm) {
        // Đang ở trong ít nhất 1 vùng an toàn -> không cảnh báo rời vùng.
        return const SizedBox.shrink();
      }
      if (d < nearestDistKm) {
        nearestDistKm = d;
        nearestZone = z;
      }
    }
    if (nearestZone == null) return const SizedBox.shrink();

    return Container(
      width: double.infinity,
      margin: const EdgeInsets.only(top: 12),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: const Color(0xFFFEF2F2),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: const Color(0xFFFCA5A5), width: 1.2),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Icon(
            Icons.warning_amber_rounded,
            color: Color(0xFFDC2626),
            size: 22,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '${member.displayName} đang ở ngoài vùng an toàn!',
                  style: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w800,
                    color: Color(0xFF991B1B),
                  ),
                ),
                const SizedBox(height: 3),
                Text(
                  'Cách "${nearestZone.name}" ${nearestDistKm.toStringAsFixed(1)} km (giới hạn ${nearestZone.effectiveRadiusKm.toStringAsFixed(1)} km).',
                  style: const TextStyle(
                    fontSize: 12,
                    color: Color(0xFFB91C1C),
                  ),
                ),
                const SizedBox(height: 8),
                SizedBox(
                  height: 32,
                  child: FilledButton.icon(
                    onPressed: () {
                      Navigator.of(context).pop();
                      appState.focusLocation(
                        loc,
                        memberId: member.id,
                        isolateMember: true,
                      );
                    },
                    icon: const Icon(Icons.map_rounded, size: 15),
                    label: const Text(
                      'Xem vị trí & Bắt đầu đi',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    style: FilledButton.styleFrom(
                      backgroundColor: const Color(0xFFDC2626),
                      foregroundColor: Colors.white,
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(10),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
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
                    ? 'Bắt buộc chia sẻ (Đang được Bố/Mẹ giám hộ)'
                    : (liveMember.canViewMyLocation
                          ? 'Thành viên này có thể xem vị trí của bạn'
                          : 'Đã chặn thành viên này xem vị trí của bạn'),
                trailing: AppUiKit.adaptiveSwitch(
                  value: isGuardedByMember
                      ? true
                      : liveMember.canViewMyLocation,
                  onChanged: (value) async {
                    if (isGuardedByMember && !value) {
                      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
                        const SnackBar(
                          content: Row(
                            children: [
                              Icon(
                                Icons.lock_rounded,
                                color: Colors.white,
                                size: 18,
                              ),
                              SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  'Không thể tắt chia sẻ vị trí với Phụ huynh đang giám hộ',
                                ),
                              ),
                            ],
                          ),
                          backgroundColor: Color(0xFFD97706),
                        ),
                      );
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
                  if (liveMember.location == null || !liveMember.isSharing) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(
                        content: Text(
                          !liveMember.isSharing
                              ? '${liveMember.displayName} đang tạm dừng chia sẻ vị trí'
                              : '${liveMember.displayName} chưa có dữ liệu vị trí',
                        ),
                      ),
                    );
                    return;
                  }
                  showDirectionChoiceModal(
                    context: context,
                    member: liveMember,
                    myLocation: appState.currentLocation,
                    onInAppDirections: () async {
                      if (appState.currentLocation == null) {
                        if (!context.mounted) return;
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(
                            content: Text(
                              'Vui lòng bật quyền truy cập vị trí để chỉ đường',
                            ),
                          ),
                        );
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
                      if (context.mounted) {
                        Navigator.of(context).popUntil((r) => r.isFirst);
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
                    ? 'Phát hiện Fake GPS / Mock Location'
                    : _deviceSubtitle(),
                trailing: const Icon(
                  CupertinoIcons.chevron_forward,
                  size: 16,
                  color: Color(0xFFC7C7CC),
                ),
                onTap: () {
                  _showDeviceDetails(context, liveMember);
                },
              ),
              const _CupertinoRowDivider(),

              // 3. Ngắt kết nối bảo mật (khóa nếu đang bị Phụ huynh giám hộ)
              _CupertinoListRow(
                leadingIcon: isGuardedByMember
                    ? Icons.lock_rounded
                    : CupertinoIcons.person_badge_minus,
                iconBgColor: isGuardedByMember
                    ? const Color(0xFF94A3B8)
                    : const Color(0xFFFF3B30),
                title: 'Ngắt kết nối bảo mật',
                titleColor: isGuardedByMember
                    ? const Color(0xFF94A3B8)
                    : const Color(0xFFFF3B30),
                subtitle: isGuardedByMember
                    ? 'Bị khóa khi đang được Bố/Mẹ giám hộ'
                    : 'Thu hồi khóa vị trí & kênh chat E2EE',
                trailing: const Icon(
                  CupertinoIcons.chevron_forward,
                  size: 16,
                  color: Color(0xFFC7C7CC),
                ),
                onTap: () {
                  if (isGuardedByMember) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(
                        content: Row(
                          children: [
                            Icon(
                              Icons.lock_rounded,
                              color: Colors.white,
                              size: 18,
                            ),
                            SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                'Không thể tự ngắt kết nối với Phụ huynh đang giám hộ',
                              ),
                            ),
                          ],
                        ),
                        backgroundColor: Color(0xFFD97706),
                      ),
                    );
                    return;
                  }
                  _confirmDisconnect(context, appState, liveMember);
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
  late String _syncedMemberRelation = _relation;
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
    _syncedMemberRelation = _relation;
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
          content: Row(
            children: [
              const Icon(
                Icons.check_circle_rounded,
                color: Colors.white,
                size: 18,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Đã lưu vùng "${picked.name}" (${picked.radiusKm.toStringAsFixed(1)} km) mã hóa E2EE',
                ),
              ),
            ],
          ),
          backgroundColor: AppColors.safeGreen,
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
        final liveRel =
            (liveMember.relation.isNotEmpty &&
                liveMember.relation != 'Bạn bè' &&
                liveMember.relation != 'Bạn thân')
            ? liveMember.relation
            : 'Người thân';
        if (liveRel != _syncedMemberRelation) {
          _syncedMemberRelation = liveRel;
          _relation = liveRel;
        }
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

                  // Nếu thành viên này ĐANG giám hộ tôi -> luôn hiển thị thẻ khóa rõ ràng
                  // (kể cả khi chưa tạo vùng an toàn hay chọn quan hệ người thân).
                  // Người được giám hộ KHÔNG có nút hủy tư cách của Người giám hộ.
                  if (liveMember.isGuardedByMember) ...[
                    Container(
                      key: const Key('guarded_by_member_lock_card'),
                      width: double.infinity,
                      margin: const EdgeInsets.only(bottom: 10),
                      padding: const EdgeInsets.all(11),
                      decoration: BoxDecoration(
                        color: const Color(0xFFEFF6FF),
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: const Color(0xFF93C5FD)),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              const Icon(
                                Icons.verified_user_rounded,
                                size: 18,
                                color: Color(0xFF1D4ED8),
                              ),
                              const SizedBox(width: 6),
                              Expanded(
                                child: Text(
                                  '${liveMember.displayName} đang là Người giám hộ của bạn',
                                  style: const TextStyle(
                                    fontSize: 12.5,
                                    fontWeight: FontWeight.w700,
                                    color: Color(0xFF1D4ED8),
                                  ),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 4),
                          const Text(
                            'Bạn không thể tự hủy tư cách giám hộ, tắt chia sẻ vị trí hoặc ngắt kết nối. Chỉ người giám hộ mới có quyền hủy.',
                            style: TextStyle(
                              fontSize: 11.5,
                              color: Color(0xFF1E40AF),
                              height: 1.35,
                            ),
                          ),
                          if (zonesForMeByThisParent.isNotEmpty) ...[
                            const SizedBox(height: 8),
                            const Divider(height: 1, color: Color(0xFFBFDBFE)),
                            const SizedBox(height: 8),
                            Text(
                              'Vùng an toàn do ${liveMember.displayName} thiết lập:',
                              style: const TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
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
                        ],
                      ),
                    ),
                  ],

                  // Nếu TÔI đang là người giám hộ (hoặc đã gửi yêu cầu) cho thành viên này,
                  // luôn hiện khung quản lý & nút "Hủy tư cách người giám hộ" kể cả khi vừa đổi dropdown sang Người thân.
                  if (isRelativeMode &&
                      (liveMember.outgoingGuardianLocked ||
                          liveMember.outgoingGuardianStatus == 'pending')) ...[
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
                          Text(
                            liveMember.outgoingGuardianLocked
                                ? 'Bạn đang là Người giám hộ của ${liveMember.displayName}'
                                : 'Đang có yêu cầu giám hộ gửi tới ${liveMember.displayName}',
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                              color: liveMember.outgoingGuardianLocked
                                  ? const Color(0xFF065F46)
                                  : const Color(0xFF92400E),
                            ),
                          ),
                          const SizedBox(height: 8),
                          SizedBox(
                            width: double.infinity,
                            child: OutlinedButton.icon(
                              key: const Key('revoke_guardian_button'),
                              icon: const Icon(
                                Icons.lock_open_rounded,
                                size: 16,
                              ),
                              label: Text(
                                _revokingGuardian
                                    ? 'Đang hủy tư cách giám hộ...'
                                    : (liveMember.outgoingGuardianLocked
                                          ? 'Hủy tư cách người giám hộ'
                                          : 'Hủy yêu cầu giám hộ'),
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
                                  : () => _confirmAndRevokeGuardian(liveMember),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],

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
                    SwitchListTile.adaptive(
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
                      activeThumbColor: Colors.white,
                      activeTrackColor: AppUiKit.switchActiveColor,
                      inactiveThumbColor: Colors.white,
                      inactiveTrackColor: AppColors.borderLight,
                    ),

                    if (_isGuardian ||
                        liveMember.outgoingGuardianLocked ||
                        liveMember.outgoingGuardianStatus == 'pending') ...[
                      if (_isGuardian)
                        SwitchListTile.adaptive(
                          contentPadding: EdgeInsets.zero,
                          title: const Text('Bật cảnh báo rời vùng'),
                          value: _alertEnabled,
                          onChanged: (v) {
                            _clearInlineSuccess();
                            setState(() => _alertEnabled = v);
                          },
                          activeThumbColor: Colors.white,
                          activeTrackColor: AppUiKit.switchActiveColor,
                          inactiveThumbColor: Colors.white,
                          inactiveTrackColor: AppColors.borderLight,
                        ),

                      // Trạng thái khóa giám hộ (chống Con tự tắt chia sẻ vị trí; chỉ Người giám hộ được hủy)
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
                                    key: const Key(
                                      'cancel_guardian_request_button',
                                    ),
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
                                  key: const Key('revoke_guardian_button'),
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
                        ...memberZones.map((z) {
                          final memberLoc = liveMember.location;
                          final distKm = memberLoc != null
                              ? GeofenceService.distanceKm(memberLoc, z)
                              : null;
                          final isOutside =
                              z.isEnabled &&
                              distKm != null &&
                              distKm > z.effectiveRadiusKm;
                          final isInside =
                              z.isEnabled &&
                              distKm != null &&
                              distKm <= z.effectiveRadiusKm;
                          return Container(
                            margin: const EdgeInsets.only(bottom: 6),
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 8,
                            ),
                            decoration: BoxDecoration(
                              color: isOutside
                                  ? const Color(0xFFFEF2F2)
                                  : const Color(0xFFF8FAFC),
                              borderRadius: BorderRadius.circular(12),
                              border: Border.all(
                                color: isOutside
                                    ? const Color(0xFFFCA5A5)
                                    : const Color(0xFFE2E8F0),
                              ),
                            ),
                            child: Row(
                              children: [
                                Icon(
                                  isOutside
                                      ? Icons.warning_amber_rounded
                                      : _zoneIcon(z.zoneType),
                                  size: 18,
                                  color: isOutside
                                      ? const Color(0xFFDC2626)
                                      : const Color(0xFF007AFF),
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
                                        Row(
                                          children: [
                                            Flexible(
                                              child: Text(
                                                z.name,
                                                style: const TextStyle(
                                                  fontWeight: FontWeight.w600,
                                                  fontSize: 13,
                                                ),
                                                overflow: TextOverflow.ellipsis,
                                              ),
                                            ),
                                            if (isOutside || isInside) ...[
                                              const SizedBox(width: 6),
                                              Container(
                                                padding:
                                                    const EdgeInsets.symmetric(
                                                      horizontal: 6,
                                                      vertical: 2,
                                                    ),
                                                decoration: BoxDecoration(
                                                  color: isOutside
                                                      ? const Color(0xFFFEE2E2)
                                                      : const Color(0xFFDCFCE7),
                                                  borderRadius:
                                                      BorderRadius.circular(6),
                                                ),
                                                child: Text(
                                                  isOutside
                                                      ? 'Ngoài vùng (${distKm.toStringAsFixed(1)} km)'
                                                      : 'Trong vùng (${distKm.toStringAsFixed(1)} km)',
                                                  style: TextStyle(
                                                    fontSize: 10.5,
                                                    fontWeight: FontWeight.w700,
                                                    color: isOutside
                                                        ? const Color(
                                                            0xFFB91C1C,
                                                          )
                                                        : const Color(
                                                            0xFF15803D,
                                                          ),
                                                  ),
                                                ),
                                              ),
                                            ],
                                          ],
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
                                AppUiKit.adaptiveSwitch(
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
                          );
                        }),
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
                  ? 'Phát hiện Fake GPS / Mock Location'
                  : 'GPS thực tế (Hợp lệ)',
              valueIcon: member.isMocked
                  ? Icons.warning_amber_rounded
                  : Icons.check_circle_rounded,
              valueColor: member.isMocked
                  ? AppColors.danger
                  : AppColors.safeGreen,
            ),
            _DetailRow(
              label: 'Trạng thái',
              value: member.isAccepted
                  ? 'Đã kết nối bảo mật'
                  : 'Đang chờ phê duyệt',
            ),
            const _DetailRow(
              label: 'Mã hóa',
              value: 'E2EE X25519 / AES-256-GCM',
              valueIcon: Icons.lock_rounded,
              valueColor: AppColors.safeGreen,
            ),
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
  const _DetailRow({
    required this.label,
    required this.value,
    this.valueIcon,
    this.valueColor,
  });

  final String label;
  final String value;
  final IconData? valueIcon;
  final Color? valueColor;

  @override
  Widget build(BuildContext context) {
    final textWidget = Text(
      value,
      style: TextStyle(
        fontSize: 12.5,
        fontWeight: FontWeight.w600,
        color: valueColor ?? const Color(0xFF1C1C1E),
      ),
    );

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
            child: valueIcon == null
                ? textWidget
                : Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Padding(
                        padding: const EdgeInsets.only(top: 1),
                        child: Icon(
                          valueIcon,
                          size: 14,
                          color: valueColor ?? const Color(0xFF1C1C1E),
                        ),
                      ),
                      const SizedBox(width: 4),
                      Expanded(child: textWidget),
                    ],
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
          onPressed: () async {
            Navigator.of(dialogContext).pop();
            try {
              await appState.removeFamilyMember(member.id);
              if (!context.mounted) return;
              ScaffoldMessenger.of(context).showSnackBar(
                SnackBar(
                  content: Text('Đã ngắt kết nối với "${member.displayName}"'),
                ),
              );
              if (Navigator.of(context).canPop()) {
                Navigator.of(context).pop();
              }
            } catch (e) {
              if (!context.mounted) return;
              ScaffoldMessenger.of(context).showSnackBar(
                SnackBar(
                  content: Text('Không thể ngắt kết nối: $e'),
                  backgroundColor: const Color(0xFFD32F2F),
                ),
              );
            }
          },
          child: const Text('Xác nhận xóa'),
        ),
      ],
    ),
  );
}
