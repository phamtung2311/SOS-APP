import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:cryptography/cryptography.dart';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sos_safe_family/data/services/backend_api_client.dart';
import 'package:sos_safe_family/data/services/biometric_service.dart';
import 'package:sos_safe_family/data/services/crypto_service.dart';
import 'package:sos_safe_family/data/services/duress_pin_service.dart';

DateTime? _parseOptionalDate(dynamic raw) {
  if (raw == null) return null;
  if (raw is DateTime) return raw;
  return DateTime.tryParse(raw.toString());
}

/// Trạng thái hẹn giờ Dead Man's Switch.
@immutable
class DeadManTimerState {
  const DeadManTimerState({
    required this.id,
    required this.status,
    required this.durationSec,
    required this.gracePeriodSec,
    required this.expiresAt,
    this.triggeredSosId,
    this.lastHeartbeatAt,
  });

  final String id;
  final String status; // armed | checked_in | triggered | cancelled
  final int durationSec;
  final int gracePeriodSec;
  final DateTime expiresAt;
  final String? triggeredSosId;
  final DateTime? lastHeartbeatAt;

  bool get isArmed => status == 'armed';

  Duration remainingAt(DateTime now) {
    final diff = expiresAt.difference(now);
    return diff.isNegative ? Duration.zero : diff;
  }

  bool isInGraceWindowAt(DateTime now) {
    if (!isArmed) return false;
    final secs = remainingAt(now).inSeconds;
    return secs > 0 && secs <= gracePeriodSec;
  }

  DeadManTimerState copyWith({
    String? id,
    String? status,
    int? durationSec,
    int? gracePeriodSec,
    DateTime? expiresAt,
    String? triggeredSosId,
    DateTime? lastHeartbeatAt,
  }) {
    return DeadManTimerState(
      id: id ?? this.id,
      status: status ?? this.status,
      durationSec: durationSec ?? this.durationSec,
      gracePeriodSec: gracePeriodSec ?? this.gracePeriodSec,
      expiresAt: expiresAt ?? this.expiresAt,
      triggeredSosId: triggeredSosId ?? this.triggeredSosId,
      lastHeartbeatAt: lastHeartbeatAt ?? this.lastHeartbeatAt,
    );
  }

  factory DeadManTimerState.fromJson(Map<String, dynamic> json) {
    return DeadManTimerState(
      id: (json['id'] ?? '').toString(),
      status: (json['status'] ?? 'armed').toString(),
      durationSec: (json['durationSec'] as num?)?.toInt() ?? 900,
      gracePeriodSec: (json['gracePeriodSec'] as num?)?.toInt() ?? 60,
      expiresAt:
          _parseOptionalDate(json['expiresAt'] ?? json['expires_at']) ??
          DateTime.now(),
      triggeredSosId:
          (json['triggeredSosId'] ?? json['triggered_sos_id'])?.toString(),
      lastHeartbeatAt: _parseOptionalDate(
        json['lastHeartbeatAt'] ?? json['last_heartbeat_at'],
      ),
    );
  }

  Map<String, dynamic> toLocalCacheJson() => <String, dynamic>{
        'id': id,
        'status': status,
        'durationSec': durationSec,
        'gracePeriodSec': gracePeriodSec,
        'expiresAt': expiresAt.toIso8601String(),
        if (triggeredSosId != null) 'triggeredSosId': triggeredSosId,
        if (lastHeartbeatAt != null)
          'lastHeartbeatAt': lastHeartbeatAt!.toIso8601String(),
      };
}

/// Callback bọc khóa phiên 32-byte AES-256 cho danh sách thành viên vòng tròn gia đình.
typedef DeadManRecipientKeyWrapper = Future<Map<String, String>> Function(
  Uint8List rawSessionKey,
);

/// Callback lấy vị trí GPS hiện tại (nếu có).
typedef DeadManLocationProvider = Future<(double, double)?> Function();

/// Callback bật/tắt dịch vụ chạy nền để duy trì nhịp heartbeat ổn định.
typedef DeadManForegroundSync = Future<void> Function(bool armed);

/// Callback khi bước vào vùng cảnh báo Grace Window (60 giây cuối).
typedef DeadManGraceWarningCallback = void Function(int remainingSeconds);

