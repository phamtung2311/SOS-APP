import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';
import 'package:geolocator/geolocator.dart';
import 'package:latlong2/latlong.dart';
import 'package:sos_safe_family/data/models/ai_risk_assessment.dart';
import 'package:sos_safe_family/data/models/journey_session.dart';
import 'package:sos_safe_family/data/services/crypto_service.dart';
import 'package:sos_safe_family/data/services/geofence_service.dart';

/// Hợp đồng dịch vụ chia sẻ hành trình thời gian thực.
abstract class IJourneyStreamService {
  /// Tính toán nhịp lấy mẫu thích ứng (5s - 120s) dựa trên tốc độ, pin, vùng an toàn và mức độ đe dọa AI.
  int calculateAdaptiveInterval({
    required double? currentSpeedKmh,
    required double? batteryLevel,
    required bool isInsideSafeZone,
    required ThreatLevel threatLevel,
  });

  /// Mã hóa danh sách waypoints bằng thuật toán AES-256-GCM với khóa phiên đối xứng.
  Future<EncryptedPayload> encryptWaypoints(
    List<JourneyWaypoint> waypoints,
    SecretKey sessionKey,
  );

  /// Giải mã payload thành danh sách waypoints, xác thực MAC tag AEAD.
  Future<List<JourneyWaypoint>> decryptWaypoints(
    EncryptedPayload payload,
    SecretKey sessionKey,
  );
}

/// Dịch vụ quản lý dòng hành trình bảo mật thời gian thực và tối ưu hóa năng lượng pin.
class JourneyStreamService implements IJourneyStreamService {
  JourneyStreamService({
    AesGcm? aesGcm,
    CryptoService? cryptoService,
  })  : _aesGcm = aesGcm ?? AesGcm.with256bits(),
        _crypto = cryptoService ?? CryptoService();

  final AesGcm _aesGcm;
  final CryptoService _crypto;

  CryptoService get crypto => _crypto;

  static const double earthRadiusMeters = 6371000.0;
  static const double arrivalThresholdMeters = 30.0;
  static const double defaultDeviationThresholdMeters = 300.0;
  static const double fallbackTransitSpeedKmh = 25.0; // ~6.94 m/s

  @override
  int calculateAdaptiveInterval({
    required double? currentSpeedKmh,
    required double? batteryLevel,
    required bool isInsideSafeZone,
    required ThreatLevel threatLevel,
  }) {
    // 1. Mức độ đe dọa khẩn cấp: Tần suất tối đa bảo đảm an toàn tính mạng
    if (threatLevel == ThreatLevel.critical) {
      return 5;
    }
    if (threatLevel == ThreatLevel.high) {
      return 10;
    }

    // 2. Chế độ bảo tồn năng lượng: Pin dưới 15% -> giãn nhịp lên 120s
    // Chuẩn hóa: hỗ trợ cả tỉ lệ thập phân (0.0 - 1.0) lẫn phần trăm (0.0 - 100.0)
    final normalizedBattery = (batteryLevel != null && batteryLevel <= 1.0)
        ? batteryLevel * 100.0
        : batteryLevel;
    if (normalizedBattery != null && normalizedBattery < 15.0) {
      return 120;
    }

    // 3. Mức độ đe dọa tăng cao (Elevated threat)
    if (threatLevel == ThreatLevel.elevated) {
      return 10;
    }

    // 4. Tốc độ di chuyển thực tế
    final speed = currentSpeedKmh ?? 0.0;
    if (speed > 50.0) {
      return 10; // Phương tiện chạy nhanh (> 50 km/h)
    } else if (speed >= 20.0) {
      return 15; // Phương tiện chạy trung bình (20 - 50 km/h)
    } else if (speed > 5.0) {
      return 30; // Đi bộ / xe đạp / chạy chậm (> 5 km/h)
    }

    // 5. Đứng yên hoặc đang ở trong vùng an toàn -> tiết kiệm pin: 60s
    if (isInsideSafeZone || speed <= 5.0) {
      return 60;
    }

    return 30;
  }

