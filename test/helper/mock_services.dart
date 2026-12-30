import 'package:flutter_test/flutter_test.dart';
import 'package:local_auth/local_auth.dart';
import 'package:sos_safe_family/data/services/secure_storage_service.dart';
import 'package:sos_safe_family/data/services/biometric_service.dart';
import 'package:sos_safe_family/data/services/native_security_service.dart';
import 'package:sos_safe_family/data/services/crypto_service.dart';

/// Bộ nhớ an toàn in-memory thay thế cho Android Keystore / FlutterSecureStorage.
/// Hỗ trợ đầy đủ lưu trữ khóa X25519 (theo UID và toàn cục), mã PIN, PIN hash,
/// và mốc thời gian xác thực sinh trắc học.
class FakeSecureStorageService extends SecureStorageService {
  final Map<String, String> memory = {};

  @override
  bool get isKeystoreBacked => false;

  @override
  Future<String?> getLocalDbKey() async => memory['local_db_dek_v1'];

  @override
  Future<void> saveLocalDbKey(String base64Key) async {
    memory['local_db_dek_v1'] = base64Key;
  }

  @override
  Future<void> deleteLocalDbKey() async {
    memory.remove('local_db_dek_v1');
  }

  // --- X25519 Keys per UID ---

  @override
  Future<void> saveUserPrivateKey(String uid, String privateKeyBase64) async {
    memory['x25519_priv_$uid'] = privateKeyBase64;
  }

  @override
  Future<String?> getUserPrivateKey(String uid) async {
    return memory['x25519_priv_$uid'];
  }

  @override
  Future<void> saveUserPublicKey(String uid, String publicKeyBase64) async {
    memory['x25519_pub_$uid'] = publicKeyBase64;
  }

  @override
  Future<String?> getUserPublicKey(String uid) async {
    return memory['x25519_pub_$uid'];
  }

  @override
  Future<void> deleteUserKeys(String uid) async {
    memory.remove('x25519_priv_$uid');
    memory.remove('x25519_pub_$uid');
  }

  // --- Global Keys ---

  @override
  Future<void> savePrivateKey(String privateKeyBase64) async {
    memory['private_key'] = privateKeyBase64;
  }

  @override
  Future<String?> getPrivateKey() async {
    return memory['private_key'];
  }

  // --- PIN & PIN Hash ---

  @override
  Future<void> savePin(String pin) async {
    memory['pin'] = pin;
  }

  @override
  Future<String?> getPin() async {
    return memory['pin'];
  }

  @override
  Future<void> savePinHash(String hash) async {
    memory['pin_hash_v1'] = hash;
  }

  @override
  Future<String?> getPinHash() async {
    return memory['pin_hash_v1'];
  }

  @override
  Future<void> deletePinHash() async {
    memory.remove('pin_hash_v1');
  }

  // --- Biometric Auth Session ---

  @override
  Future<void> saveLastBiometricAuthTime(DateTime time) async {
    memory['last_biometric_auth_time'] = time.toIso8601String();
  }

  @override
  Future<DateTime?> getLastBiometricAuthTime() async {
    final str = memory['last_biometric_auth_time'];
    if (str == null || str.isEmpty) return null;
    return DateTime.tryParse(str);
  }

  @override
  Future<void> clearLastBiometricAuthTime() async {
    memory.remove('last_biometric_auth_time');
  }

  @override
  Future<void> clearAll() async {
    memory.clear();
  }
}

/// Giả lập LocalAuthentication của hệ điều hành.
class FakeLocalAuthentication extends Fake implements LocalAuthentication {
  bool isSupported = true;
  bool canCheck = true;
  List<BiometricType> availableBiometrics = [BiometricType.fingerprint];
  bool authenticateResult = true;

  @override
  Future<bool> isDeviceSupported() async => isSupported;

  @override
  Future<bool> get canCheckBiometrics async => canCheck;

  @override
  Future<List<BiometricType>> getAvailableBiometrics() async =>
      availableBiometrics;

  @override
  dynamic noSuchMethod(Invocation invocation) {
    if (invocation.memberName == #authenticate) {
      return Future.value(authenticateResult);
    }
    return super.noSuchMethod(invocation);
  }
}

/// Dịch vụ sinh trắc học giả lập cho kiểm thử E2E.
class FakeBiometricService extends BiometricService {
  FakeBiometricService({
    FakeLocalAuthentication? localAuth,
    FakeSecureStorageService? storage,
    CryptoService? crypto,
  })  : _fakeLocalAuth = localAuth ?? FakeLocalAuthentication(),
        _fakeStorage = storage ?? FakeSecureStorageService(),
        super(
          localAuthentication: localAuth ?? FakeLocalAuthentication(),
          secureStorage: storage ?? FakeSecureStorageService(),
          cryptoService: crypto ?? CryptoService(),
        );

  final FakeLocalAuthentication _fakeLocalAuth;
  final FakeSecureStorageService _fakeStorage;

  bool _overrideUnlocked = false;
  DateTime? _overrideAuthTime;

  FakeLocalAuthentication get localAuth => _fakeLocalAuth;
  FakeSecureStorageService get storage => _fakeStorage;

  void forceUnlock() {
    _overrideUnlocked = true;
    _overrideAuthTime = DateTime.now();
    notifyListeners();
  }

  void forceLock() {
    _overrideUnlocked = false;
    _overrideAuthTime = null;
    notifyListeners();
  }

  @override
  bool get isUnlockedThisSession {
    if (_overrideUnlocked) {
      if (_overrideAuthTime != null &&
          DateTime.now().difference(_overrideAuthTime!) <
              BiometricService.sessionTimeout) {
        return true;
      }
    }
    return super.isUnlockedThisSession;
  }
}

/// Giả lập NativeSecurityService (FLAG_SECURE & Root Detection).
class MockNativeSecurityService extends NativeSecurityService {
  bool flagSecureEnabled = false;
  bool isRootDetected = false;
  int setFlagCallCount = 0;
  int checkIntegrityCallCount = 0;

  @override
  Future<bool> setFlagSecure(bool enabled) async {
    setFlagCallCount++;
    flagSecureEnabled = enabled;
    return true;
  }

  @override
  Future<bool> checkDeviceIntegrity() async {
    checkIntegrityCallCount++;
    return isRootDetected;
  }
}
