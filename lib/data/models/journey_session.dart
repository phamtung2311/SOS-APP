import 'package:flutter/foundation.dart';
import 'package:latlong2/latlong.dart';

/// Trạng thái phiên chia sẻ hành trình thời gian thực.
enum JourneyStatus {
  /// Đang chuẩn bị lộ trình, chưa bắt đầu di chuyển.
  preparing,

  /// Đang di chuyển và chia sẻ vị trí trực tiếp.
  active,

  /// Tạm dừng chia sẻ hành trình.
  paused,

  /// Đã đến nơi an toàn — hoàn thành hành trình.
  completed,

  /// Người dùng chủ động hủy phiên chia sẻ.
  cancelled,

  /// Phát hiện di chuyển lệch khỏi lộ trình hoặc đích đến.
  deviated;

  /// Nhãn hiển thị tiếng Việt trên giao diện người dùng.
  String get label => switch (this) {
        JourneyStatus.preparing => 'Chuẩn bị',
        JourneyStatus.active => 'Đang chia sẻ',
        JourneyStatus.paused => 'Tạm dừng',
        JourneyStatus.completed => 'Đã đến nơi',
        JourneyStatus.cancelled => 'Đã hủy',
        JourneyStatus.deviated => 'Lệch lộ trình',
      };

  String get wireName => name.toUpperCase();

  static JourneyStatus fromWireName(String? value) {
    if (value == null) return JourneyStatus.preparing;
    return switch (value.trim().toUpperCase()) {
      'PREPARING' => JourneyStatus.preparing,
      'ACTIVE' => JourneyStatus.active,
      'PAUSED' => JourneyStatus.paused,
      'COMPLETED' => JourneyStatus.completed,
      'CANCELLED' => JourneyStatus.cancelled,
      'DEVIATED' => JourneyStatus.deviated,
      _ => JourneyStatus.preparing,
    };
  }

  bool get isActive => this == JourneyStatus.active;
  bool get isCompleted => this == JourneyStatus.completed;
  bool get isCancelled => this == JourneyStatus.cancelled;
  bool get isTerminal =>
      this == JourneyStatus.completed || this == JourneyStatus.cancelled;
}

/// Điểm mốc trên hành trình (tọa độ, tốc độ, thời gian).
@immutable
class JourneyWaypoint {
  const JourneyWaypoint({
    required this.latitude,
    required this.longitude,
    this.speed,
    required this.timestamp,
  });

  /// Vĩ độ (độ).
  final double latitude;

  /// Kinh độ (độ).
  final double longitude;

  /// Tốc độ di chuyển tức thời (km/h hoặc m/s), null nếu không xác định.
  final double? speed;

  /// Mốc thời gian ghi nhận tọa độ.
  final DateTime timestamp;

  /// Tọa độ dạng [LatLng] dùng trực tiếp với flutter_map polyline.
  LatLng get latLng => LatLng(latitude, longitude);

  JourneyWaypoint copyWith({
    double? latitude,
    double? longitude,
    double? speed,
    DateTime? timestamp,
  }) {
    return JourneyWaypoint(
      latitude: latitude ?? this.latitude,
      longitude: longitude ?? this.longitude,
      speed: speed ?? this.speed,
      timestamp: timestamp ?? this.timestamp,
    );
  }

  Map<String, dynamic> toJson() => {
        'latitude': latitude,
        'longitude': longitude,
        if (speed != null) 'speed': speed,
        'timestamp': timestamp.toIso8601String(),
      };

