import 'package:flutter/material.dart';
import 'package:sos_safe_family/data/models/journey_session.dart';
import 'package:sos_safe_family/data/services/geofence_service.dart';

const Key journeyTrackerSheetKey = Key('journey_tracker_sheet');
const Key journeyCompleteButtonKey = Key('journey_complete_button');
const Key journeyCancelButtonKey = Key('journey_cancel_button');
const Key journeyEtaTextKey = Key('journey_eta_text');
const Key journeyDistanceTextKey = Key('journey_distance_text');
const Key journeySamplingIntervalKey = Key('journey_sampling_interval');
const Key journeyDeviationWarningKey = Key('journey_deviation_warning');

/// Widget thẻ theo dõi hành trình thời gian thực (Apple Find My & Grab style).
/// Hiển thị điểm đến, thời gian dự kiến đến (ETA), khoảng cách còn lại,
/// tần suất lấy mẫu thích ứng tối ưu pin và cảnh báo lệch lộ trình nếu có.
class JourneyTrackerSheet extends StatelessWidget {
  const JourneyTrackerSheet({
    super.key,
    required this.journey,
    this.onComplete,
    this.onCancel,
    this.currentBatteryLevel,
    this.isModal = false,
  });

  final JourneySession journey;
  final VoidCallback? onComplete;
  final VoidCallback? onCancel;
  final double? currentBatteryLevel;
  final bool isModal;

  String _formatEta() {
    if (journey.estimatedArrival == null) return '--:--';
    final eta = journey.estimatedArrival!;
    final hh = eta.hour.toString().padLeft(2, '0');
    final mm = eta.minute.toString().padLeft(2, '0');
    final now = DateTime.now();
    final remainingMinutes = eta.difference(now).inMinutes;
    if (remainingMinutes > 0) {
      return '$hh:$mm ($remainingMinutes phút)';
    } else if (remainingMinutes <= 0 && remainingMinutes > -5) {
      return '$hh:$mm (sắp đến nơi)';
    }
    return '$hh:$mm';
  }

  String _formatDistance() {
    final current = journey.currentLatLng;
    if (current == null) return '-- km';
    final dest = journey.destinationLatLng;
    final distMeters = GeofenceService.distanceBetween(current, dest);
    if (distMeters >= 1000) {
      final km = (distMeters / 1000.0).toStringAsFixed(1);
      return '$km km';
    }
    return '${distMeters.round()} m';
  }