/// Callback khi đồng hồ đếm ngược chạm 0 trong lúc máy vẫn còn mạng (bổ sung âm thanh E2EE).
typedef DeadManLocalExpiryCallback = Future<void> Function(
  DeadManTimerState timer,
);

/// Callback đồng bộ lại danh sách sự kiện SOS từ server sau khi timer hết hạn.
typedef DeadManSosRefreshCallback = Future<void> Function();

/// Callback dự phòng ngoại tuyến (chỉ kích hoạt khi mất mạng và người dùng chủ động bật).
typedef DeadManOfflineSmsFallbackCallback = Future<void> Function(
  DeadManTimerState timer,
);

/// Dịch vụ quản lý **Dead Man's Switch (Công tắc Người Chết)** độc lập khỏi `AppState`.
///
/// Kiến trúc Hybrid Client + Server Watchdog:
/// - Trước khi bật, mã hóa E2EE tọa độ (`encryptedLocation`) và ghi chú (`encryptedNote`)
///   bằng khóa phiên 32-byte CSPRNG và bọc khóa cho người thân (`recipientKeys`).
/// - Ký gửi ciphertext lên Backend (`POST /api/dead-man-switches`); nếu máy bị đập hỏng
///   hoặc mất mạng, Server Watchdog tự động kích hoạt SOS Zero-Knowledge khi quá hạn.
/// - Hỗ trợ Duress PIN khi bị ép hủy hẹn giờ (`cancelTimerWithPin`).
class DeadManSwitchService extends ChangeNotifier {
  DeadManSwitchService({
    required this._apiProvider,
    required this._biometricService,
    required this._duressPinService,
    CryptoService? cryptoService,
    this.wrapSessionKeyForPeers,
    this.wrapTrustCircleKeysForPeers,
    this.locationProvider,
    this.onForegroundSync,
    this.onGraceWindowWarning,
    this.onLocalExpiryFallback,
    this.onRefreshSosEvents,
    this.onOfflineSmsFallback,
    this.isOfflineSmsEnabled,
    DateTime Function()? clock,
  }) : _crypto = cryptoService ?? CryptoService(),
       _clock = clock ?? DateTime.now;

  static const String _prefsCacheKey = 'dead_man_switch_active_v1';

  final BackendApiClient? Function() _apiProvider;
  final BiometricService _biometricService;
  final DuressPinService _duressPinService;
  final CryptoService _crypto;
  final DateTime Function() _clock;

  DeadManRecipientKeyWrapper? wrapSessionKeyForPeers;
  DeadManRecipientKeyWrapper? wrapTrustCircleKeysForPeers;
  DeadManLocationProvider? locationProvider;
  DeadManForegroundSync? onForegroundSync;
  DeadManGraceWarningCallback? onGraceWindowWarning;
  DeadManLocalExpiryCallback? onLocalExpiryFallback;
  DeadManSosRefreshCallback? onRefreshSosEvents;
  DeadManOfflineSmsFallbackCallback? onOfflineSmsFallback;
  bool Function()? isOfflineSmsEnabled;

  DeadManTimerState? _activeTimer;
  Uint8List? _activeSessionKeyBytes;
  Map<String, String> _activeRecipientKeys = const <String, String>{};
  Map<String, String> _activeTrustCircleKeys = const <String, String>{};
  Timer? _countdownTicker;
  Timer? _resyncTimer;
  bool _graceWarningEmitted = false;
  bool _expiryFallbackDispatched = false;
  DateTime? _lastHeartbeatSentAt;
  double? _lastHeartbeatLat;
  double? _lastHeartbeatLng;
  bool _heartbeatInFlight = false;

  DateTime _now() => _clock();

  DeadManTimerState? get activeTimer => _activeTimer;
  bool get isArmed => _activeTimer?.isArmed ?? false;

  Duration get remainingDuration =>
      _activeTimer?.remainingAt(_now()) ?? Duration.zero;

  bool get isInGraceWindow =>
      _activeTimer?.isInGraceWindowAt(_now()) ?? false;

  /// Sinh khóa phiên AES-256 32-byte bằng CSPRNG (Fail-Closed: tuyệt đối không dùng khóa cố định).
  Uint8List _generateSessionKey32() {
    final rng = Random.secure();
    return Uint8List.fromList(List<int>.generate(32, (_) => rng.nextInt(256)));
  }

