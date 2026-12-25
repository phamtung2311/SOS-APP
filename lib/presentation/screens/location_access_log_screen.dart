import 'package:flutter/material.dart';
import 'package:sos_safe_family/core/app_state.dart';
import 'package:sos_safe_family/core/theme/app_colors.dart';
import 'package:sos_safe_family/data/models/family.dart';
import 'package:sos_safe_family/data/models/location_access_log.dart';

/// Màn hình minh bạch "Ai đã xem vị trí của tôi" (R4.7).
class LocationAccessLogScreen extends StatefulWidget {
  const LocationAccessLogScreen({super.key});

  @override
  State<LocationAccessLogScreen> createState() =>
      _LocationAccessLogScreenState();
}

class _LocationAccessLogScreenState extends State<LocationAccessLogScreen> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) AppScope.read(context).fetchLocationAccessLogs();
    });
  }

  Color _chipColor(String accessType) => switch (accessType) {
    'sos_view' => AppColors.danger,
    'journey_view' => const Color(0xFF7C3AED),
    'safe_zone_check' => const Color(0xFF059669),
    _ => AppColors.accentBlue,
  };

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final logs = state.locationAccessLogs;

    return Scaffold(
      backgroundColor: AppColors.backgroundLight,
      appBar: AppBar(
        title: const Text('Ai đã xem vị trí của tôi'),
        backgroundColor: Colors.white,
        foregroundColor: AppColors.textPrimary,
        elevation: 0,
        actions: [
          IconButton(
            tooltip: 'Làm mới',
            onPressed: state.isLoadingLocationAccessLogs
                ? null
                : () => state.fetchLocationAccessLogs(),
            icon: const Icon(Icons.refresh_rounded),
          ),
        ],
      ),
      body: RefreshIndicator(
        onRefresh: () => state.fetchLocationAccessLogs(),
        child: SingleChildScrollView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 40),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Header minh bạch
              Container(
                key: const Key('location_access_log_header'),
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: const Color(0xFFEFF6FF),
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(color: const Color(0xFFBFDBFE)),
                ),
                child: const Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(
                      Icons.visibility_rounded,
                      color: AppColors.accentBlue,
                      size: 22,
                    ),
                    SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Bạn luôn biết ai đã xem vị trí của mình',
                            style: TextStyle(
                              fontSize: 14,
                              fontWeight: FontWeight.w800,
                              color: AppColors.textPrimary,
                            ),
                          ),
                          SizedBox(height: 4),
                          Text(
                            'Mọi lần thành viên mở vị trí trên bản đồ, kiểm tra hành trình hoặc xem SOS đều được ghi nhật ký chống lạm dụng theo dõi ngầm.',
                            style: TextStyle(
                              fontSize: 12.5,
                              height: 1.35,
                              color: AppColors.textSecondary,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 14),

              if (state.isLoadingLocationAccessLogs && logs.isEmpty)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 40),
                  child: Center(child: CircularProgressIndicator()),
                )
              else if (logs.isEmpty)
                Container(
                  key: const Key('location_access_log_empty'),
                  padding: const EdgeInsets.all(20),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(color: AppColors.borderLight),
                  ),
                  child: const Column(
                    children: [
                      Icon(
                        Icons.verified_user_outlined,
                        size: 36,
                        color: AppColors.safeGreen,
                      ),
                      SizedBox(height: 8),
                      Text(
                        'Chưa có lượt xem vị trí nào được ghi nhận gần đây.',
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          fontSize: 13.5,
                          fontWeight: FontWeight.w600,
                          color: AppColors.textSecondary,
                        ),
                      ),
                    ],
                  ),
                )
              else
                for (final log in logs) ...[
                  _AccessLogTile(
                    log: log,
                    chipColor: _chipColor(log.accessType),
                  ),
                  const SizedBox(height: 8),
                ],
            ],
          ),
        ),
      ),
    );
  }
}

class _AccessLogTile extends StatelessWidget {
  const _AccessLogTile({required this.log, required this.chipColor});

  final LocationAccessLog log;
  final Color chipColor;

  @override
  Widget build(BuildContext context) {
    final initial = log.viewerName.isNotEmpty
        ? log.viewerName.substring(0, 1).toUpperCase()
        : '?';
    final subParts = <String>[
      if (log.viewerRelation != null && log.viewerRelation!.isNotEmpty)
        log.viewerRelation!
      else if (log.viewerRole != null && log.viewerRole!.isNotEmpty)
        FamilyRole.label(log.viewerRole),
      if (log.createdAt != null) familyDateTimeLabel(log.createdAt),
    ];

    return Card(
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: const BorderSide(color: AppColors.borderLight),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        child: Row(
          children: [
            CircleAvatar(
              radius: 20,
              backgroundColor: chipColor.withValues(alpha: 0.14),
              child: Text(
                initial,
                style: TextStyle(
                  fontWeight: FontWeight.w800,
                  color: chipColor,
                ),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    log.viewerName,
                    style: const TextStyle(
                      fontSize: 14.5,
                      fontWeight: FontWeight.w700,
                      color: AppColors.textPrimary,
                    ),
                  ),
                  if (subParts.isNotEmpty) ...[
                    const SizedBox(height: 2),
                    Text(
                      subParts.join(' • '),
                      style: const TextStyle(
                        fontSize: 12,
                        color: AppColors.textSecondary,
                      ),
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(width: 8),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
              decoration: BoxDecoration(
                color: chipColor.withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(999),
              ),
              child: Text(
                log.accessTypeLabel,
                style: TextStyle(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w700,
                  color: chipColor,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
