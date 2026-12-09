import 'dart:convert';
import 'dart:math';

import 'package:cryptography/cryptography.dart';
import 'package:flutter/foundation.dart';
import 'package:sos_safe_family/data/services/backend_api_client.dart';
import 'package:sos_safe_family/data/services/crypto_service.dart';
import 'package:sos_safe_family/data/services/secure_storage_service.dart';

class ExistingBackupConflictException implements Exception {
  const ExistingBackupConflictException([
    this.message =
        'Bản sao lưu khóa đã tồn tại trên máy chủ. Vui lòng xác nhận ghi đè.',
  ]);

  final String message;

  @override
  String toString() => 'ExistingBackupConflictException: $message';
}

/// Lỗi ném ra khi người dùng nhập sai mật mã khôi phục.
class InvalidPassphraseException implements Exception {
  const InvalidPassphraseException([
    this.message =
        'Mật mã khôi phục không đúng. Không thể giải mã bản sao lưu.',
  ]);

  final String message;

  @override
  String toString() => 'InvalidPassphraseException: $message';
}

/// Lỗi ném ra khi dữ liệu bản sao lưu bị can thiệp (MAC tag sai, thiếu trường, AAD sai).
class BackupTamperedException implements Exception {
  const BackupTamperedException([
    this.message =
        'Dữ liệu bản sao lưu đã bị can thiệp hoặc không hợp lệ (MAC không khớp).',
  ]);

  final String message;

  @override
  String toString() => 'BackupTamperedException: $message';
}

/// Lỗi ném ra khi khóa riêng giải mã được không khớp với khóa công khai định danh.
class KeyMismatchException implements Exception {
  const KeyMismatchException([
    this.message =
        'Khóa riêng khôi phục không khớp với khóa công khai định danh của tài khoản.',
  ]);

  final String message;

  @override
  String toString() => 'KeyMismatchException: $message';
}

/// Lỗi ném ra khi thiết bị đã tồn tại cặp khóa khác và người dùng chưa xác nhận ghi đè.
class ExistingKeyConflictException implements Exception {
  const ExistingKeyConflictException([
    this.message =
        'Thiết bị đã tồn tại cặp khóa E2EE khác. Cần xác nhận rõ ràng trước khi ghi đè.',
  ]);

  final String message;

  @override
  String toString() => 'ExistingKeyConflictException: $message';
}

/// Lỗi ném ra khi người dùng thử sai mật mã liên tiếp vượt quá ngưỡng cho phép (Rate Limit).
class BackupRateLimitException implements Exception {
  const BackupRateLimitException(
    this.waitSeconds, [
    this.message =
        'Đã thử sai mật mã nhiều lần. Vui lòng đợi trước khi thử lại.',
  ]);

  final int waitSeconds;
  final String message;

  @override
  String toString() =>
      'BackupRateLimitException: $message (Vui lòng đợi $waitSeconds giây)';
}

/// Dịch vụ sao lưu & khôi phục khóa riêng X25519 bằng mật mã dự phòng.
///
/// Bản mã hóa (PBKDF2-HMAC-SHA256 + AES-256-GCM + AAD) được lưu vào bảng
/// `user_key_backups` trên MySQL qua Backend API `/api/key-backups/me`.
class KeyBackupService {
  KeyBackupService({
    BackendApiClient? apiClient,
    SecureStorageService? secureStorage,
    CryptoService? cryptoService,
  })  : _apiClient = apiClient ?? HttpBackendApiClient.shared,
        _storage = secureStorage ?? SecureStorageService(),
        _crypto = cryptoService ?? CryptoService();

  final BackendApiClient _apiClient;
  final SecureStorageService _storage;
  final CryptoService _crypto;

  static const int pbkdf2Iterations = 100000;
  static const int saltLength = 16;
  static const int nonceLength = 12;
  static const int derivedKeyBits = 256;

  static const String backupVersion = 'v2';
  static const String legacyVersion = 'v1';

  final Random _random = Random.secure();
  final AesGcm _aesGcm = AesGcm.with256bits();

  static final Map<String, List<DateTime>> _failedAttempts = {};

