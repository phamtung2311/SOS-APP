import 'dart:async';
import 'dart:io' show Platform;

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sos_safe_family/data/services/backend_api_client.dart';
import 'package:sos_safe_family/data/services/encrypted_local_db_service.dart';
import 'package:sos_safe_family/data/services/native_security_service.dart';
import 'package:sos_safe_family/data/services/secure_storage_service.dart';

/// Dịch vụ MDM (Mobile Device Management), Telemetry an ninh & thực thi Remote Wipe.
///
/// Cách ly hoàn toàn khỏi `AppState` để giữ kiến trúc sạch sẽ và dễ kiểm thử độc lập:
/// - Đăng ký thiết bị + báo cáo RASP lên `POST /api/devices/register`.
/// - Gửi telemetry an ninh (Zero-Knowledge) lên `POST /api/security-events` và lưu vào SQLite mã hóa `encrypted_security_logs`.
/// - Đồng bộ và thực thi lệnh `REMOTE_WIPE` / `REVOKE_SESSION` từ `GET /api/devices/commands/pending` hoặc Socket.IO `device:command`.
/// - Xử lý cưỡng bức đăng xuất khi tài khoản bị khóa `403 ACCOUNT_LOCKED`.
class DeviceMdmService {
  DeviceMdmService({
    required BackendApiClient? Function() apiClientProvider,
    required SecureStorageService secureStorage,
    required EncryptedLocalDbService encryptedLocalDb,
    NativeSecurityService? nativeSecurity,
    Future<SharedPreferences?> Function()? prefsProvider,
    required String? Function() currentUidProvider,
    String? Function()? publicKeyFingerprintProvider,
    Future<HardwareSigningKeyInfo?> Function()? signingKeyProvider,
    Future<void> Function()? onWipeSigningKey,
    this.onForceWipeLogout,
    this.onAccountLockedLogout,
    this.appVersion = '1.0.0',
    Map<String, Duration>? throttleDurations,
    DateTime Function()? clock,
  })  : _resolveApi = apiClientProvider,
        _storage = secureStorage,
        _localDb = encryptedLocalDb,
        _nativeSecurity = nativeSecurity ?? const NativeSecurityService(),
        _resolvePrefs = prefsProvider,
        _resolveUid = currentUidProvider,
        _resolveFingerprint = publicKeyFingerprintProvider,
        _resolveSigningKey = signingKeyProvider,
        _wipeSigningKeyCallback = onWipeSigningKey,
        _throttleDurations = throttleDurations ?? defaultThrottleDurations,
        _clock = clock ?? DateTime.now;

  static const Set<String> allowedEventTypes = <String>{
    'FAKE_GPS',
    'ROOT_DETECTED',
    'FRIDA_DETECTED',
    'DEBUGGER_DETECTED',
    'APK_TAMPERED',
    'REPLAY_BLOCKED',
    'BRUTE_FORCE',
    'DURESS_SOS',
  };

  static const Set<String> allowedSeverities = <String>{
    'LOW',
    'MEDIUM',
    'HIGH',
    'CRITICAL',
  };

  static const Set<String> forbiddenSensitiveKeys = <String>{
    'plaintext',
    'lat',
    'lng',
    'latitude',
    'longitude',
    'privatekey',
    'private_key',
    'passphrase',
    'password',
    'ciphertext',
    'encryptedpos',
    'encrypted_pos',
    'encryptedevent',
    'encrypted_event',
    'encryptedlocation',
    'encrypted_location',
    'encryptedaudio',
    'encrypted_audio',
  };

  static const Map<String, Duration> defaultThrottleDurations =
      <String, Duration>{
    'FAKE_GPS': Duration(minutes: 5),
    'ROOT_DETECTED': Duration(minutes: 10),
    'FRIDA_DETECTED': Duration(minutes: 2),
    'DEBUGGER_DETECTED': Duration(minutes: 2),
    'APK_TAMPERED': Duration(minutes: 10),
  };

  final BackendApiClient? Function() _resolveApi;
  final SecureStorageService _storage;
  final EncryptedLocalDbService _localDb;
  final NativeSecurityService _nativeSecurity;
  final Future<SharedPreferences?> Function()? _resolvePrefs;
  final String? Function() _resolveUid;
  final String? Function()? _resolveFingerprint;
  final Future<HardwareSigningKeyInfo?> Function()? _resolveSigningKey;
  final Future<void> Function()? _wipeSigningKeyCallback;
  final String appVersion;
  final Map<String, Duration> _throttleDurations;
  final DateTime Function() _clock;

