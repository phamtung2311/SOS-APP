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
    this.userId,
    this.triggeredSosId,
    this.lastHeartbeatAt,
  });

  final String id;
  final String status; // armed | checked_in | triggered | cancelled
  final int durationSec;
  final int gracePeriodSec;
  final DateTime expiresAt;
  final String? userId;
  final String? triggeredSosId;
  final DateTime? lastHeartbeatAt;

  bool get isArmed => status == 'armed';

  /// Chỉ `true` khi hẹn giờ đã được máy chủ xác nhận lưu trữ (không phải `dms_local_`).
  bool get isServerProtected =>
      id.trim().isNotEmpty && !id.trim().startsWith('dms_local_');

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
    String? userId,
    String? triggeredSosId,
    DateTime? lastHeartbeatAt,
  }) {
    return DeadManTimerState(
      id: id ?? this.id,
      status: status ?? this.status,
      durationSec: durationSec ?? this.durationSec,
      gracePeriodSec: gracePeriodSec ?? this.gracePeriodSec,
      expiresAt: expiresAt ?? this.expiresAt,
      userId: userId ?? this.userId,
      triggeredSosId: triggeredSosId ?? this.triggeredSosId,
      lastHeartbeatAt: lastHeartbeatAt ?? this.lastHeartbeatAt,
    );
  }

  factory DeadManTimerState.fromJson(Map<String, dynamic> json) {
    final rawUid = (json['userId'] ?? json['user_id'])?.toString().trim();
    return DeadManTimerState(
      id: (json['id'] ?? '').toString(),
      status: (json['status'] ?? 'armed').toString(),
      durationSec: (json['durationSec'] as num?)?.toInt() ?? 900,
      gracePeriodSec: (json['gracePeriodSec'] as num?)?.toInt() ?? 60,
      expiresAt:
          _parseOptionalDate(json['expiresAt'] ?? json['expires_at']) ??
          DateTime.now(),
      userId: (rawUid != null && rawUid.isNotEmpty) ? rawUid : null,
      triggeredSosId: (json['triggeredSosId'] ?? json['triggered_sos_id'])
          ?.toString(),
      lastHeartbeatAt: _parseOptionalDate(
        json['lastHeartbeatAt'] ?? json['last_heartbeat_at'],
      ),
    );
  }

  Map<String, dynamic> toLocalCacheJson({String? fallbackUserId}) {
    final effectiveUid = (userId ?? fallbackUserId)?.trim();
    return <String, dynamic>{
      'id': id,
      'status': status,
      'durationSec': durationSec,
      'gracePeriodSec': gracePeriodSec,
      'expiresAt': expiresAt.toIso8601String(),
      if (effectiveUid != null && effectiveUid.isNotEmpty)
        'userId': effectiveUid,
      if (triggeredSosId != null) 'triggeredSosId': triggeredSosId,
      if (lastHeartbeatAt != null)
        'lastHeartbeatAt': lastHeartbeatAt!.toIso8601String(),
    };
  }
}

/// Lỗi khi không thể đăng ký hẹn giờ Check-in an toàn lên máy chủ.
class DeadManRegistrationException implements Exception {
  const DeadManRegistrationException(this.message, {this.cause});

  final String message;
  final Object? cause;

  @override
  String toString() => message;
}

/// Lỗi nghiệp vụ/kết nối khi thao tác (xác nhận an toàn, gia hạn, hủy) trên phiên
/// hẹn giờ đã đăng ký với máy chủ. Luôn mang thông điệp tiếng Việt an toàn cho người dùng.
class DeadManOperationException implements Exception {
  const DeadManOperationException(
    this.message, {
    required this.code,
    this.reconciled = false,
    this.cause,
  });

  final String message;
  final String code;
  final bool reconciled;
  final Object? cause;

  bool get isTimerNoLongerArmed =>
      code == 'TIMER_NOT_ARMED' ||
      code == 'TIMER_TRIGGERED' ||
      code == 'EXPIRED_RESPONSE' ||
      code == 'ALREADY_CHECKED_IN' ||
      code == 'ALREADY_CANCELLED' ||
      code == 'NO_ACTIVE_TIMER';

  @override
  String toString() => message;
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
    this.currentUserUidProvider,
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

  static const String checkInFailedMessage =
      'Chưa thể xác nhận an toàn với máy chủ. Hẹn giờ có thể vẫn đang hoạt động. Vui lòng kiểm tra kết nối và thử lại.';
  static const String extendFailedMessage =
      'Chưa thể gia hạn với máy chủ. Vui lòng kiểm tra kết nối và thử lại.';
  static const String cancelFailedMessage =
      'Chưa thể hủy hẹn giờ với máy chủ. Hẹn giờ có thể vẫn đang hoạt động.';
  static const String timerTriggeredSosMessage =
      'Hẹn giờ đã quá hạn và hệ thống đã kích hoạt SOS.';
  static const String timerExpiredDuringOpMessage =
      'Hẹn giờ đã hết hạn hoặc đã kích hoạt cảnh báo SOS trên máy chủ.';
  static const String statusUnverifiedMessage =
      'Chưa thể xác minh trạng thái hẹn giờ với máy chủ. Vui lòng kiểm tra kết nối và thử lại.';
  static const String noActiveTimerMessage =
      'Không có hẹn giờ nào đang hoạt động.';
  static const String operationInProgressMessage =
      'Đang xử lý yêu cầu với máy chủ. Vui lòng đợi trong giây lát.';

  final BackendApiClient? Function() _apiProvider;
  final BiometricService _biometricService;
  final DuressPinService _duressPinService;
  final CryptoService _crypto;
  final DateTime Function() _clock;
  final String? Function()? currentUserUidProvider;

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
  int? _heartbeatInFlightEpoch;
  bool _operationInFlight = false;
  int _sessionEpoch = 0;

  // Trạng thái đối soát khi request tới server bị timeout/lỗi không chắc chắn kết quả.
  bool _needsServerReconciliation = false;
  String? _pendingReconcileTimerId;
  String? _pendingReconcileAction;
  int? _pendingReconcileBaseDurationSec;
  DateTime? _pendingReconcileBaseExpiresAt;
  String? _lastReconciledTimerId;
  String? _lastReconciledStatus;
  bool _isTimerServerVerified = true;

  DateTime _now() => _clock();

  bool get _hasAuthUidProvider => currentUserUidProvider != null;

  String? _currentUid() {
    final raw = currentUserUidProvider?.call()?.trim();
    return (raw != null && raw.isNotEmpty) ? raw : null;
  }

  bool _isSyncContextValid(int syncEpoch, String? syncUid) {
    if (_sessionEpoch != syncEpoch) return false;
    if (_hasAuthUidProvider) {
      final latestUid = _currentUid();
      if (latestUid == null || latestUid != syncUid) return false;
    }
    return true;
  }

  DeadManTimerState? get activeTimer => _activeTimer;
  bool get isArmed => _activeTimer?.isArmed ?? false;
  bool get isServerProtected => _activeTimer?.isServerProtected ?? false;
  bool get isServerVerified =>
      isArmed && isServerProtected && _isTimerServerVerified;
  bool get hasUnverifiedCachedTimer =>
      isArmed && isServerProtected && !_isTimerServerVerified;
  bool get isOperationInFlight => _operationInFlight;
  bool get needsServerReconciliation => _needsServerReconciliation;
  String? get lastReconciledTimerId => _lastReconciledTimerId;
  String? get lastReconciledStatus => _lastReconciledStatus;
  DateTime? get lastHeartbeatSentAt => _lastHeartbeatSentAt;
  double? get lastHeartbeatLat => _lastHeartbeatLat;
  double? get lastHeartbeatLng => _lastHeartbeatLng;

