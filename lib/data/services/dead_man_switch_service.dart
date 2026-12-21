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
  });

  final String id;
  final String status; // armed | checked_in | triggered | cancelled
  final int durationSec;
  final int gracePeriodSec;
  final DateTime expiresAt;
  final String? triggeredSosId;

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

  factory DeadManTimerState.fromJson(Map<String, dynamic> json) {
    return DeadManTimerState(
      id: (json['id'] ?? '').toString(),
      status: (json['status'] ?? 'armed').toString(),
      durationSec: (json['durationSec'] as num?)?.toInt() ?? 900,
      gracePeriodSec: (json['gracePeriodSec'] as num?)?.toInt() ?? 60,
      expiresAt: DateTime.tryParse((json['expiresAt'] ?? '').toString()) ??
          DateTime.now(),
      triggeredSosId: json['triggeredSosId']?.toString(),
    );
  }

  Map<String, dynamic> toLocalCacheJson() => <String, dynamic>{
        'id': id,
        'status': status,
        'durationSec': durationSec,
        'gracePeriodSec': gracePeriodSec,
        'expiresAt': expiresAt.toIso8601String(),
        if (triggeredSosId != null) 'triggeredSosId': triggeredSosId,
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
    this.locationProvider,
    this.onForegroundSync,
    this.onGraceWindowWarning,
    this.onLocalExpiryFallback,
  }) : _crypto = cryptoService ?? CryptoService();

  static const String _prefsCacheKey = 'dead_man_switch_active_v1';

  final BackendApiClient? Function() _apiProvider;
  final BiometricService _biometricService;
  final DuressPinService _duressPinService;
  final CryptoService _crypto;

  DeadManRecipientKeyWrapper? wrapSessionKeyForPeers;
  DeadManLocationProvider? locationProvider;
  DeadManForegroundSync? onForegroundSync;
  DeadManGraceWarningCallback? onGraceWindowWarning;
  DeadManLocalExpiryCallback? onLocalExpiryFallback;

  DeadManTimerState? _activeTimer;
  Uint8List? _activeSessionKeyBytes;
  Map<String, String> _activeRecipientKeys = const <String, String>{};
  Timer? _countdownTicker;
  bool _graceWarningEmitted = false;
  bool _expiryFallbackDispatched = false;

  DeadManTimerState? get activeTimer => _activeTimer;
  bool get isArmed => _activeTimer?.isArmed ?? false;

  Duration get remainingDuration =>
      _activeTimer?.remainingAt(DateTime.now()) ?? Duration.zero;

  bool get isInGraceWindow =>
      _activeTimer?.isInGraceWindowAt(DateTime.now()) ?? false;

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
  }) async {
    final durationSec = duration.inSeconds;
    if (durationSec < 60 || durationSec > 86400) {
      throw ArgumentError('Thời lượng hẹn giờ phải từ 1 phút đến 24 giờ.');
    }

    final rawSessionKey = _generateSessionKey32();
    final secretKey = SecretKey(rawSessionKey);
    final recipientKeys =
        await wrapSessionKeyForPeers?.call(rawSessionKey) ?? <String, String>{};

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
      });
      final rawTimer = resp['timer'];
      if (rawTimer is! Map) {
        throw StateError('Backend trả về định dạng Dead Man Switch không hợp lệ.');
      }
      timer = DeadManTimerState.fromJson(Map<String, dynamic>.from(rawTimer));
    } else {
      timer = DeadManTimerState(
        id: 'dms_local_${DateTime.now().millisecondsSinceEpoch}',
        status: 'armed',
        durationSec: durationSec,
        gracePeriodSec: gracePeriod.inSeconds,
        expiresAt: DateTime.now().add(duration),
      );
    }

    _activeTimer = timer;
    _activeSessionKeyBytes = rawSessionKey;
    _activeRecipientKeys = Map<String, String>.from(recipientKeys);
    _graceWarningEmitted = false;
    _expiryFallbackDispatched = false;

    await _saveLocalCache(timer);
    _startTicker();
    unawaited(_syncForegroundSafe(true));
    notifyListeners();
    return timer;
  }

  /// Đồng bộ lại hẹn giờ đang `armed` từ Backend (hoặc cache cục bộ khi offline).
  Future<DeadManTimerState?> syncActiveTimer() async {
    final api = _apiProvider();
    if (api != null) {
      try {
        final resp = await api.get('/api/dead-man-switches/active');
        final raw = resp['timer'];
        if (raw is Map) {
          final loaded = DeadManTimerState.fromJson(Map<String, dynamic>.from(raw));
          if (loaded.isArmed) {
            _activeTimer = loaded;
            await _saveLocalCache(loaded);
            _startTicker();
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
            _startTicker();
            notifyListeners();
            return cached;
          }
        }
      }
    } catch (_) {}
    return _activeTimer;
  }

  /// Cập nhật vị trí mã hóa E2EE mới nhất lên Backend (`PATCH /:id/heartbeat`).
  Future<void> sendEncryptedHeartbeat({
    required double lat,
    required double lng,
  }) async {
    final timer = _activeTimer;
    final api = _apiProvider();
    if (timer == null || !timer.isArmed || api == null) return;

    final keyBytes = _activeSessionKeyBytes ?? _generateSessionKey32();
    final secretKey = SecretKey(keyBytes);
    final recipientKeys = _activeRecipientKeys.isNotEmpty
        ? _activeRecipientKeys
        : (await wrapSessionKeyForPeers?.call(keyBytes) ?? <String, String>{});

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
      },
    );
    final raw = resp['timer'];
    if (raw is Map) {
      _activeTimer = DeadManTimerState.fromJson(Map<String, dynamic>.from(raw));
      await _saveLocalCache(_activeTimer!);
      notifyListeners();
    }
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
        _activeTimer = DeadManTimerState.fromJson(Map<String, dynamic>.from(raw));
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

  void _startTicker() {
    _countdownTicker?.cancel();
    _countdownTicker = Timer.periodic(const Duration(seconds: 1), (_) {
      final timer = _activeTimer;
      if (timer == null || !timer.isArmed) {
        _countdownTicker?.cancel();
        return;
      }
      final now = DateTime.now();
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
              await onLocalExpiryFallback?.call(timer);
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
    _activeTimer = null;
    _activeSessionKeyBytes = null;
    _activeRecipientKeys = const <String, String>{};
    _graceWarningEmitted = false;
    _expiryFallbackDispatched = false;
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
    super.dispose();
  }
}