  /// Callback kích hoạt đăng xuất cưỡng bức và hiển thị thông báo sau Remote Wipe / Revoke Session.
  Future<void> Function(String reason)? onForceWipeLogout;

  /// Callback kích hoạt đăng xuất khi nhận HTTP `403 ACCOUNT_LOCKED`.
  Future<void> Function(String reason)? onAccountLockedLogout;

  final Map<String, DateTime> _lastReportedAt = <String, DateTime>{};
  final Set<String> _processedCommandIds = <String>{};
  bool _handlingAccountLocked = false;
  DeviceIntegrityReport? _lastIntegrityReport;

  DeviceIntegrityReport? get lastIntegrityReport => _lastIntegrityReport;

  /// Lọc đệ quy toàn bộ key nhạy cảm để đảm bảo bất biến Zero-Knowledge
  /// trước khi gửi telemetry lên Backend.
  static Map<String, dynamic> sanitizeMetadata(Map<String, dynamic> raw) {
    final sanitized = <String, dynamic>{};
    raw.forEach((key, value) {
      final lower = key.trim().toLowerCase();
      if (forbiddenSensitiveKeys.contains(lower)) {
        return;
      }
      sanitized[key] = _sanitizeValue(value);
    });
    return sanitized;
  }

  static dynamic _sanitizeValue(dynamic value) {
    if (value is Map) {
      final out = <String, dynamic>{};
      value.forEach((k, v) {
        final keyStr = k.toString();
        if (forbiddenSensitiveKeys.contains(keyStr.trim().toLowerCase())) {
          return;
        }
        out[keyStr] = _sanitizeValue(v);
      });
      return out;
    }
    if (value is List) {
      return value.map(_sanitizeValue).toList();
    }
    return value;
  }

  String _currentPlatformName() {
    if (kIsWeb) return 'web';
    try {
      if (Platform.isAndroid) return 'android';
      if (Platform.isIOS) return 'ios';
      return Platform.operatingSystem;
    } catch (_) {
      return 'android';
    }
  }

  /// Đăng ký/cập nhật thiết bị hiện tại cùng cờ RASP lên `POST /api/devices/register`.
  Future<Map<String, dynamic>?> registerCurrentDevice() async {
    final uid = _resolveUid();
    final api = _resolveApi();
    if (uid == null || uid.trim().isEmpty || api == null) return null;

    final deviceId = await _storage.getOrCreateDeviceId();
    final integrity = await _nativeSecurity.checkDeviceIntegrityReport();
    _lastIntegrityReport = integrity;

    String deviceName = integrity.deviceModel.trim();
    if (deviceName.isEmpty) {
      final info = await _nativeSecurity.getDeviceInfo();
      deviceName = info.displayName;
    }

    HardwareSigningKeyInfo? signingKey;
    try {
      signingKey = _resolveSigningKey != null
          ? await _resolveSigningKey()
          : await _nativeSecurity.ensureSigningKeyPair();
    } catch (_) {
      signingKey = null;
    }

    final payload = <String, dynamic>{
      'deviceId': deviceId,
      'deviceName': deviceName.isNotEmpty ? deviceName : 'Android Device',
      'platform': _currentPlatformName(),
      'appVersion': appVersion,
      'publicKeyFingerprint': _resolveFingerprint?.call(),
      if (signingKey != null && signingKey.publicKeySpkiBase64.isNotEmpty) ...<String, dynamic>{
        'signingPublicKeySpki': signingKey.publicKeySpkiBase64,
        'signingKeyFingerprint': signingKey.fingerprintSha256,
      },
      'isRooted': integrity.rooted,
      'raspFlags': integrity.toRaspFlags(),
    };

    try {
      return await api.post('/api/devices/register', payload);
    } on AccountLockedException catch (e) {
      await handleAccountLocked(e.message);
      return null;
    } catch (e) {
      debugPrint('[DeviceMdmService] registerCurrentDevice skipped: $e');
      return null;
    }
  }