  bool _isSameArmedSession(String timerId, int epoch, {String? expectedUid}) {
    final current = _activeTimer;
    if (_sessionEpoch != epoch ||
        current == null ||
        !current.isArmed ||
        current.id != timerId) {
      return false;
    }
    if (_hasAuthUidProvider) {
      final latestUid = _currentUid();
      if (latestUid == null) return false;
      if (expectedUid != null && latestUid != expectedUid) return false;
      final timerUid = current.userId?.trim() ?? '';
      if (timerUid.isNotEmpty && timerUid != latestUid) return false;
    }
    return true;
  }

  void _markPendingReconciliation(DeadManTimerState timer, String action) {
    _needsServerReconciliation = true;
    _pendingReconcileTimerId = timer.id;
    _pendingReconcileAction = action;
    _pendingReconcileBaseDurationSec = timer.durationSec;
    _pendingReconcileBaseExpiresAt = timer.expiresAt;
  }

  void _clearPendingReconciliation() {
    _needsServerReconciliation = false;
    _pendingReconcileTimerId = null;
    _pendingReconcileAction = null;
    _pendingReconcileBaseDurationSec = null;
    _pendingReconcileBaseExpiresAt = null;
  }

  DeadManTimerState _applyServerClockCompensation(
    DeadManTimerState parsed,
    DateTime? serverNow,
  ) {
    if (serverNow == null) return parsed;
    final remaining = parsed.expiresAt.difference(serverNow);
    return parsed.copyWith(expiresAt: _now().add(remaining));
  }

  Duration get remainingDuration =>
      _activeTimer?.remainingAt(_now()) ?? Duration.zero;

  bool get isInGraceWindow => _activeTimer?.isInGraceWindowAt(_now()) ?? false;

  /// Sinh khóa phiên AES-256 32-byte bằng CSPRNG (Fail-Closed: tuyệt đối không dùng khóa cố định).
  Uint8List _generateSessionKey32() {
    final rng = Random.secure();
    return Uint8List.fromList(List<int>.generate(32, (_) => rng.nextInt(256)));
  }