  Future<Map<String, dynamic>?> _fetchBackupRecord() async {
    final resp = await _apiClient.get('/api/key-backups/me');
    if (resp['exists'] == false || resp['backup'] == null) {
      return null;
    }
    return Map<String, dynamic>.from(resp['backup'] as Map);
  }

  Future<bool> hasRemoteBackup(String uid) async {
    final cleanUid = uid.trim();
    if (cleanUid.isEmpty) return false;
    try {
      final data = await _fetchBackupRecord();
      return data != null;
    } catch (e) {
      debugPrint('[KeyBackupService] hasRemoteBackup lỗi: $e');
      return false;
    }
  }

  Future<Map<String, dynamic>?> getBackupMetadata(String uid) async {
    final cleanUid = uid.trim();
    if (cleanUid.isEmpty) return null;
    try {
      final data = await _fetchBackupRecord();
      if (data == null) return null;
      return <String, dynamic>{
        'version': data['version'] ?? 'v1',
        'alg': data['alg'] ?? 'PBKDF2-HMAC-SHA256-AES-256-GCM',
        'iterations': data['iterations'] ?? pbkdf2Iterations,
        'publicKey': data['publicKey'] ?? '',
        'publicKeyFingerprint': data['publicKeyFingerprint'] ?? '',
        'createdAt': data['createdAt'],
      };
    } catch (e) {
      debugPrint('[KeyBackupService] getBackupMetadata lỗi: $e');
      return null;
    }
  }

  Future<bool> createBackup({
    required String uid,
    required String passphrase,
    bool overwriteExisting = false,
  }) async {
    final cleanUid = uid.trim();
    if (cleanUid.isEmpty) {
      throw const InvalidPassphraseException('Thiếu định danh người dùng.');
    }
    _validatePassphrase(passphrase);

    // Kiểm tra trước xung đột bản sao lưu nếu chưa bật overwriteExisting
    if (!overwriteExisting) {
      final existing = await _fetchBackupRecord();
      if (existing != null) {
        throw const ExistingBackupConflictException();
      }
    }

    final privateKeyB64 = await _storage.getUserPrivateKey(cleanUid);
    if (privateKeyB64 == null || privateKeyB64.isEmpty) {
      throw StateError(
        'Không tìm thấy khóa riêng trong Keystore — chưa thể tạo bản sao lưu.',
      );
    }

    var publicKeyB64 = await _storage.getUserPublicKey(cleanUid) ?? '';
    if (publicKeyB64.isEmpty) {
      publicKeyB64 = await _crypto.derivePublicKeyFromPrivateKey(privateKeyB64);
      await _storage.saveUserPublicKey(cleanUid, publicKeyB64);
    }

    final isMatch = await _crypto.verifyKeyPairMatch(
      privateKeyB64: privateKeyB64,
      publicKeyB64: publicKeyB64,
    );
    if (!isMatch) {
      throw const KeyMismatchException(
        'Khóa riêng và khóa công khai trong Keystore không khớp.',
      );
    }

    final fingerprint = await _crypto.getPublicKeyFingerprint(publicKeyB64);

    final salt = _randomBytes(saltLength);
    final derivedKey = await _deriveKey(passphrase, salt);

    final aad = buildAad(
      version: backupVersion,
      alg: 'PBKDF2-HMAC-SHA256-AES-256-GCM',
      iterations: pbkdf2Iterations,
      uid: cleanUid,
      publicKey: publicKeyB64,
    );

    final nonce = _randomBytes(nonceLength);
    final secretBox = await _aesGcm.encrypt(
      utf8.encode(privateKeyB64),
      secretKey: derivedKey,
      nonce: nonce,
      aad: aad,
    );

    try {
      await _apiClient.put('/api/key-backups/me', <String, dynamic>{
        'version': backupVersion,
        'alg': 'PBKDF2-HMAC-SHA256-AES-256-GCM',
        'iterations': pbkdf2Iterations,
        'salt': base64Encode(salt),
        'nonce': base64Encode(nonce),
        'ciphertext': base64Encode(secretBox.cipherText),
        'mac': base64Encode(secretBox.mac.bytes),
        'publicKey': publicKeyB64,
        'publicKeyFingerprint': fingerprint,
        'overwriteExisting': overwriteExisting,
      });
    } on ConflictException {
      throw const ExistingBackupConflictException();
    }

    debugPrint(
      '[KeyBackupService] Đã tạo bản sao lưu khóa E2EE v2 an toàn trên MySQL cho UID: $cleanUid',
    );
    return true;
  }

