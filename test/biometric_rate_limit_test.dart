import 'package:flutter_test/flutter_test.dart';
import 'package:local_auth/local_auth.dart';
import 'package:sos_safe_family/data/services/biometric_service.dart';
import 'package:sos_safe_family/data/services/crypto_service.dart';
import 'package:sos_safe_family/data/services/secure_storage_service.dart';

class _MemoryStorage extends SecureStorageService {
  String? pinHash;
  int failedAttempts = 0;
  DateTime? lockoutUntil;
  DateTime? lastAuth;

  @override
  bool get isKeystoreBacked => false;
  @override
  Future<String?> getPinHash() async => pinHash;
  @override
  Future<void> savePinHash(String hash) async => pinHash = hash;
  @override
  Future<int> getPinFailedAttempts() async => failedAttempts;
  @override
  Future<void> savePinFailedAttempts(int count) async => failedAttempts = count;
  @override
  Future<DateTime?> getPinLockoutUntil() async => lockoutUntil;
  @override
  Future<void> savePinLockoutUntil(DateTime? time) async => lockoutUntil = time;
  @override
  Future<void> clearPinLockout() async {
    failedAttempts = 0;
    lockoutUntil = null;
  }

  @override
  Future<void> saveLastBiometricAuthTime(DateTime time) async =>
      lastAuth = time;
  @override
  Future<DateTime?> getLastBiometricAuthTime() async => lastAuth;
  @override
  Future<void> clearLastBiometricAuthTime() async => lastAuth = null;
}

class _FakeLocalAuth extends Fake implements LocalAuthentication {}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Biometric PIN lockout', () {
    late _MemoryStorage storage;
    late BiometricService service;

    setUp(() {
      storage = _MemoryStorage();
      service = BiometricService(
        secureStorage: storage,
        localAuthentication: _FakeLocalAuth(),
        cryptoService: CryptoService(),
      );
    });

    tearDown(() => service.dispose());

    test(
      'locks after five invalid PIN attempts and rejects the correct PIN',
      () async {
        await service.registerPin('123456');
        await service.lock();
        for (var i = 0; i < BiometricService.maxFailedPinAttempts; i++) {
          expect(await service.verifyPin('000000'), isFalse);
        }
        expect(await service.isPinLockedOut(), isTrue);
        expect(await service.getRemainingPinLockoutSeconds(), greaterThan(0));
        await expectLater(
          service.verifyPin('123456'),
          throwsA(isA<PinLockoutException>()),
        );
      },
    );

    test('correct PIN before threshold clears failed attempts', () async {
      await service.registerPin('123456');
      await service.lock();
      expect(await service.verifyPin('000000'), isFalse);
      expect(await service.verifyPin('000000'), isFalse);
      expect(await service.verifyPin('123456'), isTrue);
      expect(storage.failedAttempts, 0);
      expect(storage.lockoutUntil, isNull);
    });
  });
}
