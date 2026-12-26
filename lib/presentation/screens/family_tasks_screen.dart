import 'package:flutter/material.dart';
import 'package:sos_safe_family/core/app_state.dart';
import 'package:sos_safe_family/core/theme/app_colors.dart';
import 'package:sos_safe_family/data/models/family.dart';
import 'package:sos_safe_family/presentation/widgets/family_widgets.dart';

/// Màn hình Việc nhà gọn nhẹ cho gia đình:
/// Bố mẹ giao việc nhà đơn giản -> Con nhận & tích hoàn thành -> Bố mẹ thấy ngay.
class FamilyTasksScreen extends StatefulWidget {
  const FamilyTasksScreen({super.key});

  @override
  State<FamilyTasksScreen> createState() => _FamilyTasksScreenState();
}

class _FamilyTasksScreenState extends State<FamilyTasksScreen> {
  static const List<String> _quickSuggestions = <String>[
    'Phơi quần áo',
    'Quét nhà',
    'Rửa bát',
    'Đổ rác',
    'Dọn phòng',
    'Tưới cây',
  ];

  static const int _maxTitleLength = 120;
  static const int _autoCollapseCompletedThreshold = 3;

  /// null = tự động theo số lượng (mở nếu ít việc xong hoặc không còn việc cần làm;
  /// thu gọn mặc định nếu có nhiều việc đã hoàn thành).
  bool? _completedExpandedOverride;

