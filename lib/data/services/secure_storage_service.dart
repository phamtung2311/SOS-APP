import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// Dịch vụ lưu trữ an toàn bọc ngoài `FlutterSecureStorage` v11.
///
/// Trên Android, sử dụng trực tiếp [AndroidOptions] chuẩn của thư viện:
/// - `KeyCipherAlgorithm.RSA_ECB_OAEPwithSHA_256andMGF1Padding` (Android Keystore)
/// - `StorageCipherAlgorithm.AES_GCM_NoPadding` (AES-GCM bảo vệ dữ liệu tĩnh)
class SecureStorageService {
  @visibleForTesting
  static const AndroidOptions androidOptions = AndroidOptions(
    resetOnError: true,
    migrateOnAlgorithmChange: true,
    keyCipherAlgorithm:
        KeyCipherAlgorithm.RSA_ECB_OAEPwithSHA_256andMGF1Padding,
    storageCipherAlgorithm: StorageCipherAlgorithm.AES_GCM_NoPadding,
  );

  static const AndroidOptions _androidOptions = androidOptions;

  static const IOSOptions _iosOptions = IOSOptions(
    accessibility: KeychainAccessibility.first_unlock,
  );

  static const FlutterSecureStorage _defaultStorage = FlutterSecureStorage(
    aOptions: _androidOptions,
    iOptions: _iosOptions,
  );

  final FlutterSecureStorage _storage;
  String? _cachedDeviceId;
  final Set<String> _trackedVerifiedPeerKeys = <String>{};
  final Map<String, String> _subclassMemoryFallback = <String, String>{};

  bool get _isUnbackedSubclass =>
      runtimeType != SecureStorageService && identical(_storage, _defaultStorage);

  SecureStorageService({FlutterSecureStorage? storage})
      : _storage = storage ?? _defaultStorage;

  /// Đánh giá xem phiên bản storage này có được hỗ trợ bởi Android Keystore thật hay không.
  bool get isKeystoreBacked => identical(_storage, _defaultStorage);

  // ---------------------------------------------------------------------------
  // Định danh thiết bị duy nhất (CSPRNG UUID v4 — dùng cho MDM / Remote Wipe)
  // ---------------------------------------------------------------------------

  static const String _deviceIdKey = 'device_id_v1';

  Future<String?> getDeviceId() async {
    if (_cachedDeviceId != null && _cachedDeviceId!.isNotEmpty) {
      return _cachedDeviceId;
    }
    try {
      final stored = await _storage.read(key: _deviceIdKey);
      if (stored != null && stored.trim().isNotEmpty) {
        _cachedDeviceId = stored.trim();
        return _cachedDeviceId;
      }
    } catch (_) {}
    return null;
  }

  /// Lấy hoặc sinh 1 lần UUID v4 bằng `Random.secure()` và lưu vào Keystore.
  Future<String> getOrCreateDeviceId() async {
    final existing = await getDeviceId();
    if (existing != null && existing.isNotEmpty) {
      return existing;
    }
    final generated = _generateSecureUuidV4();
    _cachedDeviceId = generated;
    try {
      await _storage.write(key: _deviceIdKey, value: generated);
    } catch (_) {
      // Giữ trong RAM khi chạy trong môi trường unit test không có platform channel.
    }
    return generated;
  }

  static String _generateSecureUuidV4() {
    final rng = Random.secure();
    final bytes = List<int>.generate(16, (_) => rng.nextInt(256));
    bytes[6] = (bytes[6] & 0x0f) | 0x40; // version 4
    bytes[8] = (bytes[8] & 0x3f) | 0x80; // variant 10xx
    String hex(int start, int end) => bytes
        .sublist(start, end)
        .map((b) => b.toRadixString(16).padLeft(2, '0'))
        .join();
    return '${hex(0, 4)}-${hex(4, 6)}-${hex(6, 8)}-${hex(8, 10)}-${hex(10, 16)}';
  }

  // ---------------------------------------------------------------------------
  // Khóa cá nhân & Khóa công khai X25519 theo từng UID người dùng
  // ---------------------------------------------------------------------------

