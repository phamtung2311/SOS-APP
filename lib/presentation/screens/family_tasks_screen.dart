import 'dart:async';

import 'package:flutter/material.dart';
import 'package:sos_safe_family/core/app_state.dart';
import 'package:sos_safe_family/core/theme/app_colors.dart';
import 'package:sos_safe_family/data/models/family.dart';
import 'package:sos_safe_family/presentation/screens/family_alerts_screen.dart';
import 'package:sos_safe_family/presentation/widgets/family_widgets.dart';

/// Việc nhà cùng gia đình: lời nhắn yêu thương kèm giờ nhắc từ bố mẹ cho con,
/// con làm xong báo bố mẹ, bố mẹ vào khen & xác nhận.
class FamilyTasksScreen extends StatefulWidget {
  const FamilyTasksScreen({super.key});

  @override
  State<FamilyTasksScreen> createState() => _FamilyTasksScreenState();
}

class _FamilyTasksScreenState extends State<FamilyTasksScreen> {
  /// Lọc theo trạng thái: all | open | done | confirmed.
  String _filter = 'all';

  /// Phụ huynh có nhiều con có thể lọc theo từng bé (null = tất cả).
  String? _selectedChildUid;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) AppScope.read(context).refreshFamilyData();
    });
  }

  void _snack(String message, {bool error = false}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(message),
        backgroundColor: error ? AppColors.danger : const Color(0xFF059669),
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      ),
    );
  }

  bool _matchesFilter(FamilyTask task) {
    if (_selectedChildUid != null && task.assigneeUid != _selectedChildUid) {
      return false;
    }
    return switch (_filter) {
      'open' => task.isOpen,
      'done' => task.isDone,
      'confirmed' => task.isConfirmed,
      _ => true,
    };
  }

  String _greetingByTime() {
    final hour = DateTime.now().hour;
    if (hour < 11) return 'Chào buổi sáng';
    if (hour < 14) return 'Chào buổi trưa';
    if (hour < 18) return 'Chào buổi chiều';
    return 'Chào buổi tối';
  }

  @override
  Widget build(BuildContext context) {
    final appState = AppScope.of(context);
    return AnimatedBuilder(
      animation: appState,
      builder: (context, _) {
        final family = appState.myFamily;
        final isParent = family?.iAmParent ?? false;
        final monitoredMembers = family == null
            ? const <FamilyMember>[]
            : family.members
                  .where((m) => m.isMonitoredRole)
                  .toList(growable: false);
        final me = family?.memberByUid(appState.currentUserUid ?? '');
        final myName = me?.displayName.trim();

        // Nếu thành viên đang chọn không còn trong danh sách thì reset.
        if (_selectedChildUid != null &&
            !monitoredMembers.any((c) => c.uid == _selectedChildUid)) {
          _selectedChildUid = null;
        }

        final todayAll = appState.todayFamilyTasks;
        final todayScoped = _selectedChildUid == null
            ? todayAll
            : todayAll
                .where((t) => t.assigneeUid == _selectedChildUid)
                .toList();
        final others = appState.familyTasks
            .where((t) => !todayAll.any((x) => x.id == t.id))
            .toList();
        final filteredToday = todayAll.where(_matchesFilter).toList();
        final filteredOthers = others.where(_matchesFilter).toList();
        final hasAnyTask = todayAll.isNotEmpty || others.isNotEmpty;
        final hasFilteredTask =
            filteredToday.isNotEmpty || filteredOthers.isNotEmpty;

        return Scaffold(
          backgroundColor: AppColors.backgroundLight,
          appBar: AppBar(
            title: const Text(
              'Việc nhà',
              style: TextStyle(fontWeight: FontWeight.w800),
            ),
            backgroundColor: AppColors.backgroundLight,
            elevation: 0,
            scrolledUnderElevation: 0,
          ),
          floatingActionButton: isParent && monitoredMembers.isNotEmpty
              ? FloatingActionButton.extended(
                  key: const Key('create_task_fab'),
                  onPressed: () => _showCreateTaskSheet(appState),
                  backgroundColor: AppColors.accentBlue,
                  foregroundColor: Colors.white,
                  elevation: 3,
                  icon: const Icon(Icons.edit_notifications_rounded),
                  label: const Text(
                    'Nhắn việc',
                    style: TextStyle(fontWeight: FontWeight.w800),
                  ),
                )
              : null,
          body: RefreshIndicator(
            onRefresh: appState.refreshFamilyData,
            child: ListView(
              physics: const AlwaysScrollableScrollPhysics(),
              padding: const EdgeInsets.fromLTRB(16, 6, 16, 110),
              children: [
                _friendlyGreetingCard(
                  today: todayScoped,
                  isParent: isParent,
                  hasFamily: family != null,
                  myName: myName,
                ),
                if (isParent && appState.latestFamilyAlert != null) ...[
                  const SizedBox(height: 10),
                  FamilyAlertTile(
                    key: const Key('tasks_latest_alert'),
                    alert: appState.latestFamilyAlert!,
                    childName: family
                        ?.memberByUid(appState.latestFamilyAlert!.childUid)
                        ?.displayName,
                    unread: !appState.latestFamilyAlert!.isReadBy(
                      appState.currentUserUid,
                    ),
                    onTap: () => Navigator.of(context).push(
                      MaterialPageRoute(
                        builder: (_) => const FamilyAlertsScreen(),
                      ),
                    ),
                  ),
                ],
                if (isParent && monitoredMembers.isEmpty) ...[
                  const SizedBox(height: 14),
                  _emptyCard(
                    icon: Icons.child_care_rounded,
                    color: const Color(0xFFEA580C),
                    title: 'Chưa có con trong gia đình',
                    body:
                        'Thêm con bằng mã mời ở mục Gia đình để bắt đầu gửi lời nhắc việc nhà cho con nhé.',
                  ),
                ],
                if (isParent && monitoredMembers.length > 1) ...[
                  const SizedBox(height: 14),
                  _childFilterRow(monitoredMembers),
                ],
                const SizedBox(height: 10),
                _filterRow(isParent: isParent),
                if (hasAnyTask && !hasFilteredTask) ...[
                  const SizedBox(height: 16),
                  _emptyCard(
                    icon: Icons.filter_alt_off_rounded,
                    color: AppColors.accentBlue,
                    title: 'Chưa có việc nào ở mục này',
                    body: 'Chọn mục khác ở trên để xem các lời nhắn còn lại nhé.',
                  ),
                ] else ...[
                  const FamilySectionTitle('HÔM NAY'),
                  if (filteredToday.isEmpty)
                    _emptyCard(
                      icon: Icons.wb_sunny_rounded,
                      color: const Color(0xFFF59E0B),
                      title: todayScoped.isEmpty
                          ? (isParent
                                ? 'Hôm nay chưa có lời nhắc nào'
                                : 'Hôm nay nhẹ nhàng quá!')
                          : 'Không có việc nào ở mục này',
                      body: todayScoped.isEmpty
                          ? (isParent
                                ? 'Bấm nút “Nhắn việc” để gửi lời nhắc yêu thương cho con, ví dụ ăn trưa lúc 12:00 nhé.'
                                : 'Bố mẹ chưa gửi lời nhắn việc nhà nào cho con hôm nay. Nghỉ ngơi ngoan nhé!')
                          : 'Chọn mục khác ở trên để xem các việc còn lại nhé.',
                    )
                  else
                    for (final task in filteredToday) ...[
                      _taskTile(appState, task),
                      const SizedBox(height: 12),
                    ],
                  if (filteredOthers.isNotEmpty) ...[
                    const FamilySectionTitle('SẮP TỚI & TRƯỚC ĐÓ'),
                    for (final task in filteredOthers) ...[
                      _taskTile(appState, task),
                      const SizedBox(height: 12),
                    ],
                  ],
                ],
              ],
            ),
          ),
        );
      },
    );
  }

  /// Thẻ chào thân thiện & tiến độ nhẹ nhàng cho gia đình.
  Widget _friendlyGreetingCard({
    required List<FamilyTask> today,
    required bool isParent,
    required bool hasFamily,
    String? myName,
  }) {
    final total = today.length;
    final completed = today.where((t) => t.isDone || t.isConfirmed).length;
    final open = today.where((t) => t.isOpen).length;
    final ratio = total == 0 ? 0.0 : completed / total;
    final greeting = myName != null && myName.isNotEmpty
        ? '${_greetingByTime()}, $myName!'
        : '${_greetingByTime()}!';

    final String subtitle;
    if (!hasFamily) {
      subtitle =
          'Hãy tạo hoặc tham gia gia đình trước để bố mẹ và con cùng nhắn việc nhà nhé.';
    } else if (total == 0) {
      subtitle = isParent
          ? 'Gửi lời nhắc nhẹ nhàng để đồng hành cùng con mỗi ngày.'
          : 'Bố mẹ chưa có lời nhắn nào cho con hôm nay.';
    } else if (open == 0) {
      subtitle = isParent
          ? 'Tuyệt vời! Con đã làm xong hết các việc hôm nay rồi.'
          : 'Giỏi quá! Con đã hoàn thành hết việc hôm nay rồi!';
    } else {
      subtitle = isParent
          ? 'Còn $open lời nhắc đang chờ con hoàn thành hôm nay.'
          : 'Còn $open việc nhỏ nữa thôi, làm xong bấm báo bố mẹ nhé!';
    }

    return Container(
      key: const Key('today_tasks_progress_card'),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xFFF0FDF4), Color(0xFFEFF6FF)],
        ),
        borderRadius: BorderRadius.circular(22),
        border: Border.all(color: const Color(0xFFD1FAE5)),
        boxShadow: AppColors.softShadow,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                width: 44,
                height: 44,
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(15),
                  boxShadow: [
                    BoxShadow(
                      color: const Color(0xFF059669).withValues(alpha: 0.12),
                      blurRadius: 10,
                      offset: const Offset(0, 4),
                    ),
                  ],
                ),
                child: Icon(
                  total > 0 && open == 0
                      ? Icons.emoji_events_rounded
                      : Icons.favorite_rounded,
                  color: total > 0 && open == 0
                      ? const Color(0xFFF59E0B)
                      : const Color(0xFF10B981),
                  size: 24,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      greeting,
                      style: const TextStyle(
                        fontSize: 16.5,
                        fontWeight: FontWeight.w800,
                        color: AppColors.textPrimary,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      subtitle,
                      style: const TextStyle(
                        fontSize: 13,
                        height: 1.38,
                        color: AppColors.textSecondary,
                      ),
                    ),
                  ],
                ),
              ),
              if (total > 0) ...[
                const SizedBox(width: 8),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 6,
                  ),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(999),
                    border: Border.all(color: const Color(0xFFA7F3D0)),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(
                        Icons.star_rounded,
                        size: 16,
                        color: Color(0xFFF59E0B),
                      ),
                      const SizedBox(width: 4),
                      Text(
                        '$completed/$total',
                        style: const TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w900,
                          color: AppColors.textPrimary,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ],
          ),
          if (total > 0) ...[
            const SizedBox(height: 10),
            ClipRRect(
              borderRadius: BorderRadius.circular(999),
              child: LinearProgressIndicator(
                key: const Key('today_tasks_progress_bar'),
                value: ratio,
                minHeight: 8,
                backgroundColor: Colors.white.withValues(alpha: 0.85),
                valueColor: const AlwaysStoppedAnimation<Color>(
                  Color(0xFF10B981),
                ),
              ),
            ),
            const SizedBox(height: 6),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  'Đã xong $completed trên $total việc hôm nay',
                  style: const TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w700,
                    color: AppColors.textSecondary,
                  ),
                ),
                Text(
                  '${(ratio * 100).round()}%',
                  style: const TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w800,
                    color: Color(0xFF059669),
                  ),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }

  Widget _childFilterRow(List<FamilyMember> children) {
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Row(
        children: [
          ChoiceChip(
            label: const Text('Tất cả các con'),
            selected: _selectedChildUid == null,
            showCheckmark: false,
            onSelected: (_) => setState(() => _selectedChildUid = null),
            selectedColor: AppColors.accentBlueBg,
            backgroundColor: AppColors.surface,
            labelStyle: TextStyle(
              fontSize: 12.5,
              fontWeight: FontWeight.w700,
              color: _selectedChildUid == null
                  ? AppColors.accentBlueDark
                  : AppColors.textSecondary,
            ),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(999),
            ),
            side: BorderSide(
              color: _selectedChildUid == null
                  ? AppColors.accentBlue.withValues(alpha: 0.45)
                  : AppColors.borderLight,
            ),
          ),
          const SizedBox(width: 8),
          for (final child in children) ...[
            ChoiceChip(
              avatar: CircleAvatar(
                radius: 10,
                backgroundColor: AppColors.accentBlue.withValues(alpha: 0.14),
                child: Text(
                  child.displayName.isNotEmpty
                      ? child.displayName.characters.first.toUpperCase()
                      : 'C',
                  style: const TextStyle(
                    fontSize: 10,
                    fontWeight: FontWeight.w800,
                    color: AppColors.accentBlueDark,
                  ),
                ),
              ),
              label: Text(child.displayName),
              selected: _selectedChildUid == child.uid,
              showCheckmark: false,
              onSelected: (_) => setState(() => _selectedChildUid = child.uid),
              selectedColor: AppColors.accentBlueBg,
              backgroundColor: AppColors.surface,
              labelStyle: TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w700,
                color: _selectedChildUid == child.uid
                    ? AppColors.accentBlueDark
                    : AppColors.textSecondary,
              ),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(999),
              ),
              side: BorderSide(
                color: _selectedChildUid == child.uid
                    ? AppColors.accentBlue.withValues(alpha: 0.45)
                    : AppColors.borderLight,
              ),
            ),
            const SizedBox(width: 8),
          ],
        ],
      ),
    );
  }

  Widget _filterRow({required bool isParent}) {
    final filters = <(String, String)>[
      ('all', 'Tất cả'),
      ('open', 'Cần làm'),
      ('done', isParent ? 'Chờ khen' : 'Đã báo'),
      ('confirmed', 'Đã khen'),
    ];
    return Row(
      children: [
        for (var i = 0; i < filters.length; i++) ...[
          Expanded(
            child: _filterPill(
              key: Key('task_filter_${filters[i].$1}'),
              label: filters[i].$2,
              selected: _filter == filters[i].$1,
              onTap: () => setState(() => _filter = filters[i].$1),
            ),
          ),
          if (i < filters.length - 1) const SizedBox(width: 6),
        ],
      ],
    );
  }

  Widget _filterPill({
    required Key key,
    required String label,
    required bool selected,
    required VoidCallback onTap,
  }) => Material(
    key: key,
    color: selected ? AppColors.accentBlueBg : AppColors.surface,
    borderRadius: BorderRadius.circular(999),
    child: InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(999),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 7),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(999),
          border: Border.all(
            color: selected
                ? AppColors.accentBlue.withValues(alpha: 0.55)
                : AppColors.borderLight,
          ),
        ),
        alignment: Alignment.center,
        child: Text(
          label,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            fontSize: 12.5,
            fontWeight: FontWeight.w800,
            color: selected
                ? AppColors.accentBlueDark
                : AppColors.textSecondary,
          ),
        ),
      ),
    ),
  );

  Future<void> _confirmDeleteTask(AppState appState, FamilyTask task) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        title: const Text(
          'Xóa lời nhắn này?',
          style: TextStyle(fontWeight: FontWeight.w800),
        ),
        content: Text(
          'Bố mẹ có chắc muốn xóa việc “${task.title}” không?',
          style: const TextStyle(height: 1.4),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('Để lại'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            style: FilledButton.styleFrom(backgroundColor: AppColors.danger),
            child: const Text('Xóa'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    final error = await appState.deleteFamilyTask(task);
    _snack(error ?? 'Đã xóa việc “${task.title}”', error: error != null);
  }

  Widget _taskTile(AppState appState, FamilyTask task) {
    final family = appState.myFamily;
    final assignee = family?.memberByUid(task.assigneeUid);
    final creator = family?.memberByUid(task.createdBy);
    final isParent = family?.iAmParent ?? false;
    final isMine = task.assigneeUid == appState.currentUserUid;

    Widget? actionBar;
    if (task.isOpen && (isMine || (family?.iAmChild ?? false))) {
      actionBar = FilledButton.icon(
        key: Key('task_done_${task.id}'),
        onPressed: () async {
          final error = await appState.markFamilyTaskDone(task);
          _snack(
            error ?? 'Giỏi quá! Đã báo bố mẹ là con làm xong “${task.title}” rồi nhé!',
            error: error != null,
          );
        },
        icon: const Icon(Icons.check_circle_outline_rounded, size: 18),
        label: const Text(
          'Con làm xong rồi',
          style: TextStyle(fontWeight: FontWeight.w800),
        ),
        style: FilledButton.styleFrom(
          backgroundColor: const Color(0xFF10B981),
          foregroundColor: Colors.white,
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
          ),
        ),
      );
    } else if (isParent && task.isDone) {
      actionBar = FilledButton.icon(
        key: Key('task_confirm_${task.id}'),
        onPressed: () async {
          final error = await appState.confirmFamilyTask(task);
          _snack(
            error ?? 'Đã gửi lời khen cho con về việc “${task.title}”!',
            error: error != null,
          );
        },
        icon: const Icon(Icons.star_rounded, size: 18),
        label: const Text(
          'Khen con',
          style: TextStyle(fontWeight: FontWeight.w800),
        ),
        style: FilledButton.styleFrom(
          backgroundColor: const Color(0xFFF59E0B),
          foregroundColor: Colors.white,
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
          visualDensity: VisualDensity.compact,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
          ),
        ),
      );
    } else if (isParent && task.isOpen) {
      actionBar = Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          IconButton(
            key: Key('task_edit_${task.id}'),
            tooltip: 'Sửa lời nhắn',
            visualDensity: VisualDensity.compact,
            icon: const Icon(
              Icons.edit_rounded,
              size: 19,
              color: AppColors.textSecondary,
            ),
            onPressed: () => _showCreateTaskSheet(appState, existing: task),
          ),
          IconButton(
            key: Key('task_delete_${task.id}'),
            tooltip: 'Xóa lời nhắn',
            visualDensity: VisualDensity.compact,
            icon: const Icon(
              Icons.delete_outline_rounded,
              size: 19,
              color: AppColors.textSecondary,
            ),
            onPressed: () => _confirmDeleteTask(appState, task),
          ),
        ],
      );
    }

    return _taskCard(
      task,
      isParent: isParent,
      assigneeName: assignee?.displayName,
      creatorName: creator?.displayName,
      actionBar: actionBar,
    );
  }

  /// Icon + màu pastel + nhãn theo danh mục việc.
  (IconData, Color, String) _categoryStyle(String category) => switch (category) {
    'meal' => (Icons.restaurant_rounded, const Color(0xFFEA580C), 'Ăn uống'),
    'chore' => (
      Icons.cleaning_services_rounded,
      AppColors.accentBlue,
      'Việc nhà',
    ),
    'study' => (Icons.menu_book_rounded, const Color(0xFF7C3AED), 'Học bài'),
    'medicine' => (Icons.medication_rounded, const Color(0xFFDB2777), 'Thuốc'),
    'sleep' => (Icons.bedtime_rounded, const Color(0xFF6366F1), 'Giờ ngủ'),
    'errand' => (
      Icons.shopping_bag_rounded,
      const Color(0xFF0D9488),
      'Việc vặt',
    ),
    _ => (Icons.favorite_outline_rounded, AppColors.textSecondary, 'Khác'),
  };

  (Color, IconData) _statusStyle(FamilyTask task) => switch (task.status) {
    'confirmed' => (const Color(0xFF059669), Icons.verified_rounded),
    'done' => (AppColors.accentBlue, Icons.check_circle_rounded),
    'overdue' => (const Color(0xFFD97706), Icons.notifications_active_rounded),
    _ =>
      task.isOverdue
          ? (const Color(0xFFD97706), Icons.notifications_active_rounded)
          : (const Color(0xFF64748B), Icons.schedule_rounded),
  };

  String _dateHint(DateTime? dt) {
    if (dt == null) return '';
    final local = dt.toLocal();
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final target = DateTime(local.year, local.month, local.day);
    final diff = target.difference(today).inDays;
    if (diff == 0) return '';
    if (diff == 1) return 'Ngày mai';
    if (diff == -1) return 'Hôm qua';
    final dd = local.day.toString().padLeft(2, '0');
    final mm = local.month.toString().padLeft(2, '0');
    return '$dd/$mm';
  }

  Widget _taskCard(
    FamilyTask task, {
    required bool isParent,
    String? assigneeName,
    String? creatorName,
    Widget? actionBar,
  }) {
    final (categoryIcon, categoryColor, categoryLabel) = _categoryStyle(
      task.category,
    );
    final (statusColor, statusIcon) = _statusStyle(task);
    final remind = task.remindAt;
    final dateText = _dateHint(remind ?? task.dueAt);
    final finished = task.isDone || task.isConfirmed;
    final senderLabel = creatorName != null && creatorName.isNotEmpty
        ? '$creatorName nhắn'
        : 'Bố mẹ nhắn';

    return Container(
      key: Key('family_task_${task.id}'),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: task.isConfirmed
            ? const Color(0xFFF7FDF9)
            : AppColors.surface,
        borderRadius: BorderRadius.circular(22),
        border: Border.all(
          color: task.isConfirmed
              ? const Color(0xFFA7F3D0)
              : task.isOverdue && task.isOpen
              ? const Color(0xFFFCD34D)
              : AppColors.borderLight,
          width: task.isOverdue && task.isOpen ? 1.3 : 1,
        ),
        boxShadow: AppColors.softShadow,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                width: 48,
                height: 48,
                decoration: BoxDecoration(
                  color: categoryColor.withValues(alpha: 0.13),
                  borderRadius: BorderRadius.circular(16),
                ),
                child: Icon(categoryIcon, color: categoryColor, size: 24),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      task.title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w800,
                        color: finished
                            ? AppColors.textSecondary
                            : AppColors.textPrimary,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      [
                        if (isParent &&
                            assigneeName != null &&
                            assigneeName.isNotEmpty)
                          'Nhắn $assigneeName'
                        else if (!isParent)
                          senderLabel,
                        categoryLabel,
                        if (task.repeat == 'daily')
                          'Mỗi ngày'
                        else if (task.repeat == 'weekly')
                          'Mỗi tuần',
                        if (dateText.isNotEmpty) dateText,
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
              if (remind != null || task.dueAt != null) ...[
                const SizedBox(width: 8),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 6,
                  ),
                  decoration: BoxDecoration(
                    color: task.isOverdue && task.isOpen
                        ? const Color(0xFFFEF3C7)
                        : const Color(0xFFEFF6FF),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(
                      color: task.isOverdue && task.isOpen
                          ? const Color(0xFFFDE68A)
                          : const Color(0xFFBFDBFE),
                    ),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        Icons.alarm_rounded,
                        size: 14,
                        color: task.isOverdue && task.isOpen
                            ? const Color(0xFFB45309)
                            : AppColors.accentBlueDark,
                      ),
                      const SizedBox(width: 4),
                      Text(
                        remind != null
                            ? 'Nhắc ${familyTimeLabel(remind)}'
                            : 'Trước ${familyTimeLabel(task.dueAt)}',
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w800,
                          color: task.isOverdue && task.isOpen
                              ? const Color(0xFFB45309)
                              : AppColors.accentBlueDark,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ],
          ),
          if (task.description != null && task.description!.trim().isNotEmpty) ...[
            const SizedBox(height: 12),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              decoration: BoxDecoration(
                color: const Color(0xFFFFFBEB),
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: const Color(0xFFFDE68A)),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Padding(
                    padding: EdgeInsets.only(top: 1),
                    child: Icon(
                      Icons.chat_bubble_outline_rounded,
                      size: 15,
                      color: Color(0xFFD97706),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      '“${task.description!.trim()}”',
                      style: const TextStyle(
                        fontSize: 13,
                        height: 1.4,
                        fontStyle: FontStyle.italic,
                        color: Color(0xFF78350F),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
          const SizedBox(height: 10),
          Row(
            children: [
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 5,
                ),
                decoration: BoxDecoration(
                  color: statusColor.withValues(alpha: 0.11),
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(statusIcon, size: 14, color: statusColor),
                    const SizedBox(width: 5),
                    Text(
                      task.statusLabel,
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w800,
                        color: statusColor,
                      ),
                    ),
                  ],
                ),
              ),
              const Spacer(),
              ?actionBar,
            ],
          ),
        ],
      ),
    );
  }

  Widget _emptyCard({
    required IconData icon,
    required Color color,
    required String title,
    required String body,
  }) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 28),
    decoration: BoxDecoration(
      color: AppColors.surface,
      borderRadius: BorderRadius.circular(22),
      border: Border.all(color: AppColors.borderLight),
    ),
    child: Column(
      children: [
        Container(
          width: 58,
          height: 58,
          decoration: BoxDecoration(
            color: color.withValues(alpha: 0.12),
            shape: BoxShape.circle,
          ),
          child: Icon(icon, size: 30, color: color),
        ),
        const SizedBox(height: 14),
        Text(
          title,
          textAlign: TextAlign.center,
          style: const TextStyle(
            fontSize: 16,
            fontWeight: FontWeight.w800,
            color: AppColors.textPrimary,
          ),
        ),
        const SizedBox(height: 6),
        Text(
          body,
          textAlign: TextAlign.center,
          style: const TextStyle(
            fontSize: 13.5,
            color: AppColors.textSecondary,
            height: 1.45,
          ),
        ),
      ],
    ),
  );

  Future<void> _showCreateTaskSheet(
    AppState appState, {
    FamilyTask? existing,
  }) async {
    final family = appState.myFamily;
    if (family == null) return;
    final monitoredMembers = family.members
        .where((m) => m.isMonitoredRole)
        .toList(growable: false);
    if (monitoredMembers.isEmpty) return;

    final now = DateTime.now();
    final initialDate = (existing?.remindAt ?? existing?.dueAt)?.toLocal() ?? now;
    var selectedDate = DateTime(
      initialDate.year,
      initialDate.month,
      initialDate.day,
    );
    var assigneeUid = existing?.assigneeUid ?? monitoredMembers.first.uid;
    final titleCtrl = TextEditingController(text: existing?.title ?? 'Ăn trưa');
    final descriptionCtrl = TextEditingController(
      text: existing?.description ?? '',
    );
    var remindTime = existing?.remindAt != null
        ? TimeOfDay.fromDateTime(existing!.remindAt!.toLocal())
        : const TimeOfDay(hour: 12, minute: 0);
    var dueTime = existing?.dueAt != null
        ? TimeOfDay.fromDateTime(existing!.dueAt!.toLocal())
        : const TimeOfDay(hour: 12, minute: 30);
    var repeat = existing?.repeat ?? 'daily';
    var category = existing?.category ?? 'meal';
    var saving = false;

    const presets = <(String, String, TimeOfDay, TimeOfDay)>[
      ('Ăn trưa', 'meal', TimeOfDay(hour: 12, minute: 0), TimeOfDay(hour: 12, minute: 30)),
      ('Ăn tối', 'meal', TimeOfDay(hour: 18, minute: 30), TimeOfDay(hour: 19, minute: 0)),
      ('Học bài', 'study', TimeOfDay(hour: 19, minute: 30), TimeOfDay(hour: 20, minute: 30)),
      ('Tắm rửa', 'chore', TimeOfDay(hour: 17, minute: 30), TimeOfDay(hour: 18, minute: 0)),
      ('Đi ngủ', 'sleep', TimeOfDay(hour: 21, minute: 30), TimeOfDay(hour: 22, minute: 0)),
      ('Dọn phòng', 'chore', TimeOfDay(hour: 16, minute: 30), TimeOfDay(hour: 17, minute: 0)),
      ('Uống thuốc', 'medicine', TimeOfDay(hour: 8, minute: 0), TimeOfDay(hour: 8, minute: 30)),
    ];

    DateTime dateAt(DateTime day, TimeOfDay time) =>
        DateTime(day.year, day.month, day.day, time.hour, time.minute);

    bool isSameDay(DateTime a, DateTime b) =>
        a.year == b.year && a.month == b.month && a.day == b.day;

    final todayDay = DateTime(now.year, now.month, now.day);
    final tomorrowDay = todayDay.add(const Duration(days: 1));

    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: AppColors.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
      ),
      builder: (sheetContext) => StatefulBuilder(
        builder: (sheetContext, setSheetState) {
          final isToday = isSameDay(selectedDate, todayDay);
          final isTomorrow = isSameDay(selectedDate, tomorrowDay);
          final customDateLabel =
              '${selectedDate.day.toString().padLeft(2, '0')}/${selectedDate.month.toString().padLeft(2, '0')}';

          return Padding(
            padding: EdgeInsets.fromLTRB(
              20,
              14,
              20,
              MediaQuery.viewInsetsOf(sheetContext).bottom + 24,
            ),
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Center(
                    child: Container(
                      width: 40,
                      height: 4,
                      decoration: BoxDecoration(
                        color: AppColors.borderLight,
                        borderRadius: BorderRadius.circular(999),
                      ),
                    ),
                  ),
                  const SizedBox(height: 14),
                  Text(
                    existing == null
                        ? (family.elders.isNotEmpty
                              ? 'Giao việc / Nhắc uống thuốc'
                              : 'Giao việc cho con')
                        : 'Sửa lời nhắn',
                    style: const TextStyle(
                      fontSize: 19,
                      fontWeight: FontWeight.w800,
                      color: AppColors.textPrimary,
                    ),
                  ),
                  const SizedBox(height: 4),
                  const Text(
                    'Gửi một lời nhắn nhẹ nhàng kèm giờ nhắc để đồng hành cùng người thân nhé.',
                    style: TextStyle(
                      fontSize: 13,
                      color: AppColors.textSecondary,
                    ),
                  ),
                  const SizedBox(height: 16),
                  DropdownButtonFormField<String>(
                    key: const Key('task_assignee_field'),
                    initialValue: assigneeUid,
                    decoration: const InputDecoration(
                      labelText: 'Gửi tới thành viên',
                      border: OutlineInputBorder(),
                    ),
                    items: [
                      for (final member in monitoredMembers)
                        DropdownMenuItem(
                          value: member.uid,
                          child: Text(
                            member.isElder
                                ? '${member.displayName} (Ông/Bà)'
                                : member.displayName,
                          ),
                        ),
                    ],
                    onChanged: (value) {
                      if (value != null) {
                        setSheetState(() => assigneeUid = value);
                      }
                    },
                  ),
                  const SizedBox(height: 14),
                  TextField(
                    key: const Key('task_title_field'),
                    controller: titleCtrl,
                    decoration: const InputDecoration(
                      labelText: 'Việc cần nhắc con',
                      hintText: 'Ví dụ: Ăn trưa, Học bài...',
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 10),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final (label, presetCat, presetRemind, presetDue)
                          in presets)
                        ActionChip(
                          label: Text(label),
                          onPressed: () => setSheetState(() {
                            titleCtrl.text = label;
                            category = presetCat;
                            remindTime = presetRemind;
                            dueTime = presetDue;
                          }),
                        ),
                    ],
                  ),
                  const SizedBox(height: 14),
                  DropdownButtonFormField<String>(
                    key: const Key('task_category_field'),
                    initialValue: category,
                    decoration: const InputDecoration(
                      labelText: 'Nhóm việc',
                      border: OutlineInputBorder(),
                    ),
                    items: const [
                      DropdownMenuItem(value: 'meal', child: Text('Ăn uống')),
                      DropdownMenuItem(value: 'chore', child: Text('Việc nhà')),
                      DropdownMenuItem(value: 'study', child: Text('Học bài')),
                      DropdownMenuItem(
                        value: 'medicine',
                        child: Text('Uống thuốc'),
                      ),
                      DropdownMenuItem(value: 'sleep', child: Text('Đi ngủ')),
                      DropdownMenuItem(value: 'errand', child: Text('Việc vặt')),
                      DropdownMenuItem(value: 'other', child: Text('Khác')),
                    ],
                    onChanged: (value) {
                      if (value != null) {
                        setSheetState(() => category = value);
                      }
                    },
                  ),
                  const SizedBox(height: 14),
                  Row(
                    children: [
                      ChoiceChip(
                        label: const Text('Hôm nay'),
                        selected: isToday,
                        showCheckmark: false,
                        onSelected: (_) =>
                            setSheetState(() => selectedDate = todayDay),
                      ),
                      const SizedBox(width: 8),
                      ChoiceChip(
                        label: const Text('Ngày mai'),
                        selected: isTomorrow,
                        showCheckmark: false,
                        onSelected: (_) =>
                            setSheetState(() => selectedDate = tomorrowDay),
                      ),
                      const SizedBox(width: 8),
                      ActionChip(
                        avatar: const Icon(
                          Icons.calendar_today_rounded,
                          size: 15,
                        ),
                        label: Text(
                          !isToday && !isTomorrow
                              ? customDateLabel
                              : 'Chọn ngày',
                        ),
                        onPressed: () async {
                          final picked = await showDatePicker(
                            context: sheetContext,
                            initialDate: selectedDate,
                            firstDate: todayDay,
                            lastDate: todayDay.add(const Duration(days: 365)),
                          );
                          if (picked != null) {
                            setSheetState(() => selectedDate = picked);
                          }
                        },
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      Expanded(
                        child: OutlinedButton.icon(
                          key: const Key('task_remind_time_btn'),
                          onPressed: () async {
                            final picked = await showTimePicker(
                              context: sheetContext,
                              initialTime: remindTime,
                            );
                            if (picked != null) {
                              setSheetState(() => remindTime = picked);
                            }
                          },
                          icon: const Icon(Icons.alarm_rounded),
                          label: Text('Nhắc ${remindTime.format(sheetContext)}'),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: OutlinedButton.icon(
                          key: const Key('task_due_time_btn'),
                          onPressed: () async {
                            final picked = await showTimePicker(
                              context: sheetContext,
                              initialTime: dueTime,
                            );
                            if (picked != null) {
                              setSheetState(() => dueTime = picked);
                            }
                          },
                          icon: const Icon(Icons.schedule_rounded),
                          label: Text('Xong ${dueTime.format(sheetContext)}'),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 14),
                  SegmentedButton<String>(
                    segments: const [
                      ButtonSegment(value: 'none', label: Text('Một lần')),
                      ButtonSegment(value: 'daily', label: Text('Mỗi ngày')),
                      ButtonSegment(value: 'weekly', label: Text('Mỗi tuần')),
                    ],
                    selected: {repeat},
                    onSelectionChanged: (values) =>
                        setSheetState(() => repeat = values.first),
                  ),
                  const SizedBox(height: 14),
                  TextField(
                    controller: descriptionCtrl,
                    maxLines: 2,
                    decoration: const InputDecoration(
                      labelText: 'Lời nhắn của bố mẹ (tùy chọn)',
                      hintText: 'Ví dụ: Con ăn ngoan rồi nghỉ trưa một chút nhé',
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 18),
                  FilledButton.icon(
                    key: const Key('save_task_btn'),
                    onPressed: saving
                        ? null
                        : () async {
                            final title = titleCtrl.text.trim();
                            if (title.isEmpty) {
                              _snack('Bố mẹ hãy nhập tên việc nhé', error: true);
                              return;
                            }
                            final remindDateTime = dateAt(
                              selectedDate,
                              remindTime,
                            );
                            final dueDateTime = dateAt(selectedDate, dueTime);
                            if (remindDateTime.isAfter(dueDateTime)) {
                              _snack(
                                'Giờ nhắc cần sớm hơn hoặc bằng giờ hoàn thành nhé',
                                error: true,
                              );
                              return;
                            }
                            setSheetState(() => saving = true);
                            final desc = descriptionCtrl.text.trim();
                            final timeOfDayStr =
                                '${remindTime.hour.toString().padLeft(2, '0')}:${remindTime.minute.toString().padLeft(2, '0')}';
                            final String? error;
                            if (existing == null && category == 'medicine') {
                              error = await appState.createMedicationReminder(
                                targetUid: assigneeUid,
                                medicationName: title,
                                dosage: desc.isEmpty ? null : desc,
                                timeOfDay: timeOfDayStr,
                                dueAt: dueDateTime,
                              );
                            } else if (existing == null) {
                              error = await appState.createFamilyTask(
                                assigneeUid: assigneeUid,
                                title: title,
                                description: desc.isEmpty ? null : desc,
                                remindAt: remindDateTime,
                                dueAt: dueDateTime,
                                repeat: repeat,
                                category: category,
                              );
                            } else {
                              error = await appState.updateFamilyTask(
                                existing,
                                assigneeUid: assigneeUid,
                                title: title,
                                description: desc.isEmpty ? null : desc,
                                remindAt: remindDateTime,
                                dueAt: dueDateTime,
                                repeat: repeat,
                                category: category,
                              );
                            }
                            if (!sheetContext.mounted) return;
                            if (error == null) Navigator.of(sheetContext).pop();
                            _snack(
                              error ??
                                  (existing == null
                                      ? 'Đã gửi lời nhắn “$title” lúc ${remindTime.format(sheetContext)} cho con!'
                                      : 'Đã cập nhật lời nhắn “$title”'),
                              error: error != null,
                            );
                          },
                    icon: const Icon(Icons.send_rounded),
                    label: Text(
                      existing == null ? 'Gửi lời nhắn cho con' : 'Lưu thay đổi',
                    ),
                    style: FilledButton.styleFrom(
                      padding: const EdgeInsets.symmetric(vertical: 14),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(14),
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
    // Chờ animation đóng sheet xong mới hủy controller.
    unawaited(
      Future<void>.delayed(const Duration(milliseconds: 400), () {
        titleCtrl.dispose();
        descriptionCtrl.dispose();
      }),
    );
  }
}