  /// Chống nhấn liên tục khi con tích hoàn thành một việc.
  final Set<String> _completingIds = <String>{};

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) AppScope.read(context).refreshFamilyData();
    });
  }

  void _snack(String message, {bool error = false}) {
    if (!mounted) return;
    final palette = AppPalette.of(context);
    final messenger = ScaffoldMessenger.of(context);
    messenger.hideCurrentSnackBar();
    messenger.showSnackBar(
      SnackBar(
        content: Text(
          message,
          style: const TextStyle(fontWeight: FontWeight.w600),
        ),
        backgroundColor: error ? AppColors.danger : palette.safe,
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
        duration: const Duration(seconds: 3),
      ),
    );
  }

  IconData _choreIcon(String title) {
    final lower = title.toLowerCase();
    if (lower.contains('quần áo') ||
        lower.contains('phơi') ||
        lower.contains('giặt') ||
        lower.contains('gấp đồ')) {
      return Icons.checkroom_rounded;
    }
    if (lower.contains('quét') ||
        lower.contains('lau') ||
        lower.contains('vệ sinh')) {
      return Icons.cleaning_services_rounded;
    }
    if (lower.contains('rửa bát') ||
        lower.contains('chén') ||
        lower.contains('bát') ||
        lower.contains('bếp') ||
        lower.contains('nấu')) {
      return Icons.kitchen_rounded;
    }
    if (lower.contains('đổ rác') || lower.contains('rác')) {
      return Icons.delete_outline_rounded;
    }
    if (lower.contains('dọn phòng') ||
        lower.contains('phòng') ||
        lower.contains('dọn nhà')) {
      return Icons.home_rounded;
    }
    if (lower.contains('tưới cây') ||
        lower.contains('cây') ||
        lower.contains('hoa')) {
      return Icons.local_florist_rounded;
    }
    return Icons.checklist_rounded;
  }

  String _creatorLabel(Family? family, FamilyTask task) {
    final creator = family?.memberByUid(task.createdBy);
    final relation = creator?.relation?.trim() ?? '';
    if (relation.isNotEmpty &&
        relation.toLowerCase() != 'phụ huynh' &&
        relation.toLowerCase() != 'parent') {
      return '$relation giao';
    }
    final name = creator?.displayName.trim() ?? '';
    if (name.isNotEmpty) {
      return '$name giao';
    }
    return 'Bố mẹ giao';
  }

  String _formatLocalTime(DateTime? dt) {
    if (dt == null) return '';
    final local = dt.toLocal();
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final target = DateTime(local.year, local.month, local.day);
    final diffDays = today.difference(target).inDays;
    final hh = local.hour.toString().padLeft(2, '0');
    final mm = local.minute.toString().padLeft(2, '0');
    if (diffDays == 0) return '$hh:$mm';
    if (diffDays == 1) return 'Hôm qua · $hh:$mm';
    final dd = local.day.toString().padLeft(2, '0');
    final mo = local.month.toString().padLeft(2, '0');
    return '$dd/$mo · $hh:$mm';
  }

  bool _isCompletedExpanded({
    required int pendingCount,
    required int completedCount,
  }) {
    if (_completedExpandedOverride != null) return _completedExpandedOverride!;
    if (pendingCount == 0) return true;
    return completedCount <= _autoCollapseCompletedThreshold;
  }

  Future<void> _handleChildComplete(AppState appState, FamilyTask task) async {
    if (_completingIds.contains(task.id)) return;
    setState(() => _completingIds.add(task.id));
    try {
      final error = await appState.markFamilyTaskDone(task);
      if (!mounted) return;
      if (error != null) {
        _snack(error, error: true);
      } else {
        _snack('Đã làm xong!');
      }
    } finally {
      if (mounted) {
        setState(() => _completingIds.remove(task.id));
      }
    }
  }

  Future<void> _confirmDeleteTask(AppState appState, FamilyTask task) async {
    final palette = AppPalette.of(context);
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        backgroundColor: palette.surface,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        title: Text(
          'Xóa việc này?',
          style: TextStyle(
            fontWeight: FontWeight.w800,
            color: palette.textPrimary,
          ),
        ),
        content: Text(
          'Bạn có muốn xóa việc ‘${task.title}’ không?',
          style: TextStyle(height: 1.45, color: palette.textSecondary),
        ),
        actions: [
          TextButton(
            key: const Key('confirm_delete_cancel_btn'),
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: Text(
              'Hủy',
              style: TextStyle(
                fontWeight: FontWeight.w700,
                color: palette.textSecondary,
              ),
            ),
          ),
          FilledButton(
            key: const Key('confirm_delete_ok_btn'),
            onPressed: () => Navigator.of(dialogContext).pop(true),
            style: FilledButton.styleFrom(
              backgroundColor: AppColors.danger,
              foregroundColor: Colors.white,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
              ),
            ),
            child: const Text(
              'Xóa',
              style: TextStyle(fontWeight: FontWeight.w700),
            ),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    final error = await appState.deleteFamilyTask(task);
    if (!mounted) return;
    _snack(error ?? 'Đã xóa việc ‘${task.title}’.', error: error != null);
  }

  Future<void> _openTaskSheet(AppState appState, {FamilyTask? existing}) async {
    final family = appState.myFamily;
    if (family == null || !family.iAmParent) return;
    final children = family.children;

    final result = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: AppPalette.of(context).surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (sheetContext) => _ChoreFormSheet(
        appState: appState,
        children: children,
        suggestions: _quickSuggestions,
        maxTitleLength: _maxTitleLength,
        existing: existing,
      ),
    );

    if (result != null && result.isNotEmpty && mounted) {
      _snack(result);
    }
  }

  @override
  Widget build(BuildContext context) {
    final appState = AppScope.of(context);
    final palette = AppPalette.of(context);

    return AnimatedBuilder(
      animation: appState,
      builder: (context, _) {
        final family = appState.myFamily;
        final isParent = family?.iAmParent ?? false;
        final pending = appState.pendingHouseholdTasks;
        final completed = appState.completedHouseholdTasks;
        final completedExpanded = _isCompletedExpanded(
          pendingCount: pending.length,
          completedCount: completed.length,
        );

        return Scaffold(
          backgroundColor: palette.background,
          appBar: AppBar(
            backgroundColor: palette.background,
            foregroundColor: palette.textPrimary,
            elevation: 0,
            scrolledUnderElevation: 0,
            title: Text(
              'Việc nhà',
              style: TextStyle(
                fontSize: 20,
                fontWeight: FontWeight.w800,
                color: palette.textPrimary,
              ),
            ),
          ),
          bottomNavigationBar: isParent
              ? _parentBottomBar(palette, appState)
              : null,
          body: RefreshIndicator(
            color: palette.safe,
            onRefresh: appState.refreshFamilyData,
            child: ListView(
              physics: const AlwaysScrollableScrollPhysics(),
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 28),
              children: [
                if (pending.isEmpty && completed.isEmpty)
                  _emptyState(
                    palette: palette,
                    icon: Icons.checklist_rounded,
                    title: isParent
                        ? 'Chưa có việc nhà'
                        : 'Chưa có việc cần làm',
                    description: isParent
                        ? 'Giao một việc nhỏ để con cùng phụ giúp gia đình.'
                        : 'Khi bố mẹ giao việc, con sẽ thấy ở đây.',
                  )
                else ...[
                  if (pending.isEmpty && !isParent) ...[
                    _allDoneBanner(palette),
                    const SizedBox(height: 16),
                  ],
                  if (pending.isNotEmpty) ...[
                    _sectionHeader(
                      palette: palette,
                      title: 'Cần làm · ${pending.length}',
                      accentColor: palette.safe,
                    ),
                    const SizedBox(height: 10),
                    for (var i = 0; i < pending.length; i++) ...[
                      if (isParent)
                        _parentPendingCard(
                          palette: palette,
                          appState: appState,
                          family: family,
                          task: pending[i],
                        )
                      else
                        _childPendingCard(
                          palette: palette,
                          appState: appState,
                          family: family,
                          task: pending[i],
                        ),
                      if (i < pending.length - 1) const SizedBox(height: 10),
                    ],
                  ],
                  if (completed.isNotEmpty) ...[
                    if (pending.isNotEmpty) const SizedBox(height: 20),
                    _collapsibleCompletedHeader(
                      palette: palette,
                      count: completed.length,
                      expanded: completedExpanded,
                      onToggle: () => setState(() {
                        _completedExpandedOverride = !completedExpanded;
                      }),
                    ),
                    AnimatedCrossFade(
                      firstChild: Padding(
                        padding: const EdgeInsets.only(top: 10),
                        child: Column(
                          children: [
                            for (var i = 0; i < completed.length; i++) ...[
                              _completedCard(
                                palette: palette,
                                family: family,
                                task: completed[i],
                                isParent: isParent,
                              ),
                              if (i < completed.length - 1)
                                const SizedBox(height: 10),
                            ],
                          ],
                        ),
                      ),
                      secondChild: const SizedBox.shrink(),
                      crossFadeState: completedExpanded
                          ? CrossFadeState.showFirst
                          : CrossFadeState.showSecond,
                      duration: const Duration(milliseconds: 200),
                    ),
                  ],
                ],
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _parentBottomBar(AppPalette palette, AppState appState) {
    return Container(
      decoration: BoxDecoration(
        color: palette.background,
        border: Border(top: BorderSide(color: palette.divider)),
      ),
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
          child: SizedBox(
            height: 54,
            width: double.infinity,
            child: FilledButton.icon(
              key: const Key('create_task_btn'),
              onPressed: () => _openTaskSheet(appState),
              icon: const Icon(Icons.add_rounded, size: 22),
              label: const Text(
                'Giao việc nhà',
                style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
              ),
              style: FilledButton.styleFrom(
                backgroundColor: AppColors.accentBlue,
                foregroundColor: Colors.white,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(16),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _sectionHeader({
    required AppPalette palette,
    required String title,
    required Color accentColor,
  }) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 2),
      child: Row(
        children: [
          Container(
            width: 8,
            height: 8,
            decoration: BoxDecoration(
              color: accentColor,
              shape: BoxShape.circle,
            ),
          ),
          const SizedBox(width: 8),
          Text(
            title,
            style: TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.w800,
              color: palette.textSecondary,
              letterSpacing: 0.1,
            ),
          ),
        ],
      ),
    );
  }

  Widget _collapsibleCompletedHeader({
    required AppPalette palette,
    required int count,
    required bool expanded,
    required VoidCallback onToggle,
  }) {
    return InkWell(
      key: const Key('completed_tasks_section_toggle'),
      onTap: onToggle,
      borderRadius: BorderRadius.circular(12),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 6),
        child: Row(
          children: [
            Icon(Icons.check_circle_rounded, size: 16, color: palette.safe),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                'Đã xong · $count',
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w800,
                  color: palette.textSecondary,
                  letterSpacing: 0.1,
                ),
              ),
            ),
            Icon(
              expanded
                  ? Icons.keyboard_arrow_up_rounded
                  : Icons.keyboard_arrow_down_rounded,
              size: 22,
              color: palette.textSecondary,
            ),
          ],
        ),
      ),
    );
  }

  Widget _parentPendingCard({
    required AppPalette palette,
    required AppState appState,
    required Family? family,
    required FamilyTask task,
  }) {
    final assignee = family?.memberByUid(task.assigneeUid);
    final assigneeName = assignee?.displayName.trim().isNotEmpty == true
        ? assignee!.displayName.trim()
        : 'Con';

    return Container(
      key: Key('family_task_${task.id}'),
      padding: const EdgeInsets.fromLTRB(14, 12, 6, 12),
      decoration: BoxDecoration(
        color: palette.surface,
        borderRadius: BorderRadius.circular(AppColors.cardRadius),
        border: Border.all(color: palette.border),
      ),
      child: Row(
        children: [
          Container(
            width: 44,
            height: 44,
            decoration: BoxDecoration(
              color: palette.safeBg,
              borderRadius: BorderRadius.circular(14),
            ),
            child: Icon(_choreIcon(task.title), color: palette.safe, size: 22),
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
                    fontWeight: FontWeight.w700,
                    height: 1.25,
                    color: palette.textPrimary,
                  ),
                ),
                const SizedBox(height: 6),
                Row(
                  children: [
                    FamilyAvatar(
                      name: assigneeName,
                      photoUrl: assignee?.photoUrl,
                      size: 20,
                      isChild: true,
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        assigneeName,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                          color: palette.textSecondary,
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          PopupMenuButton<String>(
            key: Key('task_menu_${task.id}'),
            tooltip: 'Tùy chọn',
            color: palette.surface,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(14),
            ),
            icon: Icon(
              Icons.more_vert_rounded,
              color: palette.textSecondary,
              size: 22,
            ),
            onSelected: (value) {
              if (value == 'edit') {
                _openTaskSheet(appState, existing: task);
              } else if (value == 'delete') {
                _confirmDeleteTask(appState, task);
              }
            },
            itemBuilder: (context) => [
              PopupMenuItem<String>(
                key: Key('task_edit_${task.id}'),
                value: 'edit',
                child: Row(
                  children: [
                    Icon(
                      Icons.edit_rounded,
                      size: 18,
                      color: palette.textPrimary,
                    ),
                    const SizedBox(width: 10),
                    Text(
                      'Sửa việc',
                      style: TextStyle(
                        fontWeight: FontWeight.w600,
                        color: palette.textPrimary,
                      ),
                    ),
                  ],
                ),
              ),
              PopupMenuItem<String>(
                key: Key('task_delete_${task.id}'),
                value: 'delete',
                child: const Row(
                  children: [
                    Icon(
                      Icons.delete_outline_rounded,
                      size: 18,
                      color: AppColors.danger,
                    ),
                    SizedBox(width: 10),
                    Text(
                      'Xóa việc',
                      style: TextStyle(
                        fontWeight: FontWeight.w600,
                        color: AppColors.danger,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _childPendingCard({
    required AppPalette palette,
    required AppState appState,
    required Family? family,
    required FamilyTask task,
  }) {
    final busy = _completingIds.contains(task.id);
    final assignedTime = _formatLocalTime(task.createdAt ?? task.sortTime);
    final subtitleParts = <String>[
      _creatorLabel(family, task),
      if (assignedTime.isNotEmpty) assignedTime,
    ];

    return Material(
      key: Key('family_task_${task.id}'),
      color: palette.surface,
      borderRadius: BorderRadius.circular(AppColors.cardRadius),
      child: InkWell(
        key: Key('task_done_${task.id}'),
        onTap: busy ? null : () => _handleChildComplete(appState, task),
        borderRadius: BorderRadius.circular(AppColors.cardRadius),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(AppColors.cardRadius),
            border: Border.all(color: palette.border),
          ),
          child: Row(
            children: [
              SizedBox(
                width: 40,
                height: 40,
                child: Center(
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 200),
                    width: 28,
                    height: 28,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: busy ? palette.safeBg : Colors.transparent,
                      border: Border.all(
                        color: busy ? palette.safe : palette.safe,
                        width: 2.2,
                      ),
                    ),
                    child: busy
                        ? Padding(
                            padding: const EdgeInsets.all(5),
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: palette.safe,
                            ),
                          )
                        : null,
                  ),
                ),
              ),
              const SizedBox(width: 10),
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
                        fontWeight: FontWeight.w700,
                        height: 1.25,
                        color: palette.textPrimary,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      subtitleParts.join(' · '),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w500,
                        color: palette.textSecondary,
                      ),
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

  Widget _completedCard({
    required AppPalette palette,
    required Family? family,
    required FamilyTask task,
    required bool isParent,
  }) {
    final assignee = family?.memberByUid(task.assigneeUid);
    final assigneeName = assignee?.displayName.trim().isNotEmpty == true
        ? assignee!.displayName.trim()
        : 'Con';
    final completedTime = _formatLocalTime(task.completedAt);
    final subtitleParts = <String>[
      if (isParent) assigneeName else 'Đã xong',
      if (completedTime.isNotEmpty) completedTime,
    ];

    return Container(
      key: Key('family_task_${task.id}'),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: palette.surface,
        borderRadius: BorderRadius.circular(AppColors.cardRadius),
        border: Border.all(color: palette.border),
      ),
      child: Row(
        children: [
          Container(
            width: 34,
            height: 34,
            decoration: BoxDecoration(
              color: palette.safeBg,
              shape: BoxShape.circle,
            ),
            child: Icon(Icons.check_rounded, color: palette.safe, size: 20),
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
                    fontWeight: FontWeight.w600,
                    color: palette.textSecondary,
                  ),
                ),
                if (subtitleParts.isNotEmpty) ...[
                  const SizedBox(height: 3),
                  Text(
                    subtitleParts.join(' · '),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w500,
                      color: palette.textSecondary,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _emptyState({
    required AppPalette palette,
    required IconData icon,
    required String title,
    required String description,
  }) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 56),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 68,
            height: 68,
            decoration: BoxDecoration(
              color: palette.safeBg,
              borderRadius: BorderRadius.circular(22),
            ),
            child: Icon(icon, size: 34, color: palette.safe),
          ),
          const SizedBox(height: 18),
          Text(
            title,
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 18,
              fontWeight: FontWeight.w800,
              color: palette.textPrimary,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            description,
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 14,
              height: 1.45,
              color: palette.textSecondary,
            ),
          ),
        ],
      ),
    );
  }

  Widget _allDoneBanner(AppPalette palette) {
    return Container(
      key: const Key('child_all_done_state'),
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 18),
      decoration: BoxDecoration(
        color: palette.safeBg,
        borderRadius: BorderRadius.circular(AppColors.cardRadius),
        border: Border.all(color: palette.safe.withValues(alpha: 0.25)),
      ),
      child: Row(
        children: [
          Container(
            width: 44,
            height: 44,
            decoration: BoxDecoration(
              color: palette.surface,
              shape: BoxShape.circle,
            ),
            child: Icon(Icons.task_alt_rounded, color: palette.safe, size: 24),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Đã làm xong hết rồi!',
                  style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w800,
                    color: palette.textPrimary,
                  ),
                ),
                const SizedBox(height: 3),
                Text(
                  'Cảm ơn con đã phụ giúp gia đình.',
                  style: TextStyle(
                    fontSize: 13.5,
                    height: 1.35,
                    color: palette.textSecondary,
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

class _ChoreFormSheet extends StatefulWidget {
  const _ChoreFormSheet({
    required this.appState,
    required this.children,
    required this.suggestions,
    required this.maxTitleLength,
    this.existing,
  });

  final AppState appState;
  final List<FamilyMember> children;
  final List<String> suggestions;
  final int maxTitleLength;
  final FamilyTask? existing;

  @override
  State<_ChoreFormSheet> createState() => _ChoreFormSheetState();
}

class _ChoreFormSheetState extends State<_ChoreFormSheet> {
  late final TextEditingController _titleCtrl;
  String? _selectedAssigneeUid;
  bool _submitting = false;
  String? _errorText;

  bool get _isEdit => widget.existing != null;

  @override
  void initState() {
    super.initState();
    _titleCtrl = TextEditingController(text: widget.existing?.title ?? '');
    if (_isEdit) {
      _selectedAssigneeUid = widget.existing!.assigneeUid;
    } else if (widget.children.length == 1) {
      _selectedAssigneeUid = widget.children.first.uid;
    }
  }

  @override
  void dispose() {
    _titleCtrl.dispose();
    super.dispose();
  }

  bool get _canSubmit {
    if (_submitting) return false;
    final trimmed = _titleCtrl.text.trim();
    if (trimmed.isEmpty) return false;
    if (widget.children.isEmpty && !_isEdit) return false;
    return (_selectedAssigneeUid ?? '').isNotEmpty;
  }

  Future<void> _submit() async {
    if (!_canSubmit) return;
    final trimmed = _titleCtrl.text.trim();
    final assigneeUid = _selectedAssigneeUid!;

    setState(() {
      _submitting = true;
      _errorText = null;
    });

    String? error;
    if (_isEdit) {
      final existing = widget.existing!;
      final changedAssignee = assigneeUid != existing.assigneeUid;
      error = await widget.appState.updateFamilyTask(
        existing,
        title: trimmed,
        assigneeUid: changedAssignee ? assigneeUid : null,
      );
    } else {
      error = await widget.appState.createFamilyTask(
        assigneeUid: assigneeUid,
        title: trimmed,
        description: '',
        category: 'chore',
        repeat: 'none',
        remindAt: null,
        dueAt: null,
      );
    }

    if (!mounted) return;
    if (error != null) {
      setState(() {
        _submitting = false;
        _errorText = error;
      });
      return;
    }

    final child = widget.children
        .where((c) => c.uid == assigneeUid)
        .firstOrNull;
    final successMessage = _isEdit
        ? 'Đã cập nhật việc nhà.'
        : 'Đã giao việc cho ${child?.displayName ?? 'con'}.';
    Navigator.of(context).pop(successMessage);
  }

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final bottomInset = MediaQuery.viewInsetsOf(context).bottom;
    final trimmedTitle = _titleCtrl.text.trim();

    return Padding(
      padding: EdgeInsets.only(bottom: bottomInset),
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 10, 20, 20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Center(
              child: Container(
                width: 36,
                height: 4,
                decoration: BoxDecoration(
                  color: palette.border,
                  borderRadius: BorderRadius.circular(999),
                ),
              ),
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: Text(
                    _isEdit ? 'Sửa việc nhà' : 'Giao việc nhà',
                    style: TextStyle(
                      fontSize: 19,
                      fontWeight: FontWeight.w800,
                      color: palette.textPrimary,
                    ),
                  ),
                ),
                IconButton(
                  key: const Key('task_sheet_close_btn'),
                  tooltip: 'Đóng',
                  onPressed: _submitting
                      ? null
                      : () => Navigator.of(context).pop(),
                  icon: Icon(Icons.close_rounded, color: palette.textSecondary),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              'Việc cần làm',
              style: TextStyle(
                fontSize: 13.5,
                fontWeight: FontWeight.w700,
                color: palette.textSecondary,
              ),
            ),
            const SizedBox(height: 8),
            TextField(
              key: const Key('task_title_field'),
              controller: _titleCtrl,
              enabled: !_submitting,
              maxLength: widget.maxTitleLength,
              textCapitalization: TextCapitalization.sentences,
              textInputAction: TextInputAction.done,
              onChanged: (_) => setState(() => _errorText = null),
              style: TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.w600,
                color: palette.textPrimary,
              ),
              decoration: InputDecoration(
                hintText: 'Ví dụ: Phơi quần áo',
                hintStyle: TextStyle(color: palette.iconInactive),
                counterText: '',
                filled: true,
                fillColor: palette.surfaceSubtle,
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 14,
                ),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(14),
                  borderSide: BorderSide(color: palette.border),
                ),
                enabledBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(14),
                  borderSide: BorderSide(color: palette.border),
                ),
                focusedBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(14),
                  borderSide: BorderSide(color: palette.safe, width: 1.6),
                ),
              ),
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final suggestion in widget.suggestions)
                  _suggestionChip(
                    palette: palette,
                    label: suggestion,
                    selected:
                        trimmedTitle.toLowerCase() == suggestion.toLowerCase(),
                  ),
              ],
            ),
            const SizedBox(height: 18),
            Text(
              'Giao cho',
              style: TextStyle(
                fontSize: 13.5,
                fontWeight: FontWeight.w700,
                color: palette.textSecondary,
              ),
            ),
            const SizedBox(height: 8),
            if (widget.children.isEmpty)
              Container(
                key: const Key('no_children_notice'),
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: palette.surfaceSubtle,
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: palette.border),
                ),
                child: Row(
                  children: [
                    Icon(
                      Icons.info_outline_rounded,
                      size: 20,
                      color: palette.textSecondary,
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        'Hãy thêm con vào gia đình để bắt đầu giao việc.',
                        style: TextStyle(
                          fontSize: 13.5,
                          height: 1.4,
                          color: palette.textSecondary,
                        ),
                      ),
                    ),
                  ],
                ),
              )
            else
              Column(
                children: [
                  for (var i = 0; i < widget.children.length; i++) ...[
                    _childOptionTile(
                      palette: palette,
                      child: widget.children[i],
                      selected: _selectedAssigneeUid == widget.children[i].uid,
                    ),
                    if (i < widget.children.length - 1)
                      const SizedBox(height: 8),
                  ],
                ],
              ),
            if (_errorText != null) ...[
              const SizedBox(height: 12),
              Container(
                key: const Key('task_sheet_error'),
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 10,
                ),
                decoration: BoxDecoration(
                  color: palette.dangerBg,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(
                    color: AppColors.danger.withValues(alpha: 0.35),
                  ),
                ),
                child: Row(
                  children: [
                    const Icon(
                      Icons.error_outline_rounded,
                      size: 18,
                      color: AppColors.danger,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        _errorText!,
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                          color: palette.textPrimary,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
            const SizedBox(height: 20),
            SizedBox(
              height: 52,
              child: FilledButton(
                key: const Key('save_task_btn'),
                onPressed: _canSubmit ? _submit : null,
                style: FilledButton.styleFrom(
                  backgroundColor: AppColors.accentBlue,
                  foregroundColor: Colors.white,
                  disabledBackgroundColor: palette.surfaceSubtle,
                  disabledForegroundColor: palette.iconInactive,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(16),
                  ),
                ),
                child: _submitting
                    ? const SizedBox(
                        width: 20,
                        height: 20,
                        child: CircularProgressIndicator(
                          strokeWidth: 2.2,
                          color: Colors.white,
                        ),
                      )
                    : Text(
                        _isEdit ? 'Lưu thay đổi' : 'Giao việc',
                        style: const TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _suggestionChip({
    required AppPalette palette,
    required String label,
    required bool selected,
  }) {
    return Material(
      color: selected ? palette.safeBg : palette.surfaceSubtle,
      borderRadius: BorderRadius.circular(999),
      child: InkWell(
        key: Key('task_suggestion_$label'),
        onTap: _submitting
            ? null
            : () {
                _titleCtrl.value = TextEditingValue(
                  text: label,
                  selection: TextSelection.collapsed(offset: label.length),
                );
                setState(() => _errorText = null);
              },
        borderRadius: BorderRadius.circular(999),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(999),
            border: Border.all(
              color: selected ? palette.safe : palette.border,
              width: selected ? 1.4 : 1,
            ),
          ),
          child: Text(
            label,
            style: TextStyle(
              fontSize: 13,
              fontWeight: selected ? FontWeight.w700 : FontWeight.w600,
              color: selected ? palette.safe : palette.textSecondary,
            ),
          ),
        ),
      ),
    );
  }

  Widget _childOptionTile({
    required AppPalette palette,
    required FamilyMember child,
    required bool selected,
  }) {
    return Material(
      color: selected ? palette.safeBg : palette.surfaceSubtle,
      borderRadius: BorderRadius.circular(14),
      child: InkWell(
        key: Key('task_assignee_${child.uid}'),
        onTap: _submitting
            ? null
            : () => setState(() {
                _selectedAssigneeUid = child.uid;
                _errorText = null;
              }),
        borderRadius: BorderRadius.circular(14),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(14),
            border: Border.all(
              color: selected ? palette.safe : palette.border,
              width: selected ? 1.5 : 1,
            ),
          ),
          child: Row(
            children: [
              FamilyAvatar(
                name: child.displayName,
                photoUrl: child.photoUrl,
                size: 36,
                isChild: true,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  child.displayName,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w700,
                    color: palette.textPrimary,
                  ),
                ),
              ),
              if (selected)
                Icon(Icons.check_circle_rounded, color: palette.safe, size: 22)
              else
                Icon(
                  Icons.radio_button_unchecked_rounded,
                  color: palette.iconInactive,
                  size: 22,
                ),
            ],
          ),
        ),
      ),
    );
  }
}