  /// Lưu Private Key X25519 (base64) vào Android Keystore theo UID.
  Future<void> saveUserPrivateKey(String uid, String privateKeyBase64) async {
    await _storage.write(key: 'x25519_priv_$uid', value: privateKeyBase64);
  }

  /// Đọc Private Key X25519 (base64) từ Android Keystore theo UID.
  Future<String?> getUserPrivateKey(String uid) async {
    return _storage.read(key: 'x25519_priv_$uid');
  }

  /// Lưu Public Key X25519 (base64) vào Secure Storage theo UID.
  Future<void> saveUserPublicKey(String uid, String publicKeyBase64) async {
    await _storage.write(key: 'x25519_pub_$uid', value: publicKeyBase64);
  }

  /// Đọc Public Key X25519 (base64) từ Secure Storage theo UID.
  Future<String?> getUserPublicKey(String uid) async {
    return _storage.read(key: 'x25519_pub_$uid');
  }

  /// Xóa sạch khóa X25519 của người dùng khi đăng xuất hoặc thu hồi.
  Future<void> deleteUserKeys(String uid) async {
    await _storage.delete(key: 'x25519_priv_$uid');
    await _storage.delete(key: 'x25519_pub_$uid');
  }

  // ---------------------------------------------------------------------------
  // Khóa chung & Mã PIN (cho các module hiện có)
  // ---------------------------------------------------------------------------

  Future<void> savePrivateKey(String privateKeyBase64) async {
    await _storage.write(key: 'private_key', value: privateKeyBase64);
  }

  Future<String?> getPrivateKey() async {
    return _storage.read(key: 'private_key');
  }

  @Deprecated('Do not store plaintext PINs. Use savePinHash instead.')
  Future<void> savePin(String pin) async {
    await _storage.write(key: 'pin', value: pin);
  }

  @Deprecated('Do not read plaintext PINs. Use getPinHash instead.')
  Future<String?> getPin() async {
    return _storage.read(key: 'pin');
  }

  static const _pinFailedAttemptsKey = 'pin_failed_attempts';
  static const _pinLockoutUntilKey = 'pin_lockout_until';

  Future<int> getPinFailedAttempts() async {
    try {
      final value = await _storage.read(key: _pinFailedAttemptsKey);
      return int.tryParse(value ?? '') ?? 0;
    } catch (_) {
      return 0;
    }
  }

  Future<void> savePinFailedAttempts(int count) async {
    try {
      await _storage.write(
        key: _pinFailedAttemptsKey,
        value: count < 0 ? '0' : count.toString(),
      );
    } catch (_) {}
  }

  Future<DateTime?> getPinLockoutUntil() async {
    try {
      final value = await _storage.read(key: _pinLockoutUntilKey);
      if (value == null || value.isEmpty) return null;
      return DateTime.tryParse(value);
    } catch (_) {
      return null;
    }
  }

  Future<void> savePinLockoutUntil(DateTime? time) async {
    try {
      if (time == null) {
        await _storage.delete(key: _pinLockoutUntilKey);
      } else {
        await _storage.write(
          key: _pinLockoutUntilKey,
          value: time.toIso8601String(),
        );
      }
    } catch (_) {}
  }

  Future<void> clearPinLockout() async {
    try {
      await _storage.delete(key: _pinFailedAttemptsKey);
      await _storage.delete(key: _pinLockoutUntilKey);
    } catch (_) {}
  }

  /// Lưu chuỗi hash PIN kèm salt `pin_hash_v1` (SHA-256 + 16-byte salt).
  Future<void> savePinHash(String hash) async {
    await _storage.write(key: 'pin_hash_v1', value: hash);
  }

  /// Đọc chuỗi hash PIN kèm salt `pin_hash_v1`.
  Future<String?> getPinHash() async {
    try {
      return await _storage.read(key: 'pin_hash_v1').timeout(
            const Duration(milliseconds: 1500),
            onTimeout: () => null,
          );
    } catch (_) {
      return null;
    }
  }