  /// Mã hóa ghi chú hoàn cảnh thành chuỗi Base64 transport (`nonce[12] || mac[16] || ciphertext`).
  Future<String> _encryptNotePayload(
    String note,
    SecretKey sessionKey,
  ) async {
    final keyBytes = Uint8List.fromList(await sessionKey.extractBytes());
    final clearBytes = Uint8List.fromList(
      utf8.encode(
        jsonEncode(<String, dynamic>{
          'note': note,
          'type': 'dead_man_switch',
          'timestamp': DateTime.now().millisecondsSinceEpoch,
        }),
      ),
    );
    final payload = await _crypto.encryptMediaBytes(clearBytes, keyBytes);
    return base64Encode(payload.toTransportBytes());
  }

  /// Bật hẹn giờ Check-in an toàn mới (Zero-Knowledge E2EE).
  Future<DeadManTimerState> armTimer({
    required Duration duration,
    Duration gracePeriod = const Duration(seconds: 60),
    String? safetyNote,
    double? lat,
    double? lng,
    Map<String, String>? trustCircleKeys,
  }) async {
    final durationSec = duration.inSeconds;
    if (durationSec < 60 || durationSec > 86400) {
      throw ArgumentError('Thời lượng hẹn giờ phải từ 1 phút đến 24 giờ.');
    }

    final rawSessionKey = _generateSessionKey32();
    final secretKey = SecretKey(rawSessionKey);
    final recipientKeys =
        await wrapSessionKeyForPeers?.call(rawSessionKey) ?? <String, String>{};
    final effectiveTrustKeys =
        trustCircleKeys ??
        (await wrapTrustCircleKeysForPeers?.call(rawSessionKey) ??
            <String, String>{});

    double? effectiveLat = lat;
    double? effectiveLng = lng;
    if (effectiveLat == null || effectiveLng == null) {
      final pos = await locationProvider?.call();
      if (pos != null) {
        effectiveLat = pos.$1;
        effectiveLng = pos.$2;
      }
    }

    String? encryptedLocation;
    if (effectiveLat != null && effectiveLng != null) {
      encryptedLocation = await _crypto.encryptLocationPayload(
        lat: effectiveLat,
        lng: effectiveLng,
        key: secretKey,
        extra: const <String, dynamic>{'triggerSource': 'dead_man_switch'},
      );
    }

    String? encryptedNote;
    final cleanNote = safetyNote?.trim() ?? '';
    if (cleanNote.isNotEmpty) {
      encryptedNote = await _encryptNotePayload(cleanNote, secretKey);
    }

    final api = _apiProvider();
    late DeadManTimerState timer;
    if (api != null) {
      final resp = await api.post('/api/dead-man-switches', <String, dynamic>{
        'durationSec': durationSec,
        'gracePeriodSec': gracePeriod.inSeconds,
        'encryptedLocation': ?encryptedLocation,
        'encryptedNote': ?encryptedNote,
        'recipientKeys': recipientKeys,
        if (effectiveTrustKeys.isNotEmpty)
          'trustCircleKeys': effectiveTrustKeys,
      });
      final rawTimer = resp['timer'];
      if (rawTimer is! Map) {
        throw StateError('Backend trả về định dạng Dead Man Switch không hợp lệ.');
      }
      timer = DeadManTimerState.fromJson(Map<String, dynamic>.from(rawTimer));
      final serverNow = _parseOptionalDate(resp['serverNow']);
      if (serverNow != null) {
        final remaining = timer.expiresAt.difference(serverNow);
        timer = timer.copyWith(expiresAt: _now().add(remaining));
      }
    } else {
      timer = DeadManTimerState(
        id: 'dms_local_${_now().millisecondsSinceEpoch}',
        status: 'armed',
        durationSec: durationSec,
        gracePeriodSec: gracePeriod.inSeconds,
        expiresAt: _now().add(duration),
      );
    }

    _activeTimer = timer;
    _activeSessionKeyBytes = rawSessionKey;
    _activeRecipientKeys = Map<String, String>.from(recipientKeys);
    _activeTrustCircleKeys = Map<String, String>.from(effectiveTrustKeys);
    _graceWarningEmitted = false;
    _expiryFallbackDispatched = false;
    if (effectiveLat != null && effectiveLng != null) {
      _lastHeartbeatSentAt = _now();
      _lastHeartbeatLat = effectiveLat;
      _lastHeartbeatLng = effectiveLng;
    } else {
      _lastHeartbeatSentAt = null;
      _lastHeartbeatLat = null;
      _lastHeartbeatLng = null;
    }

    await _saveLocalCache(timer);
    _startTicker();
    unawaited(_syncForegroundSafe(true));
    notifyListeners();
    return timer;
  }