  Future<String> restoreBackup({
    required String uid,
    required String passphrase,
    bool overwriteExisting = false,
    String? expectedPublicKey,
  }) async {
    final cleanUid = uid.trim();
    if (cleanUid.isEmpty) {
      throw const InvalidPassphraseException('Thiếu định danh người dùng.');
    }

    final remainingWait = getRemainingRateLimitSeconds(cleanUid);
    if (remainingWait > 0) {
      throw BackupRateLimitException(remainingWait);
    }

    _validatePassphrase(passphrase);

    final Map<String, dynamic> data;
    try {
      final fetched = await _fetchBackupRecord();
      if (fetched == null) {
        throw StateError('Không tìm thấy bản sao lưu khóa E2EE trên máy chủ.');
      }
      data = fetched;
    } on StateError {
      rethrow;
    } catch (e) {
      throw StateError('Không tải được bản sao lưu khóa E2EE: $e');
    }

    final existingPriv = await _storage.getUserPrivateKey(cleanUid);
    final backupPubKey = (data['publicKey'] as String?) ?? '';

    if (existingPriv != null && existingPriv.isNotEmpty && !overwriteExisting) {
      final isCurrentMatching = await _crypto.verifyKeyPairMatch(
        privateKeyB64: existingPriv,
        publicKeyB64: backupPubKey,
      );
      if (!isCurrentMatching) {
        throw const ExistingKeyConflictException(
          'Thiết bị đã tồn tại cặp khóa E2EE khác. Cần xác nhận rõ ràng trước khi ghi đè.',
        );
      }
    }

    final version = (data['version'] as String?) ?? legacyVersion;
    if (version != backupVersion && version != legacyVersion) {
      throw BackupTamperedException(
        'Phiên bản bản sao lưu không được hỗ trợ ($version). Không thể khôi phục.',
      );
    }

    final alg = (data['alg'] as String?) ?? 'PBKDF2-HMAC-SHA256-AES-256-GCM';
    final iterations =
        (data['iterations'] as num?)?.toInt() ?? pbkdf2Iterations;
    final saltB64 = data['salt'] as String?;
    final nonceB64 = data['nonce'] as String?;
    final cipherB64 = data['ciphertext'] as String?;
    final macB64 = data['mac'] as String?;

    if (saltB64 == null ||
        nonceB64 == null ||
        cipherB64 == null ||
        macB64 == null) {
      throw const BackupTamperedException(
        'Bản sao lưu thiếu trường bắt buộc — dữ liệu có thể bị can thiệp.',
      );
    }

    final List<int> salt;
    final List<int> nonce;
    final List<int> ciphertext;
    final List<int> mac;
    try {
      salt = base64Decode(saltB64);
      nonce = base64Decode(nonceB64);
      ciphertext = base64Decode(cipherB64);
      mac = base64Decode(macB64);
    } catch (e) {
      throw BackupTamperedException(
        'Bản sao lưu chứa dữ liệu Base64 không hợp lệ: $e',
      );
    }

    final derivedKey = await _deriveKey(
      passphrase,
      salt,
      iterations: iterations,
    );

    final List<int> aad;
    if (version == backupVersion) {
      aad = buildAad(
        version: version,
        alg: alg,
        iterations: iterations,
        uid: cleanUid,
        publicKey: backupPubKey,
      );
    } else {
      aad = const <int>[];
    }

    final String privateKeyB64;
    try {
      final plain = await _aesGcm.decrypt(
        SecretBox(ciphertext, nonce: nonce, mac: Mac(mac)),
        secretKey: derivedKey,
        aad: aad,
      );
      privateKeyB64 = utf8.decode(plain);
    } on SecretBoxAuthenticationError {
      _recordFailedAttempt(cleanUid);
      debugPrint(
        '[KeyBackupService] Khôi phục thất bại: MAC không hợp lệ (sai mật mã hoặc bị can thiệp).',
      );
      throw const InvalidPassphraseException();
    } catch (e) {
      _recordFailedAttempt(cleanUid);
      throw BackupTamperedException('Không giải mã được bản sao lưu: $e');
    }

    final derivedPubB64 = await _crypto.derivePublicKeyFromPrivateKey(
      privateKeyB64,
    );
    if (backupPubKey.isNotEmpty && derivedPubB64 != backupPubKey) {
      _recordFailedAttempt(cleanUid);
      throw const KeyMismatchException(
        'Khóa riêng khôi phục không khớp với khóa công khai trong bản sao lưu.',
      );
    }

    if (expectedPublicKey != null &&
        expectedPublicKey.isNotEmpty &&
        derivedPubB64 != expectedPublicKey) {
      _recordFailedAttempt(cleanUid);
      throw const KeyMismatchException(
        'Khóa riêng khôi phục không khớp với khóa công khai của tài khoản trên hệ thống.',
      );
    }

    _resetFailedAttempts(cleanUid);
    await _storage.saveUserPrivateKey(cleanUid, privateKeyB64);
    await _storage.saveUserPublicKey(cleanUid, derivedPubB64);

    debugPrint(
      '[KeyBackupService] ✅ Đã khôi phục và xác thực cặp khóa E2EE thành công cho UID: $cleanUid',
    );
    return privateKeyB64;
  }

