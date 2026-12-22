import 'dart:async';

import 'package:cryptography/cryptography.dart';
import 'package:flutter/foundation.dart';
import 'package:sos_safe_family/data/services/backend_api_client.dart';
import 'package:sos_safe_family/data/services/crypto_service.dart';

class DecryptedLocation {
  final double lat;
  final double lng;
  final DateTime timestamp;
  final bool isMocked;
  final int? battery;

  const DecryptedLocation({
    required this.lat,
    required this.lng,
    required this.timestamp,
    this.isMocked = false,
    this.battery,
  });
}

class GeofenceAlertEvent {
  final String eventId;
  final String uid;
  final String senderName;
  final String fenceName;
  final String action; // 'enter' | 'exit' | 'exit_distance'
  final double lat;
  final double lng;
  final DateTime timestamp;
  final double? distanceKm;
  final double? radiusKm;
  final String? zoneId;

  const GeofenceAlertEvent({
    required this.eventId,
    required this.uid,
    required this.senderName,
    required this.fenceName,
    required this.action,
    required this.lat,
    required this.lng,
    required this.timestamp,
    this.distanceKm,
    this.radiusKm,
    this.zoneId,
  });

  bool get isEnter => action == 'enter';
  bool get isExit => action == 'exit' || action == 'exit_distance';
  bool get isDistanceExit => action == 'exit_distance';
}

/// Dịch vụ chia sẻ tọa độ E2EE theo chu kỳ (mỗi 30s) và cảnh báo Geofence realtime qua MySQL Backend.
class LocationShareService {
  final CryptoService _crypto;
  final BackendApiClient _apiClient;
  final Duration throttleDuration;

  DateTime? _lastPublishedTime;
  DateTime? get lastPublishedTime => _lastPublishedTime;

  LocationShareService({
    CryptoService? cryptoService,
    BackendApiClient? apiClient,
    this.throttleDuration = const Duration(seconds: 10),
  }) : _crypto = cryptoService ?? CryptoService(),
       _apiClient = apiClient ?? HttpBackendApiClient.shared;

  bool canPublish(DateTime now) {
    if (_lastPublishedTime == null) return true;
    return now.difference(_lastPublishedTime!) >= throttleDuration;
  }

  /// Mã hóa và đẩy vị trí lên MySQL Backend (`PUT /api/locations/me`).
  Future<bool> publishLocation({
    required String uid,
    required double lat,
    required double lng,
    required bool isMocked,
    int? battery,
    required SecretKey key,
    String? senderEmail,
    String? sessionKeyId,
    bool force = false,
    DateTime? now,
    Map<String, String>? recipientKeys,
    String? familyId,
    bool gpsEnabled = true,
    String networkStatus = 'online',
    String signalStatus = 'ok',
  }) async {
    final currentTime = now ?? DateTime.now();
    if (!force && !canPublish(currentTime)) {
      return false;
    }

    final encryptedPos = await _crypto.encryptLocationPayload(
      lat: lat,
      lng: lng,
      key: key,
    );

    try {
      final data = <String, dynamic>{
        'uid': uid,
        'isSharing': true,
        // Heartbeat V2: backend dùng để watchdog mất/khôi phục tín hiệu.
        'familyId': ?familyId,
        'gpsEnabled': gpsEnabled,
        'networkStatus': networkStatus,
        'signalStatus': signalStatus,
        'encryptedPos': encryptedPos,
        'isMocked': isMocked,
        'battery': ?battery,
        if (senderEmail != null && senderEmail.isNotEmpty) ...{
          'senderEmail': senderEmail,
          'email': senderEmail,
        },
        if (sessionKeyId != null && sessionKeyId.isNotEmpty)
          'sessionKeyId': sessionKeyId,
        if (recipientKeys != null && recipientKeys.isNotEmpty)
          'recipientKeys': recipientKeys,
      };
      await _apiClient.put('/api/locations/me', data);
      _lastPublishedTime = currentTime;
      return true;
    } catch (e) {
      debugPrint('[LocationShareService] publishLocation failed: $e');
      return false;
    }
  }