  /// Báo cáo sự kiện an ninh (Zero-Knowledge):
  /// 1. Lưu bền vững vào SQLite mã hóa cục bộ (`encrypted_security_logs`).
  /// 2. Lọc bỏ key nhạy cảm và đẩy lên `POST /api/security-events` (có throttle chống spam).
  Future<bool> reportSecurityEvent({
    required String eventType,
    required String severity,
    Map<String, dynamic> metadata = const <String, dynamic>{},
    bool bypassThrottle = false,
  }) async {
    final normalizedType = eventType.trim().toUpperCase();
    final normalizedSeverity = severity.trim().toUpperCase();
    if (!allowedEventTypes.contains(normalizedType) ||
        !allowedSeverities.contains(normalizedSeverity)) {
      return false;
    }

    final now = _clock();
    final throttle = _throttleDurations[normalizedType];
    if (!bypassThrottle && throttle != null) {
      final lastAt = _lastReportedAt[normalizedType];
      if (lastAt != null && now.difference(lastAt) < throttle) {
        return false;
      }
    }
    _lastReportedAt[normalizedType] = now;

    final sanitizedMetadata = sanitizeMetadata(metadata);
    final uid = _resolveUid();
    final ownerUid = (uid != null && uid.trim().isNotEmpty) ? uid.trim() : 'local_guest';
    final deviceId = await _storage.getOrCreateDeviceId();

    // 1. Lưu bền vững vào bảng SQLite mã hóa `encrypted_security_logs`
    final logId =
        'sec_${normalizedType.toLowerCase()}_${now.millisecondsSinceEpoch}';
    final hhmm = now.toIso8601String().substring(11, 16);
    final logText =
        '$hhmm - [SOC:$normalizedSeverity] $normalizedType (${sanitizedMetadata.isEmpty ? "no-meta" : sanitizedMetadata.keys.join(", ")})';
    try {
      await _localDb.appendSecurityLog(
        ownerUid: ownerUid,
        logId: logId,
        message: logText,
        timestamp: now,
      );
    } catch (e) {
      debugPrint('[DeviceMdmService] appendSecurityLog error: $e');
    }

    // 2. Đẩy lên Backend `POST /api/security-events`
    final api = _resolveApi();
    if (api == null || uid == null || uid.trim().isEmpty) {
      return false;
    }

    try {
      await api.post('/api/security-events', <String, dynamic>{
        'deviceId': deviceId,
        'eventType': normalizedType,
        'severity': normalizedSeverity,
        'metadata': sanitizedMetadata,
      });
      return true;
    } on AccountLockedException catch (e) {
      await handleAccountLocked(e.message);
      return false;
    } catch (e) {
      debugPrint('[DeviceMdmService] reportSecurityEvent failed: $e');
      return false;
    }
  }

  /// Lấy và thực thi mọi lệnh điều khiển đang chờ (`REMOTE_WIPE` / `REVOKE_SESSION`).
  Future<int> syncAndExecutePendingCommands() async {
    final uid = _resolveUid();
    final api = _resolveApi();
    if (uid == null || uid.trim().isEmpty || api == null) return 0;

    final deviceId = await _storage.getOrCreateDeviceId();
    try {
      final resp = await api.get(
        '/api/devices/commands/pending?deviceId=${Uri.encodeQueryComponent(deviceId)}',
      );
      final rawCommands = resp['commands'];
      if (rawCommands is! List) return 0;

      int executedCount = 0;
      for (final item in rawCommands) {
        if (item is Map) {
          final executed = await executeCommand(
            Map<String, dynamic>.from(item),
          );
          if (executed) executedCount += 1;
        }
      }
      return executedCount;
    } on AccountLockedException catch (e) {
      await handleAccountLocked(e.message);
      return 0;
    } catch (e) {
      debugPrint('[DeviceMdmService] syncAndExecutePendingCommands skipped: $e');
      return 0;
    }
  }

