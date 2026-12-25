import 'dart:convert';
import 'dart:math';

import 'package:cryptography/cryptography.dart';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sos_safe_family/data/models/disaster_session.dart';
import 'package:sos_safe_family/data/services/backend_api_client.dart';
import 'package:sos_safe_family/data/services/crypto_service.dart';

typedef DisasterKeyWrapper = Future<Map<String, String>> Function(
  Uint8List rawKey,
);

typedef DisasterKeyUnwrapper = Future<SecretKey?> Function({
  required String senderUid,
  required Map<String, dynamic> recipientKeys,
});

/// Dịch vụ **Chế độ Thiên tai (R4.3)** — Zero-Knowledge E2EE + Cache ngoại tuyến.
class DisasterModeService extends ChangeNotifier {
  DisasterModeService({
    required this.apiProvider,
    CryptoService? cryptoService,
    this.wrapSessionKeyForPeers,
    this.unwrapSessionKeyForSender,
  }) : _crypto = cryptoService ?? CryptoService();

  static const String _cachePrefix = 'disaster_mode_cache_v1_';

  final BackendApiClient? Function() apiProvider;
  final CryptoService _crypto;
  DisasterKeyWrapper? wrapSessionKeyForPeers;
  DisasterKeyUnwrapper? unwrapSessionKeyForSender;

  DisasterSession? _activeSession;
  List<DisasterCheckin> _checkins = const <DisasterCheckin>[];
  bool _isOfflineCached = false;
  bool _isDisposed = false;

  DisasterSession? get activeSession => _activeSession;
  List<DisasterCheckin> get checkins =>
      List<DisasterCheckin>.unmodifiable(_checkins);
  bool get isOfflineCached => _isOfflineCached;
  bool get isDisasterActive => _activeSession?.isActive ?? false;

  Uint8List _generateSessionKey32() {
    final rng = Random.secure();
    return Uint8List.fromList(List<int>.generate(32, (_) => rng.nextInt(256)));
  }

  /// Tải trạng thái thiên tai từ Backend; nếu mất mạng tự phục hồi từ cache cục bộ.
  Future<void> fetchStatus(String familyId) async {
    final cleanFamId = familyId.trim();
    if (cleanFamId.isEmpty) return;

    final api = apiProvider();
    if (api != null) {
      try {
        final resp = await api.get('/api/families/$cleanFamId/disaster');
        final rawSession = resp['activeSession'];
        DisasterSession? parsedSession;
        if (rawSession is Map) {
          parsedSession = await _decryptSession(
            DisasterSession.fromJson(Map<String, dynamic>.from(rawSession)),
          );
          if (parsedSession.meetingLat == null &&
              _activeSession?.id == parsedSession.id &&
              _activeSession?.meetingLat != null) {
            parsedSession = parsedSession.copyWith(
              meetingLat: _activeSession!.meetingLat,
              meetingLng: _activeSession!.meetingLng,
            );
          }
        }
        final rawCheckins = resp['checkins'];
        final parsedCheckins = <DisasterCheckin>[];
        if (rawCheckins is List) {
          for (final item in rawCheckins) {
            if (item is Map) {
              var c = await _decryptCheckin(
                DisasterCheckin.fromJson(Map<String, dynamic>.from(item)),
              );
              if (c.lat == null) {
                final existing = _checkins
                    .where((prev) => prev.userUid == c.userUid)
                    .firstOrNull;
                if (existing?.lat != null && existing?.lng != null) {
                  c = c.copyWith(lat: existing!.lat, lng: existing.lng);
                }
              }
              parsedCheckins.add(c);
            }
          }
        }
        _activeSession = parsedSession;
        _checkins = parsedCheckins;
        _isOfflineCached = false;
        await _saveCache(cleanFamId);
        if (!_isDisposed) notifyListeners();
        return;
      } catch (e) {
        debugPrint('[DisasterModeService] fetchStatus offline fallback: $e');
      }
    }

    await _loadCache(cleanFamId);
  }

  /// Kích hoạt Chế độ Thiên tai (chỉ Phụ huynh), mã hóa E2EE tọa độ Điểm hẹn.
  Future<DisasterSession> activateDisaster({
    required String familyId,
    required String title,
    required String disasterType,
    required String meetingPointName,
    double? meetingLat,
    double? meetingLng,
  }) async {
    final api = apiProvider();
    if (api == null) {
      throw StateError('Không có kết nối máy chủ để kích hoạt chế độ thiên tai.');
    }

    String? encryptedMeetingPoint;
    Map<String, String> recipientKeys = const <String, String>{};
    if (meetingLat != null && meetingLng != null) {
      final rawKey = _generateSessionKey32();
      encryptedMeetingPoint = await _crypto.encryptLocationPayload(
        lat: meetingLat,
        lng: meetingLng,
        key: SecretKey(rawKey),
        extra: <String, dynamic>{
          'name': meetingPointName.trim(),
          'type': 'meeting_point',
        },
      );
      recipientKeys =
          await wrapSessionKeyForPeers?.call(rawKey) ??
          const <String, String>{};
    }

    final resp = await api.post(
      '/api/families/$familyId/disaster/activate',
      <String, dynamic>{
        'title': title.trim(),
        'disasterType': disasterType.trim(),
        'meetingPointName': meetingPointName.trim(),
        'encryptedMeetingPoint': ?encryptedMeetingPoint,
        if (recipientKeys.isNotEmpty) 'recipientKeys': recipientKeys,
      },
    );
    final rawSession = resp['session'] ?? resp['activeSession'];
    var session = DisasterSession.fromJson(
      Map<String, dynamic>.from(rawSession as Map),
    );
    if (meetingLat != null && meetingLng != null) {
      session = session.copyWith(meetingLat: meetingLat, meetingLng: meetingLng);
    }
    _activeSession = session;
    _isOfflineCached = false;
    await _saveCache(familyId);
    if (!_isDisposed) notifyListeners();
    return session;
  }

