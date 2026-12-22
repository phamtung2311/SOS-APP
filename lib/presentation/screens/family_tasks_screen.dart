import 'dart:async';

import 'package:flutter/material.dart';
import 'package:sos_safe_family/core/app_state.dart';
import 'package:sos_safe_family/core/theme/app_colors.dart';
import 'package:sos_safe_family/data/models/family.dart';
import 'package:sos_safe_family/presentation/screens/family_alerts_screen.dart';
import 'package:sos_safe_family/presentation/screens/family_management_screen.dart';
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
        return Scaffold(
          backgroundColor: AppColors.backgroundLight,
          appBar: AppBar(
            title: const Text('Việc nhà'),
            backgroundColor: AppColors.backgroundLight,
            elevation: 0,
          ),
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
                if (isParent && children.isNotEmpty) ...[
                  const SizedBox(height: 14),
                  FilledButton.icon(
                    key: const Key('create_task_btn'),
                    onPressed: () => _showCreateTaskSheet(appState),
                    icon: const Icon(Icons.add_task_rounded),
                    label: const Text('Giao việc mới cho con'),
                    style: FilledButton.styleFrom(
                      padding: const EdgeInsets.symmetric(vertical: 14),
                    ),
                  ),
                ],
                const FamilySectionTitle('VIỆC HÔM NAY'),
                if (today.isEmpty)
                  _emptyCard(
                    icon: Icons.task_alt_rounded,
                    title: 'Hôm nay chưa có việc nhà',
                    body: isParent
                        ? 'Giao việc đầu tiên cho con, ví dụ ăn trưa lúc 12:00.'
                        : 'Bạn chưa có việc nào hôm nay.',
                  )
                else
                  for (final task in today) ...[
                    _taskTile(appState, task),
                    const SizedBox(height: 10),
                  ],
                if (others.isNotEmpty) ...[
                  const FamilySectionTitle('VIỆC KHÁC'),
                  for (final task in others) ...[
                    _taskTile(appState, task),
                    const SizedBox(height: 10),
                  ],
                ],
              ],
            ),
          ),
        );
      },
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
    return FamilyTaskTile(
      key: Key('family_task_${task.id}'),
      task: task,
      assigneeName: assignee?.displayName,
      trailing: trailing,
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