  @override
  Future<EncryptedPayload> encryptWaypoints(
    List<JourneyWaypoint> waypoints,
    SecretKey sessionKey,
  ) async {
    final jsonList = waypoints.map((w) => w.toJson()).toList();
    final jsonString = jsonEncode(jsonList);
    final plaintextBytes = Uint8List.fromList(utf8.encode(jsonString));

    final secretBox = await _aesGcm.encrypt(
      plaintextBytes,
      secretKey: sessionKey,
    );

    return EncryptedPayload(
      ciphertext: Uint8List.fromList(secretBox.cipherText),
      nonce: Uint8List.fromList(secretBox.nonce),
      mac: Uint8List.fromList(secretBox.mac.bytes),
    );
  }

  @override
  Future<List<JourneyWaypoint>> decryptWaypoints(
    EncryptedPayload payload,
    SecretKey sessionKey,
  ) async {
    final secretBox = SecretBox(
      payload.ciphertext,
      nonce: payload.nonce,
      mac: Mac(payload.mac),
    );

    final decryptedBytes = await _aesGcm.decrypt(
      secretBox,
      secretKey: sessionKey,
    );

    final jsonString = utf8.decode(decryptedBytes);
    final decoded = jsonDecode(jsonString);

    if (decoded is! List) {
      throw const FormatException('Decrypted payload is not a JSON list');
    }

    return decoded
        .map((item) => JourneyWaypoint.fromJson(item as Map<String, dynamic>))
        .toList();
  }

  /// Tính toán thời gian dự kiến đến nơi (ETA).
  DateTime calculateEta({
    required LatLng currentPos,
    required LatLng destination,
    double? currentSpeedKmh,
    List<JourneyWaypoint>? recentWaypoints,
    DateTime? currentTime,
  }) {
    final now = currentTime ?? DateTime.now();
    final distanceMeters = GeofenceService.haversineDistance(
      lat1: currentPos.latitude,
      lng1: currentPos.longitude,
      lat2: destination.latitude,
      lng2: destination.longitude,
    );

    if (distanceMeters <= arrivalThresholdMeters) {
      return now;
    }

    double speedMps;
    if (recentWaypoints != null && recentWaypoints.length >= 2) {
      final p1 = recentWaypoints[recentWaypoints.length - 2];
      final p2 = recentWaypoints.last;
      final dt = p2.timestamp.difference(p1.timestamp).inSeconds;
      if (dt > 0 && dt <= 120) {
        final dist = GeofenceService.haversineDistance(
          lat1: p1.latitude,
          lng1: p1.longitude,
          lat2: p2.latitude,
          lng2: p2.longitude,
        );
        final avgSpeed = dist / dt;
        speedMps = avgSpeed >= 1.5 ? avgSpeed : (fallbackTransitSpeedKmh / 3.6);
      } else {
        speedMps = (currentSpeedKmh != null && currentSpeedKmh >= 5.0)
            ? currentSpeedKmh / 3.6
            : (fallbackTransitSpeedKmh / 3.6);
      }
    } else if (currentSpeedKmh != null && currentSpeedKmh >= 5.0) {
      speedMps = currentSpeedKmh / 3.6;
    } else {
      speedMps = fallbackTransitSpeedKmh / 3.6;
    }

    final clampedSpeedMps = speedMps.clamp(1.0, 33.3);
    final remainingSeconds = (distanceMeters / clampedSpeedMps).round();

    return now.add(Duration(seconds: remainingSeconds));
  }