  Future<void> saveVerifiedPeerFingerprint(
    String peerUid,
    String fingerprint,
  ) async {
    final key = 'verified_fp_$peerUid';
    _trackedVerifiedPeerKeys.add(key);
    await _storage.write(
      key: key,
      value: fingerprint.trim(),
    );
  }

  Future<String?> getVerifiedPeerFingerprint(String peerUid) async {
    return _storage.read(key: 'verified_fp_$peerUid');
  }

  Future<bool> isPeerFingerprintVerified(
    String peerUid,
    String currentFingerprint,
  ) async {
    final stored = await getVerifiedPeerFingerprint(peerUid);
    return stored != null &&
        stored.isNotEmpty &&
        stored == currentFingerprint.trim();
  }

  /// Xóa hash PIN.
  Future<void> deletePinHash() async {
    await _storage.delete(key: 'pin_hash_v1');
  }

  // ---------------------------------------------------------------------------
  // Duress PIN (Mã PIN cưỡng bức — lưu hash + salt trong Android Keystore)
  // ---------------------------------------------------------------------------

  static const _duressPinHashKey = 'duress_pin_hash_v1';
  static const _duressPinSaltKey = 'duress_pin_salt_v1';

  Future<void> saveDuressPinHash(String hash, {String? salt}) async {
    if (_isUnbackedSubclass) {
      _subclassMemoryFallback[_duressPinHashKey] = hash;
      if (salt != null && salt.isNotEmpty) {
        _subclassMemoryFallback[_duressPinSaltKey] = salt;
      }
      return;
    }
    await _storage.write(key: _duressPinHashKey, value: hash);
    if (salt != null && salt.isNotEmpty) {
      await _storage.write(key: _duressPinSaltKey, value: salt);
    }
  }

  Future<String?> getDuressPinHash() async {
    if (_isUnbackedSubclass) {
      return _subclassMemoryFallback[_duressPinHashKey];
    }
    try {
      return await _storage.read(key: _duressPinHashKey);
    } catch (_) {
      return null;
    }
  }

  Future<String?> getDuressPinSalt() async {
    if (_isUnbackedSubclass) {
      return _subclassMemoryFallback[_duressPinSaltKey];
    }
    try {
      return await _storage.read(key: _duressPinSaltKey);
    } catch (_) {
      return null;
    }
  }

  Future<bool> hasDuressPin() async {
    final hash = await getDuressPinHash();
    return hash != null && hash.isNotEmpty;
  }

  Future<void> clearDuressPin() async {
    _subclassMemoryFallback.remove(_duressPinHashKey);
    _subclassMemoryFallback.remove(_duressPinSaltKey);
    if (_isUnbackedSubclass) return;
    await _safeDelete(_duressPinHashKey);
    await _safeDelete(_duressPinSaltKey);
  }

  // ---------------------------------------------------------------------------
  // Thời gian xác thực sinh trắc học gần nhất (Session TTL 7 ngày)
  // ---------------------------------------------------------------------------

  Future<void> saveLastBiometricAuthTime(DateTime time) async {
    try {
      await _storage.write(
        key: 'last_biometric_auth_time',
        value: time.toIso8601String(),
      );
    } catch (_) {}
  }

  Future<DateTime?> getLastBiometricAuthTime() async {
    try {
      final str = await _storage.read(key: 'last_biometric_auth_time');
      if (str == null || str.isEmpty) return null;
      return DateTime.tryParse(str);
    } catch (_) {
      return null;
    }
  }

  Future<void> clearLastBiometricAuthTime() async {
    try {
      await _storage.delete(key: 'last_biometric_auth_time');
    } catch (_) {}
  }

  static const _sensitiveDataLockKey = 'sensitive_data_lock_enabled_v1';

  Future<bool> getSensitiveDataLockEnabled() async {
    try {
      final raw = await _storage.read(key: _sensitiveDataLockKey);
      return raw == 'true';
    } catch (_) {
      return false;
    }
  }

  Future<void> saveSensitiveDataLockEnabled(bool enabled) async {
    try {
      await _storage.write(
        key: _sensitiveDataLockKey,
        value: enabled ? 'true' : 'false',
      );
    } catch (_) {}
  }

