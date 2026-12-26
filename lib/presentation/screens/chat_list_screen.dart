import 'package:flutter/material.dart';
import 'package:sos_safe_family/core/app_state.dart';
import 'package:sos_safe_family/core/theme/app_colors.dart';
import 'package:sos_safe_family/core/theme/pulse_art.dart';
import 'package:sos_safe_family/core/theme/app_ui_kit.dart';
import 'package:sos_safe_family/data/models/family.dart';
import 'package:sos_safe_family/presentation/screens/call_screen.dart';
import 'package:sos_safe_family/presentation/screens/family_alerts_screen.dart';
import 'package:sos_safe_family/presentation/screens/family_chat_screen.dart';
import 'package:sos_safe_family/presentation/screens/safety_timeline_screen.dart';
import 'package:sos_safe_family/presentation/widgets/family_widgets.dart';
import 'package:sos_safe_family/presentation/widgets/sensitive_access_gate.dart';

/// Tab Tin nhắn: cả nhà dùng chung một phòng chat nhóm gia đình.
///
/// Không còn tìm kiếm/danh sách hội thoại 1-1: một thẻ lớn mở phòng chat
/// nhóm, mục gọi nhanh & xem vị trí từng thành viên, và tối đa 3 thông
/// báo gia đình gần đây.
class ChatListScreen extends StatefulWidget {
  const ChatListScreen({super.key});

  @override
  State<ChatListScreen> createState() => _ChatListScreenState();
}