  /// Tính khoảng cách vuông góc nhỏ nhất từ vị trí hiện tại tới hành trình (mét).
  double calculatePathDeviationDistance({
    required LatLng currentPos,
    required LatLng origin,
    required LatLng destination,
    List<LatLng>? plannedPolyline,
  }) {
    if (plannedPolyline != null && plannedPolyline.length >= 2) {
      double minDistance = double.infinity;
      for (int i = 0; i < plannedPolyline.length - 1; i++) {
        final d = _distancePointToSegment(
          point: currentPos,
          segStart: plannedPolyline[i],
          segEnd: plannedPolyline[i + 1],
        );
        if (d < minDistance) minDistance = d;
      }
      return minDistance;
    }

    return _distancePointToSegment(
      point: currentPos,
      segStart: origin,
      segEnd: destination,
    );
  }

  /// Kiểm tra có vượt ngưỡng lệch lộ trình hay không.
  bool checkPathDeviation({
    required LatLng currentPos,
    required LatLng origin,
    required LatLng destination,
    List<LatLng>? plannedPolyline,
    double thresholdMeters = defaultDeviationThresholdMeters,
  }) {
    final deviation = calculatePathDeviationDistance(
      currentPos: currentPos,
      origin: origin,
      destination: destination,
      plannedPolyline: plannedPolyline,
    );
    return deviation > thresholdMeters;
  }

  /// Phương thức tiện ích kiểm tra lệch lộ trình giữa Start và Destination.
  bool isDeviated({
    required LatLng currentPos,
    required LatLng startPos,
    required LatLng destPos,
    List<LatLng>? plannedPolyline,
    double thresholdMeters = defaultDeviationThresholdMeters,
  }) {
    return checkPathDeviation(
      currentPos: currentPos,
      origin: startPos,
      destination: destPos,
      plannedPolyline: plannedPolyline,
      thresholdMeters: thresholdMeters,
    );
  }

  /// Đề xuất độ chính xác GPS theo mức pin và mức độ đe dọa.
  LocationAccuracy recommendGpsAccuracy({
    double? batteryLevel,
    ThreatLevel threatLevel = ThreatLevel.low,
  }) {
    if (threatLevel == ThreatLevel.critical || threatLevel == ThreatLevel.high) {
      return LocationAccuracy.high;
    }
    final normalizedBattery = (batteryLevel != null && batteryLevel <= 1.0)
        ? batteryLevel * 100.0
        : batteryLevel;
    if (normalizedBattery != null && normalizedBattery < 15.0) {
      return LocationAccuracy.medium;
    }
    return LocationAccuracy.high;
  }

  /// Khoảng cách từ một điểm tới đoạn thẳng trên bề mặt cầu (mét).
  static double _distancePointToSegment({
    required LatLng point,
    required LatLng segStart,
    required LatLng segEnd,
  }) {
    const double toRad = math.pi / 180.0;
    final latA = segStart.latitude * toRad;
    final lngA = segStart.longitude * toRad;
    final latB = segEnd.latitude * toRad;
    final lngB = segEnd.longitude * toRad;
    final latP = point.latitude * toRad;
    final lngP = point.longitude * toRad;

    final cosMeanAB = math.cos((latA + latB) / 2);
    final xB = earthRadiusMeters * (lngB - lngA) * cosMeanAB;
    final yB = earthRadiusMeters * (latB - latA);

    final cosMeanAP = math.cos((latA + latP) / 2);
    final xP = earthRadiusMeters * (lngP - lngA) * cosMeanAP;
    final yP = earthRadiusMeters * (latP - latA);

    final double lengthSq = xB * xB + yB * yB;
    if (lengthSq == 0) {
      return GeofenceService.haversineDistance(
        lat1: point.latitude,
        lng1: point.longitude,
        lat2: segStart.latitude,
        lng2: segStart.longitude,
      );
    }

    final double t = ((xP * xB + yP * yB) / lengthSq).clamp(0.0, 1.0);
    final double projX = t * xB;
    final double projY = t * yB;

    final double dx = xP - projX;
    final double dy = yP - projY;

    return math.sqrt(dx * dx + dy * dy);
  }
}
