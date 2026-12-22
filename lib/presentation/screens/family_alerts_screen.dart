import 'package:flutter/material.dart';
import 'package:sos_safe_family/core/app_state.dart';
import 'package:sos_safe_family/core/theme/app_colors.dart';
import 'package:sos_safe_family/presentation/widgets/family_widgets.dart';

/// Lịch sử cảnh báo gia đình: vùng an toàn, tín hiệu, việc nhà, SOS.
class FamilyAlertsScreen extends StatelessWidget {
  const FamilyAlertsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final appState = AppScope.of(context);
    return Scaffold(
      backgroundColor: AppColors.backgroundLight,
      appBar: AppBar(
        title: const Text('Cảnh báo gia đình'),
        backgroundColor: AppColors.backgroundLight,
        elevation: 0,
      ),
      body: AnimatedBuilder(
        animation: appState,
        builder: (context, _) {
          final alerts = appState.familyAlerts;
          final family = appState.myFamily;
          return RefreshIndicator(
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
                const SizedBox(height: 16),
                if (alerts.isEmpty)
                  Container(
                    padding: const EdgeInsets.all(28),
                    decoration: BoxDecoration(
                      color: AppColors.surface,
                      borderRadius: BorderRadius.circular(22),
                      border: Border.all(color: AppColors.borderLight),
                    ),
                    child: const Column(
                      children: [
                        Icon(
                          Icons.shield_rounded,
                          size: 44,
                          color: Color(0xFF059669),
                        ),
                        SizedBox(height: 12),
                        Text(
                          'Chưa có cảnh báo nào',
                          style: TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                        SizedBox(height: 6),
                        Text(
                          'Các con đang trong vùng an toàn và vẫn có tín hiệu định vị.',
                          textAlign: TextAlign.center,
                          style: TextStyle(color: AppColors.textSecondary),
                        ),
                      ],
                    ),
                  )
                else
                  for (final alert in alerts) ...[
                    FamilyAlertTile(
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
          );
        },
      ),
    );
  }
}
