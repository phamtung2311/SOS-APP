import 'package:flutter/material.dart';
import 'package:sos_safe_family/core/app_state.dart';
import 'package:sos_safe_family/core/theme/app_colors.dart';
import 'package:sos_safe_family/presentation/screens/family_chat_screen.dart';
import 'package:sos_safe_family/presentation/screens/family_alerts_screen.dart';
import 'package:sos_safe_family/presentation/screens/family_management_screen.dart';
import 'package:sos_safe_family/presentation/screens/family_tasks_screen.dart';
import 'package:sos_safe_family/presentation/widgets/family_widgets.dart';

/// Nhóm gia đình: một phòng chat chung cho cả nhà (E2EE theo từng tin,
/// khóa bọc riêng cho từng thành viên), thành viên và cảnh báo hệ thống.
class FamilyGroupScreen extends StatelessWidget {
  const FamilyGroupScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final appState = AppScope.of(context);
    return Scaffold(
      backgroundColor: AppColors.backgroundLight,
      appBar: AppBar(
        title: const Text('Nhóm gia đình'),
        backgroundColor: AppColors.backgroundLight,
        elevation: 0,
      ),
      body: AnimatedBuilder(
        animation: appState,
        builder: (context, _) {
          final family = appState.myFamily;
          return RefreshIndicator(
            onRefresh: appState.refreshFamilyData,
            child: ListView(
              physics: const AlwaysScrollableScrollPhysics(),
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 40),
              children: [
                if (family == null) ...[
                  Container(
                    padding: const EdgeInsets.all(24),
                    decoration: BoxDecoration(
                      color: AppColors.surface,
                      borderRadius: BorderRadius.circular(22),
                      border: Border.all(color: AppColors.borderLight),
                    ),
                    child: const Column(
                      children: [
                        Icon(
                          Icons.groups_rounded,
                          size: 44,
                          color: AppColors.accentBlue,
                        ),
                        SizedBox(height: 12),
                        Text(
                          'Chưa có gia đình',
                          style: TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                        SizedBox(height: 6),
                        Text(
                          'Tạo gia đình hoặc nhập mã mời ở tab Gia đình để thấy nhóm gia đình tại đây.',
                          textAlign: TextAlign.center,
                          style: TextStyle(color: AppColors.textSecondary),
                        ),
                      ],
                    ),
                  ),
                ] else ...[
                  Container(
                    padding: const EdgeInsets.all(18),
                    decoration: BoxDecoration(
                      gradient: AppColors.heroGradient,
                      borderRadius: BorderRadius.circular(24),
                    ),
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
                        const SizedBox(height: 6),
                        Text(
                          '${family.members.length} thành viên · Nhóm chat và cảnh báo của cả nhà',
                          style: const TextStyle(color: Colors.white70),
                        ),
                        const SizedBox(height: 14),
                        Wrap(
                          spacing: 8,
                          children: [
                            for (final member in family.members)
                              Tooltip(
                                message:
                                    '${member.displayName} · ${member.roleLabel}',
                                child: FamilyAvatar(
                                  name: member.displayName,
                                  photoUrl: member.photoUrl,
                                  size: 42,
                                  isChild: member.isChild,
                                ),
                              ),
                          ],
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 14),
                  FilledButton.icon(
                    key: const Key('family_group_chat_btn'),
                    onPressed: () => Navigator.of(context).push(
                      MaterialPageRoute(
                        builder: (_) => FamilyChatScreen.familyGroup(
                          familyId: family.id,
                          familyName: family.name,
                        ),
                      ),
                    ),
                    icon: const Icon(Icons.forum_rounded),
                    label: const Text('Nhắn tin nhóm gia đình'),
                    style: FilledButton.styleFrom(
                      padding: const EdgeInsets.symmetric(vertical: 14),
                    ),
                  ),
                  const FamilySectionTitle('THÀNH VIÊN'),
                  for (final member in family.members) ...[
                    Container(
                      padding: const EdgeInsets.all(14),
                      decoration: BoxDecoration(
                        color: AppColors.surface,
                        borderRadius: BorderRadius.circular(18),
                        border: Border.all(color: AppColors.borderLight),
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
                                  member.uid == appState.currentUserUid
                                      ? '${member.displayName} (Bạn)'
                                      : member.displayName,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    fontSize: 15,
                                    fontWeight: FontWeight.w800,
                                  ),
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  member.subtitle,
                                  maxLines: 1,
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
                    ),
                    const SizedBox(height: 10),
                  ],
                  const FamilySectionTitle('CẢNH BÁO HỆ THỐNG'),
                  if (appState.familyAlerts.isEmpty)
                    Container(
                      padding: const EdgeInsets.all(18),
                      decoration: BoxDecoration(
                        color: AppColors.surface,
                        borderRadius: BorderRadius.circular(18),
                        border: Border.all(color: AppColors.borderLight),
                      ),
                      child: const Row(
                        children: [
                          Icon(Icons.shield_rounded, color: Color(0xFF059669)),
                          SizedBox(width: 12),
                          Expanded(
                            child: Text(
                              'Chưa có cảnh báo hệ thống. Khi con ra khỏi vùng an toàn hoặc mất tín hiệu, cảnh báo sẽ hiện tại đây cho cả nhóm.',
                              style: TextStyle(
                                fontSize: 13,
                                height: 1.4,
                                color: AppColors.textSecondary,
                              ),
                            ),
                          ),
                        ],
                      ),
                    )
                  else
                    for (final alert in appState.familyAlerts.take(10)) ...[
                      FamilyAlertTile(
                        alert: alert,
                        childName: family
                            .memberByUid(alert.childUid)
                            ?.displayName,
                        unread: !alert.isReadBy(appState.currentUserUid),
                        onTap: () => Navigator.of(context).push(
                          MaterialPageRoute(
                            builder: (_) => const FamilyAlertsScreen(),
                          ),
                        ),
                      ),
                      const SizedBox(height: 10),
                    ],
                  const SizedBox(height: 6),
                  OutlinedButton.icon(
                    onPressed: () => Navigator.of(context).push(
                      MaterialPageRoute(
                        builder: (_) => const FamilyTasksScreen(),
                      ),
                    ),
                    icon: const Icon(Icons.checklist_rounded),
                    label: const Text('Xem việc nhà của gia đình'),
                    style: OutlinedButton.styleFrom(
                      padding: const EdgeInsets.symmetric(vertical: 14),
                    ),
                  ),
                  const SizedBox(height: 14),
                  const Text(
                    'Cả gia đình dùng chung một nhóm chat mã hóa đầu cuối: máy chủ chỉ thấy bản mã, khóa từng tin được bọc riêng cho mỗi thành viên.',
                    style: TextStyle(
                      fontSize: 12.5,
                      height: 1.45,
                      color: AppColors.textSecondary,
                    ),
                  ),
                ],
              ],
            ),
          );
        },
      ),
    );
  }
}
