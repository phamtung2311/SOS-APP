import 'package:flutter/material.dart';
import 'package:sos_safe_family/core/app_state.dart';
import 'package:sos_safe_family/core/theme/app_colors.dart';
import 'package:sos_safe_family/data/models/family.dart';

/// Lịch sử cảnh báo gia đình: vùng an toàn, tín hiệu, việc nhà, SOS.
///
/// Có lọc theo nhóm thông báo, nút "Đọc tất cả" và phân màu viền/icon
/// theo mức độ (khẩn cấp/quan trọng/cần chú ý/thông tin).
class FamilyAlertsScreen extends StatefulWidget {
  const FamilyAlertsScreen({super.key});

  @override
  State<FamilyAlertsScreen> createState() => _FamilyAlertsScreenState();
}

class _FamilyAlertsScreenState extends State<FamilyAlertsScreen> {
  /// all | unread | safe_zone | signal | task | sos
  String _filter = 'all';
  bool _markingAllRead = false;

  bool _matchesFilter(FamilyAlert alert, String? currentUid) =>
      switch (_filter) {
        'unread' => !alert.isReadBy(currentUid),
        'member' => alert.isMemberEvent,
        'safe_zone' => alert.isSafeZoneExit || alert.isSafeZoneEnter,
        'signal' => alert.isSignalLost || alert.isSignalRecovered,
        'task' =>
          alert.isTaskReminder ||
              alert.isTaskOverdue ||
              alert.isTaskDone ||
              alert.isTaskAssigned ||
              alert.isTaskConfirmed,
        'sos' => alert.isSos || alert.isSosResolved,
        _ => true,
      };