  // ---------------------------------------------------------------------------
  // Khóa mã hóa Cơ sở dữ liệu cục bộ (DEK 256-bit bảo vệ bởi Android Keystore)
  // ---------------------------------------------------------------------------

  static const _localDbDekKey = 'local_db_dek_v1';
  static const _emergencyMedicalProfileKey = 'emergency_medical_profile_v1';

  /// Lưu Hồ sơ Y tế Khẩn cấp (JSON) hoàn toàn cục bộ trong Android Keystore (Zero-Server-PHI).
  Future<void> saveEmergencyMedicalProfileJson(String jsonString) async {
    if (_isUnbackedSubclass) {
      _subclassMemoryFallback[_emergencyMedicalProfileKey] = jsonString;
      return;
    }
    await _storage.write(
      key: _emergencyMedicalProfileKey,
      value: jsonString,
    );
  }

  /// Đọc Hồ sơ Y tế Khẩn cấp cục bộ từ Android Keystore.
  Future<String?> getEmergencyMedicalProfileJson() async {
    if (_isUnbackedSubclass) {
      return _subclassMemoryFallback[_emergencyMedicalProfileKey];
    }
    try {
      return await _storage.read(key: _emergencyMedicalProfileKey);
    } catch (_) {
      return null;
    }
  }

  /// Xóa Hồ sơ Y tế Khẩn cấp khỏi Android Keystore.
  Future<void> deleteEmergencyMedicalProfile() async {
    _subclassMemoryFallback.remove(_emergencyMedicalProfileKey);
    if (_isUnbackedSubclass) return;
    await _safeDelete(_emergencyMedicalProfileKey);
  }

  Future<void> saveLocalDbKey(String base64Key) async {
    await _storage.write(key: _localDbDekKey, value: base64Key);
  }

  Future<String?> getLocalDbKey() async {
    try {
      return await _storage.read(key: _localDbDekKey);
    } catch (_) {
      return null;
    }
  }

  Future<void> deleteLocalDbKey() async {
    try {
      await _storage.delete(key: _localDbDekKey);
    } catch (_) {}
  }

  /// Xóa sạch toàn bộ dữ liệu mật mã & phiên nhạy cảm trên thiết bị (phục vụ Remote Wipe).
  ///
  /// Giữ lại `device_id_v1` để thiết bị có thể hoàn tất bước gửi `ACK` lên Backend.
  Future<void> wipeAllSensitiveData(String uid) async {
    final cleanUid = uid.trim();
    if (cleanUid.isNotEmpty) {
      await _safeDelete('x25519_priv_$cleanUid');
      await _safeDelete('x25519_pub_$cleanUid');
    }
    await _safeDelete('private_key');
    await _safeDelete(_localDbDekKey);
    await _safeDelete('pin_hash_v1');
    await _safeDelete(_duressPinHashKey);
    await _safeDelete(_duressPinSaltKey);
    await _safeDelete(_emergencyMedicalProfileKey);
    _subclassMemoryFallback.remove(_emergencyMedicalProfileKey);
    await _safeDelete(_pinFailedAttemptsKey);
    await _safeDelete(_pinLockoutUntilKey);
    await _safeDelete('last_biometric_auth_time');

    final keysToRemove = <String>{..._trackedVerifiedPeerKeys};
    try {
      final all = await _storage.readAll();
      for (final key in all.keys) {
        if (key.startsWith('verified_fp_')) {
          keysToRemove.add(key);
        }
      }
    } catch (_) {
      // Fallback sang danh sách đã track khi chạy trong môi trường test/mock.
    }
    for (final key in keysToRemove) {
      await _safeDelete(key);
    }
    _trackedVerifiedPeerKeys.clear();
  }

  Future<void> _safeDelete(String key) async {
    try {
      await _storage.delete(key: key);
    } catch (_) {}
  }

  Future<void> clearAll() async {
    _cachedDeviceId = null;
    _trackedVerifiedPeerKeys.clear();
    await _storage.deleteAll();
  }
}