  /// Mã hóa ghi chú hoàn cảnh thành chuỗi Base64 transport (`nonce[12] || mac[16] || ciphertext`).
  Future<String> _encryptNotePayload(String note, SecretKey sessionKey) async {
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
  ///
  /// Mặc định (`allowLocalFallback: false`) yêu cầu máy chủ xác nhận đăng ký thành công
  /// để tránh người dùng hiểu nhầm đã được bảo vệ khi mất mạng/tắt máy.
  Future<DeadManTimerState> armTimer({
    required Duration duration,
    Duration gracePeriod = const Duration(seconds: 60),
    String? safetyNote,
    double? lat,
    double? lng,
    Map<String, String>? trustCircleKeys,
    bool allowLocalFallback = false,
  }) async {
    final durationSec = duration.inSeconds;
    if (durationSec < 60 || durationSec > 86400) {
      throw ArgumentError('Thời lượng hẹn giờ phải từ 1 phút đến 24 giờ.');
    }

    const String offlineRegistrationMessage =
        'Chưa thể đăng ký hẹn giờ với máy chủ. Vui lòng kiểm tra kết nối Internet.';

    final startUid = _currentUid();
    final api = _apiProvider();
    if (api == null && !allowLocalFallback) {
      throw const DeadManRegistrationException(offlineRegistrationMessage);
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

    late DeadManTimerState timer;
    if (api != null) {
      try {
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
          throw const DeadManRegistrationException(offlineRegistrationMessage);
        }
        timer = DeadManTimerState.fromJson(Map<String, dynamic>.from(rawTimer));
        if (!timer.isServerProtected) {
          throw const DeadManRegistrationException(offlineRegistrationMessage);
        }
        final serverNow = _parseOptionalDate(resp['serverNow']);
        if (serverNow != null) {
          final remaining = timer.expiresAt.difference(serverNow);
          timer = timer.copyWith(expiresAt: _now().add(remaining));
        }
      } on BackendApiException {
        rethrow;
      } on DeadManRegistrationException {
        rethrow;
      } catch (e) {
        throw DeadManRegistrationException(
          offlineRegistrationMessage,
          cause: e,
        );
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

    final currentUid = _currentUid();
    if (_hasAuthUidProvider &&
        startUid != null &&
        currentUid != startUid) {
      // Tài khoản đã thay đổi trong lúc chờ phản hồi tạo hẹn giờ -> không ghi đè tài khoản mới.
      return timer;
    }
    if (timer.userId == null && currentUid != null) {
      timer = timer.copyWith(userId: currentUid);
    }

    _sessionEpoch++;
    final newEpoch = _sessionEpoch;
    _clearPendingReconciliation();
    _lastReconciledTimerId = null;
    _lastReconciledStatus = null;
    _isTimerServerVerified = timer.isServerProtected;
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

    await _saveLocalCache(
      timer,
      expectedEpoch: newEpoch,
      expectedUid: currentUid,
    );
    if (!_isSyncContextValid(newEpoch, currentUid)) {
      return timer;
    }
    _startTicker();
    unawaited(_syncForegroundSafe(true));
    notifyListeners();
    return timer;
  }

  /// Đọc phiên cache hợp lệ thuộc đúng tài khoản đang đăng nhập từ `SharedPreferences`.
  ///
  /// Quy tắc chặt chẽ khi có xác thực tài khoản (`currentUserUidProvider != null`):
  /// - Nếu UID hiện tại null hoặc rỗng: KHÔNG đọc/áp dụng cache và KHÔNG xóa cache.
  /// - Nếu đổi tài khoản trong lúc đọc cache: bỏ qua, không áp dụng cache của tài khoản cũ.
  /// - Từ chối hoàn toàn cache thiếu UID hoặc thuộc UID khác.
  /// - Khi không cấu hình provider (môi trường test cục bộ): giữ tương thích ngược.
  Future<DeadManTimerState?> _readCachedTimerForCurrentUser({
    String? expectedUid,
  }) async {
    final String? targetUid = _hasAuthUidProvider
        ? (expectedUid ?? _currentUid())
        : null;
    if (_hasAuthUidProvider && (targetUid == null || targetUid.isEmpty)) {
      return null;
    }

    try {
      final prefs = await SharedPreferences.getInstance();
      if (_hasAuthUidProvider) {
        final latestUid = _currentUid();
        if (latestUid == null || latestUid != targetUid) {
          return null;
        }
      }
      final rawStr = prefs.getString(_prefsCacheKey);
      if (rawStr == null || rawStr.isEmpty) return null;
      final decoded = jsonDecode(rawStr);
      if (decoded is! Map) return null;
      final map = Map<String, dynamic>.from(decoded);
      final cached = DeadManTimerState.fromJson(map);
      if (cached.id.trim().isEmpty || !cached.isArmed) return null;

      if (_hasAuthUidProvider) {
        final cachedUid = cached.userId?.trim() ?? '';
        if (cachedUid.isEmpty || cachedUid != targetUid) {
          return null;
        }
      }
      return cached;
    } catch (_) {
      return null;
    }
  }

  /// Đồng bộ lại hẹn giờ đang `armed` từ Backend, hỗ trợ đầy đủ khôi phục sau cold start.
  ///
  /// Trình tự an toàn:
  /// 1. Nếu đã cấu hình `currentUserUidProvider` nhưng UID chưa sẵn sàng (null/rỗng),
  ///    chưa áp dụng cache và KHÔNG xóa cache hợp lệ; chờ đồng bộ lại khi đã có UID.
  /// 2. Đọc phiên hợp lệ thuộc đúng tài khoản hiện tại từ RAM hoặc `SharedPreferences`.
  /// 3. Nếu online và `GET /api/dead-man-switches/active` trả về phiên `armed`,
  ///    ưu tiên tuyệt đối trạng thái hiện tại trên server.
  /// 4. Nếu `GET /active` trả về `null` nhưng có phiên server-backed hợp lệ (từ RAM hoặc cache),
  ///    đối soát chính xác theo `timerId` qua `GET /api/dead-man-switches/:id/status`:
  ///    - `armed`: khôi phục và xác minh theo server.
  ///    - `checked_in` / `cancelled`: dọn phiên cũ, không tạo SOS, không khôi phục đồng hồ.
  ///    - `triggered`: dọn phiên cũ và đồng bộ SOS (không tạo SOS trùng).
  ///    - `unknown` / lỗi mạng / không xác định: giữ nguyên dữ liệu để đối soát lại,
  ///      đánh dấu chưa xác minh (`isServerVerified == false`), KHÔNG xóa cache sớm.
  /// 5. Kiểm tra đổi tài khoản xuyên suốt mọi bước async để dữ liệu tài khoản cũ
  ///    tuyệt đối không ghi đè tài khoản mới.
  Future<DeadManTimerState?> syncActiveTimer() async {
    _resyncTimer?.cancel();
    _resyncTimer = null;

    final syncEpoch = _sessionEpoch;
    final currentUid = _currentUid();

    // Khi provider đã được cấu hình nhưng tài khoản chưa xác định:
    // không áp dụng cache cho UI/service và KHÔNG xóa cache hợp lệ trên đĩa.
    if (_hasAuthUidProvider && currentUid == null) {
      if (_activeTimer != null) {
        _clearInMemoryStateOnly();
      }
      return null;
    }

    // Bảo vệ chống rò rỉ phiên RAM nếu tài khoản hiện tại đã đổi.
    DeadManTimerState? ramTimer = _activeTimer;
    if (_hasAuthUidProvider &&
        ramTimer != null &&
        (ramTimer.userId == null || ramTimer.userId != currentUid)) {
      ramTimer = null;
    }

    // Đọc cache TRƯỚC khi quyết định xóa (quan trọng cho cold start khi RAM trống).
    DeadManTimerState? cachedTimer;
    if (ramTimer == null) {
      cachedTimer = await _readCachedTimerForCurrentUser(
        expectedUid: currentUid,
      );
      if (!_isSyncContextValid(syncEpoch, currentUid)) {
        return _activeTimer;
      }
    }

    final localCandidate = ramTimer ?? cachedTimer;
    final isColdStartServerCandidate =
        ramTimer == null &&
        cachedTimer != null &&
        cachedTimer.isServerProtected;

    final api = _apiProvider();
    if (api != null) {
      try {
        final resp = await api.get('/api/dead-man-switches/active');
        if (!_isSyncContextValid(syncEpoch, currentUid)) {
          return _activeTimer;
        }
        final raw = resp['timer'];
        if (raw is Map) {
          var loaded = DeadManTimerState.fromJson(
            Map<String, dynamic>.from(raw),
          );
          if (loaded.isArmed) {
            if (_hasAuthUidProvider &&
                loaded.userId != null &&
                loaded.userId != currentUid) {
              return _activeTimer;
            }
            final serverNow = _parseOptionalDate(resp['serverNow']);
            loaded = _applyServerClockCompensation(loaded, serverNow);
            if (loaded.userId == null && currentUid != null) {
              loaded = loaded.copyWith(userId: currentUid);
            }
            if (!_isSyncContextValid(syncEpoch, currentUid)) {
              return _activeTimer;
            }
            // A hoặc F: ưu tiên tuyệt đối phiên armed hiện tại trên server (kể cả khi cache còn phiên cũ A).
            _clearPendingReconciliation();
            _isTimerServerVerified = true;
            _activeTimer = loaded;
            _expiryFallbackDispatched = false;
            _graceWarningEmitted = loaded.isInGraceWindowAt(_now());
            await _saveLocalCache(
              loaded,
              expectedEpoch: syncEpoch,
              expectedUid: currentUid,
            );
            if (!_isSyncContextValid(syncEpoch, currentUid)) {
              return _activeTimer;
            }
            _startTicker();
            unawaited(_syncForegroundSafe(true));
            notifyListeners();
            return loaded;
          }
        }

        // Bảo toàn phiên local hợp lệ (dms_local_) nếu người dùng đang chạy chế độ cục bộ.
        if (localCandidate != null && !localCandidate.isServerProtected) {
          if (_activeTimer == null) {
            _activeTimer = localCandidate;
            _isTimerServerVerified = false;
            _expiryFallbackDispatched = false;
            _graceWarningEmitted = localCandidate.isInGraceWindowAt(_now());
            _startTicker();
            unawaited(_syncForegroundSafe(true));
            notifyListeners();
          }
          return _activeTimer;
        }

        // Nếu có phiên server-backed (từ RAM hoặc từ cache sau cold start),
        // bắt buộc đối soát chính xác theo timerId qua GET /:id/status trước khi xóa cache.
        if (localCandidate != null && localCandidate.isServerProtected) {
          final lookup = await _fetchExactTimerStatus(api, localCandidate.id);
          if (!_isSyncContextValid(syncEpoch, currentUid)) {
            return _activeTimer;
          }
          switch (lookup.kind) {
            case _ServerTimerLookupKind.armed:
              var serverTimer = lookup.timer!;
              if (_hasAuthUidProvider &&
                  serverTimer.userId != null &&
                  serverTimer.userId != currentUid) {
                return _activeTimer;
              }
              if (serverTimer.userId == null && currentUid != null) {
                serverTimer = serverTimer.copyWith(userId: currentUid);
              }
              _clearPendingReconciliation();
              _isTimerServerVerified = true;
              _activeTimer = serverTimer;
              _expiryFallbackDispatched = false;
              _graceWarningEmitted = serverTimer.isInGraceWindowAt(_now());
              await _saveLocalCache(
                serverTimer,
                expectedEpoch: syncEpoch,
                expectedUid: currentUid,
              );
              if (!_isSyncContextValid(syncEpoch, currentUid)) {
                return _activeTimer;
              }
              _startTicker();
              unawaited(_syncForegroundSafe(true));
              notifyListeners();
              return serverTimer;
            case _ServerTimerLookupKind.triggered:
              // D. Quá hạn thông thường -> dọn phiên cũ, đồng bộ SOS, không tạo SOS trùng.
              _lastReconciledTimerId = localCandidate.id;
              _lastReconciledStatus = 'triggered';
              await _clearActiveState(onlyClearCacheForUid: currentUid);
              unawaited(onRefreshSosEvents?.call());
              return null;
            case _ServerTimerLookupKind.checkedIn:
              // B. Đã check-in -> dọn phiên cũ, không tạo SOS, không khôi phục đồng hồ.
              _lastReconciledTimerId = localCandidate.id;
              _lastReconciledStatus = 'checked_in';
              await _clearActiveState(onlyClearCacheForUid: currentUid);
              return null;
            case _ServerTimerLookupKind.cancelled:
              // C. Đã hủy (bao gồm ngụy trang Duress PIN) -> dọn phiên cũ, không tạo SOS.
              _lastReconciledTimerId = localCandidate.id;
              _lastReconciledStatus = 'cancelled';
              await _clearActiveState(onlyClearCacheForUid: currentUid);
              return null;
            case _ServerTimerLookupKind.notFound:
            case _ServerTimerLookupKind.unknown:
              // E. Chưa xác định được trạng thái -> KHÔNG xóa cache sớm, không suy diễn thành công.
              _lastReconciledTimerId = localCandidate.id;
              _lastReconciledStatus = 'unknown';
              _isTimerServerVerified = false;
              if (!_needsServerReconciliation) {
                _markPendingReconciliation(
                  localCandidate,
                  isColdStartServerCandidate ? 'cold_start_sync' : 'sync',
                );
              }
              if (_activeTimer == null) {
                _activeTimer = localCandidate;
                _expiryFallbackDispatched =
                    localCandidate.remainingAt(_now()) == Duration.zero;
                _graceWarningEmitted = localCandidate.isInGraceWindowAt(_now());
              }
              notifyListeners();
              return _activeTimer;
          }
        }

        // Không có phiên hợp lệ cho tài khoản hiện tại trong RAM hay cache.
        // Nếu RAM từng giữ phiên của tài khoản khác, chỉ xóa RAM và tuyệt đối không xóa cache đĩa của tài khoản kia.
        if (_activeTimer != null) {
          if (_hasAuthUidProvider &&
              (_activeTimer!.userId == null ||
                  _activeTimer!.userId != currentUid)) {
            _clearInMemoryStateOnly();
          } else {
            await _clearActiveState(onlyClearCacheForUid: currentUid);
          }
        }
        return null;
      } catch (e) {
        debugPrint(
          '[DeadManSwitchService] syncActiveTimer network fallback: $e',
        );
      }
    }

    // E. Offline hoặc lỗi mạng khi khởi động / đồng bộ:
    // Bảo toàn cache hợp lệ của đúng tài khoản để đối soát lại khi có mạng,
    // đánh dấu rõ chưa được server xác nhận (`isServerVerified == false`) khi khôi phục từ cache.
    if (!_isSyncContextValid(syncEpoch, currentUid)) {
      return _activeTimer;
    }
    if (ramTimer == null && localCandidate != null && localCandidate.isArmed) {
      _activeTimer = localCandidate;
      _isTimerServerVerified = false;
      if (localCandidate.isServerProtected && !_needsServerReconciliation) {
        _markPendingReconciliation(localCandidate, 'cold_start_sync');
      }
      final alreadyZero = localCandidate.remainingAt(_now()) == Duration.zero;
      _expiryFallbackDispatched = alreadyZero;
      _graceWarningEmitted = localCandidate.isInGraceWindowAt(_now());
      if (!alreadyZero) {
        _startTicker();
      }
      unawaited(_syncForegroundSafe(true));
      notifyListeners();
      return localCandidate;
    }
    if (ramTimer == null && _activeTimer != null) {
      // Tài khoản đã đổi trong lúc offline -> không giữ phiên RAM của tài khoản cũ, không xóa cache của tài khoản cũ.
      _clearInMemoryStateOnly();
    }
    return _activeTimer;
  }

  /// Cập nhật vị trí mã hóa E2EE mới nhất lên Backend (`PATCH /:id/heartbeat`).
  /// Không làm gia hạn `expiresAt` và tuyệt đối không cho phép phản hồi muộn
  /// hồi sinh phiên đã kết thúc, ghi đè phiên mới, hoặc khôi phục `expiresAt` cũ.
  Future<void> sendEncryptedHeartbeat({
    required double lat,
    required double lng,
    Map<String, String>? trustCircleKeys,
  }) async {
    final timer = _activeTimer;
    final api = _apiProvider();
    if (timer == null ||
        !timer.isArmed ||
        !timer.isServerProtected ||
        api == null) {
      return;
    }

    final capturedTimerId = timer.id;
    final capturedEpoch = _sessionEpoch;

    final keyBytes = _activeSessionKeyBytes ?? _generateSessionKey32();
    final secretKey = SecretKey(keyBytes);
    final recipientKeys = _activeRecipientKeys.isNotEmpty
        ? _activeRecipientKeys
        : (await wrapSessionKeyForPeers?.call(keyBytes) ?? <String, String>{});
    if (!_isSameArmedSession(capturedTimerId, capturedEpoch)) return;

    final effectiveTrustKeys =
        (trustCircleKeys != null && trustCircleKeys.isNotEmpty)
        ? trustCircleKeys
        : (_activeTrustCircleKeys.isNotEmpty
              ? _activeTrustCircleKeys
              : (await wrapTrustCircleKeysForPeers?.call(keyBytes) ??
                    <String, String>{}));
    if (!_isSameArmedSession(capturedTimerId, capturedEpoch)) return;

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
    if (!_isSameArmedSession(capturedTimerId, capturedEpoch)) return;

    final resp = await api.patch(
      '/api/dead-man-switches/$capturedTimerId/heartbeat',
      <String, dynamic>{
        'encryptedLocation': encryptedLocation,
        if (recipientKeys.isNotEmpty) 'recipientKeys': recipientKeys,
        if (effectiveTrustKeys.isNotEmpty)
          'trustCircleKeys': effectiveTrustKeys,
      },
    );

    // Kiểm tra lại sau khi await: nếu phiên đã hủy/kết thúc hoặc đổi sang phiên mới -> bỏ qua hoàn toàn.
    if (!_isSameArmedSession(capturedTimerId, capturedEpoch)) return;

    final raw = resp['timer'];
    DateTime? parsedHeartbeatAt;
    if (raw is Map) {
      final rawMap = Map<String, dynamic>.from(raw);
      final updated = DeadManTimerState.fromJson(rawMap);
      final rawStatus = (rawMap['status']?.toString() ?? 'armed').trim();
      if ((updated.id.isNotEmpty && updated.id != capturedTimerId) ||
          rawStatus != 'armed') {
        return;
      }
      parsedHeartbeatAt = updated.lastHeartbeatAt;
    }

    if (!_isSameArmedSession(capturedTimerId, capturedEpoch)) return;

    final liveTimer = _activeTimer!;
    final heartbeatTime = parsedHeartbeatAt ?? _now();
    _lastHeartbeatSentAt = _now();
    _lastHeartbeatLat = lat;
    _lastHeartbeatLng = lng;
    // Chỉ cập nhật `lastHeartbeatAt` trên phiên HIỆN TẠI, bảo toàn `expiresAt` & `durationSec` mới nhất.
    final nextTimer = liveTimer.copyWith(lastHeartbeatAt: heartbeatTime);
    _activeTimer = nextTimer;
    await _saveLocalCache(nextTimer, expectedEpoch: capturedEpoch);
    if (!_isSameArmedSession(capturedTimerId, capturedEpoch)) return;
    notifyListeners();
  }

  /// Gửi heartbeat vị trí E2EE có điều tiết (mỗi >= 60s hoặc di chuyển >= 50m khi đang armed).
  Future<bool> sendEncryptedHeartbeatIfNeeded({
    required double lat,
    required double lng,
    Duration minInterval = const Duration(seconds: 60),
    double minDistanceMeters = 50.0,
  }) async {
    final timer = _activeTimer;
    if (timer == null ||
        !timer.isArmed ||
        !timer.isServerProtected ||
        _apiProvider() == null ||
        _heartbeatInFlightEpoch == _sessionEpoch) {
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

    final capturedEpoch = _sessionEpoch;
    _heartbeatInFlightEpoch = capturedEpoch;
    try {
      await sendEncryptedHeartbeat(lat: lat, lng: lng);
      return _sessionEpoch == capturedEpoch;
    } catch (e) {
      debugPrint('[DeadManSwitchService] throttled heartbeat skipped: $e');
      return false;
    } finally {
      if (_heartbeatInFlightEpoch == capturedEpoch) {
        _heartbeatInFlightEpoch = null;
      }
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

  bool _isUncertainServerError(BackendApiException e) {
    return e.statusCode == 0 || e.statusCode == 408 || e.statusCode >= 500;
  }

  bool _isNoLongerArmedError(BackendApiException e) {
    return e.statusCode == 409 ||
        e.statusCode == 404 ||
        e.code == 'TIMER_NOT_ARMED' ||
        e.code == 'NOT_FOUND';
  }

  /// Đối soát chính xác trạng thái cuối cùng của một `timerId` cụ thể từ backend
  /// qua `GET /api/dead-man-switches/:id/status`.
  ///
  /// Tuyệt đối KHÔNG suy diễn `checked_in` hay `cancelled` chỉ vì `GET /active` trả về `null`.
  Future<({_ServerTimerLookupKind kind, DeadManTimerState? timer})>
  _fetchExactTimerStatus(BackendApiClient api, String expectedTimerId) async {
    final cleanId = expectedTimerId.trim();
    if (cleanId.isEmpty) {
      return (kind: _ServerTimerLookupKind.unknown, timer: null);
    }
    try {
      final resp = await api.get('/api/dead-man-switches/$cleanId/status');
      final raw = resp['timer'];
      if (raw is! Map) {
        return (kind: _ServerTimerLookupKind.unknown, timer: null);
      }
      final rawMap = Map<String, dynamic>.from(raw);
      final returnedId = (rawMap['id'] ?? '').toString().trim();
      if (returnedId.isEmpty || returnedId != cleanId) {
        return (kind: _ServerTimerLookupKind.unknown, timer: null);
      }
      final rawStatus = (rawMap['status'] ?? '').toString().trim();
      final parsed = DeadManTimerState.fromJson(rawMap);
      switch (rawStatus) {
        case 'armed':
          final parsedExpires = _parseOptionalDate(
            rawMap['expiresAt'] ?? rawMap['expires_at'],
          );
          if (parsedExpires == null) {
            return (kind: _ServerTimerLookupKind.unknown, timer: null);
          }
          final serverNow = _parseOptionalDate(resp['serverNow']);
          return (
            kind: _ServerTimerLookupKind.armed,
            timer: _applyServerClockCompensation(parsed, serverNow),
          );
        case 'checked_in':
          return (kind: _ServerTimerLookupKind.checkedIn, timer: parsed);
        case 'cancelled':
          return (kind: _ServerTimerLookupKind.cancelled, timer: parsed);
        case 'triggered':
          return (kind: _ServerTimerLookupKind.triggered, timer: parsed);
        default:
          return (kind: _ServerTimerLookupKind.unknown, timer: null);
      }
    } on BackendApiException catch (e) {
      if (e.statusCode == 404 || e.code == 'NOT_FOUND') {
        return (kind: _ServerTimerLookupKind.notFound, timer: null);
      }
      return (kind: _ServerTimerLookupKind.unknown, timer: null);
    } catch (_) {
      return (kind: _ServerTimerLookupKind.unknown, timer: null);
    }
  }

  /// Khi POST trả về 409/404 (`TIMER_NOT_ARMED`), đối soát thêm theo `timerId` để phân biệt
  /// trường hợp đã `triggered` (quá hạn phát SOS) và thông báo đúng cho người dùng.
  Future<DeadManOperationException> _handleNoLongerArmedConflict(
    BackendApiClient api,
    String expectedTimerId,
    BackendApiException cause,
  ) async {
    final lookup = await _fetchExactTimerStatus(api, expectedTimerId);
    await _clearActiveState();
    unawaited(onRefreshSosEvents?.call());
    if (lookup.kind == _ServerTimerLookupKind.triggered) {
      _lastReconciledTimerId = expectedTimerId;
      _lastReconciledStatus = 'triggered';
      return DeadManOperationException(
        timerTriggeredSosMessage,
        code: 'TIMER_TRIGGERED',
        reconciled: true,
        cause: cause,
      );
    }
    return DeadManOperationException(
      timerExpiredDuringOpMessage,
      code: 'TIMER_NOT_ARMED',
      reconciled: true,
      cause: cause,
    );
  }

  /// Gia hạn thêm thời gian hẹn giờ (`POST /:id/extend`).
  ///
  /// Với phiên server-backed: CHỈ cập nhật `expiresAt` sau khi máy chủ xác nhận hợp lệ
  /// (khớp ID, trạng thái `armed`, thời hạn hợp lệ). Không bao giờ tự cộng cục bộ khi mất mạng.
  Future<DeadManTimerState?> extendTimer(Duration extra) async {
    final timer = _activeTimer;
    if (timer == null || !timer.isArmed) return null;

    if (extra.inSeconds < 60 || extra.inSeconds > 43200) {
      throw ArgumentError('Thời gian gia hạn phải từ 1 phút đến 12 giờ.');
    }

    // Phiên cục bộ hợp lệ (dms_local_) cho phép gia hạn cục bộ.
    if (!timer.isServerProtected) {
      _activeTimer = DeadManTimerState(
        id: timer.id,
        status: 'armed',
        durationSec: timer.durationSec + extra.inSeconds,
        gracePeriodSec: timer.gracePeriodSec,
        expiresAt: timer.expiresAt.add(extra),
      );
      _graceWarningEmitted = _activeTimer!.isInGraceWindowAt(_now());
      _expiryFallbackDispatched = false;
      await _saveLocalCache(_activeTimer!);
      notifyListeners();
      return _activeTimer;
    }

    if (_operationInFlight) {
      throw const DeadManOperationException(
        operationInProgressMessage,
        code: 'IN_PROGRESS',
      );
    }

    _operationInFlight = true;
    notifyListeners();
    try {
      final api = _apiProvider();
      if (api == null) {
        throw const DeadManOperationException(
          extendFailedMessage,
          code: 'OFFLINE',
        );
      }

      var currentTimer = _activeTimer;
      if (currentTimer == null ||
          !currentTimer.isArmed ||
          currentTimer.id != timer.id) {
        throw const DeadManOperationException(
          timerExpiredDuringOpMessage,
          code: 'TIMER_NOT_ARMED',
          reconciled: true,
        );
      }

      // Nếu thao tác trước đó chưa rõ kết quả -> đối soát chính xác theo timerId trước để tránh cộng 2 lần.
      if (_needsServerReconciliation &&
          _pendingReconcileTimerId == currentTimer.id) {
        final pendingAction = _pendingReconcileAction;
        final prevBaseDuration =
            _pendingReconcileBaseDurationSec ?? currentTimer.durationSec;
        final prevBaseExpires =
            _pendingReconcileBaseExpiresAt ?? currentTimer.expiresAt;
        final lookup = await _fetchExactTimerStatus(api, currentTimer.id);

        switch (lookup.kind) {
          case _ServerTimerLookupKind.armed:
            final serverTimer = lookup.timer!;
            final alreadyExtended =
                pendingAction == 'extend' &&
                (serverTimer.durationSec > prevBaseDuration ||
                    serverTimer.expiresAt.isAfter(
                      prevBaseExpires.add(const Duration(seconds: 30)),
                    ));
            _clearPendingReconciliation();
            _isTimerServerVerified = true;
            _activeTimer = serverTimer;
            _graceWarningEmitted = serverTimer.isInGraceWindowAt(_now());
            _expiryFallbackDispatched = false;
            await _saveLocalCache(serverTimer, expectedEpoch: _sessionEpoch);
            notifyListeners();
            if (alreadyExtended) {
              return serverTimer;
            }
            currentTimer = serverTimer;
            break;
          case _ServerTimerLookupKind.triggered:
            _lastReconciledTimerId = currentTimer.id;
            _lastReconciledStatus = 'triggered';
            await _clearActiveState();
            unawaited(onRefreshSosEvents?.call());
            throw const DeadManOperationException(
              timerTriggeredSosMessage,
              code: 'TIMER_TRIGGERED',
              reconciled: true,
            );
          case _ServerTimerLookupKind.checkedIn:
            _lastReconciledTimerId = currentTimer.id;
            _lastReconciledStatus = 'checked_in';
            await _clearActiveState();
            throw const DeadManOperationException(
              timerExpiredDuringOpMessage,
              code: 'ALREADY_CHECKED_IN',
              reconciled: true,
            );
          case _ServerTimerLookupKind.cancelled:
            _lastReconciledTimerId = currentTimer.id;
            _lastReconciledStatus = 'cancelled';
            await _clearActiveState();
            throw const DeadManOperationException(
              timerExpiredDuringOpMessage,
              code: 'ALREADY_CANCELLED',
              reconciled: true,
            );
          case _ServerTimerLookupKind.notFound:
          case _ServerTimerLookupKind.unknown:
            // Không xác định được trạng thái -> giữ nguyên phiên & cờ đối soát, không gửi POST trùng.
            throw const DeadManOperationException(
              extendFailedMessage,
              code: 'RECONCILE_UNVERIFIED',
            );
        }
      }

      final opEpoch = _sessionEpoch;
      final expectedId = currentTimer.id;
      final baseDurationSec = currentTimer.durationSec;
      final baseExpiresAt = currentTimer.expiresAt;

      final Map<String, dynamic> resp;
      try {
        resp = await api.post(
          '/api/dead-man-switches/$expectedId/extend',
          <String, dynamic>{'addSeconds': extra.inSeconds},
        );
      } on BackendApiException catch (e) {
        if (_isNoLongerArmedError(e)) {
          throw await _handleNoLongerArmedConflict(api, expectedId, e);
        }
        if (_isUncertainServerError(e)) {
          _markPendingReconciliation(currentTimer, 'extend');
        }
        throw DeadManOperationException(
          extendFailedMessage,
          code: _isUncertainServerError(e) ? 'SERVER_ERROR' : 'API_ERROR',
          cause: e,
        );
      } catch (e) {
        _markPendingReconciliation(currentTimer, 'extend');
        throw DeadManOperationException(
          extendFailedMessage,
          code: 'NETWORK_ERROR',
          cause: e,
        );
      }

      // Không cho phép phản hồi cũ làm sống lại phiên đã hết hạn / đã kích hoạt / đã đổi.
      if (_sessionEpoch != opEpoch ||
          _activeTimer == null ||
          _activeTimer!.id != expectedId ||
          !_activeTimer!.isArmed) {
        throw const DeadManOperationException(
          timerExpiredDuringOpMessage,
          code: 'TIMER_NOT_ARMED',
          reconciled: true,
        );
      }

      final raw = resp['timer'];
      if (raw is! Map) {
        throw const DeadManOperationException(
          extendFailedMessage,
          code: 'INVALID_RESPONSE',
        );
      }
      final rawMap = Map<String, dynamic>.from(raw);
      final parsedExpiresAt = _parseOptionalDate(
        rawMap['expiresAt'] ?? rawMap['expires_at'],
      );
      if (parsedExpiresAt == null) {
        throw const DeadManOperationException(
          extendFailedMessage,
          code: 'INVALID_RESPONSE',
        );
      }

      final updated = DeadManTimerState.fromJson(rawMap);
      if (updated.id != expectedId) {
        throw const DeadManOperationException(
          extendFailedMessage,
          code: 'INVALID_RESPONSE',
        );
      }
      if (!updated.isArmed) {
        await _clearActiveState();
        unawaited(onRefreshSosEvents?.call());
        throw const DeadManOperationException(
          timerExpiredDuringOpMessage,
          code: 'TIMER_NOT_ARMED',
          reconciled: true,
        );
      }

      final serverNow = _parseOptionalDate(resp['serverNow']);
      final DateTime effectiveExpiresAt;
      if (serverNow != null) {
        final remaining = parsedExpiresAt.difference(serverNow);
        if (remaining <= Duration.zero) {
          await _clearActiveState();
          unawaited(onRefreshSosEvents?.call());
          throw const DeadManOperationException(
            timerExpiredDuringOpMessage,
            code: 'EXPIRED_RESPONSE',
            reconciled: true,
          );
        }
        effectiveExpiresAt = _now().add(remaining);
      } else {
        if (!parsedExpiresAt.isAfter(_now())) {
          await _clearActiveState();
          unawaited(onRefreshSosEvents?.call());
          throw const DeadManOperationException(
            timerExpiredDuringOpMessage,
            code: 'EXPIRED_RESPONSE',
            reconciled: true,
          );
        }
        effectiveExpiresAt = parsedExpiresAt;
      }

      final hasExtended =
          updated.durationSec > baseDurationSec ||
          effectiveExpiresAt.isAfter(baseExpiresAt);
      if (!hasExtended || updated.durationSec < baseDurationSec) {
        throw const DeadManOperationException(
          extendFailedMessage,
          code: 'INVALID_RESPONSE',
        );
      }

      final committed = updated.copyWith(expiresAt: effectiveExpiresAt);
      _clearPendingReconciliation();
      _isTimerServerVerified = true;
      _activeTimer = committed;
      _graceWarningEmitted = committed.isInGraceWindowAt(_now());
      _expiryFallbackDispatched = false;
      await _saveLocalCache(committed);
      notifyListeners();
      return committed;
    } finally {
      _operationInFlight = false;
      notifyListeners();
    }
  }

  /// Xác nhận an toàn (Check-in). Hỗ trợ kiểm tra PIN + Duress PIN nếu truyền [pin].
  ///
  /// Với phiên server-backed: CHỈ xóa bộ đếm và trả thành công sau khi backend xác nhận
  /// `checked_in`. Khi mất kết nối / `api == null` / lỗi server -> giữ nguyên phiên và báo lỗi rõ ràng.
  Future<PinVerificationOutcome> checkInSafe({String? pin}) async {
    final timer = _activeTimer;
    if (timer == null || !timer.isArmed) {
      throw const DeadManOperationException(
        noActiveTimerMessage,
        code: 'NO_ACTIVE_TIMER',
      );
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

    // Phiên cục bộ hợp lệ (dms_local_) không tồn tại trên server.
    if (!timer.isServerProtected) {
      await _clearActiveState();
      return PinVerificationOutcome.normal;
    }

    if (_operationInFlight) {
      throw const DeadManOperationException(
        operationInProgressMessage,
        code: 'IN_PROGRESS',
      );
    }

    _operationInFlight = true;
    notifyListeners();
    try {
      final api = _apiProvider();
      if (api == null) {
        throw const DeadManOperationException(
          checkInFailedMessage,
          code: 'OFFLINE',
        );
      }

      var currentTimer = _activeTimer;
      if (currentTimer == null ||
          !currentTimer.isArmed ||
          currentTimer.id != timer.id) {
        throw const DeadManOperationException(
          timerExpiredDuringOpMessage,
          code: 'TIMER_NOT_ARMED',
          reconciled: true,
        );
      }

      if (_needsServerReconciliation &&
          _pendingReconcileTimerId == currentTimer.id) {
        final lookup = await _fetchExactTimerStatus(api, currentTimer.id);
        switch (lookup.kind) {
          case _ServerTimerLookupKind.checkedIn:
            // A. Server xác nhận chính xác timerId này đã checked_in -> thành công, không POST trùng.
            _lastReconciledTimerId = currentTimer.id;
            _lastReconciledStatus = 'checked_in';
            await _clearActiveState();
            return PinVerificationOutcome.normal;
          case _ServerTimerLookupKind.cancelled:
            // B. Server xác nhận cancelled -> không đánh đồng với checked_in.
            _lastReconciledTimerId = currentTimer.id;
            _lastReconciledStatus = 'cancelled';
            await _clearActiveState();
            throw const DeadManOperationException(
              'Hẹn giờ đã được hủy trên máy chủ trước đó.',
              code: 'ALREADY_CANCELLED',
              reconciled: true,
            );
          case _ServerTimerLookupKind.triggered:
            // C. Server xác nhận triggered do quá hạn -> KHÔNG báo Check-in thành công, đồng bộ SOS.
            _lastReconciledTimerId = currentTimer.id;
            _lastReconciledStatus = 'triggered';
            await _clearActiveState();
            unawaited(onRefreshSosEvents?.call());
            throw const DeadManOperationException(
              timerTriggeredSosMessage,
              code: 'TIMER_TRIGGERED',
              reconciled: true,
            );
          case _ServerTimerLookupKind.armed:
            // D. Server vẫn armed -> đồng bộ thời hạn server rồi tiếp tục gửi POST /checkin.
            final serverTimer = lookup.timer!;
            _clearPendingReconciliation();
            _activeTimer = serverTimer;
            await _saveLocalCache(serverTimer, expectedEpoch: _sessionEpoch);
            notifyListeners();
            currentTimer = serverTimer;
            break;
          case _ServerTimerLookupKind.notFound:
          case _ServerTimerLookupKind.unknown:
            // E. Không xác định được trạng thái -> tuyệt đối không suy diễn thành công, giữ phiên để đối soát lại.
            throw const DeadManOperationException(
              statusUnverifiedMessage,
              code: 'RECONCILE_UNVERIFIED',
            );
        }
      }

      final opEpoch = _sessionEpoch;
      final expectedId = currentTimer.id;

      final Map<String, dynamic> resp;
      try {
        resp = await api.post(
          '/api/dead-man-switches/$expectedId/checkin',
          const <String, dynamic>{},
        );
      } on BackendApiException catch (e) {
        if (_isNoLongerArmedError(e)) {
          throw await _handleNoLongerArmedConflict(api, expectedId, e);
        }
        if (_isUncertainServerError(e)) {
          _markPendingReconciliation(currentTimer, 'checkin');
        }
        throw DeadManOperationException(
          checkInFailedMessage,
          code: _isUncertainServerError(e) ? 'SERVER_ERROR' : 'API_ERROR',
          cause: e,
        );
      } catch (e) {
        _markPendingReconciliation(currentTimer, 'checkin');
        throw DeadManOperationException(
          checkInFailedMessage,
          code: 'NETWORK_ERROR',
          cause: e,
        );
      }

      if (resp['ok'] != true) {
        throw const DeadManOperationException(
          checkInFailedMessage,
          code: 'INVALID_RESPONSE',
        );
      }
      final rawTimer = resp['timer'];
      if (rawTimer is Map) {
        final returned = DeadManTimerState.fromJson(
          Map<String, dynamic>.from(rawTimer),
        );
        if (returned.id.isNotEmpty && returned.id != expectedId) {
          throw const DeadManOperationException(
            checkInFailedMessage,
            code: 'INVALID_RESPONSE',
          );
        }
        if (returned.status == 'triggered') {
          await _clearActiveState();
          unawaited(onRefreshSosEvents?.call());
          throw const DeadManOperationException(
            timerTriggeredSosMessage,
            code: 'TIMER_TRIGGERED',
            reconciled: true,
          );
        }
        if (returned.status != 'checked_in') {
          throw const DeadManOperationException(
            checkInFailedMessage,
            code: 'INVALID_RESPONSE',
          );
        }
      }

      if (_sessionEpoch != opEpoch ||
          _activeTimer == null ||
          _activeTimer!.id != expectedId) {
        throw const DeadManOperationException(
          timerExpiredDuringOpMessage,
          code: 'TIMER_NOT_ARMED',
          reconciled: true,
        );
      }

      _lastReconciledTimerId = expectedId;
      _lastReconciledStatus = 'checked_in';
      await _clearActiveState();
      return PinVerificationOutcome.normal;
    } finally {
      _operationInFlight = false;
      notifyListeners();
    }
  }

  /// Hủy hẹn giờ thông thường khi người dùng chưa cài PIN (gọi đúng endpoint `/cancel`
  /// để backend lưu trạng thái `cancelled`, tách biệt với `checked_in`).
  Future<void> cancelTimer() async {
    final timer = _activeTimer;
    if (timer == null || !timer.isArmed) {
      throw const DeadManOperationException(
        noActiveTimerMessage,
        code: 'NO_ACTIVE_TIMER',
      );
    }
    await _cancelActiveTimer(timer);
  }

  /// Hủy hẹn giờ yêu cầu mã PIN (tự động hỗ trợ Duress PIN ngụy trang).
  Future<PinVerificationOutcome> cancelTimerWithPin({
    required String pin,
  }) async {
    final timer = _activeTimer;
    if (timer == null || !timer.isArmed) {
      throw const DeadManOperationException(
        noActiveTimerMessage,
        code: 'NO_ACTIVE_TIMER',
      );
    }

    final outcome = await _biometricService.verifyPinWithDuress(pin);
    if (outcome == PinVerificationOutcome.invalid) {
      return PinVerificationOutcome.invalid;
    }

    // Nhánh Duress PIN ngụy trang: KHÔNG thay đổi hay áp dụng thông báo lỗi hủy thông thường.
    if (outcome == PinVerificationOutcome.duress) {
      await _executeCovertFakeCancel(timer);
      return PinVerificationOutcome.duress;
    }

    await _cancelActiveTimer(timer);
    return PinVerificationOutcome.normal;
  }

  Future<void> _cancelActiveTimer(DeadManTimerState timer) async {
    // Phiên cục bộ hợp lệ (dms_local_) cho phép hủy cục bộ.
    if (!timer.isServerProtected) {
      await _clearActiveState();
      return;
    }

    if (_operationInFlight) {
      throw const DeadManOperationException(
        operationInProgressMessage,
        code: 'IN_PROGRESS',
      );
    }

    _operationInFlight = true;
    notifyListeners();
    try {
      final api = _apiProvider();
      if (api == null) {
        throw const DeadManOperationException(
          cancelFailedMessage,
          code: 'OFFLINE',
        );
      }

      var currentTimer = _activeTimer;
      if (currentTimer == null ||
          !currentTimer.isArmed ||
          currentTimer.id != timer.id) {
        throw const DeadManOperationException(
          timerExpiredDuringOpMessage,
          code: 'TIMER_NOT_ARMED',
          reconciled: true,
        );
      }

      if (_needsServerReconciliation &&
          _pendingReconcileTimerId == currentTimer.id) {
        final lookup = await _fetchExactTimerStatus(api, currentTimer.id);
        switch (lookup.kind) {
          case _ServerTimerLookupKind.cancelled:
            // B. Server xác nhận chính xác timerId này đã cancelled -> thành công, không POST trùng.
            _lastReconciledTimerId = currentTimer.id;
            _lastReconciledStatus = 'cancelled';
            await _clearActiveState();
            return;
          case _ServerTimerLookupKind.checkedIn:
            // A. Không đánh đồng checked_in với cancelled.
            _lastReconciledTimerId = currentTimer.id;
            _lastReconciledStatus = 'checked_in';
            await _clearActiveState();
            throw const DeadManOperationException(
              'Hẹn giờ đã được xác nhận an toàn trước đó trên máy chủ.',
              code: 'ALREADY_CHECKED_IN',
              reconciled: true,
            );
          case _ServerTimerLookupKind.triggered:
            // C. Server xác nhận triggered do quá hạn -> KHÔNG báo hủy thành công, đồng bộ SOS.
            _lastReconciledTimerId = currentTimer.id;
            _lastReconciledStatus = 'triggered';
            await _clearActiveState();
            unawaited(onRefreshSosEvents?.call());
            throw const DeadManOperationException(
              timerTriggeredSosMessage,
              code: 'TIMER_TRIGGERED',
              reconciled: true,
            );
          case _ServerTimerLookupKind.armed:
            // D. Server vẫn armed -> đồng bộ thời hạn server rồi tiếp tục gửi POST /cancel.
            final serverTimer = lookup.timer!;
            _clearPendingReconciliation();
            _activeTimer = serverTimer;
            await _saveLocalCache(serverTimer, expectedEpoch: _sessionEpoch);
            notifyListeners();
            currentTimer = serverTimer;
            break;
          case _ServerTimerLookupKind.notFound:
          case _ServerTimerLookupKind.unknown:
            // E. Không xác định được trạng thái -> tuyệt đối không suy diễn thành công.
            throw const DeadManOperationException(
              statusUnverifiedMessage,
              code: 'RECONCILE_UNVERIFIED',
            );
        }
      }

      final opEpoch = _sessionEpoch;
      final expectedId = currentTimer.id;

      final Map<String, dynamic> resp;
      try {
        resp = await api.post(
          '/api/dead-man-switches/$expectedId/cancel',
          const <String, dynamic>{},
        );
      } on BackendApiException catch (e) {
        if (_isNoLongerArmedError(e)) {
          throw await _handleNoLongerArmedConflict(api, expectedId, e);
        }
        if (_isUncertainServerError(e)) {
          _markPendingReconciliation(currentTimer, 'cancel');
        }
        throw DeadManOperationException(
          cancelFailedMessage,
          code: _isUncertainServerError(e) ? 'SERVER_ERROR' : 'API_ERROR',
          cause: e,
        );
      } catch (e) {
        _markPendingReconciliation(currentTimer, 'cancel');
        throw DeadManOperationException(
          cancelFailedMessage,
          code: 'NETWORK_ERROR',
          cause: e,
        );
      }

      if (resp['ok'] != true) {
        throw const DeadManOperationException(
          cancelFailedMessage,
          code: 'INVALID_RESPONSE',
        );
      }
      final respStatus = resp['status']?.toString().trim();
      if (respStatus != null &&
          respStatus.isNotEmpty &&
          respStatus != 'cancelled') {
        throw const DeadManOperationException(
          cancelFailedMessage,
          code: 'INVALID_RESPONSE',
        );
      }
      final rawTimer = resp['timer'];
      if (rawTimer is Map) {
        final returned = DeadManTimerState.fromJson(
          Map<String, dynamic>.from(rawTimer),
        );
        if (returned.id.isNotEmpty && returned.id != expectedId) {
          throw const DeadManOperationException(
            cancelFailedMessage,
            code: 'INVALID_RESPONSE',
          );
        }
        if (returned.status == 'triggered') {
          await _clearActiveState();
          unawaited(onRefreshSosEvents?.call());
          throw const DeadManOperationException(
            timerTriggeredSosMessage,
            code: 'TIMER_TRIGGERED',
            reconciled: true,
          );
        }
        if (returned.status != 'cancelled') {
          throw const DeadManOperationException(
            cancelFailedMessage,
            code: 'INVALID_RESPONSE',
          );
        }
      }

      if (_sessionEpoch != opEpoch ||
          _activeTimer == null ||
          _activeTimer!.id != expectedId) {
        throw const DeadManOperationException(
          timerExpiredDuringOpMessage,
          code: 'TIMER_NOT_ARMED',
          reconciled: true,
        );
      }

      _lastReconciledTimerId = expectedId;
      _lastReconciledStatus = 'cancelled';
      await _clearActiveState();
    } finally {
      _operationInFlight = false;
      notifyListeners();
    }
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
    final expiryEpoch = _sessionEpoch;
    final expectedId = timer.id;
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
      if (!_isSameArmedSession(expectedId, expiryEpoch)) return;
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

      if (!_isSameArmedSession(expectedId, expiryEpoch)) return;

      if (raw is Map) {
        final serverTimer = DeadManTimerState.fromJson(
          Map<String, dynamic>.from(raw),
        );
        if (serverTimer.isArmed && serverTimer.id == expectedId) {
          final remaining = serverTimer.expiresAt.difference(serverNow);
          if (remaining > Duration.zero) {
            final skewed = serverTimer.copyWith(
              expiresAt: _now().add(remaining),
            );
            _activeTimer = skewed;
            _expiryFallbackDispatched = false;
            _graceWarningEmitted = skewed.isInGraceWindowAt(_now());
            await _saveLocalCache(skewed, expectedEpoch: expiryEpoch);
            if (!_isSameArmedSession(expectedId, expiryEpoch)) return;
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
              debugPrint(
                '[DeadManSwitchService] Local expiry fallback error: $e',
              );
            }
          }),
        );
      }
      notifyListeners();
    });
  }

  void _clearInMemoryStateOnly() {
    _sessionEpoch++;
    _clearPendingReconciliation();
    _isTimerServerVerified = true;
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
    unawaited(_syncForegroundSafe(false));
    notifyListeners();
  }

  Future<void> _clearActiveState({String? onlyClearCacheForUid}) async {
    _sessionEpoch++;
    _clearPendingReconciliation();
    _isTimerServerVerified = true;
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
    await _clearLocalCache(onlyIfOwnedByUid: onlyClearCacheForUid);
    unawaited(_syncForegroundSafe(false));
    notifyListeners();
  }

  Future<void> _syncForegroundSafe(bool armed) async {
    try {
      await onForegroundSync?.call(armed);
    } catch (_) {}
  }

  Future<void> _saveLocalCache(
    DeadManTimerState timer, {
    int? expectedEpoch,
    String? expectedUid,
  }) async {
    try {
      if (_hasAuthUidProvider) {
        final preUid = _currentUid();
        if (preUid == null) return;
        if (expectedUid != null && preUid != expectedUid) return;
        final timerUid = timer.userId?.trim() ?? '';
        if (timerUid.isNotEmpty && timerUid != preUid) return;
      }
      final prefs = await SharedPreferences.getInstance();
      if (expectedEpoch != null && _sessionEpoch != expectedEpoch) {
        return;
      }
      if (_hasAuthUidProvider) {
        final postUid = _currentUid();
        if (postUid == null) return;
        if (expectedUid != null && postUid != expectedUid) return;
        final timerUid = timer.userId?.trim() ?? '';
        if (timerUid.isNotEmpty && timerUid != postUid) return;
      }
      await prefs.setString(
        _prefsCacheKey,
        jsonEncode(timer.toLocalCacheJson(fallbackUserId: _currentUid())),
      );
    } catch (_) {}
  }

  Future<void> _clearLocalCache({String? onlyIfOwnedByUid}) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final ownerFilter = onlyIfOwnedByUid?.trim();
      if (ownerFilter != null && ownerFilter.isNotEmpty) {
        final rawStr = prefs.getString(_prefsCacheKey);
        if (rawStr != null && rawStr.isNotEmpty) {
          final decoded = jsonDecode(rawStr);
          if (decoded is Map) {
            final cachedUid = (decoded['userId'] ?? decoded['user_id'] ?? '')
                .toString()
                .trim();
            if (cachedUid.isNotEmpty && cachedUid != ownerFilter) {
              return;
            }
          }
        }
      }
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

enum _ServerTimerLookupKind {
  armed,
  checkedIn,
  cancelled,
  triggered,
  notFound,
  unknown,
}
