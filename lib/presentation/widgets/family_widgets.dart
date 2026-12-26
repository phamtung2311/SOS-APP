import 'package:flutter/material.dart';
import 'package:sos_safe_family/core/backend_config.dart';
import 'package:sos_safe_family/core/theme/app_colors.dart';
import 'package:sos_safe_family/data/models/family.dart';

/// Avatar thành viên gia đình: ảnh thật (photoUrl) nếu có, không thì chữ cái.
class FamilyAvatar extends StatelessWidget {
  const FamilyAvatar({
    super.key,
    required this.name,
    this.photoUrl,
    this.size = 48,
    this.isChild = false,
  });

  final String name;
  final String? photoUrl;
  final double size;
  final bool isChild;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final hasPhoto = photoUrl != null && photoUrl!.trim().isNotEmpty;
    final color = isChild
        ? palette.safe
        : (palette.isDark ? AppColors.lanternGold : AppColors.nightBlue);
    return CircleAvatar(
      radius: size / 2,
      backgroundColor: color.withValues(alpha: palette.isDark ? 0.22 : 0.14),
      foregroundColor: color,
      backgroundImage: hasPhoto
          ? NetworkImage(BackendConfig.resolvePhotoUrl(photoUrl!.trim()))
          : null,
      onBackgroundImageError: hasPhoto ? (_, _) {} : null,
      child: hasPhoto
          ? null
          : Text(
              name.trim().isNotEmpty
                  ? name.trim().substring(0, 1).toUpperCase()
                  : '?',
              style: TextStyle(
                fontSize: size * 0.4,
                fontWeight: FontWeight.w800,
              ),
            ),
    );
  }
}

/// Huy hiệu vai trò Phụ huynh / Con (có cả icon & chữ).
class FamilyRoleChip extends StatelessWidget {
  const FamilyRoleChip({super.key, required this.role});

  final String? role;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final isChild = FamilyRole.normalize(role) == FamilyRole.child;
    final color = isChild
        ? palette.safe
        : (palette.isDark ? AppColors.lanternGold : AppColors.nightBlue);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
      decoration: BoxDecoration(
        color: color.withValues(alpha: palette.isDark ? 0.20 : 0.12),
        borderRadius: BorderRadius.circular(999),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            isChild ? Icons.child_care_rounded : Icons.family_restroom_rounded,
            size: 14,
            color: color,
          ),
          const SizedBox(width: 4),
          Text(
            FamilyRole.label(role),
            style: TextStyle(
              fontSize: 13.5,
              fontWeight: FontWeight.w700,
              color: color,
            ),
          ),
        ],
      ),
    );
  }
}

/// Một dòng cảnh báo gia đình (con ra khỏi vùng / mất tín hiệu).
class FamilyAlertTile extends StatelessWidget {
  const FamilyAlertTile({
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
    final palette = AppPalette.of(context);
    final (color, icon) = switch (alert.type) {
      'safe_zone_exit' => (AppColors.danger, Icons.warning_amber_rounded),
      'safe_zone_enter' => (palette.safe, Icons.home_rounded),
      'signal_lost' => (
        palette.goldText,
        Icons.signal_cellular_off_rounded,
      ),
      'signal_recovered' => (
        palette.safe,
        Icons.signal_cellular_alt_rounded,
      ),
      'task_reminder' => (
        palette.isDark ? AppColors.lanternGold : AppColors.nightBlue,
        Icons.alarm_rounded,
      ),
      'task_overdue' => (AppColors.danger, Icons.schedule_rounded),
      'task_done' => (palette.safe, Icons.task_alt_rounded),
      'sos_emergency' ||
      'dead_man_triggered' => (AppColors.danger, Icons.sos_rounded),
      _ => (AppColors.danger, Icons.warning_amber_rounded),
    };
    return Material(
      color: unread
          ? color.withValues(alpha: palette.isDark ? 0.16 : 0.08)
          : palette.surface,
      borderRadius: BorderRadius.circular(18),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(18),
        child: Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(18),
            border: Border.all(
              color: unread ? color.withValues(alpha: 0.40) : palette.border,
            ),
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                width: 42,
                height: 42,
                decoration: BoxDecoration(
                  color: color.withValues(alpha: 0.16),
                  shape: BoxShape.circle,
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
                              fontSize: 15,
                              fontWeight: FontWeight.w800,
                              color: palette.textPrimary,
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
                      const SizedBox(height: 4),
                      Text(
                        alert.body,
                        maxLines: 3,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 14,
                          height: 1.4,
                          color: palette.textSecondary,
                        ),
                      ),
                    ],
                    const SizedBox(height: 6),
                    Text(
                      [
                        alert.typeLabel,
                        if (childName != null && childName!.isNotEmpty)
                          childName!,
                        familyDateTimeLabel(alert.createdAt),
                      ].where((e) => e.isNotEmpty).join(' · '),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w700,
                        color: color,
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
}

/// Thẻ việc nhà dùng chung (màn Việc nhà + tóm tắt).
class FamilyTaskTile extends StatelessWidget {
  const FamilyTaskTile({
    super.key,
    required this.task,
    this.assigneeName,
    this.trailing,
  });

  final FamilyTask task;
  final String? assigneeName;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final (statusColor, statusIcon) = switch (task.status) {
      'confirmed' => (palette.safe, Icons.verified_rounded),
      'done' => (
        palette.isDark ? AppColors.lanternGold : AppColors.nightBlue,
        Icons.check_circle_rounded,
      ),
      'overdue' => (AppColors.danger, Icons.schedule_rounded),
      _ =>
        task.isOverdue
            ? (AppColors.danger, Icons.schedule_rounded)
            : (palette.goldText, Icons.pending_actions_rounded),
    };
    final remind = task.remindAt;
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: palette.surface,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: palette.border),
        boxShadow: AppColors.softShadow,
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 44,
            height: 44,
            decoration: BoxDecoration(
              color: statusColor.withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(14),
            ),
            child: Icon(statusIcon, color: statusColor, size: 22),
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
                  style: const TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w800,
                    color: AppColors.textPrimary,
                  ),
                ),
                const SizedBox(height: 3),
                Text(
                  [
                    if (assigneeName != null && assigneeName!.isNotEmpty)
                      assigneeName!,
                    if (remind != null) 'Nhắc ${familyTimeLabel(remind)}',
                    if (task.dueAt != null)
                      'Hạn ${familyTimeLabel(task.dueAt)}',
                    task.categoryLabel,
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
                const SizedBox(height: 7),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 3,
                  ),
                  decoration: BoxDecoration(
                    color: statusColor.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: Text(
                    task.statusLabel,
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w800,
                      color: statusColor,
                    ),
                  ),
                ),
              ],
            ),
          ),
          if (trailing != null) ...[const SizedBox(width: 8), trailing!],
        ],
      ),
    );
  }
}

/// Tiêu đề mục nhỏ dùng trong các màn gia đình.
class FamilySectionTitle extends StatelessWidget {
  const FamilySectionTitle(this.title, {super.key, this.trailing});

  final String title;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(2, 18, 2, 10),
    child: Row(
      children: [
        Expanded(
          child: Text(
            title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w800,
              letterSpacing: 0.4,
              color: AppColors.textSecondary,
            ),
          ),
        ),
        ?trailing,
      ],
    ),
  );
}