  Color _getStatusColor() {
    return switch (journey.status) {
      JourneyStatus.preparing => Colors.blueGrey,
      JourneyStatus.active => const Color(0xFF007AFF),
      JourneyStatus.paused => Colors.amber.shade800,
      JourneyStatus.completed => const Color(0xFF34C759),
      JourneyStatus.cancelled => Colors.grey,
      JourneyStatus.deviated => const Color(0xFFEF4444),
    };
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final statusColor = _getStatusColor();
    final isDeviated = journey.status == JourneyStatus.deviated;

    return Container(
      key: journeyTrackerSheetKey,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      decoration: BoxDecoration(
        color: theme.colorScheme.surface,
        borderRadius: BorderRadius.circular(20),
        boxShadow: [
          const BoxShadow(
            color: Color(0x14000000),
            blurRadius: 18,
            offset: Offset(0, 4),
          ),
          if (isDeviated)
            const BoxShadow(
              color: Color(0x40EF4444),
              blurRadius: 16,
              spreadRadius: 2,
            ),
        ],
        border: Border.all(
          color: isDeviated
              ? const Color(0x99EF4444)
              : const Color(0x1F000000),
          width: isDeviated ? 1.5 : 1.0,
        ),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Header: Drag handle if modal
          if (isModal)
            Center(
              child: Container(
                width: 36,
                height: 4,
                margin: const EdgeInsets.only(bottom: 12),
                decoration: BoxDecoration(
                  color: Colors.grey.shade400,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),

          // Title & Status Chip
          Row(
            children: [
              Container(
                padding: const EdgeInsets.all(7),
                decoration: BoxDecoration(
                  color: statusColor.withValues(alpha: 0.12),
                  shape: BoxShape.circle,
                ),
                child: Icon(
                  Icons.alt_route_rounded,
                  color: statusColor,
                  size: 20,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        const Text(
                          'Hành trình an toàn',
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            letterSpacing: 0.2,
                            color: Colors.grey,
                          ),
                        ),
                        const SizedBox(width: 6),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 6,
                            vertical: 2,
                          ),
                          decoration: BoxDecoration(
                            color: statusColor.withValues(alpha: 0.12),
                            borderRadius: BorderRadius.circular(6),
                          ),
                          child: Text(
                            journey.status.label,
                            style: TextStyle(
                              fontSize: 10,
                              fontWeight: FontWeight.bold,
                              color: statusColor,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 2),
                    Text(
                      journey.destinationName,
                      style: const TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.bold,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                ),
              ),
              // E2EE Badge
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                decoration: BoxDecoration(
                  color: Colors.green.shade50,
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: Colors.green.shade200),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.lock_rounded, size: 12, color: Colors.green.shade700),
                    const SizedBox(width: 4),
                    Text(
                      'E2EE GCM',
                      style: TextStyle(
                        fontSize: 10,
                        fontWeight: FontWeight.bold,
                        color: Colors.green.shade800,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),

          // Deviation Warning Banner (if deviated)
          if (isDeviated) ...[
            const SizedBox(height: 10),
            Container(
              key: journeyDeviationWarningKey,
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
              decoration: BoxDecoration(
                color: const Color(0xFFFEF2F2),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: const Color(0xFFFCA5A5)),
              ),
              child: const Row(
                children: [
                  Icon(
                    Icons.warning_amber_rounded,
                    color: Color(0xFFDC2626),
                    size: 18,
                  ),
                  SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'Cảnh báo: Bạn đang di chuyển chệch khỏi tuyến đường dự kiến!',
                      style: TextStyle(
                        color: Color(0xFFB91C1C),
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],

          const SizedBox(height: 12),

          // Metrics: ETA, Distance, Sampling Interval
          Row(
            children: [
              // ETA Card
              Expanded(
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                  decoration: BoxDecoration(
                    color: const Color(0x12000000),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Icon(Icons.schedule_rounded, size: 14, color: Colors.grey.shade600),
                          const SizedBox(width: 4),
                          Text(
                            'Dự kiến đến',
                            style: TextStyle(fontSize: 11, color: Colors.grey.shade600),
                          ),
                        ],
                      ),
                      const SizedBox(height: 4),
                      Text(
                        _formatEta(),
                        key: journeyEtaTextKey,
                        style: const TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.bold,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(width: 8),

              // Distance Card
              Expanded(
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                  decoration: BoxDecoration(
                    color: const Color(0x12000000),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Icon(Icons.navigation_rounded, size: 14, color: Colors.grey.shade600),
                          const SizedBox(width: 4),
                          Text(
                            'Khoảng cách',
                            style: TextStyle(fontSize: 11, color: Colors.grey.shade600),
                          ),
                        ],
                      ),
                      const SizedBox(height: 4),
                      Text(
                        _formatDistance(),
                        key: journeyDistanceTextKey,
                        style: const TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.bold,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(width: 8),

              // Adaptive Interval Card
              Expanded(
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                  decoration: BoxDecoration(
                    color: const Color(0x12000000),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Icon(Icons.battery_charging_full_rounded,
                              size: 14, color: Colors.grey.shade600),
                          const SizedBox(width: 4),
                          Text(
                            'Nhịp gửi',
                            style: TextStyle(fontSize: 11, color: Colors.grey.shade600),
                          ),
                        ],
                      ),
                      const SizedBox(height: 4),
                      Text(
                        'Tần suất: ${journey.adaptiveIntervalSeconds}s',
                        key: journeySamplingIntervalKey,
                        style: const TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.bold,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),

          const SizedBox(height: 12),

          // Action Buttons: Complete & Cancel
          Row(
            children: [
              Expanded(
                flex: 3,
                child: ElevatedButton.icon(
                  key: journeyCompleteButtonKey,
                  onPressed: onComplete,
                  style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFF34C759),
                    foregroundColor: Colors.white,
                    elevation: 0,
                    padding: const EdgeInsets.symmetric(vertical: 10),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                  ),
                  icon: const Icon(Icons.check_circle_rounded, size: 18),
                  label: const Text(
                    'Đã đến nơi',
                    style: TextStyle(fontSize: 13, fontWeight: FontWeight.bold),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                flex: 2,
                child: OutlinedButton.icon(
                  key: journeyCancelButtonKey,
                  onPressed: onCancel,
                  style: OutlinedButton.styleFrom(
                    foregroundColor: Colors.red.shade700,
                    side: BorderSide(color: Colors.red.shade200),
                    padding: const EdgeInsets.symmetric(vertical: 10),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                  ),
                  icon: const Icon(Icons.cancel_outlined, size: 16),
                  label: const Text(
                    'Hủy',
                    style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