  /// Đồng bộ lại hẹn giờ đang `armed` từ Backend (hoặc cache cục bộ khi offline).
  Future<DeadManTimerState?> syncActiveTimer() async {
    _resyncTimer?.cancel();
    _resyncTimer = null;
    final api = _apiProvider();
    if (api != null) {
      try {
        final resp = await api.get('/api/dead-man-switches/active');
        final raw = resp['timer'];
        if (raw is Map) {
          var loaded = DeadManTimerState.fromJson(
            Map<String, dynamic>.from(raw),
          );
          if (loaded.isArmed) {
            final serverNow = _parseOptionalDate(resp['serverNow']);
            if (serverNow != null) {
              final remaining = loaded.expiresAt.difference(serverNow);
              loaded = loaded.copyWith(expiresAt: _now().add(remaining));
            }
            _activeTimer = loaded;
            _expiryFallbackDispatched = false;
            _graceWarningEmitted = loaded.isInGraceWindowAt(_now());
            await _saveLocalCache(loaded);
            _startTicker();
            unawaited(_syncForegroundSafe(true));
            notifyListeners();
            return loaded;
          }
        }
        await _clearActiveState();
        return null;
      } catch (e) {
        debugPrint('[DeadManSwitchService] syncActiveTimer network fallback: $e');
      }
    }

    // Fallback đọc cache cục bộ khi offline
    try {
      final prefs = await SharedPreferences.getInstance();
      final rawStr = prefs.getString(_prefsCacheKey);
      if (rawStr != null && rawStr.isNotEmpty) {
        final decoded = jsonDecode(rawStr);
        if (decoded is Map<String, dynamic>) {
          final cached = DeadManTimerState.fromJson(decoded);
          if (cached.isArmed) {
            _activeTimer = cached;
            _expiryFallbackDispatched = false;
            _graceWarningEmitted = cached.isInGraceWindowAt(_now());
            _startTicker();
            unawaited(_syncForegroundSafe(true));
            notifyListeners();
            return cached;
          }
        }
      }
    } catch (_) {}
    return _activeTimer;
  }

  /// Cập nhật vị trí mã hóa E2EE mới nhất lên Backend (`PATCH /:id/heartbeat`).
  /// Không làm gia hạn `expiresAt`.
  Future<void> sendEncryptedHeartbeat({
    required double lat,
    required double lng,
    Map<String, String>? trustCircleKeys,
  }) async {
    final timer = _activeTimer;
    final api = _apiProvider();
    if (timer == null || !timer.isArmed || api == null) return;

    final keyBytes = _activeSessionKeyBytes ?? _generateSessionKey32();
    final secretKey = SecretKey(keyBytes);
    final recipientKeys = _activeRecipientKeys.isNotEmpty
        ? _activeRecipientKeys
        : (await wrapSessionKeyForPeers?.call(keyBytes) ?? <String, String>{});
    final effectiveTrustKeys = (trustCircleKeys != null &&
            trustCircleKeys.isNotEmpty)
        ? trustCircleKeys
        : (_activeTrustCircleKeys.isNotEmpty
              ? _activeTrustCircleKeys
              : (await wrapTrustCircleKeysForPeers?.call(keyBytes) ??
                    <String, String>{}));
    _activeSessionKeyBytes ??= keyBytes;
    if (_activeRecipientKeys.isEmpty && recipientKeys.isNotEmpty) {
      _activeRecipientKeys = Map<String, String>.from(recipientKeys);
    }
    if (_activeTrustCircleKeys.isEmpty && effectiveTrustKeys.isNotEmpty) {
      _activeTrustCircleKeys = Map<String, String>.from(effectiveTrustKeys);
    }

    final encryptedLocation = await _crypto.encryptLocationPayload(
      lat: lat,
      lng: lng,
      key: secretKey,
      extra: const <String, dynamic>{'triggerSource': 'dead_man_switch'},
    );

    final resp = await api.patch(
      '/api/dead-man-switches/${timer.id}/heartbeat',
      <String, dynamic>{
        'encryptedLocation': encryptedLocation,
        if (recipientKeys.isNotEmpty) 'recipientKeys': recipientKeys,
        if (effectiveTrustKeys.isNotEmpty)
          'trustCircleKeys': effectiveTrustKeys,
      },
    );
    _lastHeartbeatSentAt = _now();
    _lastHeartbeatLat = lat;
    _lastHeartbeatLng = lng;
    final raw = resp['timer'];
    if (raw is Map) {
      final updated = DeadManTimerState.fromJson(
        Map<String, dynamic>.from(raw),
      );
      // Bảo toàn `expiresAt` hiện tại nếu backend không gia hạn (chỉ cập nhật lastHeartbeatAt).
      _activeTimer = updated.copyWith(expiresAt: timer.expiresAt);
      await _saveLocalCache(_activeTimer!);
      notifyListeners();
    }
  }

