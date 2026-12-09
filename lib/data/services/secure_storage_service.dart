import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart'
    hide AndroidOptions;
import 'package:flutter_secure_storage/flutter_secure_storage.dart' as fss;

/// Cấu hình AndroidOptions tương thích và tăng cường bảo mật trên Android Keystore.
class AndroidOptions extends fss.AndroidOptions {
  final bool encryptedSharedPreferences;
  final List<String> aesGcmMasterKeys;

  const AndroidOptions({
    super.resetOnError = true,
    this.encryptedSharedPreferences = true,
    this.aesGcmMasterKeys = const ['sos_master_key'],
    super.migrateOnAlgorithmChange,
    super.migrateWithBackup,
    super.enforceBiometrics,
    super.requireBiometricsPerOperation,
    super.keyCipherAlgorithm,
    super.storageCipherAlgorithm,
    super.biometricType,
    super.requireBiometricConfirmation,
    super.preferencesKeyPrefix,
    super.storageNamespace,
    super.biometricPromptTitle,
    super.biometricPromptSubtitle,
    super.biometricPromptNegativeButton,
  });
}

/// Dịch vụ lưu trữ an toàn bọc ngoài `FlutterSecureStorage`.
///
/// Trên Android, cấu hình `encryptedSharedPreferences: true` và `aesGcmMasterKeys`
/// sử dụng MasterKey lưu trong Android Keystore (TEE / StrongBox) để mã hóa dữ liệu.
class SecureStorageService {
  @visibleForTesting
  static const androidOptions = AndroidOptions(
    resetOnError: true,
    encryptedSharedPreferences: true,
    aesGcmMasterKeys: ['sos_master_key'],
  );

  static const _androidOptions = AndroidOptions(
    resetOnError: true,
    encryptedSharedPreferences: true,
    aesGcmMasterKeys: ['sos_master_key'],
  );

  static const _iosOptions = IOSOptions(
    accessibility: KeychainAccessibility.first_unlock,
  );

  static const FlutterSecureStorage _defaultStorage = FlutterSecureStorage(
    aOptions: _androidOptions,
    iOptions: _iosOptions,
  );

  final FlutterSecureStorage _storage;

  SecureStorageService({FlutterSecureStorage? storage})
      : _storage = storage ?? _defaultStorage;

  /// Đánh giá xem phiên bản storage này có được hỗ trợ bởi Android Keystore thật hay không.
  bool get isKeystoreBacked => identical(_storage, _defaultStorage);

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
        const Duration(milliseconds: 300),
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
    await _storage.write(
      key: 'verified_fp_$peerUid',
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

  // ---------------------------------------------------------------------------
  // Khóa mã hóa Cơ sở dữ liệu cục bộ (DEK 256-bit bảo vệ bởi Android Keystore)
  // ---------------------------------------------------------------------------

  static const _localDbDekKey = 'local_db_dek_v1';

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

  Future<void> clearAll() async {
    await _storage.deleteAll();
  }
}