  Future<void> deleteBackup(String uid) async {
    final cleanUid = uid.trim();
    if (cleanUid.isEmpty) return;
    try {
      await _apiClient.delete('/api/key-backups/me');
      debugPrint(
        '[KeyBackupService] Đã xóa bản sao lưu E2EE của UID: $cleanUid',
      );
    } catch (e) {
      debugPrint('[KeyBackupService] deleteBackup lỗi: $e');
    }
  }

  int getRemainingRateLimitSeconds(String uid) {
    final cleanUid = uid.trim();
    final attempts = _failedAttempts[cleanUid];
    if (attempts == null || attempts.isEmpty) return 0;

    final now = DateTime.now();
    attempts.removeWhere((t) => now.difference(t) > const Duration(minutes: 5));

    if (attempts.length >= 6) {
      final last = attempts.last;
      final elapsed = now.difference(last).inSeconds;
      if (elapsed < 30) return 30 - elapsed;
    } else if (attempts.length >= 5) {
      final last = attempts.last;
      final elapsed = now.difference(last).inSeconds;
      if (elapsed < 10) return 10 - elapsed;
    } else if (attempts.length >= 4) {
      final last = attempts.last;
      final elapsed = now.difference(last).inSeconds;
      if (elapsed < 3) return 3 - elapsed;
    }
    return 0;
  }

  void _recordFailedAttempt(String uid) {
    final cleanUid = uid.trim();
    final list = _failedAttempts.putIfAbsent(cleanUid, () => <DateTime>[]);
    list.add(DateTime.now());
  }

  void _resetFailedAttempts(String uid) {
    final cleanUid = uid.trim();
    _failedAttempts.remove(cleanUid);
  }

  @visibleForTesting
  static void clearRateLimitHistory() {
    _failedAttempts.clear();
  }

  Future<SecretKey> _deriveKey(
    String passphrase,
    List<int> salt, {
    int iterations = pbkdf2Iterations,
  }) async {
    final pbkdf2 = Pbkdf2(
      macAlgorithm: Hmac.sha256(),
      iterations: iterations,
      bits: derivedKeyBits,
    );
    return pbkdf2.deriveKey(
      secretKey: SecretKey(utf8.encode(passphrase)),
      nonce: salt,
    );
  }

  static List<int> buildAad({
    required String version,
    required String alg,
    required int iterations,
    required String uid,
    required String publicKey,
  }) {
    return utf8.encode('$version|$alg|$iterations|$uid|$publicKey');
  }

  void _validatePassphrase(String passphrase) {
    if (passphrase.length < 6) {
      throw const InvalidPassphraseException(
        'Mật mã khôi phục phải có ít nhất 6 ký tự.',
      );
    }
  }

  List<int> _randomBytes(int length) {
    final out = Uint8List(length);
    for (var i = 0; i < length; i++) {
      out[i] = _random.nextInt(256);
    }
    return out;
  }
}