  /// Gửi heartbeat vị trí E2EE có điều tiết (mỗi >= 60s hoặc di chuyển >= 50m khi đang armed).
  Future<bool> sendEncryptedHeartbeatIfNeeded({
    required double lat,
    required double lng,
    Duration minInterval = const Duration(seconds: 60),
    double minDistanceMeters = 50.0,
  }) async {
    if (!isArmed || _apiProvider() == null || _heartbeatInFlight) {
      return false;
    }
    final now = _now();
    final elapsedDue =
        _lastHeartbeatSentAt == null ||
        now.difference(_lastHeartbeatSentAt!) >= minInterval;
    final movedEnough =
        _lastHeartbeatLat != null &&
        _lastHeartbeatLng != null &&
        _haversineMeters(_lastHeartbeatLat!, _lastHeartbeatLng!, lat, lng) >=
            minDistanceMeters;
    if (!elapsedDue && !movedEnough) {
      return false;
    }

    _heartbeatInFlight = true;
    try {
      await sendEncryptedHeartbeat(lat: lat, lng: lng);
      return true;
    } catch (e) {
      debugPrint('[DeadManSwitchService] throttled heartbeat skipped: $e');
      return false;
    } finally {
      _heartbeatInFlight = false;
    }
  }

  static double _haversineMeters(
    double lat1,
    double lng1,
    double lat2,
    double lng2,
  ) {
    const earthRadiusM = 6371000.0;
    final dLat = (lat2 - lat1) * pi / 180.0;
    final dLng = (lng2 - lng1) * pi / 180.0;
    final a =
        sin(dLat / 2) * sin(dLat / 2) +
        cos(lat1 * pi / 180.0) *
            cos(lat2 * pi / 180.0) *
            sin(dLng / 2) *
            sin(dLng / 2);
    final c = 2 * atan2(sqrt(a), sqrt(1 - a));
    return earthRadiusM * c;
  }

  /// Gia hạn thêm thời gian hẹn giờ (`POST /:id/extend`).
  Future<DeadManTimerState?> extendTimer(Duration extra) async {
    final timer = _activeTimer;
    if (timer == null || !timer.isArmed) return null;

    final api = _apiProvider();
    if (api != null) {
      final resp = await api.post(
        '/api/dead-man-switches/${timer.id}/extend',
        <String, dynamic>{'addSeconds': extra.inSeconds},
      );
      final raw = resp['timer'];
      if (raw is Map) {
        var updated = DeadManTimerState.fromJson(
          Map<String, dynamic>.from(raw),
        );
        final serverNow = _parseOptionalDate(resp['serverNow']);
        if (serverNow != null) {
          final remaining = updated.expiresAt.difference(serverNow);
          updated = updated.copyWith(expiresAt: _now().add(remaining));
        }
        _activeTimer = updated;
      }
    } else {
      _activeTimer = DeadManTimerState(
        id: timer.id,
        status: 'armed',
        durationSec: timer.durationSec + extra.inSeconds,
        gracePeriodSec: timer.gracePeriodSec,
        expiresAt: timer.expiresAt.add(extra),
      );
    }
    _graceWarningEmitted = false;
    _expiryFallbackDispatched = false;
    await _saveLocalCache(_activeTimer!);
    notifyListeners();
    return _activeTimer;
  }