  Future<void> resolveDisaster(String familyId) async {
    final api = apiProvider();
    if (api == null) return;
    await api.post('/api/families/$familyId/disaster/resolve', const {});
    _activeSession = null;
    _checkins = const <DisasterCheckin>[];
    _isOfflineCached = false;
    await _saveCache(familyId);
    if (!_isDisposed) notifyListeners();
  }

  /// Thành viên gửi check-in `"safe"` hoặc `"need_help"` kèm tọa độ mã hóa E2EE.
  Future<DisasterCheckin> checkIn({
    required String familyId,
    required String status,
    double? lat,
    double? lng,
    String? note,
  }) async {
    if (status != 'safe' && status != 'need_help') {
      throw ArgumentError.value(status, 'status', 'Chỉ chấp nhận safe | need_help');
    }
    final api = apiProvider();
    if (api == null) {
      throw StateError('Cần kết nối mạng để gửi trạng thái check-in thiên tai.');
    }

    String? encryptedLocation;
    Map<String, String> recipientKeys = const <String, String>{};
    if (lat != null && lng != null) {
      final rawKey = _generateSessionKey32();
      encryptedLocation = await _crypto.encryptLocationPayload(
        lat: lat,
        lng: lng,
        key: SecretKey(rawKey),
        extra: <String, dynamic>{'status': status, 'type': 'disaster_checkin'},
      );
      recipientKeys =
          await wrapSessionKeyForPeers?.call(rawKey) ??
          const <String, String>{};
    }

    final cleanNote = note?.trim();
    final resp = await api.post(
      '/api/families/$familyId/disaster/checkin',
      <String, dynamic>{
        'status': status,
        'encryptedLocation': ?encryptedLocation,
        if (recipientKeys.isNotEmpty) 'recipientKeys': recipientKeys,
        if (cleanNote != null && cleanNote.isNotEmpty) 'note': cleanNote,
      },
    );
    var checkin = DisasterCheckin.fromJson(
      Map<String, dynamic>.from(resp['checkin'] as Map),
    );
    if (lat != null && lng != null) {
      checkin = checkin.copyWith(lat: lat, lng: lng);
    }

    final updated = List<DisasterCheckin>.from(_checkins)
      ..removeWhere((c) => c.userUid == checkin.userUid)
      ..insert(0, checkin);
    _checkins = updated;
    _isOfflineCached = false;
    await _saveCache(familyId);
    if (!_isDisposed) notifyListeners();
    return checkin;
  }

  Future<DisasterSession> _decryptSession(DisasterSession s) async {
    if (s.meetingLat != null && s.meetingLng != null) return s;
    final enc = s.encryptedMeetingPoint;
    if (enc == null || enc.isEmpty || unwrapSessionKeyForSender == null) {
      return s;
    }
    try {
      final key = await unwrapSessionKeyForSender!(
        senderUid: s.createdByUid,
        recipientKeys: s.recipientKeys,
      );
      if (key == null) return s;
      final dec = await _crypto.decryptLocationPayload(
        encryptedBase64: enc,
        key: key,
      );
      final lat = (dec['lat'] as num?)?.toDouble();
      final lng = (dec['lng'] as num?)?.toDouble();
      return s.copyWith(meetingLat: lat, meetingLng: lng);
    } catch (_) {
      return s;
    }
  }

  Future<DisasterCheckin> _decryptCheckin(DisasterCheckin c) async {
    if (c.lat != null && c.lng != null) return c;
    final enc = c.encryptedLocation;
    if (enc == null || enc.isEmpty || unwrapSessionKeyForSender == null) {
      return c;
    }
    try {
      final key = await unwrapSessionKeyForSender!(
        senderUid: c.userUid,
        recipientKeys: c.recipientKeys,
      );
      if (key == null) return c;
      final dec = await _crypto.decryptLocationPayload(
        encryptedBase64: enc,
        key: key,
      );
      return c.copyWith(
        lat: (dec['lat'] as num?)?.toDouble(),
        lng: (dec['lng'] as num?)?.toDouble(),
      );
    } catch (_) {
      return c;
    }
  }

  Future<void> _saveCache(String familyId) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final payload = jsonEncode(<String, dynamic>{
        'session': _activeSession?.toJson(),
        'checkins': _checkins.map((c) => c.toJson()).toList(growable: false),
      });
      await prefs.setString('$_cachePrefix$familyId', payload);
    } catch (_) {}
  }

  Future<void> _loadCache(String familyId) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString('$_cachePrefix$familyId');
      if (raw == null || raw.isEmpty) return;
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return;
      final rawSession = decoded['session'];
      _activeSession = rawSession is Map
          ? DisasterSession.fromJson(Map<String, dynamic>.from(rawSession))
          : null;
      final rawCheckins = decoded['checkins'];
      _checkins = rawCheckins is List
          ? rawCheckins
                .whereType<Map<dynamic, dynamic>>()
                .map(
                  (m) => DisasterCheckin.fromJson(
                    Map<String, dynamic>.from(m),
                  ),
                )
                .toList(growable: false)
          : const <DisasterCheckin>[];
      _isOfflineCached = true;
      if (!_isDisposed) notifyListeners();
    } catch (_) {}
  }

  void clearSession() {
    _activeSession = null;
    _checkins = const <DisasterCheckin>[];
    _isOfflineCached = false;
    if (!_isDisposed) notifyListeners();
  }

  @override
  void dispose() {
    _isDisposed = true;
    super.dispose();
  }
}