  Future<void> _markAllRead(AppState appState) async {
    final unread = appState.familyAlerts
        .where((alert) => !alert.isReadBy(appState.currentUserUid))
        .toList(growable: false);
    if (unread.isEmpty || _markingAllRead) return;
    setState(() => _markingAllRead = true);
    for (final alert in unread) {
      await appState.markFamilyAlertRead(alert);
    }
    if (!mounted) return;
    setState(() => _markingAllRead = false);
    final remaining = appState.unreadFamilyAlertCount;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          remaining == 0
              ? 'Đã đánh dấu tất cả thông báo là đã đọc'
              : 'Chưa thể đánh dấu đã đọc, hãy kiểm tra kết nối rồi thử lại',
        ),
        backgroundColor: remaining == 0 ? null : AppColors.danger,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final appState = AppScope.of(context);
    return AnimatedBuilder(
      animation: appState,
      builder: (context, _) {
        final alerts = appState.familyAlerts;
        final family = appState.myFamily;
        final unreadCount = appState.unreadFamilyAlertCount;
        final filtered = alerts
            .where((alert) => _matchesFilter(alert, appState.currentUserUid))
            .toList(growable: false);
        return Scaffold(
          backgroundColor: AppColors.backgroundLight,
          appBar: AppBar(
            title: const Text('Cảnh báo gia đình'),
            backgroundColor: AppColors.backgroundLight,
            elevation: 0,
            actions: [
              if (unreadCount > 0)
                TextButton.icon(
                  key: const Key('alerts_mark_all_read_btn'),
                  onPressed: _markingAllRead
                      ? null
                      : () => _markAllRead(appState),
                  icon: _markingAllRead
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.done_all_rounded, size: 19),
                  label: const Text('Đọc tất cả'),
                ),
            ],
          ),
          body: RefreshIndicator(
            onRefresh: appState.refreshFamilyData,
            child: ListView(
              physics: const AlwaysScrollableScrollPhysics(),
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
              children: [
                const Text(
                  'Cảnh báo ra/vào vùng an toàn, mất/khôi phục tín hiệu, nhắc/quá hạn việc nhà và SOS được gửi cho phụ huynh và nhóm gia đình.',
                  style: TextStyle(
                    fontSize: 13,
                    height: 1.4,
                    color: AppColors.textSecondary,
                  ),
                ),
                const SizedBox(height: 14),
                _filterRow(),
                const SizedBox(height: 16),
                if (alerts.isEmpty)
                  const _EmptyAlertsCard(
                    icon: Icons.shield_rounded,
                    title: 'Chưa có cảnh báo nào',
                    body: 'Các con đang trong vùng an toàn và vẫn có tín hiệu định vị.',
                  )
                else if (filtered.isEmpty)
                  _EmptyAlertsCard(
                    icon: Icons.filter_alt_off_rounded,
                    title: 'Không có thông báo nào trong mục này',
                    body: 'Thử chọn bộ lọc khác để xem các thông báo còn lại.',
                    actionLabel: 'Xem tất cả',
                    onAction: () => setState(() => _filter = 'all'),
                  )
                else
                  for (final alert in filtered) ...[
                    _AlertCard(
                      key: Key('family_alert_${alert.id}'),
                      alert: alert,
                      childName: family
                          ?.memberByUid(alert.childUid)
                          ?.displayName,
                      unread: !alert.isReadBy(appState.currentUserUid),
                      onTap: () => appState.markFamilyAlertRead(alert),
                    ),
                    const SizedBox(height: 10),
                  ],
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _filterRow() {
    const filters = <(String, String)>[
      ('all', 'Tất cả'),
      ('unread', 'Chưa đọc'),
      ('member', 'Thành viên'),
      ('safe_zone', 'Vùng an toàn'),
      ('signal', 'Tín hiệu'),
      ('task', 'Việc nhà'),
      ('sos', 'SOS'),
    ];
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Row(
        children: [
          for (final (value, label) in filters) ...[
            FilterChip(
              key: Key('alert_filter_$value'),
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
}

/// Màu/icon/nhãn mức độ theo loại thông báo.
(Color, IconData, String) _alertSeverity(
  FamilyAlert alert,
) => switch (alert.type) {
  'sos_emergency' ||
  'dead_man_triggered' => (AppColors.danger, Icons.sos_rounded, 'Khẩn cấp'),
  'safe_zone_exit' => (
    AppColors.danger,
    Icons.warning_amber_rounded,
    'Quan trọng',
  ),
  'signal_lost' => (
    const Color(0xFFD97706),
    Icons.signal_cellular_off_rounded,
    'Quan trọng',
  ),
  'task_overdue' => (
    const Color(0xFFEA580C),
    Icons.schedule_rounded,
    'Cần chú ý',
  ),
  'task_reminder' => (AppColors.accentBlue, Icons.alarm_rounded, 'Nhắc việc'),
  'safe_zone_enter' => (
    const Color(0xFF059669),
    Icons.home_rounded,
    'Thông tin',
  ),
  'signal_recovered' => (
    const Color(0xFF059669),
    Icons.signal_cellular_alt_rounded,
    'Thông tin',
  ),
  'task_done' => (const Color(0xFF059669), Icons.task_alt_rounded, 'Thông tin'),
  'task_assigned' => (
    AppColors.accentBlue,
    Icons.assignment_ind_rounded,
    'Việc nhà',
  ),
  'task_confirmed' => (
    const Color(0xFF059669),
    Icons.verified_rounded,
    'Thông tin',
  ),
  'sos_resolved' => (
    const Color(0xFF059669),
    Icons.verified_user_rounded,
    'An toàn',
  ),
  'member_joined' => (
    const Color(0xFF059669),
    Icons.person_add_alt_1_rounded,
    'Thành viên',
  ),
  'member_removed' => (
    const Color(0xFFD97706),
    Icons.person_remove_rounded,
    'Thành viên',
  ),
  'member_role_changed' => (
    AppColors.accentBlue,
    Icons.manage_accounts_rounded,
    'Thành viên',
  ),
  _ => (AppColors.textSecondary, Icons.notifications_rounded, 'Thông tin'),
};

class _AlertCard extends StatelessWidget {
  const _AlertCard({
    super.key,
    required this.alert,
    this.childName,
    this.unread = false,
    this.onTap,
  });

  final FamilyAlert alert;
  final String? childName;
  final bool unread;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final (color, icon, severityLabel) = _alertSeverity(alert);
    return Material(
      color: unread ? color.withValues(alpha: 0.07) : AppColors.surface,
      borderRadius: BorderRadius.circular(18),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(18),
        child: Container(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(18),
            border: Border.all(
              color: unread
                  ? color.withValues(alpha: 0.55)
                  : color.withValues(alpha: 0.28),
              width: unread ? 1.4 : 1,
            ),
          ),
          child: IntrinsicHeight(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Container(
                  width: 5,
                  decoration: BoxDecoration(
                    color: color,
                    borderRadius: const BorderRadius.horizontal(
                      left: Radius.circular(18),
                    ),
                  ),
                ),
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.all(14),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Container(
                          width: 42,
                          height: 42,
                          decoration: BoxDecoration(
                            color: color.withValues(alpha: 0.14),
                            borderRadius: BorderRadius.circular(14),
                          ),
                          child: Icon(icon, color: color, size: 21),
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
                                      alert.title,
                                      maxLines: 2,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        fontSize: 14.5,
                                        fontWeight: unread
                                            ? FontWeight.w900
                                            : FontWeight.w800,
                                        color: AppColors.textPrimary,
                                      ),
                                    ),
                                  ),
                                  if (unread)
                                    Container(
                                      width: 9,
                                      height: 9,
                                      decoration: BoxDecoration(
                                        color: color,
                                        shape: BoxShape.circle,
                                      ),
                                    ),
                                ],
                              ),
                              if (alert.body.isNotEmpty) ...[
                                const SizedBox(height: 3),
                                Text(
                                  alert.body,
                                  maxLines: 3,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    fontSize: 13,
                                    height: 1.35,
                                    color: AppColors.textSecondary,
                                  ),
                                ),
                              ],
                              const SizedBox(height: 8),
                              Wrap(
                                spacing: 6,
                                runSpacing: 6,
                                crossAxisAlignment: WrapCrossAlignment.center,
                                children: [
                                  Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 8,
                                      vertical: 3,
                                    ),
                                    decoration: BoxDecoration(
                                      color: color.withValues(alpha: 0.13),
                                      borderRadius: BorderRadius.circular(999),
                                    ),
                                    child: Text(
                                      severityLabel,
                                      style: TextStyle(
                                        fontSize: 11,
                                        fontWeight: FontWeight.w900,
                                        color: color,
                                      ),
                                    ),
                                  ),
                                  Text(
                                    [
                                      alert.typeLabel,
                                      if (childName != null &&
                                          childName!.isNotEmpty)
                                        childName!,
                                      familyDateTimeLabel(alert.createdAt),
                                    ].where((e) => e.isNotEmpty).join(' · '),
                                    style: TextStyle(
                                      fontSize: 11.5,
                                      fontWeight: FontWeight.w700,
                                      color: color,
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
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _EmptyAlertsCard extends StatelessWidget {
  const _EmptyAlertsCard({
    required this.icon,
    required this.title,
    required this.body,
    this.actionLabel,
    this.onAction,
  });

  final IconData icon;
  final String title;
  final String body;
  final String? actionLabel;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.all(28),
    decoration: BoxDecoration(
      color: AppColors.surface,
      borderRadius: BorderRadius.circular(22),
      border: Border.all(color: AppColors.borderLight),
    ),
    child: Column(
      children: [
        Icon(icon, size: 44, color: const Color(0xFF059669)),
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
          style: const TextStyle(color: AppColors.textSecondary),
        ),
        if (actionLabel != null && onAction != null) ...[
          const SizedBox(height: 14),
          OutlinedButton(onPressed: onAction, child: Text(actionLabel!)),
        ],
      ],
    ),
  );
}