  /// Xác nhận an toàn (Check-in). Hỗ trợ kiểm tra PIN + Duress PIN nếu truyền [pin].
  Future<PinVerificationOutcome> checkInSafe({String? pin}) async {
    final timer = _activeTimer;
    if (timer == null || !timer.isArmed) {
      return PinVerificationOutcome.normal;
    }

    if (pin != null) {
      final outcome = await _biometricService.verifyPinWithDuress(pin);
      if (outcome == PinVerificationOutcome.invalid) {
        return PinVerificationOutcome.invalid;
      }
      if (outcome == PinVerificationOutcome.duress) {
        await _executeCovertFakeCancel(timer);
        return PinVerificationOutcome.duress;
      }
    }

    final api = _apiProvider();
    if (api != null) {
      await api.post(
        '/api/dead-man-switches/${timer.id}/checkin',
        const <String, dynamic>{},
      );
    }
    await _clearActiveState();
    return PinVerificationOutcome.normal;
  }

  /// Hủy hẹn giờ yêu cầu mã PIN (tự động hỗ trợ Duress PIN ngụy trang).
  Future<PinVerificationOutcome> cancelTimerWithPin({
    required String pin,
  }) async {
    final timer = _activeTimer;
    if (timer == null || !timer.isArmed) {
      return PinVerificationOutcome.normal;
    }

    final outcome = await _biometricService.verifyPinWithDuress(pin);
    if (outcome == PinVerificationOutcome.invalid) {
      return PinVerificationOutcome.invalid;
    }

    if (outcome == PinVerificationOutcome.duress) {
      await _executeCovertFakeCancel(timer);
      return PinVerificationOutcome.duress;
    }

    final api = _apiProvider();
    if (api != null) {
      await api.post(
        '/api/dead-man-switches/${timer.id}/cancel',
        const <String, dynamic>{},
      );
    }
    await _clearActiveState();
    return PinVerificationOutcome.normal;
  }

  Future<void> _executeCovertFakeCancel(DeadManTimerState timer) async {
    // 1. Lập tức xóa bộ đếm trên UI để ngụy trang 100% như đã hủy xong
    await _clearActiveState();

    // 2. Âm thầm gửi lệnh duress-fake-cancel lên Backend + ghi âm ngầm + telemetry
    await _duressPinService.triggerCovertDuress(
      entryPoint: DuressEntryPoint.deadManCancel,
      deadManTimerId: timer.id,
    );
  }

  /// Gửi trực tiếp request `duress-fake-cancel` kèm vị trí E2EE mới nhất (dùng làm callback cho DuressPinService).
  Future<void> dispatchDuressFakeCancelToBackend(String timerId) async {
    final api = _apiProvider();
    if (api == null) return;

    final body = <String, dynamic>{};
    final pos = await locationProvider?.call();
    if (pos != null) {
      final keyBytes = _activeSessionKeyBytes ?? _generateSessionKey32();
      final encryptedLoc = await _crypto.encryptLocationPayload(
        lat: pos.$1,
        lng: pos.$2,
        key: SecretKey(keyBytes),
        extra: const <String, dynamic>{'triggerSource': 'duress_pin'},
      );
      body['encryptedLocation'] = encryptedLoc;
      if (_activeRecipientKeys.isNotEmpty) {
        body['recipientKeys'] = _activeRecipientKeys;
      }
    }

    await api.post('/api/dead-man-switches/$timerId/duress-fake-cancel', body);
  }

