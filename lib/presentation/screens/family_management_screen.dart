import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:latlong2/latlong.dart';
import 'package:sos_safe_family/core/app_state.dart';
import 'package:sos_safe_family/core/theme/app_colors.dart';
import 'package:sos_safe_family/core/theme/pulse_art.dart';
import 'package:sos_safe_family/data/models/family.dart';
import 'package:sos_safe_family/data/models/geofence.dart';
import 'package:sos_safe_family/presentation/screens/family_alerts_screen.dart';
import 'package:sos_safe_family/presentation/screens/family_chat_screen.dart';
import 'package:sos_safe_family/presentation/screens/family_group_screen.dart';
import 'package:sos_safe_family/presentation/screens/family_tasks_screen.dart';
import 'package:sos_safe_family/presentation/screens/protection_health_screen.dart';
import 'package:sos_safe_family/presentation/screens/sos_drill_screen.dart';
import 'package:sos_safe_family/presentation/screens/trust_circle_screen.dart';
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
                style: TextStyle(
                  fontSize: 14,
                  color: palette.textSecondary,
                ),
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
              color: palette.isDark ? AppColors.lanternGold : AppColors.nightBlue,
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
                    () => appState.createFamily(
                      name,
                      relation: _creatorRelation,
                    ),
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
    // Mục "Con / thành viên khác" gồm cả thành viên backend chưa trả vai
    // trò (role null) để không ai bị ẩn khỏi danh sách.
    final others = family.members
        .where((member) => !member.isParent)
        .toList(growable: false);
    final todayTaskCount = appState.todayFamilyTasks.length;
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
                          value: '$todayTaskCount',
                          label: 'Việc hôm nay',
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
      if (family.members.isEmpty) ...[
        FamilySectionTitle('THÀNH VIÊN GIA ĐÌNH (0)'),
        _notice(
          icon: Icons.group_off_rounded,
          color: AppColors.textSecondary,
          text: 'Chưa có thành viên nào trong gia đình.',
        ),
      ] else ...[
        FamilySectionTitle('PHỤ HUYNH (${parents.length})'),
        if (parents.isEmpty)
          _notice(
            icon: Icons.group_off_rounded,
            color: AppColors.textSecondary,
            text: 'Chưa có phụ huynh nào trong gia đình.',
          )
        else
          for (final member in parents) ...[
            _memberTile(appState, family, member),
            const SizedBox(height: 10),
          ],
        FamilySectionTitle('CON / THÀNH VIÊN KHÁC (${others.length})'),
        if (others.isEmpty)
          _notice(
            icon: Icons.child_care_rounded,
            color: AppColors.textSecondary,
            text: 'Chưa có con hoặc thành viên khác trong gia đình.',
          )
        else
          for (final member in others) ...[
            _memberTile(appState, family, member),
            const SizedBox(height: 10),
          ],
      ],
      ..._safeZonesSection(appState, family, isParent),
      const SizedBox(height: 12),
      Material(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(16),
        child: InkWell(
          key: const Key('family_trust_circle_tile'),
          borderRadius: BorderRadius.circular(16),
          onTap: () => open(const TrustCircleScreen()),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: AppColors.borderLight),
            ),
            child: Row(
              children: [
                Container(
                  width: 38,
                  height: 38,
                  decoration: BoxDecoration(
                    color: const Color(0xFFECFDF5),
                    borderRadius: BorderRadius.circular(11),
                  ),
                  child: const Icon(
                    Icons.handshake_rounded,
                    color: AppColors.safeGreen,
                    size: 20,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        'Vòng tin cậy (SOS khẩn cấp)',
                        style: TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w700,
                          color: AppColors.textPrimary,
                        ),
                      ),
                      Text(
                        '${appState.ownedTrustContacts.length} liên hệ ngoài gia đình • Chỉ mở khi có SOS',
                        style: const TextStyle(
                          fontSize: 12,
                          color: AppColors.textSecondary,
                        ),
                      ),
                    ],
                  ),
                ),
                if (appState.activeTrustSosGrants.isNotEmpty)
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 3,
                    ),
                    margin: const EdgeInsets.only(right: 6),
                    decoration: BoxDecoration(
                      color: AppColors.danger,
                      borderRadius: BorderRadius.circular(999),
                    ),
                    child: Text(
                      '${appState.activeTrustSosGrants.length} SOS',
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                const Icon(
                  Icons.chevron_right_rounded,
                  color: AppColors.textSecondary,
                ),
              ],
            ),
          ),
        ),
      ),
      const SizedBox(height: 10),
      Material(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(16),
        child: InkWell(
          key: const Key('family_sos_drill_tile'),
          borderRadius: BorderRadius.circular(16),
          onTap: () => open(const SosDrillScreen()),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: AppColors.borderLight),
            ),
            child: Row(
              children: [
                Container(
                  width: 38,
                  height: 38,
                  decoration: BoxDecoration(
                    color: const Color(0xFFFEF3C7),
                    borderRadius: BorderRadius.circular(11),
                  ),
                  child: const Icon(
                    Icons.campaign_rounded,
                    color: Color(0xFFB45309),
                    size: 20,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        'Diễn tập SOS hằng tháng',
                        style: TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w700,
                          color: AppColors.textPrimary,
                        ),
                      ),
                      Text(
                        appState.sosDrillCadence.isDue
                            ? 'Đến kỳ kiểm tra định kỳ • Không tạo SOS thật'
                            : 'Đã diễn tập tháng này • Xem báo cáo nhận tin',
                        style: const TextStyle(
                          fontSize: 12,
                          color: AppColors.textSecondary,
                        ),
                      ),
                    ],
                  ),
                ),
                const Icon(
                  Icons.chevron_right_rounded,
                  color: AppColors.textSecondary,
                ),
              ],
            ),
          ),
        ),
      ),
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
        const SizedBox(height: 4),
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
                        color: AppColors.danger,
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

  Widget _memberTile(AppState appState, Family family, FamilyMember member) {
    final isMe = member.uid == appState.currentUserUid;
    final canManage = family.iAmParent && !isMe;

    // Pin/trạng thái kết nối lấy từ dữ liệu vị trí đã giải mã trong
    // AppState (khớp theo uid); thành viên chưa chia sẻ vị trí thì
    // không có bản ghi và hiển thị "Pin —" thay vì số liệu giả.
    FamilyMemberItem? presence;
    for (final item in appState.familyMembers) {
      if (item.id == member.uid) {
        presence = item;
        break;
      }
    }
    final battery = presence?.battery ?? (isMe ? appState.batteryLevel : null);
    final (statusLabel, statusColor, statusIcon) = _connectionStatus(
      member: member,
      presence: presence,
      isMe: isMe,
    );
    final threshold = member.signalThresholdMinutes;
    final isSignalLost = member.signalLostSince != null && !isMe;
    final isOutsideSafeZone =
        member.isChild &&
        family.iAmParent &&
        appState.isMemberOutsideSafeZone(member.uid);
    final isUrgentAlert = isOutsideSafeZone || isSignalLost;
    final exitAlert = isOutsideSafeZone
        ? appState.activeExitAlertFor(member.uid)
        : null;

    return AnimatedContainer(
      duration: const Duration(milliseconds: 260),
      key: isUrgentAlert ? Key('member_tile_alert_${member.uid}') : null,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: isUrgentAlert ? const Color(0xFFFEF2F2) : AppColors.surface,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(
          color: isUrgentAlert
              ? const Color(0xFFDC2626)
              : AppColors.borderLight,
          width: isUrgentAlert ? 2.0 : 1.0,
        ),
        boxShadow: isUrgentAlert
            ? [
                BoxShadow(
                  color: const Color(0xFFDC2626).withValues(alpha: 0.22),
                  blurRadius: 14,
                  offset: const Offset(0, 4),
                ),
              ]
            : AppColors.softShadow,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (isUrgentAlert) ...[
            Container(
              margin: const EdgeInsets.only(bottom: 10),
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
              decoration: BoxDecoration(
                gradient: const LinearGradient(
                  colors: [Color(0xFFB91C1C), Color(0xFFDC2626)],
                ),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Row(
                children: [
                  Icon(
                    isSignalLost
                        ? Icons.signal_cellular_off_rounded
                        : Icons.warning_amber_rounded,
                    color: Colors.white,
                    size: 18,
                  ),
                  const SizedBox(width: 7),
                  Expanded(
                    child: Text(
                      isSignalLost
                          ? 'MẤT TÍN HIỆU ĐỊNH VỊ'
                          : (exitAlert != null
                                ? 'ĐÃ RỜI "${exitAlert.fenceName}"${exitAlert.distanceKm != null ? ' · Cách ${exitAlert.distanceKm!.toStringAsFixed(1)} km' : ''}'
                                : 'CON ĐANG Ở NGOÀI VÙNG AN TOÀN'),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 12,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ),
                  const SizedBox(width: 6),
                  GestureDetector(
                    onTap: () {
                      appState.setSelectedNavIndex(2);
                      if (presence?.location != null) {
                        appState.focusLocation(
                          presence!.location!,
                          memberId: member.uid,
                        );
                      } else if (exitAlert != null &&
                          (exitAlert.lat != 0 || exitAlert.lng != 0)) {
                        appState.focusLocation(
                          LatLng(exitAlert.lat, exitAlert.lng),
                          memberId: member.uid,
                        );
                      }
                    },
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 4,
                      ),
                      decoration: BoxDecoration(
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(999),
                      ),
                      child: Text(
                        isSignalLost ? 'Vị trí cuối' : 'Xem ngay',
                        style: const TextStyle(
                          color: Color(0xFFB91C1C),
                          fontSize: 11,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
          Row(
            children: [
              Stack(
                clipBehavior: Clip.none,
                children: [
                  FamilyAvatar(
                    name: member.displayName,
                    photoUrl: member.photoUrl,
                    size: 44,
                    isChild: member.isChild,
                  ),
                  Positioned(
                    right: 0,
                    bottom: 0,
                    child: Container(
                      width: 13,
                      height: 13,
                      decoration: BoxDecoration(
                        color: isOutsideSafeZone
                            ? const Color(0xFFDC2626)
                            : statusColor,
                        shape: BoxShape.circle,
                        border: Border.all(color: Colors.white, width: 2),
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      isMe ? '${member.displayName} (Bạn)' : member.displayName,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w800,
                        color: AppColors.textPrimary,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      [
                        member.subtitle,
                        if (member.email != null && member.email!.isNotEmpty)
                          member.email!,
                      ].join(' · '),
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
              if (canManage || (family.iAmParent && isMe))
                PopupMenuButton<String>(
                  key: Key('family_member_menu_${member.uid}'),
                  tooltip: 'Quản lý thành viên',
                  padding: EdgeInsets.zero,
                  constraints: const BoxConstraints(
                    minWidth: 36,
                    minHeight: 36,
                  ),
                  onSelected: (value) {
                    switch (value) {
                      case 'role':
                        _showRoleDialog(appState, member);
                      case 'signal':
                        _showSignalDialog(appState, member);
                      case 'remove':
                        _confirmRemove(appState, member);
                    }
                  },
                  itemBuilder: (_) => [
                    PopupMenuItem(
                      value: 'role',
                      child: Text(
                        isMe
                            ? 'Đổi xưng hô (Bố / Mẹ)'
                            : 'Đổi vai trò Phụ huynh/Con',
                      ),
                    ),
                    if (canManage && member.isMonitoredRole)
                      const PopupMenuItem(
                        value: 'signal',
                        child: Text('Cài ngưỡng mất tín hiệu'),
                      ),
                    if (canManage)
                      const PopupMenuItem(
                        value: 'remove',
                        child: Text('Xóa khỏi gia đình'),
                      ),
                  ],
                ),
            ],
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              FamilyRoleChip(role: member.role),
              _infoChip(
                icon: statusIcon,
                label: statusLabel,
                color: statusColor,
              ),
              _infoChip(
                icon: battery == null
                    ? Icons.battery_unknown_rounded
                    : battery <= 20
                    ? Icons.battery_alert_rounded
                    : Icons.battery_full_rounded,
                label: battery == null
                    ? 'Pin —'
                    : 'Pin ${battery.clamp(0, 100)}%',
                color: battery == null
                    ? AppColors.textSecondary
                    : battery <= 20
                    ? AppColors.danger
                    : AppColors.safeGreen,
              ),
              if (member.isMonitoredRole && threshold != null)
                _infoChip(
                  icon: threshold == 0
                      ? Icons.notifications_off_rounded
                      : Icons.timer_rounded,
                  label: threshold == 0
                      ? 'Tắt cảnh báo mất tín hiệu'
                      : 'Mất tín hiệu >$threshold phút',
                  color: const Color(0xFFD97706),
                ),
              if (member.guardianLocked)
                _infoChip(
                  icon: Icons.lock_rounded,
                  label: 'Giám hộ',
                  color: AppColors.accentBlue,
                ),
              if (family.iAmParent || isMe)
                Builder(
                  builder: (context) {
                    final health = appState.protectionHealthService
                        .healthForMember(member.uid);
                    if (health == null) return const SizedBox.shrink();
                    final chipColor = health.isCritical
                        ? AppColors.danger
                        : (health.isDegraded
                              ? AppColors.warningAmber
                              : AppColors.safeGreen);
                    final chipLabel = health.isCritical
                        ? 'Bảo vệ nghiêm trọng'
                        : (health.isDegraded
                              ? 'Cảnh báo bảo vệ'
                              : 'Bảo vệ ổn');
                    return InkWell(
                      key: Key('member_health_badge_${member.uid}'),
                      borderRadius: BorderRadius.circular(999),
                      onTap: () => Navigator.of(context).push(
                        MaterialPageRoute(
                          builder: (_) =>
                              ProtectionHealthScreen(familyId: family.id),
                        ),
                      ),
                      child: _infoChip(
                        icon: health.isHealthy
                            ? Icons.verified_user_rounded
                            : Icons.health_and_safety_rounded,
                        label: chipLabel,
                        color: chipColor,
                      ),
                    );
                  },
                ),
            ],
          ),
        ],
      ),
    );
  }

  /// Trạng thái kết nối hiển thị trên thẻ thành viên, suy từ dữ liệu
  /// thật: mất tín hiệu/ghost từ API gia đình, còn lại từ bản ghi vị
  /// trí trong AppState.
  (String, Color, IconData) _connectionStatus({
    required FamilyMember member,
    required FamilyMemberItem? presence,
    required bool isMe,
  }) {
    if (member.signalLostSince != null) {
      return (
        'Mất tín hiệu',
        AppColors.danger,
        Icons.signal_cellular_off_rounded,
      );
    }
    if (member.isGhost || (presence?.isGhost ?? false)) {
      return (
        'Đang ẩn vị trí',
        AppColors.textSecondary,
        Icons.visibility_off_rounded,
      );
    }
    if (isMe) {
      return ('Đang kết nối', AppColors.safeGreen, Icons.wifi_rounded);
    }
    if (presence == null) {
      return (
        'Chưa có tín hiệu',
        AppColors.textSecondary,
        Icons.cloud_off_rounded,
      );
    }
    if (presence.isPending) {
      return (
        'Đang chờ kết nối',
        const Color(0xFFD97706),
        Icons.hourglass_top_rounded,
      );
    }
    if (presence.isSharing || presence.location != null) {
      final updated = presence.lastUpdated?.trim();
      return (
        updated != null && updated.isNotEmpty
            ? 'Đang kết nối · $updated'
            : 'Đang kết nối',
        AppColors.safeGreen,
        Icons.wifi_rounded,
      );
    }
    return (
      'Chưa chia sẻ vị trí',
      const Color(0xFFD97706),
      Icons.location_off_rounded,
    );
  }

  Widget _infoChip({
    required IconData icon,
    required String label,
    required Color color,
  }) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
    decoration: BoxDecoration(
      color: color.withValues(alpha: 0.1),
      borderRadius: BorderRadius.circular(999),
      border: Border.all(color: color.withValues(alpha: 0.22)),
    ),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 13, color: color),
        const SizedBox(width: 4),
        Flexible(
          child: Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 11.5,
              fontWeight: FontWeight.w700,
              color: color,
            ),
          ),
        ),
      ],
    ),
  );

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
                      for (final rel in role == FamilyRole.parent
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
                  ButtonSegment(
                    value: FamilyRole.elder,
                    label: Text('Ông/Bà'),
                  ),
                  ButtonSegment(
                    value: FamilyRole.parent,
                    label: Text('Phụ huynh'),
                  ),
                ],
                selected: {role},
                onSelectionChanged: (values) => setDialogState(() {
                  role = values.first;
                  if (role == FamilyRole.parent &&
                      !const ['Bố', 'Mẹ', 'Vợ', 'Chồng'].contains(
                        relationCtrl.text.trim(),
                      )) {
                    relationCtrl.text = 'Mẹ';
                  } else if (role == FamilyRole.elder &&
                      !const ['Ông', 'Bà', 'Người cao tuổi'].contains(
                        relationCtrl.text.trim(),
                      )) {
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
                  for (final rel in role == FamilyRole.parent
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
            child: FamilySectionTitle('VÙNG AN TOÀN GIA ĐÌNH (${zones.length})'),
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
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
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
              ? (zone.isInside
                    ? AppColors.safeGreen
                    : const Color(0xFFD97706))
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
      targetName: initialTargetMember?.displayName ?? children.first.displayName,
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