  factory JourneyWaypoint.fromJson(Map<String, dynamic> json) {
    final rawTs = json['timestamp'];
    DateTime ts;
    if (rawTs is int) {
      ts = DateTime.fromMillisecondsSinceEpoch(rawTs);
    } else if (rawTs is String) {
      ts = DateTime.tryParse(rawTs) ?? DateTime.now();
    } else {
      ts = DateTime.now();
    }

    return JourneyWaypoint(
      latitude: (json['latitude'] as num).toDouble(),
      longitude: (json['longitude'] as num).toDouble(),
      speed: (json['speed'] as num?)?.toDouble(),
      timestamp: ts,
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is JourneyWaypoint &&
          runtimeType == other.runtimeType &&
          (latitude - other.latitude).abs() < 0.000001 &&
          (longitude - other.longitude).abs() < 0.000001 &&
          speed == other.speed &&
          timestamp.millisecondsSinceEpoch == other.timestamp.millisecondsSinceEpoch;

  @override
  int get hashCode => Object.hash(
        (latitude * 1000000).round(),
        (longitude * 1000000).round(),
        speed,
        timestamp.millisecondsSinceEpoch,
      );

  @override
  String toString() =>
      'JourneyWaypoint(lat: $latitude, lng: $longitude, speed: $speed, time: $timestamp)';
}

/// Phiên hành trình chia sẻ thời gian thực bảo mật với người thân.
@immutable
class JourneySession {
  const JourneySession({
    required this.id,
    required this.userId,
    required this.destinationName,
    required this.destLatitude,
    required this.destLongitude,
    required this.startTime,
    this.estimatedArrival,
    required this.status,
    this.waypoints = const <JourneyWaypoint>[],
    this.adaptiveIntervalSeconds = 30,
  });

  /// Mã định danh phiên hành trình.
  final String id;

  /// UID người dùng chia sẻ hành trình.
  final String userId;

  /// Tên điểm đến (ví dụ: "Nhà", "Trường học", "Cơ quan").
  final String destinationName;

  /// Vĩ độ điểm đến.
  final double destLatitude;

  /// Kinh độ điểm đến.
  final double destLongitude;

  /// Thời điểm bắt đầu hành trình.
  final DateTime startTime;

  /// Thời điểm dự kiến đến nơi (ETA).
  final DateTime? estimatedArrival;

  /// Trạng thái hiện tại của hành trình.
  final JourneyStatus status;

  /// Danh sách các điểm mốc tọa độ đã ghi nhận.
  final List<JourneyWaypoint> waypoints;

  /// Nhịp lấy mẫu thích ứng hiện tại (giây, từ 5s đến 120s).
  final int adaptiveIntervalSeconds;

  LatLng get destinationLatLng => LatLng(destLatitude, destLongitude);

  JourneyWaypoint? get latestWaypoint =>
      waypoints.isNotEmpty ? waypoints.last : null;

  LatLng? get currentLatLng => latestWaypoint != null
      ? LatLng(latestWaypoint!.latitude, latestWaypoint!.longitude)
      : null;

  bool get isActive => status == JourneyStatus.active;
  bool get isTerminal =>
      status == JourneyStatus.completed || status == JourneyStatus.cancelled;
  int get waypointCount => waypoints.length;

  JourneySession copyWith({
    String? id,
    String? userId,
    String? destinationName,
    double? destLatitude,
    double? destLongitude,
    DateTime? startTime,
    DateTime? estimatedArrival,
    JourneyStatus? status,
    List<JourneyWaypoint>? waypoints,
    int? adaptiveIntervalSeconds,
  }) {
    return JourneySession(
      id: id ?? this.id,
      userId: userId ?? this.userId,
      destinationName: destinationName ?? this.destinationName,
      destLatitude: destLatitude ?? this.destLatitude,
      destLongitude: destLongitude ?? this.destLongitude,
      startTime: startTime ?? this.startTime,
      estimatedArrival: estimatedArrival ?? this.estimatedArrival,
      status: status ?? this.status,
      waypoints: waypoints ?? this.waypoints,
      adaptiveIntervalSeconds:
          adaptiveIntervalSeconds ?? this.adaptiveIntervalSeconds,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'userId': userId,
        'destinationName': destinationName,
        'destLatitude': destLatitude,
        'destLongitude': destLongitude,
        'startTime': startTime.toIso8601String(),
        if (estimatedArrival != null)
          'estimatedArrival': estimatedArrival!.toIso8601String(),
        'status': status.name,
        'waypoints': waypoints.map((w) => w.toJson()).toList(),
        'adaptiveIntervalSeconds': adaptiveIntervalSeconds,
      };

  factory JourneySession.fromJson(Map<String, dynamic> json) {
    final rawStart = json['startTime'];
    DateTime start;
    if (rawStart is int) {
      start = DateTime.fromMillisecondsSinceEpoch(rawStart);
    } else if (rawStart is String) {
      start = DateTime.tryParse(rawStart) ?? DateTime.now();
    } else {
      start = DateTime.now();
    }

    final rawEta = json['estimatedArrival'];
    DateTime? eta;
    if (rawEta is int) {
      eta = DateTime.fromMillisecondsSinceEpoch(rawEta);
    } else if (rawEta is String) {
      eta = DateTime.tryParse(rawEta);
    }

    final rawStatus = json['status'] as String?;
    final status = JourneyStatus.values.firstWhere(
      (e) => e.name.toLowerCase() == (rawStatus ?? '').toLowerCase(),
      orElse: () => JourneyStatus.preparing,
    );

    final rawWaypoints = json['waypoints'];
    List<JourneyWaypoint> waypointsList = const [];
    if (rawWaypoints is List) {
      waypointsList = rawWaypoints
          .whereType<Map<String, dynamic>>()
          .map((e) => JourneyWaypoint.fromJson(e))
          .toList();
    }

    return JourneySession(
      id: json['id'] as String? ?? '',
      userId: json['userId'] as String? ?? '',
      destinationName: json['destinationName'] as String? ?? '',
      destLatitude: (json['destLatitude'] as num?)?.toDouble() ?? 0.0,
      destLongitude: (json['destLongitude'] as num?)?.toDouble() ?? 0.0,
      startTime: start,
      estimatedArrival: eta,
      status: status,
      waypoints: List.unmodifiable(waypointsList),
      adaptiveIntervalSeconds:
          (json['adaptiveIntervalSeconds'] as num?)?.toInt() ?? 30,
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is JourneySession &&
          runtimeType == other.runtimeType &&
          id == other.id &&
          userId == other.userId &&
          destinationName == other.destinationName &&
          (destLatitude - other.destLatitude).abs() < 0.000001 &&
          (destLongitude - other.destLongitude).abs() < 0.000001 &&
          status == other.status &&
          listEquals(waypoints, other.waypoints) &&
          adaptiveIntervalSeconds == other.adaptiveIntervalSeconds;

  @override
  int get hashCode => Object.hash(
        id,
        userId,
        destinationName,
        (destLatitude * 1000000).round(),
        (destLongitude * 1000000).round(),
        status,
        Object.hashAll(waypoints),
        adaptiveIntervalSeconds,
      );

  @override
  String toString() =>
      'JourneySession(id: $id, to: $destinationName, status: ${status.name}, waypoints: ${waypoints.length})';
}
