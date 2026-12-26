import 'package:sos_safe_family/presentation/screens/guardian_privacy_screen.dart';
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:latlong2/latlong.dart';
import 'package:sos_safe_family/core/app_state.dart';
import 'package:sos_safe_family/core/theme/app_colors.dart';
import 'package:sos_safe_family/core/theme/pulse_art.dart';
import 'package:sos_safe_family/data/models/family.dart';
import 'package:sos_safe_family/data/models/geofence.dart';
import 'package:sos_safe_family/data/services/protection_health_service.dart';
import 'package:sos_safe_family/presentation/screens/family_alerts_screen.dart';
import 'package:sos_safe_family/presentation/screens/family_chat_screen.dart';
import 'package:sos_safe_family/presentation/screens/family_group_screen.dart';
import 'package:sos_safe_family/presentation/screens/family_tasks_screen.dart';
import 'package:sos_safe_family/presentation/screens/protection_health_screen.dart';
import 'package:sos_safe_family/presentation/widgets/family_widgets.dart';
import 'package:sos_safe_family/presentation/widgets/safe_zone_picker_sheet.dart';
import 'package:sos_safe_family/presentation/widgets/sensitive_access_gate.dart';

export 'package:sos_safe_family/presentation/screens/family_alerts_screen.dart';

/// Tab Gia đình: onboarding tạo/tham gia gia đình (toggle 2 tab), Hero
/// Card thống kê nhanh, thao tác nhanh (mời/chat nhóm/việc nhà/thông
/// báo) và danh sách thành viên tách Phụ huynh / Con theo vai trò.
class FamilyManagementScreen extends StatefulWidget {
  const FamilyManagementScreen({super.key});

  @override
  State<FamilyManagementScreen> createState() => _FamilyManagementScreenState();
}

class _FamilyManagementScreenState extends State<FamilyManagementScreen> {
  final _familyNameCtrl = TextEditingController();
  final _joinCodeCtrl = TextEditingController();
  bool _busy = false;

  /// Tab onboarding khi chưa có gia đình: 0 = tạo mới, 1 = nhập mã mời.
  int _noFamilyTab = 0;