  /// Đánh dấu tạm dừng chia sẻ vị trí lên MySQL Backend.
  /// Khi [keepPosForGuardian] = true, vẫn giữ `encryptedPos` để Phụ huynh giám hộ
  /// xem được vị trí trong khi ẩn hoàn toàn với người thân.
  Future<bool> pauseLocation({
    required String uid,
    String? senderEmail,
    String? sessionKeyId,
    bool keepPosForGuardian = false,
    String? encryptedPos,
    bool isMocked = false,
    int? battery,
    Map<String, String>? recipientKeys,
    String? familyId,
    bool gpsEnabled = true,
    String networkStatus = 'online',
    String signalStatus = 'paused',
  }) async {
    try {
      final data = <String, dynamic>{
        'uid': uid,
        'isSharing': false,
        'familyId': ?familyId,
        'gpsEnabled': gpsEnabled,
        'networkStatus': networkStatus,
        'signalStatus': signalStatus,
        'keepPosForGuardian': keepPosForGuardian,
        'encryptedPos': keepPosForGuardian ? encryptedPos : null,
        if (keepPosForGuardian) ...{'isMocked': isMocked, 'battery': ?battery},
        if (senderEmail != null && senderEmail.isNotEmpty) ...{
          'senderEmail': senderEmail,
          'email': senderEmail,
        },
        if (sessionKeyId != null && sessionKeyId.isNotEmpty)
          'sessionKeyId': sessionKeyId,
        if (recipientKeys != null && recipientKeys.isNotEmpty)
          'recipientKeys': recipientKeys,
      };
      await _apiClient.put('/api/locations/me', data);
      return true;
    } catch (e) {
      debugPrint('[LocationShareService] pauseLocation failed: $e');
      return false;
    }
  }

  Future<DecryptedLocation> decryptLocationDoc({
    required Map<String, dynamic> docData,
    required SecretKey key,
  }) async {
    final encryptedPos = docData['encryptedPos'] as String;
    final isMocked = docData['isMocked'] as bool? ?? false;
    final battery = (docData['battery'] as num?)?.toInt();

    final payload = await _crypto.decryptLocationPayload(
      encryptedBase64: encryptedPos,
      key: key,
    );

    final lat = (payload['lat'] as num).toDouble();
    final lng = (payload['lng'] as num).toDouble();
    final tsMillis =
        (payload['timestamp'] as num?)?.toInt() ??
        DateTime.now().millisecondsSinceEpoch;

    return DecryptedLocation(
      lat: lat,
      lng: lng,
      timestamp: DateTime.fromMillisecondsSinceEpoch(tsMillis),
      isMocked: isMocked,
      battery: battery,
    );
  }

  final Map<String, DateTime> _lastSafeZoneAlertByZone = {};
  static const Duration safeZoneAlertCooldown = Duration(minutes: 5);

  DateTime? lastSafeZoneAlertAtFor(String zoneId) =>
      _lastSafeZoneAlertByZone[zoneId];

  Map<String, DateTime> get lastSafeZoneAlerts =>
      Map.unmodifiable(_lastSafeZoneAlertByZone);

  /// Kiểm tra cooldown chống spam cảnh báo rời vùng (mặc định 5 phút/vùng).
  bool canPublishSafeZoneAlert(
    DateTime now, {
    String zoneId = '_default',
    Duration cooldown = safeZoneAlertCooldown,
  }) {
    final last = _lastSafeZoneAlertByZone[zoneId];
    if (last == null) return true;
    return now.difference(last) >= cooldown;
  }

  /// Gửi cảnh báo E2EE khi thiết bị (target) rời khỏi vùng an toàn quá [radiusKm].
  Future<bool> publishSafeZoneExit({
    required String uid,
    required String zoneId,
    required String zoneName,
    required double distanceKm,
    double? radiusKm,
    required double lat,
    required double lng,
    required SecretKey key,
    String senderName = 'Thành viên',
    String? senderEmail,
    String? sessionKeyId,
    String? guardianUid,
    String? familyId,
    int cooldownMinutes = 5,
    DateTime? now,
  }) async {
    final currentTime = now ?? DateTime.now();
    final cooldown = Duration(
      minutes: cooldownMinutes > 0 ? cooldownMinutes : 5,
    );
    if (!canPublishSafeZoneAlert(
      currentTime,
      zoneId: zoneId,
      cooldown: cooldown,
    )) {
      return false;
    }

    final encrypted = await _crypto.encryptLocationPayload(
      lat: lat,
      lng: lng,
      key: key,
      extra: {
        'zoneId': zoneId,
        'distanceKm': distanceKm,
        'radiusKm': ?radiusKm,
      },
    );
    final uniqueEventId =
        'safezone_${uid}_${zoneId}_${currentTime.millisecondsSinceEpoch}';
    try {
      await _apiClient.post('/api/geofence-events', {
        'eventId': uniqueEventId,
        'uid': uid,
        'senderUid': uid,
        'senderName': senderName,
        if (senderEmail != null && senderEmail.isNotEmpty)
          'senderEmail': senderEmail,
        'fenceName': zoneName,
        'action': 'exit_distance',
        'encryptedEvent': encrypted,
        if (sessionKeyId != null && sessionKeyId.isNotEmpty)
          'sessionKeyId': sessionKeyId,
        'guardianUid': guardianUid,
        'familyId': ?familyId,
        'zoneId': zoneId,
      });
      _lastSafeZoneAlertByZone[zoneId] = currentTime;
      return true;
    } catch (e) {
      debugPrint('[LocationShareService] publishSafeZoneExit failed: $e');
      return false;
    }
  }

