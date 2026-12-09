import 'package:latlong2/latlong.dart';

/// Đại diện cho một tuyến đường dẫn đường từ vị trí người dùng đến một thành viên.
class DirectionRoute {
  final String targetMemberId;
  final String targetMemberName;
  final LatLng startLocation;
  final LatLng destinationLocation;
  final List<LatLng> points;
  final double distanceMeters;
  final double durationSeconds;
  final bool isOfflineFallback;

  const DirectionRoute({
    required this.targetMemberId,
    required this.targetMemberName,
    required this.startLocation,
    required this.destinationLocation,
    required this.points,
    required this.distanceMeters,
    required this.durationSeconds,
    this.isOfflineFallback = false,
  });

  /// Chuỗi hiển thị khoảng cách thân thiện: ví dụ "650 m" hoặc "2.4 km".
  String get formattedDistance {
    if (distanceMeters < 1000) {
      return '${distanceMeters.round()} m';
    }
    return '${(distanceMeters / 1000.0).toStringAsFixed(1)} km';
  }

  /// Chuỗi hiển thị thời gian dự kiến: ví dụ "~3 phút" hoặc "~1 giờ 15 phút".
  String get formattedDuration {
    final minutes = (durationSeconds / 60.0).round();
    if (minutes < 60) {
      return '~${minutes <= 0 ? 1 : minutes} phút';
    }
    final hours = minutes ~/ 60;
    final remainingMin = minutes % 60;
    return '~$hours giờ ${remainingMin > 0 ? "$remainingMin phút" : ""}';
  }
}
