import 'package:flutter/material.dart';
import 'package:sos_safe_family/core/backend_config.dart';
import 'package:sos_safe_family/core/app_state.dart';
import 'package:sos_safe_family/core/theme/app_colors.dart';
import 'package:sos_safe_family/core/theme/app_ui_kit.dart';
import 'package:sos_safe_family/presentation/screens/call_screen.dart';
import 'package:sos_safe_family/presentation/screens/family_chat_screen.dart';
import 'package:sos_safe_family/presentation/screens/member_detail_screen.dart';
import 'package:sos_safe_family/presentation/screens/safety_timeline_screen.dart';
import 'package:sos_safe_family/presentation/widgets/member_zenly_card.dart';
import 'package:sos_safe_family/presentation/widgets/sensitive_access_gate.dart';

/// Tab Tin nhắn — "AURA SAFETY V2".
///
/// Header editorial lớn, thanh tìm kiếm pill, dải ngang "Gia đình trực tuyến"
/// kèm ô "+ Mời thêm" và danh sách thẻ hội thoại nổi mềm.
class ChatListScreen extends StatefulWidget {
  const ChatListScreen({super.key});

  @override
  State<ChatListScreen> createState() => _ChatListScreenState();
}

class _ChatListScreenState extends State<ChatListScreen> {
  final TextEditingController _searchCtrl = TextEditingController();
  String _query = '';

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) AppScope.read(context).refreshFamilyData();
    });
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  Future<void> _startQuickCall(
    BuildContext context,
    AppState state,
    FamilyMemberItem member,
  ) async {
    if (!AppState.isUidLike(member.id)) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Chưa có UID bảo mật để thực hiện cuộc gọi'),
        ),
      );
      return;
    }
    try {
      final session = await state.startVoiceCall(
        receiverUid: member.id,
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

  void _openChat(BuildContext context, FamilyMemberItem member) {
    // Cả nhà dùng chung một nhóm chat gia đình.
    final state = AppScope.read(context);
    if (!state.hasFamily) {
      state.setSelectedNavIndex(1);
      return;
    }
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => FamilyChatScreen.familyGroup(
          familyId: state.myFamily?.id,
          familyName: state.myFamily?.name,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    // Chat chỉ trong gia đình: chỉ thành viên của gia đình mới hiện hội thoại.
    final allAccepted = state.familyMembers
        .where((m) => m.isAccepted && state.isFamilyMemberUid(m.id))
        .toList();
    final q = _query.trim().toLowerCase();
    final filteredMembers = q.isEmpty
        ? allAccepted
        : allAccepted
              .where(
                (m) =>
                    m.displayName.toLowerCase().contains(q) ||
                    m.name.toLowerCase().contains(q) ||
                    m.relation.toLowerCase().contains(q),
              )
              .toList();

    return SensitiveAccessGate(
      title: 'Tin nhắn gia đình',
      child: Scaffold(
        backgroundColor: AppColors.backgroundLight,
        body: SafeArea(
          bottom: false,
          child: ListView(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 128),
            children: [
              // Header editorial lớn + nút thông báo & tìm kiếm/cuộc gọi nhanh
              Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  const Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Tin nhắn',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 26,
                            fontWeight: FontWeight.w700,
                            color: AppColors.textPrimary,
                            letterSpacing: -0.6,
                            height: 1.15,
                          ),
                        ),
                        SizedBox(height: 2),
                        Text(
                          'Trò chuyện mã hóa đầu cuối gia đình',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 12.5,
                            color: AppColors.textSecondary,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  AppUiKit.floatingCircleButton(
                    icon: Icons.person_add_alt_1_rounded,
                    tooltip: 'Thêm thành viên gia đình',
                    size: 40,
                    iconColor: AppColors.accentBlue,
                    onTap: () => state.setSelectedNavIndex(1),
                  ),
                  const SizedBox(width: 8),
                  AppUiKit.floatingCircleButton(
                    icon: Icons.notifications_none_rounded,
                    tooltip: 'Thông báo & Nhật ký',
                    size: 40,
                    showDot: state.auditLogs.isNotEmpty,
                    onTap: () => Navigator.of(context).push(
                      MaterialPageRoute(builder: (_) => const AuditLogScreen()),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 16),

              // Thanh tìm kiếm pill nổi mềm
              Container(
                decoration: BoxDecoration(
                  color: AppColors.surface,
                  borderRadius: BorderRadius.circular(16),
                  boxShadow: AppColors.ambientShadow,
                ),
                child: TextField(
                  controller: _searchCtrl,
                  onChanged: (v) => setState(() => _query = v),
                  textInputAction: TextInputAction.search,
                  style: const TextStyle(
                    fontSize: 14,
                    color: AppColors.textPrimary,
                  ),
                  decoration: InputDecoration(
                    hintText: 'Tìm thành viên hoặc hội thoại...',
                    hintStyle: const TextStyle(
                      fontSize: 14,
                      color: AppColors.iconInactive,
                    ),
                    filled: true,
                    fillColor: Colors.transparent,
                    prefixIcon: const Icon(
                      Icons.search_rounded,
                      color: AppColors.iconInactive,
                      size: 20,
                    ),
                    suffixIcon: _query.isNotEmpty
                        ? IconButton(
                            icon: const Icon(
                              Icons.close_rounded,
                              size: 18,
                              color: AppColors.textSecondary,
                            ),
                            onPressed: () {
                              _searchCtrl.clear();
                              setState(() => _query = '');
                            },
                          )
                        : null,
                    border: InputBorder.none,
                    enabledBorder: InputBorder.none,
                    focusedBorder: InputBorder.none,
                    contentPadding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 14,
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 16),
              _FamilyGroupCard(state: state),
              const SizedBox(height: 20),

              // Dải ngang "Gia đình trực tuyến" (Active Family Strip)
              const SectionHeader(
                'GIA ĐÌNH TRỰC TUYẾN',
                padding: EdgeInsets.fromLTRB(4, 0, 4, 10),
              ),
              SizedBox(
                height: 92,
                child: ListView(
                  scrollDirection: Axis.horizontal,
                  clipBehavior: Clip.none,
                  children: [
                    for (final member in allAccepted)
                      _ActiveFamilyAvatarTile(
                        member: member,
                        onTap: () => _openChat(context, member),
                      ),
                    if (state.isFamilyParentAccount)
                      _InviteMoreAvatarTile(
                        onTap: () => state.setSelectedNavIndex(1),
                      ),
                  ],
                ),
              ),
              const SizedBox(height: 18),

              // Danh sách hội thoại hiện đại
              SectionHeader(
                'HỘI THOẠI',
                padding: const EdgeInsets.fromLTRB(4, 0, 4, 10),
                trailing: Text(
                  '${filteredMembers.length} thành viên',
                  style: const TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w500,
                    color: AppColors.textSecondary,
                  ),
                ),
              ),
              if (allAccepted.isEmpty)
                const _EmptyChats()
              else if (filteredMembers.isEmpty)
                Container(
                  padding: const EdgeInsets.all(24),
                  decoration: AppColors.cardDecoration(),
                  child: const Center(
                    child: Text(
                      'Không tìm thấy thành viên phù hợp.',
                      style: TextStyle(
                        fontSize: 14,
                        color: AppColors.textSecondary,
                      ),
                    ),
                  ),
                )
              else
                GroupedSurfaceCard(
                  dividerIndent: 70,
                  children: filteredMembers
                      .map(
                        (member) => MemberZenlyCard(
                          member: member,
                          onChat: () => _openChat(context, member),
                          onMenu: () => Navigator.of(context).push(
                            MaterialPageRoute(
                              builder: (_) =>
                                  MemberDetailScreen(member: member),
                            ),
                          ),
                          onCall: () => _startQuickCall(context, state, member),
                          onLocate: () {
                            if (member.location != null && member.isSharing) {
                              state.focusLocation(
                                member.location!,
                                memberId: member.id,
                                isolateMember: true,
                              );
                            }
                          },
                          geofences: state.geofences,
                        ),
                      )
                      .toList(),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Thẻ Nhóm gia đình ở đầu danh sách chat: cảnh báo hệ thống + thành viên.
class _FamilyGroupCard extends StatelessWidget {
  const _FamilyGroupCard({required this.state});

  final AppState state;

  @override
  Widget build(BuildContext context) {
    final family = state.myFamily;
    final latestAlert = state.latestFamilyAlert;
    return Material(
      color: AppColors.surface,
      borderRadius: BorderRadius.circular(20),
      child: InkWell(
        key: const Key('chat_family_group_card'),
        borderRadius: BorderRadius.circular(20),
        onTap: () {
          if (family == null) {
            state.setSelectedNavIndex(1);
          } else {
            Navigator.of(context).push(
              MaterialPageRoute(
                builder: (_) => FamilyChatScreen.familyGroup(
                  familyId: family.id,
                  familyName: family.name,
                ),
              ),
            );
          }
        },
        child: Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(20),
            border: Border.all(color: AppColors.borderLight),
            boxShadow: AppColors.ambientShadow,
          ),
          child: Row(
            children: [
              Container(
                width: 52,
                height: 52,
                decoration: BoxDecoration(
                  gradient: AppColors.brandGradient,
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
                    Text(
                      family == null ? 'Chưa có gia đình' : 'Nhóm gia đình',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w800,
                        color: AppColors.textPrimary,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      family == null
                          ? 'Tạo gia đình hoặc nhập mã mời để chat với người thân'
                          : state.familyGroupChatPreview != null
                          ? state.familyGroupChatPreview!.lastMessageText
                          : latestAlert != null
                          ? 'Cảnh báo hệ thống: ${latestAlert.title}'
                          : '${family.name} · ${family.members.length} thành viên',
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 12.5,
                        color: AppColors.textSecondary,
                      ),
                    ),
                  ],
                ),
              ),
              if (state.unreadFamilyAlertCount + state.familyGroupUnreadCount >
                  0)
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
                    '${state.unreadFamilyAlertCount + state.familyGroupUnreadCount}',
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 11,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ),
              const SizedBox(width: 4),
              const Icon(
                Icons.chevron_right_rounded,
                color: AppColors.iconInactive,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ActiveFamilyAvatarTile extends StatelessWidget {
  const _ActiveFamilyAvatarTile({required this.member, required this.onTap});

  final FamilyMemberItem member;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final shortName = member.displayName.trim().split(' ').last;
    final initial = member.displayName.trim().isNotEmpty
        ? member.displayName.trim()[0].toUpperCase()
        : '?';

    return Padding(
      padding: const EdgeInsets.only(right: 14),
      child: GestureDetector(
        onTap: onTap,
        child: SizedBox(
          width: 64,
          child: Column(
            children: [
              Stack(
                clipBehavior: Clip.none,
                children: [
                  Container(
                    width: 58,
                    height: 58,
                    padding: const EdgeInsets.all(2.5),
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      gradient: member.isSharing
                          ? const LinearGradient(
                              colors: [Color(0xFF10B981), Color(0xFF34D399)],
                              begin: Alignment.topLeft,
                              end: Alignment.bottomRight,
                            )
                          : null,
                      color: member.isSharing ? null : AppColors.borderLight,
                    ),
                    child: Container(
                      decoration: const BoxDecoration(
                        shape: BoxShape.circle,
                        color: Colors.white,
                      ),
                      padding: const EdgeInsets.all(2),
                      child: CircleAvatar(
                        backgroundColor: member.avatarColor.withValues(
                          alpha: 0.16,
                        ),
                        backgroundImage:
                            (member.photoUrl != null &&
                                member.photoUrl!.isNotEmpty)
                            ? NetworkImage(
                                BackendConfig.resolvePhotoUrl(member.photoUrl!),
                              )
                            : null,
                        child:
                            (member.photoUrl == null ||
                                member.photoUrl!.isEmpty)
                            ? Text(
                                initial,
                                style: TextStyle(
                                  fontSize: 18,
                                  fontWeight: FontWeight.w700,
                                  color: member.avatarColor,
                                ),
                              )
                            : null,
                      ),
                    ),
                  ),
                  if (member.isSharing)
                    Positioned(
                      right: 1,
                      bottom: 1,
                      child: Container(
                        width: 14,
                        height: 14,
                        decoration: BoxDecoration(
                          color: AppColors.safeGreen,
                          shape: BoxShape.circle,
                          border: Border.all(color: Colors.white, width: 2.2),
                        ),
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 6),
              Text(
                shortName,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.center,
                style: const TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: AppColors.textPrimary,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _InviteMoreAvatarTile extends StatelessWidget {
  const _InviteMoreAvatarTile({required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: SizedBox(
        width: 68,
        child: Column(
          children: [
            Container(
              width: 58,
              height: 58,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: AppColors.surface,
                boxShadow: AppColors.ambientShadow,
                border: Border.all(
                  color: AppColors.accentBlue.withValues(alpha: 0.35),
                  width: 1.5,
                ),
              ),
              child: const Icon(
                Icons.add_rounded,
                color: AppColors.accentBlue,
                size: 26,
              ),
            ),
            const SizedBox(height: 6),
            const Text(
              'Mời thêm',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: AppColors.accentBlue,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _EmptyChats extends StatelessWidget {
  const _EmptyChats();

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 36),
    decoration: AppColors.cardDecoration(),
    child: const Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        AppIconSquircle(
          icon: Icons.forum_rounded,
          iconColor: AppColors.accentBlue,
          gradientStart: Color(0xFFEFF6FF),
          gradientEnd: Color(0xFFDBEAFE),
          size: 56,
          iconSize: 28,
          borderRadius: 18,
        ),
        SizedBox(height: 16),
        Text(
          'Chưa có cuộc trò chuyện',
          style: TextStyle(
            fontSize: 16.5,
            fontWeight: FontWeight.w700,
            color: AppColors.textPrimary,
            letterSpacing: -0.3,
          ),
        ),
        SizedBox(height: 6),
        Text(
          'Tạo gia đình hoặc nhập mã mời ở tab Gia đình, rồi thêm thành viên để bắt đầu chat E2EE bảo mật.',
          textAlign: TextAlign.center,
          style: TextStyle(
            fontSize: 13,
            color: AppColors.textSecondary,
            height: 1.4,
          ),
        ),
      ],
    ),
  );
}
