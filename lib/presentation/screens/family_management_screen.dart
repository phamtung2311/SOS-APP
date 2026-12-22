import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:sos_safe_family/core/app_state.dart';
import 'package:sos_safe_family/core/theme/app_colors.dart';
import 'package:sos_safe_family/data/models/family.dart';
import 'package:sos_safe_family/presentation/screens/contacts_screen.dart';
import 'package:sos_safe_family/presentation/screens/family_alerts_screen.dart';
import 'package:sos_safe_family/presentation/screens/family_group_screen.dart';

export 'package:sos_safe_family/presentation/screens/family_alerts_screen.dart';
import 'package:sos_safe_family/presentation/screens/family_tasks_screen.dart';
import 'package:sos_safe_family/presentation/widgets/family_widgets.dart';
import 'package:sos_safe_family/presentation/widgets/sensitive_access_gate.dart';

/// Tab Gia đình: tạo/tham gia gia đình, quản lý thành viên theo vai trò
/// Phụ huynh/Con, mã mời, ngưỡng mất tín hiệu, lối vào việc nhà/cảnh báo.
class FamilyManagementScreen extends StatefulWidget {
  const FamilyManagementScreen({super.key});

  @override
  State<FamilyManagementScreen> createState() => _FamilyManagementScreenState();
}