  /// Xưng hô của người tạo gia đình: 'Bố' hoặc 'Mẹ'.
  String _creatorRelation = 'Bố';

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) AppScope.read(context).refreshFamilyData();
    });
  }

  @override
  void dispose() {
    _familyNameCtrl.dispose();
    _joinCodeCtrl.dispose();
    super.dispose();
  }

  void _snack(String message, {bool error = false}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(message),
        backgroundColor: error ? AppColors.danger : null,
      ),
    );
  }

  Future<void> _run(Future<String?> Function() action, String ok) async {
    setState(() => _busy = true);
    final error = await action();
    if (!mounted) return;
    setState(() => _busy = false);
    _snack(error ?? ok, error: error != null);
  }

  @override
  Widget build(BuildContext context) {
    final appState = AppScope.of(context);
    final palette = AppPalette.of(context);
    return SensitiveAccessGate(
      title: 'Gia đình của bạn',
      child: Scaffold(
        backgroundColor: palette.background,
        body: SafeArea(
          bottom: false,
          child: RefreshIndicator(
            onRefresh: appState.refreshFamilyData,
            child: AnimatedBuilder(
              animation: appState,
              builder: (context, _) {
                final family = appState.myFamily;
                return ListView(
                  physics: const AlwaysScrollableScrollPhysics(),
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 128),
                  children: [
                    _header(appState),
                    if (appState.incomingFamilyInvitations.isNotEmpty) ...[
                      const SizedBox(height: 14),
                      _incomingInvitationsSection(appState),
                    ],
                    if (appState.isLoadingFamily && family == null) ...[
                      const SizedBox(height: 28),
                      const Center(child: CircularProgressIndicator()),
                      const SizedBox(height: 10),
                      Center(
                        child: Text(
                          'Đang tải thông tin gia đình…',
                          style: TextStyle(
                            fontSize: 14.5,
                            color: palette.textSecondary,
                          ),
                        ),
                      ),
                    ] else if (family == null)
                      _noFamily(appState)
                    else
                      ..._hasFamily(appState, family),
                  ],
                );
              },
            ),
          ),
        ),
      ),
    );
  }

  Widget _header(AppState appState) {
    final family = appState.myFamily;
    final palette = AppPalette.of(context);
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Gia đình',
                style: TextStyle(
                  fontSize: 26,
                  fontWeight: FontWeight.w800,
                  letterSpacing: -0.4,
                  color: palette.textPrimary,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                family == null
                    ? 'Tạo nhà hoặc nhập mã mời để bắt đầu'
                    : 'Thành viên, việc nhà và cảnh báo của cả nhà',
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 14, color: palette.textSecondary),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _noFamily(AppState appState) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (appState.familyError != null) ...[
          const SizedBox(height: 14),
          _notice(
            icon: Icons.cloud_off_rounded,
            color: const Color(0xFFD97706),
            text:
                '${appState.familyError}. Kéo xuống để thử lại, hoặc tạo/tham gia gia đình bên dưới.',
          ),
        ],
        const SizedBox(height: 18),
        _card(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const FamilyOrbit(icon: Icons.home_work_rounded),
              const SizedBox(height: 16),
              SegmentedButton<int>(
                key: const Key('family_onboarding_toggle'),
                segments: const [
                  ButtonSegment(
                    value: 0,
                    label: Text(
                      'Tạo gia đình mới',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  ButtonSegment(
                    value: 1,
                    label: Text(
                      'Nhập mã mời',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ],
                selected: {_noFamilyTab},
                showSelectedIcon: false,
                onSelectionChanged: (values) =>
                    setState(() => _noFamilyTab = values.first),
                style: SegmentedButton.styleFrom(
                  backgroundColor: AppPalette.of(context).surfaceSubtle,
                  foregroundColor: AppPalette.of(context).textSecondary,
                  selectedBackgroundColor: AppPalette.of(context).isDark
                      ? AppPalette.of(context).accent
                      : AppColors.accentBlue,
                  selectedForegroundColor: AppPalette.of(context).isDark
                      ? AppColors.nightBlue
                      : Colors.white,
                  side: BorderSide(color: AppPalette.of(context).border),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(14),
                  ),
                  textStyle: const TextStyle(
                    fontFamily: 'AppSans',
                    fontSize: 14,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              const SizedBox(height: 22),
              AnimatedSwitcher(
                duration: const Duration(milliseconds: 220),
                switchInCurve: Curves.easeOut,
                switchOutCurve: Curves.easeIn,
                transitionBuilder: (child, animation) => FadeTransition(
                  opacity: animation,
                  child: SizeTransition(
                    sizeFactor: animation,
                    alignment: Alignment.topCenter,
                    child: child,
                  ),
                ),
                child: KeyedSubtree(
                  key: ValueKey<int>(_noFamilyTab),
                  child: _noFamilyTab == 0
                      ? _createFamilyForm(appState)
                      : _joinFamilyForm(appState),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),
        _notice(
          icon: Icons.lock_rounded,
          color: AppColors.accentBlue,
          text: 'Chỉ chia sẻ mã mời với người thân trong gia đình. Vai trò Phụ huynh/Con đi theo mã mời do phụ huynh cấp.',
        ),
      ],
    );
  }

  Widget _createFamilyForm(AppState appState) {
    final palette = AppPalette.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Icon(
              Icons.family_restroom_rounded,
              color: palette.isDark
                  ? AppColors.lanternGold
                  : AppColors.nightBlue,
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                'Tạo gia đình của bạn',
                style: TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.w800,
                  color: palette.textPrimary,
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 6),
        Text(
          'Người tạo gia đình là Phụ huynh. Sau đó bạn tạo mã mời để thêm con hoặc phụ huynh khác.',
          style: TextStyle(
            fontSize: 14.5,
            height: 1.45,
            color: palette.textSecondary,
          ),
        ),
        const SizedBox(height: 16),
        TextField(
          key: const Key('family_name_field'),
          controller: _familyNameCtrl,
          textInputAction: TextInputAction.done,
          decoration: _fieldDecoration(
            label: 'Tên gia đình',
            hint: 'Ví dụ: Gia đình Tùng',
            icon: Icons.home_rounded,
          ),
        ),
        const SizedBox(height: 14),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text(
              'Bạn là:',
              style: TextStyle(
                fontSize: 14.5,
                fontWeight: FontWeight.w700,
                color: palette.textSecondary,
              ),
            ),
            for (final rel in const ['Bố', 'Mẹ'])
              ChoiceChip(
                label: Text(rel, style: const TextStyle(fontSize: 14.5)),
                selected: _creatorRelation == rel,
                onSelected: (_) => setState(() => _creatorRelation = rel),
              ),
          ],
        ),
        const SizedBox(height: 16),
        FilledButton.icon(
          key: const Key('create_family_btn'),
          onPressed: _busy
              ? null
              : () {
                  final name = _familyNameCtrl.text.trim();
                  if (name.isEmpty) {
                    _snack('Hãy đặt tên cho gia đình trước', error: true);
                    return;
                  }
                  _run(
                    () =>
                        appState.createFamily(name, relation: _creatorRelation),
                    'Đã tạo gia đình “$name”',
                  );
                },
          icon: const Icon(Icons.add_home_rounded),
          label: const Text('Tạo gia đình'),
          style: FilledButton.styleFrom(
            backgroundColor: AppColors.accentBlue,
            foregroundColor: Colors.white,
            padding: const EdgeInsets.symmetric(vertical: 15),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(16),
            ),
          ),
        ),
      ],
    );
  }

  Widget _joinFamilyForm(AppState appState) {
    final palette = AppPalette.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Icon(Icons.key_rounded, color: palette.safe),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                'Tham gia bằng mã mời',
                style: TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.w800,
                  color: palette.textPrimary,
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 6),
        Text(
          'Nhập mã mời 6 số do phụ huynh trong gia đình cấp. Vai trò Phụ huynh/Con đi theo mã mời.',
          style: TextStyle(
            fontSize: 14.5,
            height: 1.45,
            color: palette.textSecondary,
          ),
        ),
        const SizedBox(height: 16),
        TextField(
          key: const Key('join_family_code_field'),
          controller: _joinCodeCtrl,
          keyboardType: TextInputType.number,
          maxLength: 6,
          inputFormatters: [FilteringTextInputFormatter.digitsOnly],
          style: TextStyle(
            fontSize: 20,
            fontWeight: FontWeight.w800,
            letterSpacing: 4,
            color: palette.textPrimary,
          ),
          decoration: _fieldDecoration(
            label: 'Mã mời 6 số',
            hint: 'Ví dụ: 123456',
            icon: Icons.pin_rounded,
            counterText: '',
          ),
        ),
        const SizedBox(height: 16),
        FilledButton.icon(
          key: const Key('join_family_btn'),
          onPressed: _busy
              ? null
              : () {
                  final code = _joinCodeCtrl.text.trim();
                  if (code.length != 6) {
                    _snack('Mã mời gồm đúng 6 chữ số', error: true);
                    return;
                  }
                  _run(
                    () => appState.joinFamilyWithCode(code),
                    'Đã tham gia gia đình',
                  );
                },
          icon: const Icon(Icons.group_add_rounded),
          label: const Text('Tham gia gia đình'),
          style: FilledButton.styleFrom(
            backgroundColor: AppColors.accentBlue,
            foregroundColor: Colors.white,
            padding: const EdgeInsets.symmetric(vertical: 15),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(16),
            ),
          ),
        ),
      ],
    );
  }

  InputDecoration _fieldDecoration({
    required String label,
    required String hint,
    required IconData icon,
    String? counterText,
  }) {
    final palette = AppPalette.of(context);
    final border = OutlineInputBorder(
      borderRadius: BorderRadius.circular(14),
      borderSide: BorderSide(color: palette.border),
    );
    return InputDecoration(
      labelText: label,
      hintText: hint,
      prefixIcon: Icon(icon, color: palette.textSecondary),
      filled: true,
      fillColor: palette.surfaceSubtle,
      counterText: counterText,
      border: border,
      enabledBorder: border,
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(14),
        borderSide: const BorderSide(color: AppColors.lanternGold, width: 1.6),
      ),
    );
  }

  List<Widget> _hasFamily(AppState appState, Family family) {
    final isParent = family.iAmParent;
    final parents = family.parents;
    final children = family.children;
    // Thành viên còn lại (Ông/Bà hoặc backend chưa trả vai trò) xếp sau
    // phụ huynh và con để không ai bị ẩn khỏi danh sách.
    final remainingMembers = family.members
        .where((member) => !member.isParent && !member.isChild)
        .toList(growable: false);
    final orderedMembers = <FamilyMember>[
      ...parents,
      ...children,
      ...remainingMembers,
    ];
    final pendingTaskCount = appState.pendingHouseholdTaskCount;
    final unreadCount = appState.unreadFamilyAlertCount;

    void open(Widget screen) =>
        Navigator.of(context).push(MaterialPageRoute(builder: (_) => screen));

    return [
      const SizedBox(height: 16),
      Container(
        clipBehavior: Clip.antiAlias,
        decoration: BoxDecoration(
          gradient: AppColors.heroGradient,
          borderRadius: BorderRadius.circular(26),
        ),
        child: Stack(
          children: [
            const Positioned.fill(child: CustomPaint(painter: PulseContours())),
            Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Container(
                        width: 42,
                        height: 42,
                        decoration: BoxDecoration(
                          color: Colors.white.withValues(alpha: 0.14),
                          borderRadius: BorderRadius.circular(14),
                        ),
                        child: const Icon(
                          Icons.family_restroom_rounded,
                          color: Colors.white,
                          size: 24,
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              family.name,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 20,
                                fontWeight: FontWeight.w800,
                                color: Colors.white,
                              ),
                            ),
                            const SizedBox(height: 3),
                            Text(
                              'Bạn là ${family.myRoleLabel} · '
                              '${parents.length} phụ huynh · '
                              '${family.children.length} con',
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 12.5,
                                color: Colors.white70,
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 8),
                      FamilyRoleChip(role: family.myRole),
                    ],
                  ),
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      Expanded(
                        child: _statTile(
                          key: const Key('family_stat_members'),
                          icon: Icons.groups_rounded,
                          value: '${family.members.length}',
                          label: 'Thành viên',
                          onTap: () => open(const FamilyGroupScreen()),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: _statTile(
                          key: const Key('family_stat_tasks_today'),
                          icon: Icons.checklist_rounded,
                          value: '$pendingTaskCount',
                          label: 'Việc cần làm',
                          onTap: () => open(const FamilyTasksScreen()),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: _statTile(
                          key: const Key('family_stat_unread_alerts'),
                          icon: Icons.notifications_active_rounded,
                          value: '$unreadCount',
                          label: 'Thông báo chưa đọc',
                          onTap: () => open(const FamilyAlertsScreen()),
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
      const SizedBox(height: 14),
      Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (isParent) ...[
            Expanded(
              child: _quickAction(
                key: const Key('add_family_member_btn'),
                icon: Icons.person_add_alt_1_rounded,
                label: 'Mời thành viên',
                color: AppColors.accentBlue,
                onTap: _busy ? null : () => _showAddMemberSheet(appState),
              ),
            ),
            const SizedBox(width: 8),
          ],
          Expanded(
            child: _quickAction(
              key: const Key('family_group_entry'),
              icon: Icons.forum_rounded,
              label: 'Nhóm chat',
              color: const Color(0xFF7C3AED),
              onTap: () => open(
                FamilyChatScreen.familyGroup(
                  familyId: family.id,
                  familyName: family.name,
                ),
              ),
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: _quickAction(
              key: const Key('family_tasks_entry'),
              icon: Icons.checklist_rounded,
              label: 'Việc nhà',
              color: AppColors.safeGreen,
              badge: pendingTaskCount,
              badgeColor: AppPalette.of(context).safe,
              onTap: () => open(const FamilyTasksScreen()),
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: _quickAction(
              key: const Key('family_alerts_entry'),
              icon: Icons.notifications_rounded,
              label: 'Thông báo',
              color: const Color(0xFFD97706),
              badge: unreadCount,
              onTap: () => open(const FamilyAlertsScreen()),
            ),
          ),
        ],
      ),
      _membersSectionHeading(orderedMembers.length),
      if (orderedMembers.isEmpty)
        _notice(
          icon: Icons.group_off_rounded,
          color: AppColors.textSecondary,
          text: 'Chưa có thành viên nào trong gia đình.',
        )
      else
        _membersGroupContainer(appState, family, orderedMembers),
      ..._safeZonesSection(appState, family, isParent),
      if (isParent && appState.outgoingFamilyInvitations.isNotEmpty) ...[
        FamilySectionTitle(
          'LỜI MỜI ĐANG CHỜ (${appState.outgoingFamilyInvitations.length})',
        ),
        for (final inv in appState.outgoingFamilyInvitations) ...[
          _outgoingInvitationTile(appState, inv),
          const SizedBox(height: 10),
        ],
      ],
      if (family.iAmChild) ...[
        const SizedBox(height: 12),
        Container(
          key: const Key('child_cannot_leave_notice'),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          decoration: BoxDecoration(
            color: AppColors.primary.withValues(alpha: 0.06),
            borderRadius: BorderRadius.circular(14),
            border: Border.all(
              color: AppColors.primary.withValues(alpha: 0.18),
            ),
          ),
          child: const Row(
            children: [
              Icon(
                Icons.lock_outline_rounded,
                size: 18,
                color: AppColors.primary,
              ),
              SizedBox(width: 10),
              Expanded(
                child: Text(
                  'Tài khoản con không thể tự rời khỏi gia đình. Chỉ phụ huynh mới có quyền thay đổi thành viên.',
                  style: TextStyle(
                    fontSize: 12.5,
                    color: AppColors.textSecondary,
                    height: 1.35,
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    ];
  }

  Widget _statTile({
    required Key key,
    required IconData icon,
    required String value,
    required String label,
    required VoidCallback onTap,
  }) => Material(
    color: Colors.white.withValues(alpha: 0.12),
    borderRadius: BorderRadius.circular(18),
    child: InkWell(
      key: key,
      onTap: onTap,
      borderRadius: BorderRadius.circular(18),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 8),
        child: Column(
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(icon, size: 16, color: Colors.white70),
                const SizedBox(width: 5),
                Text(
                  value,
                  style: const TextStyle(
                    fontSize: 19,
                    fontWeight: FontWeight.w900,
                    color: Colors.white,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 3),
            SizedBox(
              height: 24,
              child: Text(
                label,
                maxLines: 2,
                textAlign: TextAlign.center,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 11,
                  height: 1.15,
                  fontWeight: FontWeight.w700,
                  color: Colors.white70,
                ),
              ),
            ),
          ],
        ),
      ),
    ),
  );

  Widget _quickAction({
    required Key key,
    required IconData icon,
    required String label,
    required Color color,
    required VoidCallback? onTap,
    int badge = 0,
    Color? badgeColor,
  }) => Material(
    color: AppColors.surface,
    borderRadius: BorderRadius.circular(18),
    child: InkWell(
      key: key,
      onTap: onTap,
      borderRadius: BorderRadius.circular(18),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 10),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(18),
          border: Border.all(color: AppColors.borderLight),
        ),
        child: Column(
          children: [
            Stack(
              clipBehavior: Clip.none,
              children: [
                Container(
                  width: 34,
                  height: 34,
                  decoration: BoxDecoration(
                    color: color.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(13),
                  ),
                  child: Icon(icon, size: 21, color: color),
                ),
                if (badge > 0)
                  Positioned(
                    right: -7,
                    top: -7,
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 5,
                        vertical: 1,
                      ),
                      decoration: BoxDecoration(
                        color: badgeColor ?? AppColors.danger,
                        borderRadius: BorderRadius.circular(999),
                      ),
                      child: Text(
                        badge > 99 ? '99+' : '$badge',
                        style: const TextStyle(
                          fontSize: 10,
                          fontWeight: FontWeight.w900,
                          color: Colors.white,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 6),
            SizedBox(
              height: 26,
              child: Text(
                label,
                maxLines: 2,
                textAlign: TextAlign.center,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 11.5,
                  height: 1.15,
                  fontWeight: FontWeight.w800,
                  color: AppColors.textPrimary,
                ),
              ),
            ),
          ],
        ),
      ),
    ),
  );

  Widget _membersSectionHeading(int count) {
    final palette = AppPalette.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 18, 4, 10),
      child: Text(
        'Thành viên gia đình ($count)',
        key: const Key('family_members_section_title'),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(
          fontSize: 15,
          fontWeight: FontWeight.w800,
          letterSpacing: -0.1,
          color: palette.textPrimary,
        ),
      ),
    );
  }

  Widget _membersGroupContainer(
    AppState appState,
    Family family,
    List<FamilyMember> orderedMembers,
  ) {
    final palette = AppPalette.of(context);
    return Container(
      key: const Key('family_members_container'),
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: palette.surface,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: palette.border, width: 1.0),
        boxShadow: [
          BoxShadow(
            color: palette.isDark
                ? const Color(0x24050C14)
                : const Color(0x0A212142),
            blurRadius: 12,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: Material(
        color: Colors.transparent,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (var i = 0; i < orderedMembers.length; i++) ...[
              _memberTile(appState, family, orderedMembers[i]),
              if (i < orderedMembers.length - 1)
                Divider(
                  height: 1,
                  thickness: 0.8,
                  indent: 69,
                  endIndent: 14,
                  color: palette.divider,
                ),
            ],
          ],
        ),
      ),
    );
  }

  FamilyMemberItem? _presenceForMember(AppState appState, String uid) {
    for (final item in appState.familyMembers) {
      if (item.id == uid) return item;
    }
    return null;
  }

  String _memberRelationOrRole(FamilyMember member) {
    final rel = member.relation?.trim();
    if (rel != null && rel.isNotEmpty) return rel;
    return member.roleLabel;
  }

  /// Nhãn thời điểm cập nhật dùng cho dòng phụ danh sách (ví dụ "Cập nhật 18:39"),
  /// bỏ qua các chuỗi trạng thái chung để tránh lặp thông tin kết nối.
  String? _extractListUpdateLabel(FamilyMemberItem? presence) {
    final raw = presence?.lastUpdated?.trim();
    if (raw == null || raw.isEmpty) return null;
    if (raw.startsWith('Đã kết nối') ||
        raw == 'Đang ẩn vị trí' ||
        raw == 'Đã tạm dừng chia sẻ') {
      return null;
    }
    return raw;
  }

  /// Thời điểm cập nhật hiển thị trong Bottom Sheet chi tiết (nếu có dữ liệu thật).
  String? _extractDetailUpdateTime(FamilyMemberItem? presence) {
    final label = _extractListUpdateLabel(presence);
    if (label == null) return null;
    if (label.startsWith('Cập nhật ')) {
      final stripped = label.substring('Cập nhật '.length).trim();
      if (stripped.isNotEmpty) return stripped;
    }
    return label;
  }

  Color _lowBatteryColor(AppPalette palette) =>
      palette.isDark ? AppColors.lanternGold : const Color(0xFFD97706);

  IconData _batteryIconFor(int? battery) {
    if (battery == null) return Icons.battery_unknown_rounded;
    final pct = battery.clamp(0, 100);
    if (pct <= 20) return Icons.battery_alert_rounded;
    if (pct >= 85) return Icons.battery_full_rounded;
    if (pct >= 50) return Icons.battery_5_bar_rounded;
    return Icons.battery_3_bar_rounded;
  }

  Color _batteryIconColor(int? battery, AppPalette palette) {
    if (battery == null) return palette.iconInactive;
    if (battery <= 20) return _lowBatteryColor(palette);
    return palette.safe;
  }

  Color _batteryTextColor(int? battery, AppPalette palette) {
    if (battery == null) return palette.textSecondary;
    if (battery <= 20) return _lowBatteryColor(palette);
    return palette.textSecondary;
  }

  String _vietnameseProtectionIssue(String rawCode) {
    final trimmed = rawCode.trim();
    if (trimmed.isEmpty) {
      return 'Cần kiểm tra cài đặt quyền và pin trên thiết bị.';
    }
    return switch (trimmed) {
      ProtectionIssueCode.batteryOptimizationActive =>
        'Chế độ tiết kiệm pin có thể làm gián đoạn cập nhật vị trí.',
      ProtectionIssueCode.backgroundLocationMissing =>
        'Chưa cho phép ứng dụng truy cập vị trí khi chạy nền.',
      ProtectionIssueCode.gpsDisabled =>
        'Thiết bị đang tắt dịch vụ định vị vị trí.',
      ProtectionIssueCode.locationPermissionDenied =>
        'Ứng dụng chưa được cấp quyền truy cập vị trí.',
      ProtectionIssueCode.notificationsDisabled =>
        'Thông báo khẩn cấp đang bị tắt trên thiết bị.',
      ProtectionIssueCode.backgroundServiceStopped =>
        'Chức năng cập nhật vị trí chạy nền đang tạm dừng.',
      _ => _sanitizeCustomProtectionIssue(trimmed),
    };
  }

  String _sanitizeCustomProtectionIssue(String raw) {
    final lower = raw.toLowerCase();
    final looksLikeInternalCode =
        RegExp(r'^[a-zA-Z0-9_.:-]+$').hasMatch(raw) ||
        lower.contains('kill') ||
        lower.contains('background_') ||
        lower.contains('battery_optimization') ||
        lower.contains('exception') ||
        lower.contains('daemon');
    if (looksLikeInternalCode) {
      return 'Cần kiểm tra cài đặt quyền và pin trên thiết bị.';
    }
    return raw;
  }

  List<String> _vietnameseProtectionIssues(List<String> issues) {
    if (issues.isEmpty) {
      return const <String>[
        'Cần kiểm tra cài đặt quyền và pin trên thiết bị.',
      ];
    }
    final seen = <String>{};
    final result = <String>[];
    for (final issue in issues) {
      final sentence = _vietnameseProtectionIssue(issue);
      if (seen.add(sentence)) {
        result.add(sentence);
      }
    }
    return result;
  }

  void _focusMemberOnMap(
    AppState appState,
    FamilyMember member,
    FamilyMemberItem? presence,
  ) {
    final exitAlert = appState.activeExitAlertFor(member.uid);
    appState.setSelectedNavIndex(2);
    if (presence?.location != null) {
      appState.focusLocation(presence!.location!, memberId: member.uid);
    } else if (exitAlert != null &&
        (exitAlert.lat != 0 || exitAlert.lng != 0)) {
      appState.focusLocation(
        LatLng(exitAlert.lat, exitAlert.lng),
        memberId: member.uid,
      );
    }
  }

  bool? _resolveDeviceOnlineState(AppState appState) {
    final err = (appState.familyError ?? '').toLowerCase();
    if (err.contains('kết nối') ||
        err.contains('mạng') ||
        err.contains('máy chủ')) {
      return false;
    }
    return appState.realtimeService?.isConnected;
  }

  /// Trạng thái kết nối thực tế dùng cho chấm avatar, dòng phụ và chi tiết.
  /// Phân biệt rõ mất kết nối mạng Internet (chấm xám) với cảnh báo mất tín
  /// hiệu định vị của thành viên từ watchdog (chấm đỏ).
  ({
    String detailLabel,
    String listStatusLabel,
    Color dotColor,
    Color detailColor,
    IconData detailIcon,
    bool isSignalLost,
    bool isGhost,
    bool isConnected,
    bool isOffline,
  })
  _connectionStatus({
    required AppState appState,
    required FamilyMember member,
    required FamilyMemberItem? presence,
    required bool isMe,
    required AppPalette palette,
  }) {
    final deviceOnline = _resolveDeviceOnlineState(appState);
    if(member.locationPaused || member.emergencyOnlySharing || !member.canViewLocation && !member.guardianLocked) {
      final text=member.pauseUntil==null?'Đã dừng chia sẻ':'Tạm dừng đến ${familyDateTimeLabel(member.pauseUntil)}';
      return (detailLabel:text,listStatusLabel:text,dotColor:palette.iconInactive,
        detailColor:palette.textSecondary,detailIcon:Icons.location_off_outlined,
        isSignalLost:false,isGhost:false,isConnected:false,isOffline:false);
    }
    final actualSignalLost = !isMe && member.signalLostSince != null;
    if (actualSignalLost) {
      return (
        detailLabel: 'Mất tín hiệu định vị',
        listStatusLabel: 'Mất tín hiệu',
        dotColor: AppColors.danger,
        detailColor: AppColors.danger,
        detailIcon: Icons.signal_cellular_off_rounded,
        isSignalLost: true,
        isGhost: false,
        isConnected: false,
        isOffline: false,
      );
    }
    final ghost =
        (isMe && appState.isGhostMode) ||
        member.isGhost ||
        (presence?.isGhost ?? false);
    if (ghost) {
      return (
        detailLabel: 'Đang ẩn vị trí',
        listStatusLabel: 'Đang ẩn vị trí',
        dotColor: palette.iconInactive,
        detailColor: palette.textSecondary,
        detailIcon: Icons.visibility_off_rounded,
        isSignalLost: false,
        isGhost: true,
        isConnected: false,
        isOffline: false,
      );
    }
    if (isMe) {
      if (deviceOnline == true) {
        return (
          detailLabel: 'Đang kết nối',
          listStatusLabel: 'Đang kết nối',
          dotColor: palette.safe,
          detailColor: palette.safe,
          detailIcon: Icons.wifi_rounded,
          isSignalLost: false,
          isGhost: false,
          isConnected: true,
          isOffline: false,
        );
      }
      if (deviceOnline == false) {
        return (
          detailLabel: 'Mất kết nối mạng',
          listStatusLabel: 'Mất kết nối',
          dotColor: palette.iconInactive,
          detailColor: palette.textSecondary,
          detailIcon: Icons.wifi_off_rounded,
          isSignalLost: false,
          isGhost: false,
          isConnected: false,
          isOffline: true,
        );
      }
      return (
        detailLabel: 'Chưa xác định kết nối',
        listStatusLabel: 'Chưa xác định',
        dotColor: palette.iconInactive,
        detailColor: palette.textSecondary,
        detailIcon: Icons.sync_rounded,
        isSignalLost: false,
        isGhost: false,
        isConnected: false,
        isOffline: false,
      );
    }
    if (deviceOnline == false) {
      return (
        detailLabel: 'Mất kết nối mạng',
        listStatusLabel: 'Mất kết nối',
        dotColor: palette.iconInactive,
        detailColor: palette.textSecondary,
        detailIcon: Icons.wifi_off_rounded,
        isSignalLost: false,
        isGhost: false,
        isConnected: false,
        isOffline: true,
      );
    }
    if (presence == null) {
      return (
        detailLabel: 'Chưa có dữ liệu',
        listStatusLabel: 'Chưa có dữ liệu',
        dotColor: palette.iconInactive,
        detailColor: palette.textSecondary,
        detailIcon: Icons.cloud_off_rounded,
        isSignalLost: false,
        isGhost: false,
        isConnected: false,
        isOffline: false,
      );
    }
    if (presence.isPending) {
      return (
        detailLabel: 'Đang chờ kết nối',
        listStatusLabel: 'Đang chờ kết nối',
        dotColor: palette.iconInactive,
        detailColor: _lowBatteryColor(palette),
        detailIcon: Icons.hourglass_top_rounded,
        isSignalLost: false,
        isGhost: false,
        isConnected: false,
        isOffline: false,
      );
    }
    if (presence.isSharing || presence.location != null) {
      final hasVerifiedLiveData =
          deviceOnline == true ||
          presence.location != null ||
          _extractListUpdateLabel(presence) != null;
      if (hasVerifiedLiveData) {
        return (
          detailLabel: 'Đang kết nối',
          listStatusLabel: 'Đang kết nối',
          dotColor: palette.safe,
          detailColor: palette.safe,
          detailIcon: Icons.wifi_rounded,
          isSignalLost: false,
          isGhost: false,
          isConnected: true,
          isOffline: false,
        );
      }
      return (
        detailLabel: 'Chưa xác định kết nối',
        listStatusLabel: 'Chưa xác định',
        dotColor: palette.iconInactive,
        detailColor: palette.textSecondary,
        detailIcon: Icons.sync_rounded,
        isSignalLost: false,
        isGhost: false,
        isConnected: false,
        isOffline: false,
      );
    }
    return (
      detailLabel: 'Chưa chia sẻ vị trí',
      listStatusLabel: 'Chưa chia sẻ vị trí',
      dotColor: palette.iconInactive,
      detailColor: palette.textSecondary,
      detailIcon: Icons.location_off_rounded,
      isSignalLost: false,
      isGhost: false,
      isConnected: false,
      isOffline: false,
    );
  }

  Widget _memberTile(AppState appState, Family family, FamilyMember member) {
    final palette = AppPalette.of(context);
    final isMe = member.uid == appState.currentUserUid;
    final presence = _presenceForMember(appState, member.uid);
    final battery = presence?.battery ?? (isMe ? appState.batteryLevel : null);
    final conn = _connectionStatus(
      appState: appState,
      member: member,
      presence: presence,
      isMe: isMe,
      palette: palette,
    );
    final isSignalLost = conn.isSignalLost;
    final isOutsideSafeZone =
        member.isChild &&
        family.iAmParent &&
        appState.isMemberOutsideSafeZone(member.uid);
    final isUrgentAlert = isOutsideSafeZone || isSignalLost;
    final exitAlert = isOutsideSafeZone
        ? appState.activeExitAlertFor(member.uid)
        : null;

    final canViewProtection = family.iAmParent || isMe;
    final health = canViewProtection
        ? appState.protectionHealthService.healthForMember(member.uid)
        : null;
    final showHealthWarning =
        health != null && (health.isCritical || health.isDegraded);

    final relationText = _memberRelationOrRole(member);
    final updateLabel = _extractListUpdateLabel(presence);
    final dotColor = (isSignalLost || isOutsideSafeZone)
        ? AppColors.danger
        : conn.dotColor;

    final safeZoneAlertText = exitAlert != null
        ? 'Ngoài vùng "${exitAlert.fenceName}"${exitAlert.distanceKm != null ? ' · Cách ${exitAlert.distanceKm!.toStringAsFixed(1)} km' : ''}'
        : 'Đang ở ngoài vùng an toàn';

    final canFocusAlertLocation =
        presence?.location != null ||
        (exitAlert != null && (exitAlert.lat != 0 || exitAlert.lng != 0));

    return InkWell(
      key: Key('family_member_row_${member.uid}'),
      onTap: () => _showMemberDetailSheet(appState, family, member),
      child: ConstrainedBox(
        key: isUrgentAlert ? Key('member_tile_alert_${member.uid}') : null,
        constraints: const BoxConstraints(minHeight: 76),
        child: Container(
          color: isUrgentAlert
              ? AppColors.danger.withValues(alpha: palette.isDark ? 0.12 : 0.04)
              : null,
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              SizedBox(
                width: 44,
                height: 44,
                child: Stack(
                  clipBehavior: Clip.none,
                  children: [
                    FamilyAvatar(
                      name: member.displayName,
                      photoUrl: member.photoUrl,
                      size: 44,
                      isChild: member.isChild,
                    ),
                    Positioned(
                      right: -1,
                      bottom: -1,
                      child: Container(
                        key: Key('member_status_dot_${member.uid}'),
                        width: 13,
                        height: 13,
                        decoration: BoxDecoration(
                          color: dotColor,
                          shape: BoxShape.circle,
                          border: Border.all(color: palette.surface, width: 2),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 11),
              Expanded(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      member.displayName,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 16,
                        height: 1.25,
                        fontWeight: FontWeight.w700,
                        color: palette.textPrimary,
                      ),
                    ),
                    const SizedBox(height: 3),
                    _buildMemberSubtitle(
                      memberUid: member.uid,
                      relationText: relationText,
                      updateLabel: updateLabel,
                      isMe: isMe,
                      conn: conn,
                      healthWarning: showHealthWarning ? health : null,
                      palette: palette,
                    ),
                    if (isOutsideSafeZone) ...[
                      const SizedBox(height: 4),
                      Wrap(
                        spacing: 8,
                        runSpacing: 2,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              const Icon(
                                Icons.warning_amber_rounded,
                                size: 14,
                                color: AppColors.danger,
                              ),
                              const SizedBox(width: 4),
                              Flexible(
                                child: Text(
                                  safeZoneAlertText,
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    fontSize: 12.5,
                                    fontWeight: FontWeight.w700,
                                    color: AppColors.danger,
                                  ),
                                ),
                              ),
                            ],
                          ),
                          GestureDetector(
                            key: Key('member_safe_zone_locate_${member.uid}'),
                            behavior: HitTestBehavior.opaque,
                            onTap: () => _focusMemberOnMap(
                              appState,
                              member,
                              presence,
                            ),
                            child: Padding(
                              padding: const EdgeInsets.symmetric(vertical: 2),
                              child: Text(
                                'Xem ngay',
                                style: TextStyle(
                                  fontSize: 12.5,
                                  fontWeight: FontWeight.w800,
                                  color: palette.isDark
                                      ? AppColors.lanternGold
                                      : AppColors.accentBlue,
                                  decoration: TextDecoration.underline,
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ] else if (isSignalLost && canFocusAlertLocation) ...[
                      const SizedBox(height: 4),
                      GestureDetector(
                        key: Key('member_signal_lost_locate_${member.uid}'),
                        behavior: HitTestBehavior.opaque,
                        onTap: () => _focusMemberOnMap(
                          appState,
                          member,
                          presence,
                        ),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(vertical: 2),
                          child: Text(
                            'Xem vị trí cuối',
                            style: TextStyle(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w700,
                              color: palette.isDark
                                  ? AppColors.lanternGold
                                  : AppColors.accentBlue,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    _batteryIconFor(battery),
                    size: 18,
                    color: _batteryIconColor(battery, palette),
                  ),
                  const SizedBox(width: 3),
                  Text(
                    battery == null ? '—' : '${battery.clamp(0, 100)}%',
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: battery != null && battery <= 20
                          ? FontWeight.w700
                          : FontWeight.w600,
                      color: _batteryTextColor(battery, palette),
                    ),
                  ),
                  const SizedBox(width: 2),
                  Icon(
                    Icons.chevron_right_rounded,
                    size: 19,
                    color: palette.iconInactive,
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildMemberSubtitle({
    required String memberUid,
    required String relationText,
    required String? updateLabel,
    required bool isMe,
    required ({
      String detailLabel,
      String listStatusLabel,
      Color dotColor,
      Color detailColor,
      IconData detailIcon,
      bool isSignalLost,
      bool isGhost,
      bool isConnected,
      bool isOffline,
    })
    conn,
    required FamilyMemberProtectionHealth? healthWarning,
    required AppPalette palette,
  }) {
    final baseStyle = TextStyle(
      fontSize: 13,
      height: 1.3,
      color: palette.textSecondary,
    );

    final shieldWidget = healthWarning == null
        ? null
        : Tooltip(
            message: healthWarning.isCritical
                ? 'Bảo vệ thiết bị cần khắc phục'
                : 'Cần chú ý thiết lập bảo vệ thiết bị',
            child: Icon(
              healthWarning.isCritical
                  ? Icons.gpp_bad_rounded
                  : Icons.gpp_maybe_rounded,
              key: Key('member_health_warning_$memberUid'),
              size: 15,
              color: healthWarning.isCritical
                  ? AppColors.danger
                  : _lowBatteryColor(palette),
            ),
          );

    if (conn.isSignalLost) {
      return Wrap(
        spacing: 5,
        runSpacing: 2,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Flexible(
                child: Text(
                  '$relationText · ',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: baseStyle,
                ),
              ),
              const Text(
                'Mất tín hiệu',
                style: TextStyle(
                  fontSize: 13,
                  height: 1.3,
                  fontWeight: FontWeight.w700,
                  color: AppColors.danger,
                ),
              ),
            ],
          ),
          ?shieldWidget,
        ],
      );
    }

    if (conn.isGhost) {
      final prefix = isMe ? '$relationText · Bạn · ' : '$relationText · ';
      return Wrap(
        spacing: 5,
        runSpacing: 2,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Text.rich(
            TextSpan(
              style: baseStyle,
              children: [
                TextSpan(text: prefix),
                WidgetSpan(
                  alignment: PlaceholderAlignment.middle,
                  child: Padding(
                    padding: const EdgeInsets.only(right: 3),
                    child: Icon(
                      Icons.visibility_off_rounded,
                      size: 13.5,
                      color: palette.textSecondary,
                    ),
                  ),
                ),
                const TextSpan(text: 'Đang ẩn vị trí'),
              ],
            ),
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
          ),
          ?shieldWidget,
        ],
      );
    }

    final String subtitleText;
    if (isMe) {
      subtitleText = conn.isOffline
          ? '$relationText · Bạn · Mất kết nối'
          : '$relationText · Bạn';
    } else if (conn.isConnected) {
      subtitleText = updateLabel != null
          ? '$relationText · $updateLabel'
          : relationText;
    } else if (conn.isOffline) {
      subtitleText = updateLabel != null
          ? '$relationText · $updateLabel'
          : '$relationText · Mất kết nối';
    } else if (updateLabel != null) {
      subtitleText = '$relationText · $updateLabel';
    } else if (conn.listStatusLabel == 'Chưa xác định') {
      subtitleText = relationText;
    } else {
      subtitleText = '$relationText · ${conn.listStatusLabel}';
    }

    if (shieldWidget == null) {
      return Text(
        subtitleText,
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
        style: baseStyle,
      );
    }

    return Wrap(
      spacing: 5,
      runSpacing: 2,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        Text(
          subtitleText,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: baseStyle,
        ),
        shieldWidget,
      ],
    );
  }

  Future<void> _showMemberDetailSheet(
    AppState appState,
    Family initialFamily,
    FamilyMember initialMember,
  ) async {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      builder: (sheetContext) => AnimatedBuilder(
        animation: appState,
        builder: (sheetContext, _) {
          final palette = AppPalette.of(sheetContext);
          final family = appState.myFamily ?? initialFamily;
          final member =
              family.memberByUid(initialMember.uid) ?? initialMember;
          final isMe = member.uid == appState.currentUserUid;
          final canManageOther = family.iAmParent && !isMe;
          final canEditOwnParentRelation = family.iAmParent && isMe;
          final canViewProtection = family.iAmParent || isMe;

          final presence = _presenceForMember(appState, member.uid);
          final battery =
              presence?.battery ?? (isMe ? appState.batteryLevel : null);
          final conn = _connectionStatus(
            appState: appState,
            member: member,
            presence: presence,
            isMe: isMe,
            palette: palette,
          );
          final isSignalLost = conn.isSignalLost;
          final isOutsideSafeZone =
              member.isChild &&
              family.iAmParent &&
              appState.isMemberOutsideSafeZone(member.uid);
          final exitAlert = isOutsideSafeZone
              ? appState.activeExitAlertFor(member.uid)
              : null;
          final dotColor = (isSignalLost || isOutsideSafeZone)
              ? AppColors.danger
              : conn.dotColor;

          final lastUpdatedTime = _extractDetailUpdateTime(presence);
          final emailValue =
              (member.email != null && member.email!.trim().isNotEmpty)
              ? member.email!.trim()
              : 'Chưa cập nhật';

          // Nhóm BẢO VỆ: chỉ hiển thị trong phạm vi quyền hiện có
          // (phụ huynh hoặc chính người dùng đang xem hồ sơ của mình).
          final protectionRows = <Widget>[];
          if (canViewProtection) {
            if (isOutsideSafeZone) {
              final alertDesc = exitAlert != null
                  ? 'Đã rời "${exitAlert.fenceName}"${exitAlert.distanceKm != null ? ' · Cách ${exitAlert.distanceKm!.toStringAsFixed(1)} km' : ''}'
                  : 'Đang ở ngoài vùng an toàn';
              protectionRows.add(
                _detailInfoItem(
                  palette: palette,
                  icon: Icons.warning_amber_rounded,
                  iconColor: AppColors.danger,
                  label: 'Cảnh báo vùng an toàn',
                  value: alertDesc,
                  valueColor: AppColors.danger,
                  trailing: TextButton(
                    key: Key('sheet_safe_zone_action_${member.uid}'),
                    onPressed: () {
                      Navigator.of(sheetContext).pop();
                      _focusMemberOnMap(appState, member, presence);
                    },
                    style: TextButton.styleFrom(
                      foregroundColor: AppColors.danger,
                      padding: const EdgeInsets.symmetric(horizontal: 10),
                      minimumSize: const Size(0, 34),
                    ),
                    child: const Text(
                      'Xem vị trí',
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ),
                ),
              );
            }

            if (isSignalLost) {
              final lostSinceText = member.signalLostSince != null
                  ? 'Mất tín hiệu định vị (${familyDateTimeLabel(member.signalLostSince)})'
                  : 'Đang mất tín hiệu định vị';
              protectionRows.add(
                _detailInfoItem(
                  palette: palette,
                  icon: Icons.signal_cellular_off_rounded,
                  iconColor: AppColors.danger,
                  label: 'Cảnh báo tín hiệu',
                  value: lostSinceText,
                  valueColor: AppColors.danger,
                  trailing: TextButton(
                    key: Key('sheet_signal_lost_alerts_${member.uid}'),
                    onPressed: () {
                      Navigator.of(sheetContext).pop();
                      Navigator.of(context).push(
                        MaterialPageRoute(
                          builder: (_) => const FamilyAlertsScreen(),
                        ),
                      );
                    },
                    style: TextButton.styleFrom(
                      foregroundColor: AppColors.danger,
                      padding: const EdgeInsets.symmetric(horizontal: 10),
                      minimumSize: const Size(0, 34),
                    ),
                    child: const Text(
                      'Chi tiết',
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ),
                ),
              );
            }

            final showSignalThresholdConfig =
                (family.iAmParent && member.isMonitoredRole) ||
                (isMe &&
                    member.isMonitoredRole &&
                    member.signalThresholdMinutes != null);
            if (showSignalThresholdConfig) {
              final threshold = member.signalThresholdMinutes ?? 30;
              final thresholdText = threshold == 0
                  ? 'Báo khi mất tín hiệu: Đã tắt'
                  : 'Báo khi mất tín hiệu: Sau $threshold phút';
              protectionRows.add(
                _detailInfoItem(
                  palette: palette,
                  icon: threshold == 0
                      ? Icons.notifications_off_outlined
                      : Icons.timer_outlined,
                  iconColor: threshold == 0
                      ? palette.textSecondary
                      : palette.accent,
                  label: 'Cấu hình mất tín hiệu',
                  value: thresholdText,
                ),
              );
            }

            final health = appState.protectionHealthService.healthForMember(
              member.uid,
            );
            protectionRows.add(
              _detailProtectionHealthItem(
                key: Key('sheet_protection_health_${member.uid}'),
                palette: palette,
                health: health,
                onTap: () {
                  Navigator.of(sheetContext).pop();
                  Navigator.of(context).push(
                    MaterialPageRoute(
                      builder: (_) =>
                          ProtectionHealthScreen(familyId: family.id),
                    ),
                  );
                },
              ),
            );

            if (member.guardianLocked) {
              protectionRows.add(
                _detailInfoItem(
                  palette: palette,
                  icon: Icons.lock_outline_rounded,
                  iconColor: palette.accent,
                  label: 'Trạng thái giám hộ',
                  value: isMe
                      ? 'Đang được phụ huynh giám hộ vị trí'
                      : 'Đang khóa giám hộ vị trí',
                ),
              );
            }
          }

          // Nhóm QUẢN LÝ: chỉ hiển thị các hành động hợp lệ theo đúng phân quyền hiện tại.
          final managementRows = <Widget>[];
          if (canManageOther || canEditOwnParentRelation) {
            managementRows.add(
              _detailActionItem(
                key: Key('member_action_role_${member.uid}'),
                palette: palette,
                icon: Icons.manage_accounts_outlined,
                label: isMe
                    ? 'Đổi xưng hô (Bố / Mẹ)'
                    : 'Đổi vai trò Phụ huynh/Con',
                onTap: () {
                  Navigator.of(sheetContext).pop();
                  _showRoleDialog(appState, member);
                },
              ),
            );
          }
          if (canManageOther && member.isMonitoredRole) {
            managementRows.add(
              _detailActionItem(
                key: Key('member_action_signal_${member.uid}'),
                palette: palette,
                icon: Icons.timer_outlined,
                label: 'Cài ngưỡng mất tín hiệu',
                onTap: () {
                  Navigator.of(sheetContext).pop();
                  _showSignalDialog(appState, member);
                },
              ),
            );
          }
          if (canManageOther) {
            managementRows.add(
              _detailActionItem(
                key: Key('member_action_remove_${member.uid}'),
                palette: palette,
                icon: Icons.person_remove_outlined,
                label: 'Xóa khỏi gia đình',
                destructive: true,
                onTap: () {
                  Navigator.of(sheetContext).pop();
                  _confirmRemove(appState, member);
                },
              ),
            );
          }

          final infoRows = <Widget>[
            if(isMe || family.iAmParent && member.isChild)
              _detailInfoItem(palette:palette,icon:Icons.privacy_tip_outlined,iconColor:palette.accent,
                label:'Quyền riêng tư & Giám hộ',value:ageLabel(member),
                trailing:const Icon(Icons.chevron_right),
                onTap:(){
                  Navigator.of(sheetContext).pop();
                  Navigator.of(context).push(MaterialPageRoute(builder:(_)=>const GuardianPrivacyScreen()));
                }),
            _detailInfoItem(
              palette: palette,
              icon: Icons.mail_outline_rounded,
              iconColor: palette.textSecondary,
              label: 'Email',
              value: emailValue,
            ),
            _detailInfoItem(
              palette: palette,
              icon: member.isChild
                  ? Icons.child_care_rounded
                  : (member.isElder
                        ? Icons.elderly_rounded
                        : Icons.family_restroom_rounded),
              iconColor: palette.accent,
              label: 'Vai trò',
              value: member.roleLabel,
            ),
            _detailInfoItem(
              palette: palette,
              icon: conn.detailIcon,
              iconColor: conn.detailColor,
              label: 'Trạng thái kết nối',
              value: conn.detailLabel,
              valueColor: conn.isSignalLost
                  ? AppColors.danger
                  : palette.textPrimary,
            ),
            _detailInfoItem(
              palette: palette,
              icon: _batteryIconFor(battery),
              iconColor: _batteryIconColor(battery, palette),
              label: 'Pin thiết bị',
              value: battery == null ? '—' : '${battery.clamp(0, 100)}%',
              valueColor: battery != null && battery <= 20
                  ? _lowBatteryColor(palette)
                  : palette.textPrimary,
            ),
            if (lastUpdatedTime != null)
              _detailInfoItem(
                palette: palette,
                icon: Icons.schedule_rounded,
                iconColor: palette.textSecondary,
                label: 'Cập nhật gần nhất',
                value: lastUpdatedTime,
              ),
          ];

          return ConstrainedBox(
            key: Key('member_detail_sheet_${member.uid}'),
            constraints: BoxConstraints(
              maxHeight: MediaQuery.sizeOf(sheetContext).height * 0.88,
            ),
            child: Container(
              decoration: BoxDecoration(
                color: palette.surface,
                borderRadius: const BorderRadius.vertical(
                  top: Radius.circular(24),
                ),
                border: Border(
                  top: BorderSide(color: palette.border, width: 0.8),
                ),
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const SizedBox(height: 10),
                  Container(
                    width: 38,
                    height: 4,
                    decoration: BoxDecoration(
                      color: palette.border,
                      borderRadius: BorderRadius.circular(999),
                    ),
                  ),
                  Flexible(
                    child: SingleChildScrollView(
                      padding: EdgeInsets.fromLTRB(
                        20,
                        16,
                        20,
                        MediaQuery.paddingOf(sheetContext).bottom + 24,
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Center(
                            child: SizedBox(
                              width: 64,
                              height: 64,
                              child: Stack(
                                clipBehavior: Clip.none,
                                children: [
                                  FamilyAvatar(
                                    name: member.displayName,
                                    photoUrl: member.photoUrl,
                                    size: 64,
                                    isChild: member.isChild,
                                  ),
                                  Positioned(
                                    right: 0,
                                    bottom: 0,
                                    child: Container(
                                      width: 16,
                                      height: 16,
                                      decoration: BoxDecoration(
                                        color: dotColor,
                                        shape: BoxShape.circle,
                                        border: Border.all(
                                          color: palette.surface,
                                          width: 2.5,
                                        ),
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                          const SizedBox(height: 12),
                          Text(
                            member.displayName,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              fontSize: 19,
                              height: 1.25,
                              fontWeight: FontWeight.w800,
                              color: palette.textPrimary,
                            ),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            isMe
                                ? '${_memberRelationOrRole(member)} · Bạn'
                                : _memberRelationOrRole(member),
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              fontSize: 14,
                              fontWeight: FontWeight.w600,
                              color: palette.textSecondary,
                            ),
                          ),
                          const SizedBox(height: 20),
                          _detailGroupTitle('THÔNG TIN', palette),
                          _detailGroupCard(palette, infoRows),
                          if (protectionRows.isNotEmpty) ...[
                            const SizedBox(height: 16),
                            _detailGroupTitle('BẢO VỆ', palette),
                            _detailGroupCard(palette, protectionRows),
                          ],
                          if (managementRows.isNotEmpty) ...[
                            const SizedBox(height: 16),
                            _detailGroupTitle('QUẢN LÝ', palette),
                            _detailGroupCard(palette, managementRows),
                          ],
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _detailGroupTitle(String title, AppPalette palette) => Padding(
    padding: const EdgeInsets.fromLTRB(4, 0, 4, 8),
    child: Text(
      title,
      style: TextStyle(
        fontSize: 12,
        fontWeight: FontWeight.w800,
        letterSpacing: 0.5,
        color: palette.textSecondary,
      ),
    ),
  );

  Widget _detailGroupCard(AppPalette palette, List<Widget> rows) => Container(
    clipBehavior: Clip.antiAlias,
    decoration: BoxDecoration(
      color: palette.isDark ? palette.surfaceSubtle : palette.background,
      borderRadius: BorderRadius.circular(16),
      border: Border.all(color: palette.border),
    ),
    child: Material(
      color: Colors.transparent,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (var i = 0; i < rows.length; i++) ...[
            rows[i],
            if (i < rows.length - 1)
              Divider(
                height: 1,
                thickness: 0.8,
                indent: 56,
                endIndent: 14,
                color: palette.divider,
              ),
          ],
        ],
      ),
    ),
  );

  Widget _detailProtectionHealthItem({
    Key? key,
    required AppPalette palette,
    required FamilyMemberProtectionHealth? health,
    required VoidCallback onTap,
  }) {
    final (icon, iconColor, headline) = switch (health) {
      null => (
        Icons.shield_outlined,
        palette.textSecondary,
        'Chưa có dữ liệu kiểm tra',
      ),
      _ when health.isCritical => (
        Icons.gpp_bad_rounded,
        AppColors.danger,
        'Cần khắc phục sớm',
      ),
      _ when health.isDegraded => (
        Icons.gpp_maybe_rounded,
        _lowBatteryColor(palette),
        'Cần chú ý',
      ),
      _ => (Icons.verified_user_outlined, palette.safe, 'Đang bảo vệ ổn định'),
    };
    final hasIssues =
        health != null && (health.isCritical || health.isDegraded);
    final issueSentences = hasIssues
        ? _vietnameseProtectionIssues(health.issues)
        : const <String>[];
    final headlineColor = (health != null && health.isCritical)
        ? AppColors.danger
        : (health != null && health.isDegraded
              ? _lowBatteryColor(palette)
              : palette.textPrimary);

    return InkWell(
      key: key,
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        child: Row(
          crossAxisAlignment: hasIssues
              ? CrossAxisAlignment.start
              : CrossAxisAlignment.center,
          children: [
            Container(
              width: 32,
              height: 32,
              margin: EdgeInsets.only(top: hasIssues ? 2 : 0),
              decoration: BoxDecoration(
                color: iconColor.withValues(
                  alpha: palette.isDark ? 0.18 : 0.10,
                ),
                borderRadius: BorderRadius.circular(9),
              ),
              child: Icon(icon, size: 17, color: iconColor),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Tình trạng bảo vệ',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: palette.textSecondary,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    headline,
                    style: TextStyle(
                      fontSize: 14.5,
                      fontWeight: FontWeight.w700,
                      color: headlineColor,
                    ),
                  ),
                  if (issueSentences.isNotEmpty) ...[
                    const SizedBox(height: 6),
                    for (var i = 0; i < issueSentences.length; i++)
                      Padding(
                        padding: EdgeInsets.only(
                          bottom: i < issueSentences.length - 1 ? 5 : 0,
                        ),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Padding(
                              padding: const EdgeInsets.only(top: 6, right: 7),
                              child: Container(
                                width: 5,
                                height: 5,
                                decoration: BoxDecoration(
                                  color: iconColor,
                                  shape: BoxShape.circle,
                                ),
                              ),
                            ),
                            Expanded(
                              child: Text(
                                issueSentences[i],
                                style: TextStyle(
                                  fontSize: 13.5,
                                  height: 1.38,
                                  fontWeight: FontWeight.w500,
                                  color: palette.textPrimary,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                  ],
                ],
              ),
            ),
            const SizedBox(width: 8),
            Padding(
              padding: EdgeInsets.only(top: hasIssues ? 4 : 0),
              child: Icon(
                Icons.chevron_right_rounded,
                size: 20,
                color: palette.iconInactive,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _detailInfoItem({
    Key? key,
    required AppPalette palette,
    required IconData icon,
    required Color iconColor,
    required String label,
    required String value,
    Color? valueColor,
    VoidCallback? onTap,
    Widget? trailing,
  }) {
    final content = Padding(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Container(
            width: 32,
            height: 32,
            decoration: BoxDecoration(
              color: iconColor.withValues(alpha: palette.isDark ? 0.18 : 0.10),
              borderRadius: BorderRadius.circular(9),
            ),
            child: Icon(icon, size: 17, color: iconColor),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  label,
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: palette.textSecondary,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  value,
                  style: TextStyle(
                    fontSize: 14.5,
                    fontWeight: FontWeight.w700,
                    color: valueColor ?? palette.textPrimary,
                  ),
                ),
              ],
            ),
          ),
          if (trailing != null) ...[const SizedBox(width: 8), trailing],
        ],
      ),
    );
    if (onTap == null) {
      return KeyedSubtree(key: key, child: content);
    }
    return InkWell(key: key, onTap: onTap, child: content);
  }

  Widget _detailActionItem({
    Key? key,
    required AppPalette palette,
    required IconData icon,
    required String label,
    required VoidCallback onTap,
    bool destructive = false,
  }) {
    final fg = destructive ? AppColors.danger : palette.textPrimary;
    final iconColor = destructive ? AppColors.danger : palette.accent;
    return InkWell(
      key: key,
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
        child: Row(
          children: [
            Container(
              width: 32,
              height: 32,
              decoration: BoxDecoration(
                color: iconColor.withValues(
                  alpha: palette.isDark ? 0.18 : 0.10,
                ),
                borderRadius: BorderRadius.circular(9),
              ),
              child: Icon(icon, size: 17, color: iconColor),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                label,
                style: TextStyle(
                  fontSize: 14.5,
                  fontWeight: FontWeight.w700,
                  color: fg,
                ),
              ),
            ),
            Icon(
              Icons.chevron_right_rounded,
              size: 20,
              color: destructive
                  ? AppColors.danger.withValues(alpha: 0.7)
                  : palette.iconInactive,
            ),
          ],
        ),
      ),
    );
  }

  Widget _card({required Widget child}) {
    final palette = AppPalette.of(context);
    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: palette.surface,
        borderRadius: BorderRadius.circular(22),
        border: Border.all(color: palette.border),
        boxShadow: palette.cardShadow,
      ),
      child: child,
    );
  }

  Widget _notice({
    required IconData icon,
    required Color color,
    required String text,
  }) {
    final palette = AppPalette.of(context);
    final resolvedColor = palette.isDark && color == AppColors.accentBlue
        ? AppColors.lanternGold
        : color;
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: resolvedColor.withValues(alpha: palette.isDark ? 0.16 : 0.08),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: resolvedColor.withValues(alpha: 0.30)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, color: resolvedColor, size: 21),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              text,
              style: TextStyle(
                fontSize: 14,
                height: 1.45,
                color: palette.textPrimary,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _incomingInvitationsSection(AppState appState) {
    final invites = appState.incomingFamilyInvitations;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final inv in invites) ...[
          Container(
            key: Key('incoming_invite_${inv.id}'),
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: AppColors.accentBlueBg,
              borderRadius: BorderRadius.circular(20),
              border: Border.all(
                color: AppColors.accentBlue.withValues(alpha: 0.4),
                width: 1.2,
              ),
              boxShadow: AppColors.softShadow,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Container(
                      width: 38,
                      height: 38,
                      decoration: BoxDecoration(
                        color: AppColors.accentBlue.withValues(alpha: 0.14),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: const Icon(
                        Icons.mark_email_unread_rounded,
                        color: AppColors.accentBlue,
                        size: 20,
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Lời mời vào “${inv.familyName}”',
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.w800,
                              color: AppColors.textPrimary,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            'Từ ${inv.inviterName} · Vai trò: ${inv.roleLabel}'
                            '${inv.relation != null && inv.relation!.isNotEmpty ? ' (${inv.relation})' : ''}',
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
                  ],
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(
                      child: OutlinedButton(
                        key: Key('reject_invite_${inv.id}'),
                        onPressed: _busy
                            ? null
                            : () => _run(
                                () => appState.respondToFamilyInvitation(
                                  inv,
                                  accept: false,
                                ),
                                'Đã từ chối lời mời',
                              ),
                        style: OutlinedButton.styleFrom(
                          foregroundColor: AppColors.danger,
                          side: BorderSide(
                            color: AppColors.danger.withValues(alpha: 0.5),
                          ),
                          padding: const EdgeInsets.symmetric(vertical: 11),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12),
                          ),
                        ),
                        child: const Text('Từ chối'),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: FilledButton.icon(
                        key: Key('accept_invite_${inv.id}'),
                        onPressed: _busy
                            ? null
                            : () => _run(
                                () => appState.respondToFamilyInvitation(
                                  inv,
                                  accept: true,
                                ),
                                'Đã tham gia gia đình “${inv.familyName}”',
                              ),
                        icon: const Icon(Icons.check_rounded, size: 18),
                        label: const Text('Chấp nhận'),
                        style: FilledButton.styleFrom(
                          backgroundColor: AppColors.safeGreen,
                          padding: const EdgeInsets.symmetric(vertical: 11),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: 10),
        ],
      ],
    );
  }

  Widget _outgoingInvitationTile(AppState appState, FamilyInvitation inv) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppColors.borderLight),
      ),
      child: Row(
        children: [
          Container(
            width: 38,
            height: 38,
            decoration: BoxDecoration(
              color: const Color(0xFFD97706).withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(12),
            ),
            child: const Icon(
              Icons.schedule_send_rounded,
              color: Color(0xFFD97706),
              size: 19,
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  inv.recipientName != null && inv.recipientName!.isNotEmpty
                      ? '${inv.recipientName} (${inv.recipientEmail})'
                      : inv.recipientEmail,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w800,
                    color: AppColors.textPrimary,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  'Đang chờ chấp nhận · ${inv.roleLabel}'
                  '${inv.relation != null && inv.relation!.isNotEmpty ? ' (${inv.relation})' : ''}',
                  style: const TextStyle(
                    fontSize: 12,
                    color: AppColors.textSecondary,
                  ),
                ),
              ],
            ),
          ),
          TextButton(
            onPressed: _busy
                ? null
                : () => _run(
                    () => appState.revokeFamilyInvitation(inv),
                    'Đã hủy lời mời',
                  ),
            style: TextButton.styleFrom(foregroundColor: AppColors.danger),
            child: const Text('Hủy'),
          ),
        ],
      ),
    );
  }

  Future<void> _showAddMemberSheet(AppState appState) async {
    var role = FamilyRole.child;
    final emailCtrl = TextEditingController();
    final relationCtrl = TextEditingController();
    String? inviteCode;
    DateTime? expiresAt;
    var creating = false;

    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(26)),
      ),
      builder: (sheetContext) => StatefulBuilder(
        builder: (sheetContext, setSheetState) => Padding(
          padding: EdgeInsets.fromLTRB(
            20,
            18,
            20,
            MediaQuery.viewInsetsOf(sheetContext).bottom + 22,
          ),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const Text(
                  'Thêm thành viên gia đình',
                  style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
                ),
                const SizedBox(height: 6),
                const Text(
                  'Nhập email người thân để gửi lời mời trực tiếp. Người kia chỉ cần bấm Chấp nhận ở tab Gia đình là vào ngay.',
                  style: TextStyle(
                    fontSize: 13,
                    height: 1.4,
                    color: AppColors.textSecondary,
                  ),
                ),
                const SizedBox(height: 10),
                SegmentedButton<String>(
                  segments: const [
                    ButtonSegment(
                      value: FamilyRole.child,
                      icon: Icon(Icons.child_care_rounded),
                      label: Text('Con'),
                    ),
                    ButtonSegment(
                      value: FamilyRole.elder,
                      icon: Icon(Icons.elderly_rounded),
                      label: Text('Ông/Bà'),
                    ),
                    ButtonSegment(
                      value: FamilyRole.parent,
                      icon: Icon(Icons.family_restroom_rounded),
                      label: Text('Phụ huynh'),
                    ),
                  ],
                  selected: {role},
                  onSelectionChanged: (values) =>
                      setSheetState(() => role = values.first),
                ),
                const SizedBox(height: 8),
                SizedBox(
                  height: 34,
                  child: ListView(
                    scrollDirection: Axis.horizontal,
                    children: [
                      for (final rel
                          in role == FamilyRole.parent
                              ? const ['Mẹ', 'Bố', 'Vợ', 'Chồng']
                              : role == FamilyRole.elder
                              ? const ['Ông', 'Bà', 'Người cao tuổi']
                              : const [
                                  'Chị gái',
                                  'Anh trai',
                                  'Em gái',
                                  'Em trai',
                                  'Con gái',
                                  'Con trai',
                                ])
                        Padding(
                          padding: const EdgeInsets.only(right: 6),
                          child: ChoiceChip(
                            materialTapTargetSize:
                                MaterialTapTargetSize.shrinkWrap,
                            visualDensity: const VisualDensity(
                              horizontal: -2,
                              vertical: -3,
                            ),
                            label: Text(
                              rel,
                              style: const TextStyle(fontSize: 12),
                            ),
                            selected: relationCtrl.text.trim() == rel,
                            onSelected: (_) =>
                                setSheetState(() => relationCtrl.text = rel),
                          ),
                        ),
                    ],
                  ),
                ),
                const SizedBox(height: 8),
                TextField(
                  key: const Key('invite_member_email_field'),
                  controller: emailCtrl,
                  keyboardType: TextInputType.emailAddress,
                  decoration: const InputDecoration(
                    isDense: true,
                    labelText: 'Email người thân *',
                    hintText: 'Ví dụ: m2@gmail.com',
                    prefixIcon: Icon(Icons.email_outlined),
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 8),
                TextField(
                  controller: relationCtrl,
                  decoration: const InputDecoration(
                    isDense: true,
                    labelText: 'Quan hệ (chọn nhanh ở trên hoặc tự nhập)',
                    hintText: 'Ví dụ: Mẹ, Vợ, Chị gái, Em trai...',
                    prefixIcon: Icon(Icons.badge_outlined),
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 10),
                FilledButton.icon(
                  key: const Key('send_family_invite_email_btn'),
                  onPressed: creating
                      ? null
                      : () async {
                          final email = emailCtrl.text.trim();
                          if (email.isEmpty || !email.contains('@')) {
                            _snack('Vui lòng nhập email hợp lệ', error: true);
                            return;
                          }
                          setSheetState(() => creating = true);
                          final error = await appState
                              .sendFamilyEmailInvitation(
                                email: email,
                                role: role,
                                relation: relationCtrl.text.trim().isEmpty
                                    ? null
                                    : relationCtrl.text.trim(),
                              );
                          if (!sheetContext.mounted) return;
                          setSheetState(() => creating = false);
                          if (error == null) {
                            Navigator.of(sheetContext).pop();
                            _snack(
                              'Đã gửi lời mời tới $email. Chờ họ bấm Chấp nhận!',
                            );
                          } else {
                            _snack(error, error: true);
                          }
                        },
                  icon: const Icon(Icons.send_rounded),
                  label: const Text('Gửi lời mời'),
                  style: FilledButton.styleFrom(
                    padding: const EdgeInsets.symmetric(vertical: 14),
                  ),
                ),
                const SizedBox(height: 18),
                const Divider(),
                const SizedBox(height: 10),
                const Text(
                  'Hoặc tạo mã mời 6 số (dùng 1 lần trong 10 phút)',
                  style: TextStyle(fontWeight: FontWeight.w800),
                ),
                const SizedBox(height: 10),
                if (inviteCode != null) ...[
                  Container(
                    key: const Key('family_invite_code_box'),
                    padding: const EdgeInsets.all(16),
                    decoration: BoxDecoration(
                      color: AppColors.accentBlueBg,
                      borderRadius: BorderRadius.circular(18),
                    ),
                    child: Column(
                      children: [
                        const Text(
                          'Mã mời của gia đình',
                          style: TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w700,
                            color: AppColors.textSecondary,
                          ),
                        ),
                        const SizedBox(height: 4),
                        SelectableText(
                          inviteCode!,
                          key: const Key('family_invite_code'),
                          style: const TextStyle(
                            fontSize: 36,
                            fontWeight: FontWeight.w900,
                            letterSpacing: 6,
                            color: AppColors.accentBlueDark,
                          ),
                        ),
                        Text(
                          'Vai trò: ${FamilyRole.label(role)}'
                          '${expiresAt != null ? ' · Hết hạn ${familyDateTimeLabel(expiresAt)}' : ''}',
                          style: const TextStyle(
                            fontSize: 12.5,
                            color: AppColors.textSecondary,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 12),
                ],
                OutlinedButton.icon(
                  key: const Key('create_invite_code_btn'),
                  onPressed: creating
                      ? null
                      : () async {
                          setSheetState(() => creating = true);
                          final result = await appState.createFamilyInvite(
                            role: role,
                            relation: relationCtrl.text.trim().isEmpty
                                ? null
                                : relationCtrl.text.trim(),
                          );
                          if (!sheetContext.mounted) return;
                          setSheetState(() {
                            creating = false;
                            inviteCode = result.code;
                            expiresAt = result.expiresAt;
                          });
                          if (result.error != null) {
                            _snack(result.error!, error: true);
                          }
                        },
                  icon: const Icon(Icons.key_rounded),
                  label: Text(
                    inviteCode == null ? 'Tạo mã mời 6 số' : 'Tạo mã mời khác',
                  ),
                  style: OutlinedButton.styleFrom(
                    padding: const EdgeInsets.symmetric(vertical: 13),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    unawaited(
      Future<void>.delayed(const Duration(milliseconds: 400), () {
        emailCtrl.dispose();
        relationCtrl.dispose();
      }),
    );
  }

  Future<void> _showRoleDialog(AppState appState, FamilyMember member) async {
    var role = member.role ?? FamilyRole.child;
    final relationCtrl = TextEditingController(text: member.relation ?? '');
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (dialogContext, setDialogState) => AlertDialog(
          title: Text('Vai trò của ${member.displayName}'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SegmentedButton<String>(
                segments: const [
                  ButtonSegment(value: FamilyRole.child, label: Text('Con')),
                  ButtonSegment(value: FamilyRole.elder, label: Text('Ông/Bà')),
                  ButtonSegment(
                    value: FamilyRole.parent,
                    label: Text('Phụ huynh'),
                  ),
                ],
                selected: {role},
                onSelectionChanged: (values) => setDialogState(() {
                  role = values.first;
                  if (role == FamilyRole.parent &&
                      !const [
                        'Bố',
                        'Mẹ',
                        'Vợ',
                        'Chồng',
                      ].contains(relationCtrl.text.trim())) {
                    relationCtrl.text = 'Mẹ';
                  } else if (role == FamilyRole.elder &&
                      !const [
                        'Ông',
                        'Bà',
                        'Người cao tuổi',
                      ].contains(relationCtrl.text.trim())) {
                    relationCtrl.text = 'Ông';
                  } else if (role == FamilyRole.child &&
                      const [
                        'Bố',
                        'Mẹ',
                        'Vợ',
                        'Chồng',
                        'Bố/Mẹ',
                        'Ông',
                        'Bà',
                      ].contains(relationCtrl.text.trim())) {
                    relationCtrl.text = 'Chị gái';
                  }
                }),
              ),
              const SizedBox(height: 10),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  for (final rel
                      in role == FamilyRole.parent
                          ? const ['Bố', 'Mẹ', 'Vợ', 'Chồng']
                          : role == FamilyRole.elder
                          ? const ['Ông', 'Bà', 'Người cao tuổi']
                          : const [
                              'Chị gái',
                              'Anh trai',
                              'Em gái',
                              'Em trai',
                              'Con gái',
                              'Con trai',
                            ])
                    ChoiceChip(
                      visualDensity: VisualDensity.compact,
                      label: Text(rel),
                      selected: relationCtrl.text.trim() == rel,
                      onSelected: (_) =>
                          setDialogState(() => relationCtrl.text = rel),
                    ),
                ],
              ),
              const SizedBox(height: 12),
              TextField(
                controller: relationCtrl,
                decoration: const InputDecoration(
                  labelText: 'Quan hệ (Bố, Mẹ, Vợ, Chị gái, Em trai...)',
                  border: OutlineInputBorder(),
                ),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, false),
              child: const Text('Hủy'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(dialogContext, true),
              child: const Text('Lưu'),
            ),
          ],
        ),
      ),
    );
    if (confirmed == true && mounted) {
      await _run(
        () => appState.updateFamilyMemberRole(
          member.uid,
          role: role,
          relation: relationCtrl.text.trim().isEmpty
              ? null
              : relationCtrl.text.trim(),
        ),
        'Đã đổi vai trò của ${member.displayName}',
      );
    }
    unawaited(
      Future<void>.delayed(
        const Duration(milliseconds: 400),
        relationCtrl.dispose,
      ),
    );
  }

  Future<void> _showSignalDialog(AppState appState, FamilyMember member) async {
    var threshold = member.signalThresholdMinutes ?? 30;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (dialogContext, setDialogState) => AlertDialog(
          title: const Text('Ngưỡng mất tín hiệu định vị'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Nếu ${member.displayName} mất tín hiệu định vị quá thời gian này, phụ huynh và nhóm gia đình sẽ nhận cảnh báo.',
                style: const TextStyle(
                  fontSize: 13,
                  height: 1.4,
                  color: AppColors.textSecondary,
                ),
              ),
              const SizedBox(height: 14),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final minutes in const [0, 1, 5, 10, 15, 30, 60])
                    ChoiceChip(
                      label: Text(
                        minutes == 0 ? 'Tắt cảnh báo' : '$minutes phút',
                      ),
                      selected: threshold == minutes,
                      onSelected: (_) =>
                          setDialogState(() => threshold = minutes),
                    ),
                ],
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, false),
              child: const Text('Hủy'),
            ),
            FilledButton(
              key: const Key('save_signal_threshold_btn'),
              onPressed: () => Navigator.pop(dialogContext, true),
              child: const Text('Lưu'),
            ),
          ],
        ),
      ),
    );
    if (confirmed == true && mounted) {
      await _run(
        () => appState.setChildSignalThreshold(member.uid, threshold),
        threshold == 0
            ? 'Đã tắt cảnh báo mất tín hiệu cho ${member.displayName}'
            : 'Đã cài ngưỡng mất tín hiệu $threshold phút cho ${member.displayName}',
      );
    }
  }

  Future<void> _confirmRemove(AppState appState, FamilyMember member) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Xóa khỏi gia đình?'),
        content: Text(
          '${member.displayName} sẽ không còn là thành viên gia đình và không nhận cảnh báo/việc nhà nữa.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Hủy'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: AppColors.danger),
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('Xóa'),
          ),
        ],
      ),
    );
    if (confirmed == true && mounted) {
      await _run(
        () => appState.removeMemberFromFamily(member.uid),
        'Đã xóa ${member.displayName} khỏi gia đình',
      );
    }
  }

  static const String _allChildrenTargetUid = '__ALL_CHILDREN__';

  List<Widget> _safeZonesSection(
    AppState appState,
    Family family,
    bool isParent,
  ) {
    final childMembers = family.members.where((m) => m.isChild).toList();
    final childUids = childMembers.map((m) => m.uid).toSet();
    final zones = isParent
        ? appState.guardianSafeZones
              .where(
                (z) =>
                    z.targetUid == null ||
                    childUids.contains(z.targetUid) ||
                    family.memberByUid(z.targetUid!) != null,
              )
              .toList(growable: false)
        : appState.myTargetSafeZones;

    return [
      Row(
        children: [
          Expanded(
            child: FamilySectionTitle(
              'VÙNG AN TOÀN GIA ĐÌNH (${zones.length})',
            ),
          ),
          if (isParent)
            TextButton.icon(
              key: const Key('add_family_safe_zone_btn'),
              onPressed: _busy
                  ? null
                  : () => _openSafeZoneSetup(
                      appState,
                      family,
                      initialName: 'Nhà riêng',
                      initialZoneType: 'home',
                    ),
              icon: const Icon(Icons.add_location_alt_rounded, size: 18),
              label: const Text(
                'Thêm vùng',
                style: TextStyle(fontWeight: FontWeight.w700),
              ),
              style: TextButton.styleFrom(
                foregroundColor: AppColors.accentBlue,
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 4,
                ),
              ),
            ),
        ],
      ),
      if (zones.isEmpty)
        _notice(
          icon: Icons.shield_outlined,
          color: AppColors.accentBlue,
          text: isParent
              ? 'Chưa có vùng an toàn nào. Thiết lập Nhà riêng, Nhà ông bà, Họ hàng hoặc Trường học để nhận cảnh báo ngay khi con rời khỏi khu vực.'
              : 'Phụ huynh chưa thiết lập vùng an toàn nào cho bạn.',
        )
      else
        for (final zone in zones) ...[
          _safeZoneTile(appState, family, zone, isParent),
          const SizedBox(height: 10),
        ],
    ];
  }

  Widget _safeZoneTile(
    AppState appState,
    Family family,
    Geofence zone,
    bool isParent,
  ) {
    final targetMember = zone.targetUid != null
        ? family.memberByUid(zone.targetUid!)
        : null;
    final radiusMeters = zone.effectiveRadiusMeters;
    final radiusText = radiusMeters >= 1000
        ? '${(radiusMeters / 1000).toStringAsFixed(1)} km'
        : '${radiusMeters.round()} m';
    final icon = switch (zone.zoneType) {
      'home' => Icons.home_rounded,
      'school' => Icons.school_rounded,
      _ => Icons.location_on_rounded,
    };
    final isBreached =
        isParent &&
        zone.isEnabled &&
        zone.targetUid != null &&
        appState.isMemberOutsideSafeZone(zone.targetUid!);
    final accent = isBreached
        ? const Color(0xFFDC2626)
        : (zone.isEnabled
              ? (zone.isInside ? AppColors.safeGreen : const Color(0xFFD97706))
              : AppColors.textSecondary);

    return Container(
      key: Key('family_safe_zone_${zone.id}'),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: isBreached ? const Color(0xFFFEF2F2) : AppColors.surface,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(
          color: isBreached
              ? const Color(0xFFDC2626)
              : (zone.isEnabled
                    ? accent.withValues(alpha: 0.28)
                    : AppColors.borderLight),
          width: isBreached ? 1.8 : 1.0,
        ),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Container(
            width: 42,
            height: 42,
            decoration: BoxDecoration(
              color: accent.withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(13),
            ),
            child: Icon(icon, color: accent, size: 21),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  zone.name,
                  style: const TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w700,
                    color: AppColors.textPrimary,
                  ),
                ),
                const SizedBox(height: 3),
                Text(
                  '${targetMember != null ? 'Giám sát: ${targetMember.displayName} · ' : ''}Bán kính $radiusText',
                  style: const TextStyle(
                    fontSize: 12.5,
                    color: AppColors.textSecondary,
                  ),
                ),
                const SizedBox(height: 5),
                Wrap(
                  spacing: 6,
                  runSpacing: 4,
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 2,
                      ),
                      decoration: BoxDecoration(
                        color: accent.withValues(alpha: 0.12),
                        borderRadius: BorderRadius.circular(999),
                      ),
                      child: Text(
                        !zone.isEnabled
                            ? 'Đang tắt'
                            : (isBreached
                                  ? 'Ngoài vùng an toàn'
                                  : (zone.isInside
                                        ? 'Đang trong vùng'
                                        : 'Đang theo dõi')),
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                          color: accent,
                        ),
                      ),
                    ),
                    if (zone.maxOutsideMinutes > 0)
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 2,
                        ),
                        decoration: BoxDecoration(
                          color: AppColors.accentBlueBg,
                          borderRadius: BorderRadius.circular(999),
                        ),
                        child: Text(
                          'Báo nếu ra >${zone.maxOutsideMinutes} phút',
                          style: const TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w600,
                            color: AppColors.accentBlueDark,
                          ),
                        ),
                      ),
                  ],
                ),
              ],
            ),
          ),
          if (isParent) ...[
            Switch.adaptive(
              value: zone.isEnabled,
              activeTrackColor: AppColors.safeGreen,
              onChanged: _busy
                  ? null
                  : (val) => _toggleSafeZone(appState, zone, val),
            ),
            PopupMenuButton<String>(
              icon: const Icon(
                Icons.more_vert_rounded,
                size: 20,
                color: AppColors.textSecondary,
              ),
              onSelected: (action) {
                if (action == 'edit') {
                  _openSafeZoneSetup(
                    appState,
                    family,
                    existingZone: zone,
                    initialName: zone.name,
                    initialZoneType: zone.zoneType,
                  );
                } else if (action == 'delete') {
                  _confirmDeleteSafeZone(appState, zone);
                }
              },
              itemBuilder: (_) => const [
                PopupMenuItem(
                  value: 'edit',
                  child: Row(
                    children: [
                      Icon(Icons.edit_location_alt_rounded, size: 18),
                      SizedBox(width: 8),
                      Text('Chỉnh sửa vị trí / bán kính'),
                    ],
                  ),
                ),
                PopupMenuItem(
                  value: 'delete',
                  child: Row(
                    children: [
                      Icon(
                        Icons.delete_outline_rounded,
                        size: 18,
                        color: AppColors.danger,
                      ),
                      SizedBox(width: 8),
                      Text(
                        'Xóa vùng an toàn',
                        style: TextStyle(color: AppColors.danger),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }

  Future<void> _openSafeZoneSetup(
    AppState appState,
    Family family, {
    Geofence? existingZone,
    String initialName = 'Nhà riêng',
    String initialZoneType = 'home',
  }) async {
    final children = family.members.where((m) => m.isChild).toList();
    if (children.isEmpty) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Hãy mời ít nhất 1 tài khoản con vào gia đình trước khi thiết lập vùng an toàn.',
          ),
        ),
      );
      return;
    }

    final options = <SafeZoneTargetOption>[
      if (existingZone == null && children.length > 1)
        SafeZoneTargetOption(
          uid: _allChildrenTargetUid,
          name: 'Tất cả các con (${children.length})',
          location: appState.currentLocation,
        ),
      for (final child in children)
        SafeZoneTargetOption(
          uid: child.uid,
          name: child.displayName,
          location: appState.findMemberById(child.uid)?.location,
        ),
    ];

    final initialTargetUid = existingZone?.targetUid ?? options.first.uid;
    final initialTargetMember = existingZone?.targetUid != null
        ? appState.findMemberById(existingZone!.targetUid!)
        : appState.findMemberById(children.first.uid);

    final result = await showSafeZonePickerSheet(
      context: context,
      targetName:
          initialTargetMember?.displayName ?? children.first.displayName,
      initialTargetUid: initialTargetUid,
      targetOptions: existingZone == null ? options : null,
      initialCenter: existingZone?.center,
      targetMemberLocation: initialTargetMember?.location,
      myLocation: appState.currentLocation,
      initialName: initialName,
      initialZoneType: initialZoneType,
      initialRadiusKm: existingZone != null
          ? existingZone.effectiveRadiusMeters / 1000.0
          : 0.3,
      initialMaxOutsideMinutes: existingZone?.maxOutsideMinutes ?? 5,
    );
    if (result == null || !mounted) return;

    final selectedUid = result.targetUid ?? initialTargetUid;
    final targetUids = selectedUid == _allChildrenTargetUid
        ? children.map((c) => c.uid).toList()
        : <String>[selectedUid];

    setState(() => _busy = true);
    try {
      for (final uid in targetUids) {
        await appState.saveGuardianSafeZone(
          targetUid: uid,
          zoneName: result.name,
          zoneType: result.zoneType,
          lat: result.center.latitude,
          lng: result.center.longitude,
          radiusKm: result.radiusKm,
          zoneId: existingZone?.id,
          isActive: existingZone?.isEnabled ?? true,
          maxOutsideMinutes: result.maxOutsideMinutes,
        );
      }
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            existingZone != null
                ? 'Đã cập nhật vùng an toàn "${result.name}"'
                : targetUids.length > 1
                ? 'Đã thiết lập "${result.name}" cho ${targetUids.length} con'
                : 'Đã thiết lập vùng an toàn "${result.name}"',
          ),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Không lưu được vùng an toàn: $e'),
          backgroundColor: AppColors.danger,
        ),
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _toggleSafeZone(
    AppState appState,
    Geofence zone,
    bool isActive,
  ) async {
    setState(() => _busy = true);
    try {
      await appState.toggleGuardianSafeZoneActive(zone.id, isActive);
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Không cập nhật được trạng thái vùng an toàn: $e'),
          backgroundColor: AppColors.danger,
        ),
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _confirmDeleteSafeZone(AppState appState, Geofence zone) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Xóa vùng an toàn?'),
        content: Text(
          'Xóa "${zone.name}" sẽ dừng cảnh báo rời khỏi khu vực này.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Hủy'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: AppColors.danger),
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('Xóa'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    setState(() => _busy = true);
    try {
      await appState.deleteGuardianSafeZone(zone.id);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Đã xóa vùng an toàn "${zone.name}"')),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Không xóa được vùng an toàn: $e'),
          backgroundColor: AppColors.danger,
        ),
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }
}
