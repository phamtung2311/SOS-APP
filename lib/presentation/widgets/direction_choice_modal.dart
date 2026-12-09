import 'dart:ui';
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:latlong2/latlong.dart';
import 'package:sos_safe_family/core/app_state.dart';
import 'package:sos_safe_family/data/services/geofence_service.dart';

const Key directionModalKey = Key('direction_choice_modal');
const Key directionInAppOptionKey = Key('direction_in_app_option');
const Key directionGoogleMapsOptionKey = Key('direction_google_maps_option');

Future<void> showDirectionChoiceModal({
  required BuildContext context,
  required FamilyMemberItem member,
  required LatLng? myLocation,
  required VoidCallback onInAppDirections,
  required VoidCallback onGoogleMapsDirections,
}) {
  String distanceLabel = 'Chưa xác định khoảng cách';
  if (myLocation != null && member.location != null) {
    final double dist = GeofenceService.distanceBetween(myLocation, member.location!);
    if (dist < 1000) {
      distanceLabel = 'Cách bạn khoảng ${dist.round()} m';
    } else {
      distanceLabel = 'Cách bạn khoảng ${(dist / 1000.0).toStringAsFixed(1)} km';
    }
  }

  return showModalBottomSheet<void>(
    context: context,
    backgroundColor: Colors.transparent,
    isScrollControlled: true,
    builder: (sheetContext) => ClipRRect(
      key: directionModalKey,
      borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 20, sigmaY: 20),
        child: Container(
          decoration: BoxDecoration(
            color: Colors.white.withValues(alpha: 0.95),
            borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
            border: Border.all(color: const Color(0x1F000000), width: 0.5),
          ),
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 28),
          child: SafeArea(
            top: false,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                // Grabber handle
                Container(
                  width: 36,
                  height: 5,
                  decoration: BoxDecoration(
                    color: const Color(0xFFD1D1D6),
                    borderRadius: BorderRadius.circular(2.5),
                  ),
                ),
                const SizedBox(height: 16),

                // Header
                Row(
                  children: [
                    CircleAvatar(
                      radius: 22,
                      backgroundColor: member.avatarColor,
                      child: Text(
                        member.initial,
                        style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold),
                      ),
                    ),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Chỉ đường tới ${member.displayName}',
                            style: const TextStyle(
                              fontSize: 17,
                              fontWeight: FontWeight.w700,
                              color: Color(0xFF1E293B),
                            ),
                          ),
                          Text(
                            distanceLabel,
                            style: const TextStyle(fontSize: 13, color: Color(0xFF64748B)),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 20),

                // Option 1: In-App Polyline Routing
                _DirectionOptionCard(
                  key: directionInAppOptionKey,
                  icon: Icons.alt_route_rounded,
                  iconBgColor: const Color(0xFF007AFF),
                  title: 'Chỉ đường trong ứng dụng',
                  subtitle: 'Vẽ tuyến đường dẫn đường trực tiếp trên bản đồ nội bộ',
                  onTap: () {
                    Navigator.of(sheetContext).pop();
                    onInAppDirections();
                  },
                ),
                const SizedBox(height: 10),

                // Option 2: External Google Maps
                _DirectionOptionCard(
                  key: directionGoogleMapsOptionKey,
                  icon: Icons.navigation_rounded,
                  iconBgColor: const Color(0xFF34C759),
                  title: 'Mở bằng Google Maps',
                  subtitle: 'Dẫn đường giọng nói và định vị từng bước qua Google Maps',
                  onTap: () {
                    Navigator.of(sheetContext).pop();
                    onGoogleMapsDirections();
                  },
                ),
                const SizedBox(height: 12),

                // Cancel Button
                SizedBox(
                  width: double.infinity,
                  child: CupertinoButton(
                    padding: const EdgeInsets.symmetric(vertical: 13),
                    color: const Color(0xFFF1F5F9),
                    borderRadius: BorderRadius.circular(14),
                    onPressed: () => Navigator.of(sheetContext).pop(),
                    child: const Text(
                      'Hủy',
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w600,
                        color: Color(0xFF475569),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    ),
  ),
);
}

class _DirectionOptionCard extends StatelessWidget {
  final IconData icon;
  final Color iconBgColor;
  final String title;
  final String subtitle;
  final VoidCallback onTap;

  const _DirectionOptionCard({
    super.key,
    required this.icon,
    required this.iconBgColor,
    required this.title,
    required this.subtitle,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(16),
        child: Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: const Color(0xFFF8FAFC),
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: const Color(0xFFE2E8F0)),
          ),
          child: Row(
            children: [
              Container(
                width: 44,
                height: 44,
                decoration: BoxDecoration(
                  color: iconBgColor.withValues(alpha: 0.12),
                  shape: BoxShape.circle,
                ),
                child: Icon(icon, color: iconBgColor, size: 24),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: const TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w700,
                        color: Color(0xFF1E293B),
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      subtitle,
                      style: const TextStyle(fontSize: 12, color: Color(0xFF64748B)),
                    ),
                  ],
                ),
              ),
              const Icon(Icons.arrow_forward_ios_rounded, size: 14, color: Color(0xFF94A3B8)),
            ],
          ),
        ),
      ),
    );
  }
}
