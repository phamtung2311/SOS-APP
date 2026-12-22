import 'dart:async';

import 'package:flutter/material.dart';
import 'package:sos_safe_family/core/app_state.dart';
import 'package:sos_safe_family/core/theme/app_colors.dart';
import 'package:sos_safe_family/data/models/family.dart';
import 'package:sos_safe_family/presentation/screens/family_alerts_screen.dart';
import 'package:sos_safe_family/presentation/widgets/family_widgets.dart';

/// Việc nhà: phụ huynh giao việc cho con kèm giờ nhắc (vd Ăn trưa 12:00),
/// con bấm Đã xong, phụ huynh xác nhận.
class FamilyTasksScreen extends StatefulWidget {
  const FamilyTasksScreen({super.key});

  @override
  State<FamilyTasksScreen> createState() => _FamilyTasksScreenState();
}

class _FamilyTasksScreenState extends State<FamilyTasksScreen> {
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
        backgroundColor: error ? AppColors.danger : null,
      ),
    );
  }

  /// Lọc theo trạng thái: all | open | done | confirmed.
  String _filter = 'all';

  bool _matchesFilter(FamilyTask task) => switch (_filter) {
    'open' => task.isOpen,
    'done' => task.isDone,
    'confirmed' => task.isConfirmed,
    _ => true,
  };

  @override
  Widget build(BuildContext context) {
    final appState = AppScope.of(context);
    return AnimatedBuilder(
      animation: appState,
      builder: (context, _) {
        final family = appState.myFamily;
        final isParent = family?.iAmParent ?? false;
        final children = family?.children ?? const <FamilyMember>[];
        final today = appState.todayFamilyTasks;
        final others = appState.familyTasks
            .where((t) => !today.any((x) => x.id == t.id))
            .toList();
        final filteredToday = today.where(_matchesFilter).toList();
        final filteredOthers = others.where(_matchesFilter).toList();
        final hasAnyTask = today.isNotEmpty || others.isNotEmpty;
        final hasFilteredTask =
            filteredToday.isNotEmpty || filteredOthers.isNotEmpty;
        return Scaffold(
          backgroundColor: AppColors.backgroundLight,
          appBar: AppBar(
            title: const Text('Việc nhà'),
            backgroundColor: AppColors.backgroundLight,
            elevation: 0,
          ),
          // Chỉ một nút giao việc duy nhất: FAB này (không còn nút trùng
          // ở giữa trang).
          floatingActionButton: isParent && children.isNotEmpty
              ? FloatingActionButton.extended(
                  key: const Key('create_task_fab'),
                  onPressed: () => _showCreateTaskSheet(appState),
                  icon: const Icon(Icons.add_task_rounded),
                  label: const Text('Giao việc'),
                )
              : null,
          body: RefreshIndicator(
            onRefresh: appState.refreshFamilyData,
            child: ListView(
              physics: const AlwaysScrollableScrollPhysics(),
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 110),
              children: [
                _todayProgressCard(today),
                const SizedBox(height: 12),
                Text(
                  family == null
                      ? 'Hãy tạo hoặc tham gia gia đình ở tab Gia đình trước khi giao việc nhà.'
                      : isParent
                      ? 'Giao việc cho con kèm giờ nhắc, ví dụ “Ăn trưa” lúc 12:00. Con làm xong, bạn xác nhận tại đây.'
                      : 'Việc bố mẹ giao cho bạn hôm nay. Làm xong thì bấm Đã xong nhé.',
                  style: const TextStyle(
                    fontSize: 13,
                    height: 1.4,
                    color: AppColors.textSecondary,
                  ),
                ),
                if (isParent && appState.latestFamilyAlert != null) ...[
                  const SizedBox(height: 14),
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
                if (isParent && children.isEmpty) ...[
                  const SizedBox(height: 14),
                  _emptyCard(
                    icon: Icons.child_care_rounded,
                    title: 'Chưa có con trong gia đình',
                    body: 'Thêm con bằng mã mời ở tab Gia đình rồi quay lại giao việc.',
                  ),
                ],
                const SizedBox(height: 16),
                _filterRow(),
                if (hasAnyTask && !hasFilteredTask) ...[
                  const SizedBox(height: 16),
                  _emptyCard(
                    icon: Icons.filter_alt_off_rounded,
                    title: 'Không có việc nào ở trạng thái này',
                    body: 'Thử chọn bộ lọc khác để xem các việc còn lại.',
                  ),
                ] else ...[
                  const FamilySectionTitle('VIỆC HÔM NAY'),
                  if (filteredToday.isEmpty)
                    _emptyCard(
                      icon: Icons.task_alt_rounded,
                      title: today.isEmpty
                          ? 'Hôm nay chưa có việc nhà'
                          : 'Hôm nay không có việc ở trạng thái này',
                      body: today.isEmpty
                          ? isParent
                                ? 'Bấm nút Giao việc để giao việc đầu tiên cho con, ví dụ ăn trưa lúc 12:00.'
                                : 'Bạn chưa có việc nào hôm nay.'
                          : 'Thử chọn bộ lọc khác để xem các việc còn lại.',
                    )
                  else
                    for (final task in filteredToday) ...[
                      _taskTile(appState, task),
                      const SizedBox(height: 10),
                    ],
                  if (filteredOthers.isNotEmpty) ...[
                    const FamilySectionTitle('VIỆC KHÁC'),
                    for (final task in filteredOthers) ...[
                      _taskTile(appState, task),
                      const SizedBox(height: 10),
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

  /// Thẻ tiến độ việc hôm nay: đã xong (gồm đã xác nhận) / tổng số việc.
  Widget _todayProgressCard(List<FamilyTask> today) {
    final total = today.length;
    final completed = today
        .where((task) => task.isDone || task.isConfirmed)
        .length;
    final open = today.where((task) => task.isOpen).length;
    final ratio = total == 0 ? 0.0 : completed / total;
    return Container(
      key: const Key('today_tasks_progress_card'),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: AppColors.borderLight),
        boxShadow: AppColors.softShadow,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(
                  color: const Color(0xFF059669).withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(13),
                ),
                child: const Icon(
                  Icons.task_alt_rounded,
                  color: Color(0xFF059669),
                  size: 22,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'Tiến độ hôm nay',
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w800,
                        color: AppColors.textPrimary,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      total == 0
                          ? 'Hôm nay chưa có việc nào'
                          : open == 0
                          ? 'Đã xong hết việc hôm nay'
                          : 'Còn $open việc chưa xong',
                      style: const TextStyle(
                        fontSize: 12.5,
                        color: AppColors.textSecondary,
                      ),
                    ),
                  ],
                ),
              ),
              Text(
                '$completed/$total',
                style: const TextStyle(
                  fontSize: 20,
                  fontWeight: FontWeight.w900,
                  color: AppColors.textPrimary,
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          LinearProgressIndicator(
            key: const Key('today_tasks_progress_bar'),
            value: ratio,
            minHeight: 8,
            borderRadius: BorderRadius.circular(999),
            backgroundColor: AppColors.surfaceSubtle,
            valueColor: const AlwaysStoppedAnimation<Color>(Color(0xFF059669)),
          ),
          const SizedBox(height: 8),
          Text(
            total == 0
                ? '0 việc đã xong / 0 việc hôm nay'
                : '$completed việc đã xong / $total việc hôm nay '
                      '(${(ratio * 100).round()}%)',
            style: const TextStyle(
              fontSize: 12.5,
              fontWeight: FontWeight.w700,
              color: AppColors.textSecondary,
            ),
          ),
        ],
      ),
    );
  }

  Widget _filterRow() {
    const filters = <(String, String)>[
      ('all', 'Tất cả'),
      ('open', 'Chưa xong'),
      ('done', 'Đã xong'),
      ('confirmed', 'Đã xác nhận'),
    ];
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Row(
        children: [
          for (final (value, label) in filters) ...[
            FilterChip(
              key: Key('task_filter_$value'),
              label: Text(label),
              selected: _filter == value,
              showCheckmark: false,
              onSelected: (_) => setState(() => _filter = value),
              selectedColor: AppColors.accentBlueBg,
              backgroundColor: AppColors.surface,
              side: BorderSide(
                color: _filter == value
                    ? AppColors.accentBlue.withValues(alpha: 0.5)
                    : AppColors.borderLight,
              ),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(999),
              ),
              labelStyle: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w800,
                color: _filter == value
                    ? AppColors.accentBlueDark
                    : AppColors.textSecondary,
              ),
            ),
            const SizedBox(width: 8),
          ],
        ],
      ),
    );
  }

  Widget _taskTile(AppState appState, FamilyTask task) {
    final family = appState.myFamily;
    final assignee = family?.memberByUid(task.assigneeUid);
    final isParent = family?.iAmParent ?? false;
    final isMine = task.assigneeUid == appState.currentUserUid;
    Widget? trailing;
    if (task.isOpen && (isMine || (family?.iAmChild ?? false))) {
      trailing = FilledButton(
        key: Key('task_done_${task.id}'),
        onPressed: () async {
          final error = await appState.markFamilyTaskDone(task);
          _snack(
            error ?? 'Đã báo bố mẹ là bạn làm xong “${task.title}”',
            error: error != null,
          );
        },
        style: FilledButton.styleFrom(
          backgroundColor: const Color(0xFF059669),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        ),
        child: const Text('Đã xong'),
      );
    } else if (isParent && task.isDone) {
      trailing = FilledButton(
        key: Key('task_confirm_${task.id}'),
        onPressed: () async {
          final error = await appState.confirmFamilyTask(task);
          _snack(error ?? 'Đã xác nhận “${task.title}”', error: error != null);
        },
        style: FilledButton.styleFrom(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        ),
        child: const Text('Xác nhận'),
      );
    } else if (isParent && task.isOpen) {
      trailing = Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          IconButton(
            key: Key('task_edit_${task.id}'),
            tooltip: 'Sửa việc nhà',
            icon: const Icon(Icons.edit_rounded, size: 20),
            onPressed: () => _showCreateTaskSheet(appState, existing: task),
          ),
          IconButton(
            key: Key('task_delete_${task.id}'),
            tooltip: 'Xóa việc nhà',
            icon: const Icon(Icons.delete_outline_rounded, size: 20),
            onPressed: () async {
              final error = await appState.deleteFamilyTask(task);
              _snack(
                error ?? 'Đã xóa việc “${task.title}”',
                error: error != null,
              );
            },
          ),
        ],
      );
    }
    return _taskCard(
      task,
      assigneeName: assignee?.displayName,
      trailing: trailing,
    );
  }

  /// Icon + màu + nhãn tag theo danh mục việc.
  (IconData, Color, String) _categoryStyle(
    String category,
  ) => switch (category) {
    'meal' => (Icons.restaurant_rounded, const Color(0xFFEA580C), 'Ăn uống'),
    'chore' => (
      Icons.cleaning_services_rounded,
      AppColors.accentBlue,
      'Việc nhà',
    ),
    'study' => (Icons.menu_book_rounded, const Color(0xFF7C3AED), 'Học tập'),
    'medicine' => (Icons.medication_rounded, const Color(0xFFDB2777), 'Thuốc'),
    'sleep' => (Icons.bedtime_rounded, const Color(0xFF6366F1), 'Giờ ngủ'),
    'errand' => (
      Icons.shopping_bag_rounded,
      const Color(0xFF0D9488),
      'Việc vặt',
    ),
    _ => (Icons.task_alt_rounded, AppColors.textSecondary, 'Khác'),
  };

  (Color, IconData) _statusStyle(FamilyTask task) => switch (task.status) {
    'confirmed' => (const Color(0xFF059669), Icons.verified_rounded),
    'done' => (AppColors.accentBlue, Icons.check_circle_rounded),
    'overdue' => (AppColors.danger, Icons.schedule_rounded),
    _ =>
      task.isOverdue
          ? (AppColors.danger, Icons.schedule_rounded)
          : (const Color(0xFFD97706), Icons.pending_actions_rounded),
  };

  Widget _taskChip({
    required IconData icon,
    required String label,
    required Color color,
    bool filled = false,
  }) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
    decoration: BoxDecoration(
      color: filled ? color : color.withValues(alpha: 0.12),
      borderRadius: BorderRadius.circular(999),
      border: Border.all(color: filled ? color : color.withValues(alpha: 0.25)),
    ),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 13, color: filled ? Colors.white : color),
        const SizedBox(width: 4),
        Text(
          label,
          style: TextStyle(
            fontSize: 11.5,
            fontWeight: FontWeight.w800,
            color: filled ? Colors.white : color,
          ),
        ),
      ],
    ),
  );

  Widget _taskCard(FamilyTask task, {String? assigneeName, Widget? trailing}) {
    final (categoryIcon, categoryColor, categoryLabel) = _categoryStyle(
      task.category,
    );
    final (statusColor, statusIcon) = _statusStyle(task);
    final remind = task.remindAt;
    final finished = task.isDone || task.isConfirmed;
    return Container(
      key: Key('family_task_${task.id}'),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(
          color: task.isOverdue && task.isOpen
              ? AppColors.danger.withValues(alpha: 0.45)
              : AppColors.borderLight,
          width: task.isOverdue && task.isOpen ? 1.2 : 1,
        ),
        boxShadow: AppColors.softShadow,
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 46,
            height: 46,
            decoration: BoxDecoration(
              color: categoryColor.withValues(alpha: 0.13),
              borderRadius: BorderRadius.circular(14),
            ),
            child: Icon(categoryIcon, color: categoryColor, size: 23),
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
                    fontSize: 15,
                    fontWeight: FontWeight.w800,
                    color: finished
                        ? AppColors.textSecondary
                        : AppColors.textPrimary,
                    decoration: finished ? TextDecoration.lineThrough : null,
                  ),
                ),
                const SizedBox(height: 3),
                Text(
                  [
                    if (assigneeName != null && assigneeName.isNotEmpty)
                      assigneeName,
                    if (task.dueAt != null)
                      'Hạn ${familyTimeLabel(task.dueAt)}',
                    task.repeatLabel,
                  ].join(' · '),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 12.5,
                    color: AppColors.textSecondary,
                  ),
                ),
                if (task.description != null &&
                    task.description!.isNotEmpty) ...[
                  const SizedBox(height: 3),
                  Text(
                    task.description!,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 12.5,
                      color: AppColors.textSecondary,
                    ),
                  ),
                ],
                const SizedBox(height: 8),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    if (remind != null)
                      _taskChip(
                        icon: Icons.alarm_rounded,
                        label: 'Nhắc ${familyTimeLabel(remind)}',
                        color: task.isOverdue && task.isOpen
                            ? AppColors.danger
                            : const Color(0xFFD97706),
                        filled: true,
                      ),
                    _taskChip(
                      icon: categoryIcon,
                      label: categoryLabel,
                      color: categoryColor,
                    ),
                    _taskChip(
                      icon: statusIcon,
                      label: task.statusLabel,
                      color: statusColor,
                    ),
                  ],
                ),
              ],
            ),
          ),
          if (trailing != null) ...[const SizedBox(width: 8), trailing],
        ],
      ),
    );
  }

  Widget _emptyCard({
    required IconData icon,
    required String title,
    required String body,
  }) => Container(
    padding: const EdgeInsets.all(24),
    decoration: BoxDecoration(
      color: AppColors.surface,
      borderRadius: BorderRadius.circular(22),
      border: Border.all(color: AppColors.borderLight),
    ),
    child: Column(
      children: [
        Icon(icon, size: 40, color: AppColors.accentBlue),
        const SizedBox(height: 12),
        Text(
          title,
          textAlign: TextAlign.center,
          style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800),
        ),
        const SizedBox(height: 6),
        Text(
          body,
          textAlign: TextAlign.center,
          style: const TextStyle(color: AppColors.textSecondary, height: 1.4),
        ),
      ],
    ),
  );

  Future<void> _showCreateTaskSheet(
    AppState appState, {
    FamilyTask? existing,
  }) async {
    final family = appState.myFamily;
    if (family == null || family.children.isEmpty) return;
    var assigneeUid = existing?.assigneeUid ?? family.children.first.uid;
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

    DateTime todayAt(TimeOfDay time) {
      final now = DateTime.now();
      return DateTime(now.year, now.month, now.day, time.hour, time.minute);
    }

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
                Text(
                  existing == null ? 'Giao việc cho con' : 'Sửa việc nhà',
                  style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
                ),
                const SizedBox(height: 14),
                DropdownButtonFormField<String>(
                  key: const Key('task_assignee_field'),
                  initialValue: assigneeUid,
                  decoration: const InputDecoration(
                    labelText: 'Giao cho con',
                    border: OutlineInputBorder(),
                  ),
                  items: [
                    for (final child in family.children)
                      DropdownMenuItem(
                        value: child.uid,
                        child: Text(child.displayName),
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
                    labelText: 'Tên việc',
                    hintText: 'Ví dụ: Ăn trưa',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 10),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final suggestion in const [
                      'Ăn trưa',
                      'Ăn tối',
                      'Học bài',
                      'Tắm rửa',
                      'Đi ngủ',
                      'Dọn phòng',
                    ])
                      ActionChip(
                        label: Text(suggestion),
                        onPressed: () =>
                            setSheetState(() => titleCtrl.text = suggestion),
                      ),
                  ],
                ),
                const SizedBox(height: 14),
                DropdownButtonFormField<String>(
                  key: const Key('task_category_field'),
                  initialValue: category,
                  decoration: const InputDecoration(
                    labelText: 'Loại việc',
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
                        label: Text('Hạn ${dueTime.format(sheetContext)}'),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 14),
                SegmentedButton<String>(
                  segments: const [
                    ButtonSegment(value: 'none', label: Text('Một lần')),
                    ButtonSegment(value: 'daily', label: Text('Hằng ngày')),
                    ButtonSegment(value: 'weekly', label: Text('Hằng tuần')),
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
                    labelText: 'Ghi chú cho con (tùy chọn)',
                    hintText: 'Ví dụ: Ăn xong nhớ rửa bát',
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
                            _snack('Hãy nhập tên việc', error: true);
                            return;
                          }
                          setSheetState(() => saving = true);
                          final error = existing == null
                              ? await appState.createFamilyTask(
                                  assigneeUid: assigneeUid,
                                  title: title,
                                  description:
                                      descriptionCtrl.text.trim().isEmpty
                                      ? null
                                      : descriptionCtrl.text.trim(),
                                  remindAt: todayAt(remindTime),
                                  dueAt: todayAt(dueTime),
                                  repeat: repeat,
                                  category: category,
                                )
                              : await appState.updateFamilyTask(
                                  existing,
                                  assigneeUid: assigneeUid,
                                  title: title,
                                  description:
                                      descriptionCtrl.text.trim().isEmpty
                                      ? null
                                      : descriptionCtrl.text.trim(),
                                  remindAt: todayAt(remindTime),
                                  dueAt: todayAt(dueTime),
                                  repeat: repeat,
                                  category: category,
                                );
                          if (!sheetContext.mounted) return;
                          if (error == null) Navigator.of(sheetContext).pop();
                          _snack(
                            error ??
                                (existing == null
                                    ? 'Đã giao việc “$title” lúc ${remindTime.format(sheetContext)}'
                                    : 'Đã sửa việc “$title”'),
                            error: error != null,
                          );
                        },
                  icon: const Icon(Icons.add_task_rounded),
                  label: Text(existing == null ? 'Giao việc' : 'Lưu thay đổi'),
                  style: FilledButton.styleFrom(
                    padding: const EdgeInsets.symmetric(vertical: 14),
                  ),
                ),
              ],
            ),
          ),
        ),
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