  Future<void> publishGeofenceEvent({
    required String eventId,
    required String uid,
    String? senderUid,
    required String senderName,
    String? senderEmail,
    required String fenceName,
    required String action,
    required double lat,
    required double lng,
    required SecretKey key,
    String? sessionKeyId,
    Map<String, String>? recipientKeys,
    String? guardianUid,
    String? zoneId,
    String? familyId,
  }) async {
    final encryptedEvent = await _crypto.encryptLocationPayload(
      lat: lat,
      lng: lng,
      key: key,
    );

    try {
      final data = <String, dynamic>{
        'eventId': eventId,
        'uid': uid,
        'senderUid': senderUid ?? uid,
        'senderName': senderName,
        'fenceName': fenceName,
        'action': action,
        'encryptedEvent': encryptedEvent,
        if (senderEmail != null && senderEmail.isNotEmpty)
          'senderEmail': senderEmail,
        if (sessionKeyId != null && sessionKeyId.isNotEmpty)
          'sessionKeyId': sessionKeyId,
        if (recipientKeys != null && recipientKeys.isNotEmpty)
          'recipientKeys': recipientKeys,
        'guardianUid': ?guardianUid,
        'zoneId': ?zoneId,
        'familyId': ?familyId,
      };
      await _apiClient.post('/api/geofence-events', data);
    } catch (e) {
      debugPrint('[LocationShareService] publishGeofenceEvent failed: $e');
    }
  }

  Future<GeofenceAlertEvent> decryptGeofenceDoc({
    required Map<String, dynamic> docData,
    required SecretKey key,
  }) async {
    final eventId = docData['eventId'] as String? ?? '';
    final uid = docData['uid'] as String? ?? '';
    final senderName = docData['senderName'] as String? ?? 'Người thân';
    final fenceName = docData['fenceName'] as String? ?? 'Vùng an toàn';
    final action = docData['action'] as String? ?? 'enter';
    final encryptedEvent = docData['encryptedEvent'] as String? ?? '';

    double lat = 0.0;
    double lng = 0.0;
    double? distanceKm = (docData['distanceKm'] as num?)?.toDouble();
    double? radiusKm = (docData['radiusKm'] as num?)?.toDouble();
    String? zoneId = docData['zoneId'] as String?;
    DateTime timestamp = DateTime.now();

    if (encryptedEvent.isNotEmpty) {
      final payload = await _crypto.decryptLocationPayload(
        encryptedBase64: encryptedEvent,
        key: key,
      );
      lat = (payload['lat'] as num).toDouble();
      lng = (payload['lng'] as num).toDouble();
      distanceKm = (payload['distanceKm'] as num?)?.toDouble() ?? distanceKm;
      radiusKm = (payload['radiusKm'] as num?)?.toDouble() ?? radiusKm;
      zoneId = (payload['zoneId'] as String?) ?? zoneId;
      final ts = (payload['timestamp'] as num?)?.toInt();
      if (ts != null) {
        timestamp = DateTime.fromMillisecondsSinceEpoch(ts);
      }
    }

    return GeofenceAlertEvent(
      eventId: eventId,
      uid: uid,
      senderName: senderName,
      fenceName: fenceName,
      action: action,
      lat: lat,
      lng: lng,
      timestamp: timestamp,
      distanceKm: distanceKm,
      radiusKm: radiusKm,
      zoneId: zoneId,
    );
  }
}