class _FamilyManagementScreenState extends State<FamilyManagementScreen> {
  final _familyNameCtrl = TextEditingController();
  final _joinCodeCtrl = TextEditingController();
  bool _busy = false;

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
    return SensitiveAccessGate(
      title: 'Gia đình của bạn',
      child: Scaffold(
        backgroundColor: AppColors.backgroundLight,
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
                    if (appState.isLoadingFamily && family == null) ...[
                      const SizedBox(height: 28),
                      const Center(child: CircularProgressIndicator()),
                      const SizedBox(height: 10),
                      const Center(
                        child: Text(
                          'Đang tải thông tin gia đình…',
                          style: TextStyle(color: AppColors.textSecondary),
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
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Gia đình',
                style: TextStyle(
                  fontSize: 26,
                  fontWeight: FontWeight.w800,
                  letterSpacing: -0.6,
                  color: AppColors.textPrimary,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                family == null
                    ? 'Tạo gia đình hoặc nhập mã mời để bắt đầu'
                    : '${family.name} · Bạn là ${family.myRoleLabel}',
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
        if (family != null) FamilyRoleChip(role: family.myRole),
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
              const Row(
                children: [
                  Icon(
                    Icons.family_restroom_rounded,
                    color: AppColors.accentBlue,
                  ),
                  SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      'Tạo gia đình của bạn',
                      style: TextStyle(
                        fontSize: 17,
                        fontWeight: FontWeight.w800,
                        color: AppColors.textPrimary,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              const Text(
                'Người tạo gia đình là Phụ huynh. Sau đó bạn tạo mã mời để thêm con hoặc phụ huynh khác.',
                style: TextStyle(
                  fontSize: 13,
                  height: 1.4,
                  color: AppColors.textSecondary,
                ),
              ),
              const SizedBox(height: 14),
              TextField(
                key: const Key('family_name_field'),
                controller: _familyNameCtrl,
                textInputAction: TextInputAction.done,
                decoration: const InputDecoration(
                  labelText: 'Tên gia đình',
                  hintText: 'Ví dụ: Gia đình Tùng',
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 12),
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
                          () => appState.createFamily(name),
                          'Đã tạo gia đình “$name”',
                        );
                      },
                icon: const Icon(Icons.add_home_rounded),
                label: const Text('Tạo gia đình'),
                style: FilledButton.styleFrom(
                  padding: const EdgeInsets.symmetric(vertical: 14),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),
        _card(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Row(
                children: [
                  Icon(Icons.key_rounded, color: Color(0xFF059669)),
                  SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      'Tham gia bằng mã mời',
                      style: TextStyle(
                        fontSize: 17,
                        fontWeight: FontWeight.w800,
                        color: AppColors.textPrimary,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              const Text(
                'Nhập mã mời 6 số do phụ huynh trong gia đình cấp. Vai trò Phụ huynh/Con đi theo mã mời.',
                style: TextStyle(
                  fontSize: 13,
                  height: 1.4,
                  color: AppColors.textSecondary,
                ),
              ),
              const SizedBox(height: 14),
              TextField(
                key: const Key('join_family_code_field'),
                controller: _joinCodeCtrl,
                keyboardType: TextInputType.number,
                maxLength: 6,
                inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                decoration: const InputDecoration(
                  labelText: 'Mã mời 6 số',
                  hintText: 'Ví dụ: 123456',
                  border: OutlineInputBorder(),
                  counterText: '',
                ),
              ),
              const SizedBox(height: 12),
              OutlinedButton.icon(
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
                style: OutlinedButton.styleFrom(
                  padding: const EdgeInsets.symmetric(vertical: 14),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),
        _circleEntry(),
      ],
    );
  }

  List<Widget> _hasFamily(AppState appState, Family family) {
    final isParent = family.iAmParent;
    return [
      const SizedBox(height: 16),
      Container(
        padding: const EdgeInsets.all(18),
        decoration: BoxDecoration(
          gradient: AppColors.heroGradient,
          borderRadius: BorderRadius.circular(24),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    family.name,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 20,
                      fontWeight: FontWeight.w800,
                      color: Colors.white,
                    ),
                  ),
                ),
                FamilyRoleChip(role: family.myRole),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              '${family.parents.length} phụ huynh · ${family.children.length} con · '
              '${family.members.length} thành viên',
              style: const TextStyle(fontSize: 13, color: Colors.white70),
            ),
            const SizedBox(height: 14),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                _heroAction(
                  key: const Key('family_tasks_entry'),
                  icon: Icons.checklist_rounded,
                  label: 'Việc nhà',
                  onTap: () => Navigator.of(context).push(
                    MaterialPageRoute(
                      builder: (_) => const FamilyTasksScreen(),
                    ),
                  ),
                ),
                _heroAction(
                  key: const Key('family_alerts_entry'),
                  icon: Icons.notifications_active_rounded,
                  label: appState.unreadFamilyAlertCount > 0
                      ? 'Cảnh báo (${appState.unreadFamilyAlertCount})'
                      : 'Cảnh báo',
                  onTap: () => Navigator.of(context).push(
                    MaterialPageRoute(
                      builder: (_) => const FamilyAlertsScreen(),
                    ),
                  ),
                ),
                _heroAction(
                  key: const Key('family_group_entry'),
                  icon: Icons.groups_rounded,
                  label: 'Nhóm gia đình',
                  onTap: () => Navigator.of(context).push(
                    MaterialPageRoute(
                      builder: (_) => const FamilyGroupScreen(),
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
      if (isParent) ...[
        const SizedBox(height: 14),
        FilledButton.icon(
          key: const Key('add_family_member_btn'),
          onPressed: _busy ? null : () => _showAddMemberSheet(appState),
          icon: const Icon(Icons.person_add_alt_1_rounded),
          label: const Text('Thêm thành viên bằng mã mời'),
          style: FilledButton.styleFrom(
            padding: const EdgeInsets.symmetric(vertical: 14),
          ),
        ),
      ],
      FamilySectionTitle('THÀNH VIÊN GIA ĐÌNH (${family.members.length})'),
      if (family.members.isEmpty)
        _notice(
          icon: Icons.group_off_rounded,
          color: AppColors.textSecondary,
          text: 'Chưa có thành viên nào trong gia đình.',
        )
      else
        for (final member in family.members) ...[
          _memberTile(appState, family, member),
          const SizedBox(height: 10),
        ],
      const SizedBox(height: 4),
      _circleEntry(),
      if (family.iAmChild) ...[
        const SizedBox(height: 14),
        OutlinedButton.icon(
          key: const Key('leave_family_btn'),
          onPressed: _busy ? null : () => _confirmLeave(appState),
          icon: const Icon(Icons.logout_rounded),
          label: const Text('Rời gia đình'),
          style: OutlinedButton.styleFrom(
            foregroundColor: AppColors.danger,
            side: const BorderSide(color: AppColors.danger),
            padding: const EdgeInsets.symmetric(vertical: 14),
          ),
        ),
      ],
    ];
  }

  Widget _heroAction({
    required Key key,
    required IconData icon,
    required String label,
    required VoidCallback onTap,
  }) => Material(
    color: Colors.white.withValues(alpha: 0.14),
    borderRadius: BorderRadius.circular(999),
    child: InkWell(
      key: key,
      onTap: onTap,
      borderRadius: BorderRadius.circular(999),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 9),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 17, color: Colors.white),
            const SizedBox(width: 6),
            Text(
              label,
              style: const TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w800,
                color: Colors.white,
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
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: AppColors.borderLight),
        boxShadow: AppColors.softShadow,
      ),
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
                    if (member.email != null) member.email!,
                    if (member.isChild && member.signalThresholdMinutes != null)
                      member.signalThresholdMinutes == 0
                          ? 'Đã tắt cảnh báo mất tín hiệu'
                          : 'Mất tín hiệu ${member.signalThresholdMinutes} phút sẽ cảnh báo',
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
          const SizedBox(width: 8),
          FamilyRoleChip(role: member.role),
          if (canManage)
            PopupMenuButton<String>(
              key: Key('family_member_menu_${member.uid}'),
              tooltip: 'Quản lý thành viên',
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
                const PopupMenuItem(
                  value: 'role',
                  child: Text('Đổi vai trò Phụ huynh/Con'),
                ),
                if (member.isChild)
                  const PopupMenuItem(
                    value: 'signal',
                    child: Text('Cài ngưỡng mất tín hiệu'),
                  ),
                const PopupMenuItem(
                  value: 'remove',
                  child: Text('Xóa khỏi gia đình'),
                ),
              ],
            ),
        ],
      ),
    );
  }

  Widget _circleEntry() => _card(
    child: Row(
      children: [
        const Icon(Icons.location_on_rounded, color: AppColors.accentBlue),
        const SizedBox(width: 12),
        const Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Kết nối vị trí & giám hộ',
                style: TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w800,
                  color: AppColors.textPrimary,
                ),
              ),
              SizedBox(height: 2),
              Text(
                'Chia sẻ vị trí, vùng an toàn và quyền giám hộ với người thân.',
                style: TextStyle(
                  fontSize: 12.5,
                  color: AppColors.textSecondary,
                ),
              ),
            ],
          ),
        ),
        IconButton(
          key: const Key('family_circle_entry'),
          tooltip: 'Mở kết nối vị trí & giám hộ',
          icon: const Icon(Icons.chevron_right_rounded),
          onPressed: () => Navigator.of(context)
              .push(MaterialPageRoute(builder: (_) => const CircleScreen())),
        ),
      ],
    ),
  );