class _ChatListScreenState extends State<ChatListScreen> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) AppScope.read(context).refreshFamilyData();
    });
  }

  void _openGroupChat(BuildContext context, AppState state) {
    final family = state.myFamily;
    if (family == null) {
      state.setSelectedNavIndex(1);
      return;
    }
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => FamilyChatScreen.familyGroup(
          familyId: family.id,
          familyName: family.name,
        ),
      ),
    );
  }

  void _openDirectChat(BuildContext context, FamilyMember member) {
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => FamilyChatScreen(
          memberName: member.displayName,
          memberId: member.uid,
          peerEmail: member.email,
          peerPhotoUrl: member.photoUrl,
        ),
      ),
    );
  }

  Future<void> _startQuickCall(
    BuildContext context,
    AppState state,
    FamilyMember member,
  ) async {
    if (!AppState.isUidLike(member.uid)) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Chưa có UID bảo mật để thực hiện cuộc gọi'),
        ),
      );
      return;
    }
    try {
      final session = await state.startVoiceCall(
        receiverUid: member.uid,
        receiverName: member.displayName,
        receiverPhotoUrl: member.photoUrl,
      );
      if (!context.mounted || session == null) return;
      await Navigator.of(context).push(
        MaterialPageRoute(
          builder: (_) => CallScreen(session: session, isIncoming: false),
        ),
      );
    } catch (e) {
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Không thể thực hiện cuộc gọi: $e'),
          backgroundColor: AppColors.danger,
        ),
      );
    }
  }

  void _viewOnMap(
    BuildContext context,
    AppState state,
    FamilyMember member,
    FamilyMemberItem? presence,
  ) {
    final location = presence?.location;
    if (location != null && (presence?.isSharing ?? false)) {
      state.focusLocation(location, memberId: member.uid, isolateMember: false);
      return;
    }
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          member.signalLostSince != null
              ? '${member.displayName} đang mất tín hiệu định vị'
              : member.isGhost || (presence?.isGhost ?? false)
              ? '${member.displayName} đang tạm ẩn vị trí'
              : 'Chưa có vị trí của ${member.displayName} để xem trên bản đồ',
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final family = state.myFamily;
    final presenceByUid = {
      for (final item in state.familyMembers) item.id: item,
    };
    // Gọi nhanh/xem vị trí: thành viên gia đình trừ chính mình (nếu biết uid).
    final quickMembers =
        family?.members
            .where((member) => member.uid != state.currentUserUid)
            .toList(growable: false) ??
        const <FamilyMember>[];
    final recentAlerts = state.familyAlerts.take(3).toList(growable: false);

    final palette = AppPalette.of(context);
    return SensitiveAccessGate(
      title: 'Tin nhắn gia đình',
      child: Scaffold(
        backgroundColor: palette.background,
        body: SafeArea(
          bottom: false,
          child: RefreshIndicator(
            onRefresh: state.refreshFamilyData,
            child: ListView(
              physics: const AlwaysScrollableScrollPhysics(),
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 128),
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Tin nhắn',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 26,
                              fontWeight: FontWeight.w800,
                              color: palette.textPrimary,
                              letterSpacing: -0.4,
                              height: 1.15,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            'Phòng chat chung của cả nhà, mã hóa đầu cuối',
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 14,
                              color: palette.textSecondary,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 8),
                    AppUiKit.floatingCircleButton(
                      icon: Icons.person_add_alt_1_rounded,
                      tooltip: 'Thêm thành viên gia đình',
                      size: 46,
                      iconColor: palette.isDark
                          ? AppColors.lanternGold
                          : AppColors.nightBlue,
                      onTap: () => state.setSelectedNavIndex(1),
                    ),
                    const SizedBox(width: 8),
                    AppUiKit.floatingCircleButton(
                      icon: Icons.notifications_none_rounded,
                      tooltip: 'Thông báo & Nhật ký',
                      size: 46,
                      showDot: state.auditLogs.isNotEmpty,
                      onTap: () => Navigator.of(context).push(
                        MaterialPageRoute(
                          builder: (_) => const AuditLogScreen(),
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 18),
                if (family == null)
                  _NoFamilyEmpty(
                    onGoFamilyTab: () => state.setSelectedNavIndex(1),
                  )
                else ...[
                  _FamilyGroupCard(
                    state: state,
                    family: family,
                    onOpen: () => _openGroupChat(context, state),
                  ),
                  const SizedBox(height: 22),
                  SectionHeader(
                    'GỌI NHANH & XEM VỊ TRÍ',
                    padding: const EdgeInsets.fromLTRB(4, 0, 4, 10),
                    trailing: Text(
                      '${quickMembers.length} thành viên',
                      style: const TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w500,
                        color: AppColors.textSecondary,
                      ),
                    ),
                  ),
                  if (quickMembers.isEmpty)
                    const _EmptySectionCard(
                      icon: Icons.group_off_rounded,
                      title: 'Chưa có thành viên khác',
                      body: 'Thêm người thân bằng mã mời ở tab Gia đình để gọi nhanh và xem vị trí tại đây.',
                    )
                  else
                    for (final member in quickMembers) ...[
                      _QuickMemberCard(
                        member: member,
                        presence: presenceByUid[member.uid],
                        preview: state.getChatPreview(member.uid),
                        onChat: () => _openDirectChat(context, member),
                        onCall: () => _startQuickCall(context, state, member),
                        onLocate: () => _viewOnMap(
                          context,
                          state,
                          member,
                          presenceByUid[member.uid],
                        ),
                      ),
                      const SizedBox(height: 10),
                    ],
                  const SizedBox(height: 12),
                  SectionHeader(
                    'THÔNG BÁO GẦN ĐÂY',
                    padding: const EdgeInsets.fromLTRB(4, 0, 4, 10),
                    trailing: TextButton(
                      key: const Key('chat_recent_alerts_all_btn'),
                      onPressed: () => Navigator.of(context).push(
                        MaterialPageRoute(
                          builder: (_) => const FamilyAlertsScreen(),
                        ),
                      ),
                      child: const Text('Xem tất cả'),
                    ),
                  ),
                  if (recentAlerts.isEmpty)
                    const _EmptySectionCard(
                      icon: Icons.shield_rounded,
                      title: 'Chưa có thông báo nào',
                      body: 'Cảnh báo vùng an toàn, tín hiệu, việc nhà và SOS của gia đình sẽ hiện tại đây.',
                    )
                  else
                    for (final alert in recentAlerts) ...[
                      FamilyAlertTile(
                        key: Key('chat_recent_alert_${alert.id}'),
                        alert: alert,
                        childName: family
                            .memberByUid(alert.childUid)
                            ?.displayName,
                        unread: !alert.isReadBy(state.currentUserUid),
                        onTap: () => Navigator.of(context).push(
                          MaterialPageRoute(
                            builder: (_) => const FamilyAlertsScreen(),
                          ),
                        ),
                      ),
                      const SizedBox(height: 10),
                    ],
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Thẻ lớn phòng chat nhóm gia đình: tên gia đình, avatar thành viên,
/// tin nhắn gần nhất và nút mở phòng chat.
class _FamilyGroupCard extends StatelessWidget {
  const _FamilyGroupCard({
    required this.state,
    required this.family,
    required this.onOpen,
  });

  final AppState state;
  final Family family;
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) {
    final preview = state.familyGroupChatPreview;
    final unread = state.familyGroupUnreadCount;
    return Material(
      color: Colors.transparent,
      borderRadius: BorderRadius.circular(24),
      child: InkWell(
        key: const Key('chat_family_group_card'),
        borderRadius: BorderRadius.circular(24),
        onTap: onOpen,
        child: Container(
          clipBehavior: Clip.antiAlias,
          decoration: BoxDecoration(
            gradient: AppColors.heroGradient,
            borderRadius: BorderRadius.circular(24),
          ),
          child: Stack(
            children: [
              const Positioned.fill(child: CustomPaint(painter: PulseContours())),
              Padding(
                padding: const EdgeInsets.all(18),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Container(
                          width: 52,
                          height: 52,
                          decoration: BoxDecoration(
                            color: Colors.white.withValues(alpha: 0.14),
                            borderRadius: BorderRadius.circular(16),
                          ),
                          child: const Icon(
                            Icons.groups_rounded,
                            color: Colors.white,
                            size: 28,
                          ),
                        ),
                        const SizedBox(width: 14),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Text(
                                'Nhóm gia đình',
                                style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w800,
                                  letterSpacing: 0.4,
                                  color: Colors.white70,
                                ),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                family.name,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontSize: 20,
                                  fontWeight: FontWeight.w900,
                                  color: Colors.white,
                                ),
                              ),
                              const SizedBox(height: 3),
                              Text(
                                '${family.members.length} thành viên · '
                                '${family.parents.length} phụ huynh · '
                                '${family.children.length} con',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontSize: 12.5,
                                  color: Colors.white70,
                                ),
                              ),
                            ],
                          ),
                        ),
                        if (unread > 0)
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 8,
                              vertical: 3,
                            ),
                            decoration: BoxDecoration(
                              color: AppColors.danger,
                              borderRadius: BorderRadius.circular(999),
                            ),
                            child: Text(
                              unread > 99 ? '99+' : '$unread',
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 11,
                                fontWeight: FontWeight.w900,
                              ),
                            ),
                          ),
                      ],
                    ),
                    const SizedBox(height: 14),
                    Text(
                      preview != null && preview.lastMessageText.trim().isNotEmpty
                          ? preview.lastMessageText.trim()
                          : 'Cả nhà trò chuyện chung tại đây. Tin nhắn được mã hóa '
                                'đầu cuối, máy chủ chỉ thấy bản mã.',
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 13,
                        height: 1.4,
                        color: Colors.white70,
                      ),
                    ),
                    const SizedBox(height: 16),
                    Row(
                      children: [
                        _AvatarStack(members: family.members),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Align(
                            alignment: Alignment.centerRight,
                            child: FilledButton.icon(
                              key: const Key('chat_open_family_group_btn'),
                              onPressed: onOpen,
                              icon: const Icon(Icons.forum_rounded, size: 18),
                              label: const Text(
                                'Mở phòng chat',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                              style: FilledButton.styleFrom(
                                backgroundColor: Colors.white,
                                foregroundColor: AppColors.accentBlueDark,
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 16,
                                  vertical: 12,
                                ),
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(14),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Dải avatar chồng nhau của các thành viên trong gia đình.
class _AvatarStack extends StatelessWidget {
  const _AvatarStack({required this.members});

  final List<FamilyMember> members;

  @override
  Widget build(BuildContext context) {
    const maxShown = 5;
    const size = 36.0;
    const step = 26.0;
    final shown = members.take(maxShown).toList(growable: false);
    final extra = members.length - shown.length;
    final count = shown.length + (extra > 0 ? 1 : 0);
    if (count == 0) return const SizedBox.shrink();
    return SizedBox(
      width: size + (count - 1) * step,
      height: size,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          for (var i = 0; i < shown.length; i++)
            Positioned(
              left: i * step,
              child: Container(
                padding: const EdgeInsets.all(2),
                decoration: const BoxDecoration(
                  color: Colors.white,
                  shape: BoxShape.circle,
                ),
                child: FamilyAvatar(
                  name: shown[i].displayName,
                  photoUrl: shown[i].photoUrl,
                  size: size - 4,
                  isChild: shown[i].isChild,
                ),
              ),
            ),
          if (extra > 0)
            Positioned(
              left: shown.length * step,
              child: Container(
                width: size,
                height: size,
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: 0.22),
                  shape: BoxShape.circle,
                  border: Border.all(color: Colors.white, width: 2),
                ),
                alignment: Alignment.center,
                child: Text(
                  '+$extra',
                  style: const TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w900,
                    color: Colors.white,
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// Thẻ gọn từng thành viên: Nhắn tin riêng 1-1, Gọi thoại và Xem trên bản đồ.
class _QuickMemberCard extends StatelessWidget {
  const _QuickMemberCard({
    required this.member,
    required this.presence,
    required this.onChat,
    required this.onCall,
    required this.onLocate,
    this.preview,
  });

  final FamilyMember member;
  final FamilyMemberItem? presence;
  final ChatPreviewInfo? preview;
  final VoidCallback onChat;
  final VoidCallback onCall;
  final VoidCallback onLocate;

  String get _statusLabel {
    if (member.signalLostSince != null) return 'Mất tín hiệu';
    if (member.isGhost || (presence?.isGhost ?? false)) {
      return 'Đang ẩn vị trí';
    }
    if (presence == null) return 'Chưa có tín hiệu';
    if (presence!.isPending) return 'Đang chờ kết nối';
    if (presence!.isSharing || presence!.location != null) {
      return 'Đang chia sẻ vị trí';
    }
    return 'Chưa chia sẻ vị trí';
  }

  bool get _canLocate =>
      presence?.location != null && (presence?.isSharing ?? false);

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final battery = presence?.battery;
    final unread = preview?.unreadCount ?? 0;
    final lastText = preview?.lastMessageText.trim() ?? '';
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: palette.surface,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(
          color: unread > 0 ? AppColors.lanternGold : palette.border,
          width: unread > 0 ? 1.5 : 1.0,
        ),
        boxShadow: palette.cardShadow,
      ),
      child: Column(
        children: [
          InkWell(
            borderRadius: BorderRadius.circular(12),
            onTap: onChat,
            child: Row(
              children: [
                FamilyAvatar(
                  name: member.displayName,
                  photoUrl: member.photoUrl,
                  isChild: member.isChild,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              member.displayName,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 16,
                                fontWeight: FontWeight.w800,
                                color: palette.textPrimary,
                              ),
                            ),
                          ),
                          if (unread > 0)
                            Container(
                              margin: const EdgeInsets.only(right: 6),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 8,
                                vertical: 2,
                              ),
                              decoration: BoxDecoration(
                                color: AppColors.lanternGold,
                                borderRadius: BorderRadius.circular(999),
                              ),
                              child: Text(
                                unread > 99 ? '99+' : '$unread',
                                style: const TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w800,
                                  color: AppColors.nightBlue,
                                ),
                              ),
                            ),
                        ],
                      ),
                      const SizedBox(height: 3),
                      Text(
                        lastText.isNotEmpty
                            ? (preview!.isFromMe ? 'Bạn: $lastText' : lastText)
                            : [
                                member.subtitle,
                                _statusLabel,
                                if (battery != null)
                                  'Pin ${battery.clamp(0, 100)}%',
                              ].join(' · '),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 14,
                          fontWeight: unread > 0
                              ? FontWeight.w700
                              : FontWeight.w400,
                          color: unread > 0
                              ? palette.textPrimary
                              : palette.textSecondary,
                        ),
                      ),
                    ],
                  ),
                ),
                FamilyRoleChip(role: member.role),
              ],
            ),
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                flex: 5,
                child: Tooltip(
                  message: 'Nhắn tin riêng',
                  child: FilledButton.icon(
                    key: Key('chat_dm_${member.uid}'),
                    onPressed: onChat,
                    icon: const Icon(Icons.chat_bubble_rounded, size: 17),
                    label: const Text(
                      'Nhắn tin',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    style: FilledButton.styleFrom(
                      backgroundColor: palette.isDark
                          ? AppColors.lanternGold
                          : AppColors.nightBlue,
                      foregroundColor: palette.isDark
                          ? AppColors.nightBlue
                          : Colors.white,
                      elevation: 0,
                      minimumSize: const Size(0, 46),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 10,
                      ),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(14),
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 6),
              Expanded(
                flex: 4,
                child: Tooltip(
                  message: 'Gọi thoại',
                  child: FilledButton.icon(
                    key: Key('chat_call_${member.uid}'),
                    onPressed: onCall,
                    icon: const Icon(Icons.call_rounded, size: 17),
                    label: const Text(
                      'Gọi',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    style: FilledButton.styleFrom(
                      backgroundColor: palette.safeBg,
                      foregroundColor: palette.safe,
                      elevation: 0,
                      minimumSize: const Size(0, 46),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 10,
                      ),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(14),
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 6),
              Expanded(
                flex: 4,
                child: Tooltip(
                  message: 'Xem trên bản đồ',
                  child: OutlinedButton.icon(
                    key: Key('chat_locate_${member.uid}'),
                    onPressed: onLocate,
                    icon: const Icon(Icons.location_on_rounded, size: 17),
                    label: const Text(
                      'Vị trí',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    style: OutlinedButton.styleFrom(
                      foregroundColor: _canLocate
                          ? palette.textPrimary
                          : palette.textSecondary,
                      backgroundColor: palette.background,
                      side: BorderSide(color: palette.border),
                      minimumSize: const Size(0, 46),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 10,
                      ),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(14),
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// Chưa có gia đình: empty state ấm áp phong cách Ngọn đèn nhà.
class _NoFamilyEmpty extends StatelessWidget {
  const _NoFamilyEmpty({required this.onGoFamilyTab});

  final VoidCallback onGoFamilyTab;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 34),
      decoration: BoxDecoration(
        color: palette.surface,
        borderRadius: BorderRadius.circular(AppColors.cardRadius),
        border: Border.all(color: palette.border),
        boxShadow: palette.cardShadow,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const FamilyOrbit(icon: Icons.forum_rounded),
          const SizedBox(height: 16),
          Text(
            'Chưa có nhà',
            style: TextStyle(
              fontSize: 19,
              fontWeight: FontWeight.w800,
              color: palette.textPrimary,
            ),
          ),
          const SizedBox(height: 8),
          Text(
            'Tạo nhà hoặc nhập mã mời 6 số ở tab Gia đình để mở phòng chat chung của cả nhà.',
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 14.5,
              color: palette.textSecondary,
              height: 1.45,
            ),
          ),
          const SizedBox(height: 20),
          FilledButton.icon(
            key: const Key('chat_go_family_tab_btn'),
            onPressed: onGoFamilyTab,
            icon: const Icon(Icons.home_rounded),
            label: const Text('Tạo nhà hoặc nhập mã mời'),
            style: FilledButton.styleFrom(
              backgroundColor: AppColors.accentBlue,
              foregroundColor: Colors.white,
              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(16),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _EmptySectionCard extends StatelessWidget {
  const _EmptySectionCard({
    required this.icon,
    required this.title,
    required this.body,
  });

  final IconData icon;
  final String title;
  final String body;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    return Container(
      padding: const EdgeInsets.all(22),
      decoration: BoxDecoration(
        color: palette.surface,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: palette.border),
      ),
      child: Column(
        children: [
          Icon(
            icon,
            size: 36,
            color: palette.isDark ? AppColors.lanternGold : AppColors.nightBlue,
          ),
          const SizedBox(height: 10),
          Text(
            title,
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 16,
              fontWeight: FontWeight.w800,
              color: palette.textPrimary,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            body,
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 14,
              height: 1.4,
              color: palette.textSecondary,
            ),
          ),
        ],
      ),
    );
  }
}