  /// Xử lý hết hạn cục bộ cho timer lưu trên server (tuyệt đối KHÔNG gọi `POST /api/sos-events` trùng).
  ///
  /// - Khi online: đồng bộ `/api/dead-man-switches/active` + `/api/sos-events`. Nếu server
  ///   cho biết đồng hồ thiết bị chạy nhanh (`expiresAt > serverNow`), tự lùi lại đúng phần dư.
  /// - Khi offline: chỉ kích hoạt nhánh SMS dự phòng opt-in (mặc định tắt / no-op).
  Future<void> handleServerBackedExpiry(DeadManTimerState timer) async {
    final api = _apiProvider();
    if (api == null) {
      if ((isOfflineSmsEnabled?.call() ?? false) &&
          onOfflineSmsFallback != null) {
        await onOfflineSmsFallback!(timer);
      }
      return;
    }

    try {
      final resp = await api.get('/api/dead-man-switches/active');
      final serverNow = _parseOptionalDate(resp['serverNow']) ?? _now();
      final raw = resp['timer'];

      try {
        if (onRefreshSosEvents != null) {
          await onRefreshSosEvents!();
        } else {
          await api.get('/api/sos-events');
        }
      } catch (e) {
        debugPrint('[DeadManSwitchService] Refresh SOS events error: $e');
      }

      if (raw is Map) {
        final serverTimer = DeadManTimerState.fromJson(
          Map<String, dynamic>.from(raw),
        );
        if (serverTimer.isArmed) {
          final remaining = serverTimer.expiresAt.difference(serverNow);
          if (remaining > Duration.zero) {
            final skewed = serverTimer.copyWith(
              expiresAt: _now().add(remaining),
            );
            _activeTimer = skewed;
            _expiryFallbackDispatched = false;
            _graceWarningEmitted = skewed.isInGraceWindowAt(_now());
            await _saveLocalCache(skewed);
            _startTicker();
            notifyListeners();
            return;
          }
          // Watchdog server chưa kịp quét ở giây ranh giới: hẹn đồng bộ lại sau 5s, không tạo SOS trùng.
          _resyncTimer?.cancel();
          _resyncTimer = Timer(const Duration(seconds: 5), () {
            unawaited(syncActiveTimer());
            unawaited(onRefreshSosEvents?.call());
          });
          return;
        }
      }

      await _clearActiveState();
    } on BackendApiException catch (e) {
      debugPrint('[DeadManSwitchService] Online expiry sync HTTP error: $e');
    } catch (e) {
      debugPrint('[DeadManSwitchService] Offline expiry fallback: $e');
      if ((isOfflineSmsEnabled?.call() ?? false) &&
          onOfflineSmsFallback != null) {
        await onOfflineSmsFallback!(timer);
      }
    }
  }

  /// Đặt lại trạng thái cục bộ (dùng khi đăng xuất) mà không hủy timer đang chạy trên server.
  Future<void> resetLocalSession() => _clearActiveState();

  void _startTicker() {
    _countdownTicker?.cancel();
    _countdownTicker = Timer.periodic(const Duration(seconds: 1), (_) {
      final timer = _activeTimer;
      if (timer == null || !timer.isArmed) {
        _countdownTicker?.cancel();
        return;
      }
      final now = _now();
      final rem = timer.remainingAt(now);

      if (!_graceWarningEmitted && timer.isInGraceWindowAt(now)) {
        _graceWarningEmitted = true;
        onGraceWindowWarning?.call(rem.inSeconds);
      }

      if (rem == Duration.zero && !_expiryFallbackDispatched) {
        _expiryFallbackDispatched = true;
        _countdownTicker?.cancel();
        unawaited(
          Future<void>(() async {
            try {
              if (onLocalExpiryFallback != null) {
                await onLocalExpiryFallback!(timer);
              } else {
                await handleServerBackedExpiry(timer);
              }
            } catch (e) {
              debugPrint('[DeadManSwitchService] Local expiry fallback error: $e');
            }
          }),
        );
      }
      notifyListeners();
    });
  }

  Future<void> _clearActiveState() async {
    _countdownTicker?.cancel();
    _countdownTicker = null;
    _resyncTimer?.cancel();
    _resyncTimer = null;
    _activeTimer = null;
    _activeSessionKeyBytes = null;
    _activeRecipientKeys = const <String, String>{};
    _activeTrustCircleKeys = const <String, String>{};
    _graceWarningEmitted = false;
    _expiryFallbackDispatched = false;
    _lastHeartbeatSentAt = null;
    _lastHeartbeatLat = null;
    _lastHeartbeatLng = null;
    await _clearLocalCache();
    unawaited(_syncForegroundSafe(false));
    notifyListeners();
  }

  Future<void> _syncForegroundSafe(bool armed) async {
    try {
      await onForegroundSync?.call(armed);
    } catch (_) {}
  }

  Future<void> _saveLocalCache(DeadManTimerState timer) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_prefsCacheKey, jsonEncode(timer.toLocalCacheJson()));
    } catch (_) {}
  }

  Future<void> _clearLocalCache() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(_prefsCacheKey);
    } catch (_) {}
  }

  @override
  void dispose() {
    _countdownTicker?.cancel();
    _resyncTimer?.cancel();
    super.dispose();
  }
}