  Widget _card({required Widget child}) => Container(
    padding: const EdgeInsets.all(18),
    decoration: BoxDecoration(
      color: AppColors.surface,
      borderRadius: BorderRadius.circular(22),
      border: Border.all(color: AppColors.borderLight),
      boxShadow: AppColors.softShadow,
    ),
    child: child,
  );

  Widget _notice({
    required IconData icon,
    required Color color,
    required String text,
  }) => Container(
    padding: const EdgeInsets.all(14),
    decoration: BoxDecoration(
      color: color.withValues(alpha: 0.08),
      borderRadius: BorderRadius.circular(16),
      border: Border.all(color: color.withValues(alpha: 0.25)),
    ),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(icon, color: color, size: 20),
        const SizedBox(width: 10),
        Expanded(
          child: Text(
            text,
            style: const TextStyle(
              fontSize: 13,
              height: 1.4,
              color: AppColors.textPrimary,
            ),
          ),
        ),
      ],
    ),
  );

  Future<void> _showAddMemberSheet(AppState appState) async {
    var role = FamilyRole.child;
    final relationCtrl = TextEditingController();
    final uidCtrl = TextEditingController();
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
                  'Chọn vai trò rồi tạo mã mời 6 số gửi cho người thân. Họ nhập mã ở tab Gia đình để tham gia.',
                  style: TextStyle(
                    fontSize: 13,
                    height: 1.4,
                    color: AppColors.textSecondary,
                  ),
                ),
                const SizedBox(height: 16),
                SegmentedButton<String>(
                  segments: const [
                    ButtonSegment(
                      value: FamilyRole.child,
                      icon: Icon(Icons.child_care_rounded),
                      label: Text('Con'),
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
                const SizedBox(height: 14),
                TextField(
                  controller: relationCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Quan hệ (tùy chọn)',
                    hintText: 'Ví dụ: Con trai, Con gái, Mẹ, Bố',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 14),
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
                FilledButton.icon(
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
                    inviteCode == null ? 'Tạo mã mời' : 'Tạo mã mời khác',
                  ),
                  style: FilledButton.styleFrom(
                    padding: const EdgeInsets.symmetric(vertical: 14),
                  ),
                ),
                const SizedBox(height: 18),
                const Divider(),
                const SizedBox(height: 10),
                const Text(
                  'Hoặc thêm thẳng bằng UID (nếu đã biết)',
                  style: TextStyle(fontWeight: FontWeight.w800),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: uidCtrl,
                  decoration: const InputDecoration(
                    labelText: 'UID thành viên',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 10),
                OutlinedButton(
                  onPressed: creating
                      ? null
                      : () async {
                          final uid = uidCtrl.text.trim();
                          if (uid.isEmpty) return;
                          final error = await appState.addMemberToFamily(
                            uid: uid,
                            role: role,
                            relation: relationCtrl.text.trim().isEmpty
                                ? null
                                : relationCtrl.text.trim(),
                          );
                          if (!sheetContext.mounted) return;
                          if (error == null) Navigator.of(sheetContext).pop();
                          _snack(
                            error ?? 'Đã thêm thành viên vào gia đình',
                            error: error != null,
                          );
                        },
                  child: const Text('Thêm bằng UID'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    unawaited(
      Future<void>.delayed(const Duration(milliseconds: 400), () {
        relationCtrl.dispose();
        uidCtrl.dispose();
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
                    value: FamilyRole.parent,
                    label: Text('Phụ huynh'),
                  ),
                ],
                selected: {role},
                onSelectionChanged: (values) =>
                    setDialogState(() => role = values.first),
              ),
              const SizedBox(height: 14),
              TextField(
                controller: relationCtrl,
                decoration: const InputDecoration(
                  labelText: 'Quan hệ (tùy chọn)',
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
                  for (final minutes in const [0, 5, 10, 15, 30, 60])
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

  Future<void> _confirmLeave(AppState appState) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Rời gia đình?'),
        content: const Text(
          'Bạn sẽ không còn nhận việc nhà và cảnh báo của gia đình này. Muốn quay lại cần mã mời mới từ phụ huynh.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Ở lại'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: AppColors.danger),
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('Rời gia đình'),
          ),
        ],
      ),
    );
    if (confirmed == true && mounted) {
      await _run(() => appState.leaveMyFamily(), 'Đã rời gia đình');
    }
  }
}