  /// Thực thi một lệnh điều khiển thiết bị (từ polling pending hoặc Socket.IO `device:command`).
  Future<bool> executeCommand(Map<String, dynamic> command) async {
    final commandId = (command['commandId'] ?? command['command_id'] ?? '')
        .toString()
        .trim();
    final commandType =
        (command['commandType'] ?? command['command_type'] ?? '')
            .toString()
            .trim()
            .toUpperCase();
    final targetDeviceId =
        (command['targetDeviceId'] ?? command['target_device_id'])
            ?.toString()
            .trim();
    final reason = (command['reason'] ?? '').toString().trim();

    if (commandId.isEmpty || commandType.isEmpty) return false;
    if (_processedCommandIds.contains(commandId)) return false;

    final myDeviceId = await _storage.getOrCreateDeviceId();
    if (targetDeviceId != null &&
        targetDeviceId.isNotEmpty &&
        targetDeviceId != myDeviceId) {
      return false;
    }

    _processedCommandIds.add(commandId);
    final uid = _resolveUid() ?? '';
    final api = _resolveApi();

    if (commandType == 'REMOTE_WIPE') {
      // 1) Xóa toàn bộ dữ liệu SQLite mã hóa cục bộ của user
      try {
        if (uid.isNotEmpty) {
          await _localDb.clearOwnerData(uid);
        } else {
          await _localDb.wipeAll();
        }
      } catch (e) {
        debugPrint('[DeviceMdmService] clearOwnerData error: $e');
      }

      // 2) Xóa sạch toàn bộ khóa mật mã, DEK, PIN & fingerprint trong Keystore
      await _storage.wipeAllSensitiveData(uid);

      // 2b) Task 3.2: Xóa cặp khóa ký số bằng chứng ECDSA P-256 trong Android Keystore
      try {
        if (_wipeSigningKeyCallback != null) {
          await _wipeSigningKeyCallback();
        } else {
          await _nativeSecurity.deleteSigningKeyPair();
        }
      } catch (e) {
        debugPrint('[DeviceMdmService] deleteSigningKeyPair error: $e');
      }

      // 3) Xóa biệt danh cục bộ trong SharedPreferences
      await _clearMemberNicknamesFromPrefs();

      // 4) Gửi ACK lên Backend (trước khi đăng xuất để còn Bearer token hợp lệ)
      if (api != null) {
        try {
          await api.post(
            '/api/devices/commands/$commandId/ack',
            <String, dynamic>{'deviceId': myDeviceId},
          );
        } catch (e) {
          debugPrint('[DeviceMdmService] REMOTE_WIPE ack error: $e');
        }
      }

      // 5) Kích hoạt đăng xuất cưỡng bức & thông báo UI
      final effectiveReason = reason.isNotEmpty
          ? reason
          : 'Thiết bị đã nhận lệnh xóa dữ liệu từ xa (Remote Wipe) từ Quản trị viên SOC.';
      await onForceWipeLogout?.call(effectiveReason);
      return true;
    }

    if (commandType == 'REVOKE_SESSION') {
      if (api != null) {
        try {
          await api.post(
            '/api/devices/commands/$commandId/ack',
            <String, dynamic>{'deviceId': myDeviceId},
          );
        } catch (e) {
          debugPrint('[DeviceMdmService] REVOKE_SESSION ack error: $e');
        }
      }
      final effectiveReason = reason.isNotEmpty
          ? reason
          : 'Phiên đăng nhập trên thiết bị này đã bị Quản trị viên SOC thu hồi.';
      await onForceWipeLogout?.call(effectiveReason);
      return true;
    }

    return false;
  }

  /// Xử lý cưỡng bức đăng xuất khi nhận `403 ACCOUNT_LOCKED`.
  Future<void> handleAccountLocked(String reason) async {
    if (_handlingAccountLocked) return;
    _handlingAccountLocked = true;
    try {
      final effectiveReason = reason.isNotEmpty
          ? reason
          : 'Tài khoản của bạn đã bị Quản trị viên SOC khóa.';
      await onAccountLockedLogout?.call(effectiveReason);
    } finally {
      _handlingAccountLocked = false;
    }
  }

  Future<void> _clearMemberNicknamesFromPrefs() async {
    try {
      final prefs = _resolvePrefs != null
          ? await _resolvePrefs()
          : await SharedPreferences.getInstance();
      if (prefs == null) return;
      final keys = prefs
          .getKeys()
          .where((k) => k.startsWith('member_nickname_'))
          .toList();
      for (final key in keys) {
        await prefs.remove(key);
      }
    } catch (e) {
      debugPrint('[DeviceMdmService] clear nicknames error: $e');
    }
  }

  void resetSessionState() {
    _processedCommandIds.clear();
    _lastReportedAt.clear();
  }
}
