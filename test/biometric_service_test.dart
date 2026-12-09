import 'package:flutter_test/flutter_test.dart';
import 'package:local_auth/local_auth.dart';
import 'package:sos_safe_family/data/services/biometric_service.dart';
import 'package:sos_safe_family/data/services/crypto_service.dart';
import 'package:sos_safe_family/data/services/secure_storage_service.dart';

class MockSecureStorage extends SecureStorageService {
  final Map<String, String> _data = {};

  @override
  bool get isKeystoreBacked => false;

  @override
  Future<void> savePinHash(String hash) async {
    _data['pin_hash_v1'] = hash;
  }

  @override
  Future<String?> getPinHash() async {
    return _data['pin_hash_v1'];
  }

  @override
  Future<void> deletePinHash() async {
    _data.remove('pin_hash_v1');
  }

  @override
  Future<void> saveLastBiometricAuthTime(DateTime time) async {
    _data['last_biometric_auth_time'] = time.toIso8601String();
  }

  @override
  Future<DateTime?> getLastBiometricAuthTime() async {
    final str = _data['last_biometric_auth_time'];
    if (str == null) return null;
    return DateTime.tryParse(str);
  }

  @override
  Future<void> clearLastBiometricAuthTime() async {
    _data.remove('last_biometric_auth_time');
  }
}

class FakeLocalAuth extends Fake implements LocalAuthentication {
  bool isSupported = false;
  bool canCheck = false;
  List<BiometricType> biometrics = [];
  bool authResult = false;

  @override
  Future<bool> isDeviceSupported() async => isSupported;

  @override
  Future<bool> get canCheckBiometrics async => canCheck;

  @override
  Future<List<BiometricType>> getAvailableBiometrics() async => biometrics;

  @override
  dynamic noSuchMethod(Invocation invocation) {
    if (invocation.memberName == #authenticate) {
      return Future.value(authResult);
    }
    return super.noSuchMethod(invocation);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('BiometricService Unit & Security TTL Tests', () {
    late MockSecureStorage storage;
    late CryptoService crypto;
    late FakeLocalAuth localAuth;
    late BiometricService bioService;

    setUp(() {
      storage = MockSecureStorage();
      crypto = CryptoService();
      localAuth = FakeLocalAuth();
      bioService = BiometricService(
        localAuthentication: localAuth,
        secureStorage: storage,
        cryptoService: crypto,
      );
    });

    test('1. Trạng thái ban đầu: isUnlockedThisSession là false khi chưa xác thực', () {
      expect(bioService.isUnlockedThisSession, isFalse);
    });

    test('2. Xác thực thành công: isUnlockedThisSession là true và lưu timestamp vào storage', () async {
      await bioService.registerPin('123456');
      expect(bioService.isUnlockedThisSession, isTrue);

      final authTime = await storage.getLastBiometricAuthTime();
      expect(authTime, isNotNull);
      expect(DateTime.now().difference(authTime!).inSeconds < 5, isTrue);
    });

    test('3. authenticateSensitiveAccess: trả về success ngay nếu phiên còn hiệu lực', () async {
      await bioService.registerPin('654321');
      expect(bioService.isUnlockedThisSession, isTrue);

      final result = await bioService.authenticateSensitiveAccess(
        localizedReason: 'Mở khóa dữ liệu nhạy cảm',
      );
      expect(result, equals(BiometricResult.success));
    });

    test('4. Phiên 7 ngày TTL: tự động hết hạn và xóa sạch storage khi quá 7 ngày', () async {
      await bioService.registerPin('123456');
      expect(bioService.isUnlockedThisSession, isTrue);

      // Đặt thời điểm xác thực lùi về 8 ngày trước
      final pastTime = DateTime.now().subtract(const Duration(days: 8));
      bioService.setLastAuthenticatedAtForTesting(pastTime);
      await storage.saveLastBiometricAuthTime(pastTime);

      // Getter phát hiện quá hạn -> trả về false và kích hoạt clearLastBiometricAuthTime
      expect(bioService.isUnlockedThisSession, isFalse);
      expect(await storage.getLastBiometricAuthTime(), isNull);
    });

    test('5. Giá trị biên chính xác của TTL 7 ngày (7 days - 1s vs 7 days + 1s)', () async {
      await bioService.registerPin('888999');

      // Điểm biên hợp lệ: 7 ngày trừ 1 giây
      final validTime = DateTime.now().subtract(
        const Duration(days: 7) - const Duration(seconds: 1),
      );
      bioService.setLastAuthenticatedAtForTesting(validTime);
      await storage.saveLastBiometricAuthTime(validTime);

      expect(bioService.isUnlockedThisSession, isTrue);
      expect(await storage.getLastBiometricAuthTime(), isNotNull);

      // Điểm biên quá hạn: 7 ngày cộng 1 giây
      final expiredTime = DateTime.now().subtract(
        const Duration(days: 7) + const Duration(seconds: 1),
      );
      bioService.setLastAuthenticatedAtForTesting(expiredTime);
      await storage.saveLastBiometricAuthTime(expiredTime);

      expect(bioService.isUnlockedThisSession, isFalse);
      expect(await storage.getLastBiometricAuthTime(), isNull);
    });

    test('6. lock() thu hồi ngay lập tức trạng thái mở khóa', () async {
      await bioService.registerPin('111222');
      expect(bioService.isUnlockedThisSession, isTrue);

      await bioService.lock();
      expect(bioService.isUnlockedThisSession, isFalse);
    });

    test('7. authenticateSensitiveAccess khi phiên hết hạn: từ chối truy cập và yêu cầu PIN', () async {
      await bioService.registerPin('333444');
      final pastTime = DateTime.now().subtract(const Duration(days: 10));
      bioService.setLastAuthenticatedAtForTesting(pastTime);
      await storage.saveLastBiometricAuthTime(pastTime);

      localAuth.isSupported = false;
      localAuth.canCheck = false;

      final result = await bioService.authenticateSensitiveAccess(
        localizedReason: 'Kiểm tra mở khóa khi hết hạn',
      );
      expect(result, equals(BiometricResult.unavailableNeedsPin));
    });

    test('8. Tái xác thực thành công sau khi hết hạn: khôi phục phiên và cập nhật timestamp mới', () async {
      await bioService.registerPin('555666');
      final pastTime = DateTime.now().subtract(const Duration(days: 9));
      bioService.setLastAuthenticatedAtForTesting(pastTime);
      await storage.saveLastBiometricAuthTime(pastTime);

      expect(bioService.isUnlockedThisSession, isFalse);

      // Xác thực lại bằng PIN đúng
      final verifySuccess = await bioService.verifyPin('555666');
      expect(verifySuccess, isTrue);
      expect(bioService.isUnlockedThisSession, isTrue);

      final newAuthTime = await storage.getLastBiometricAuthTime();
      expect(newAuthTime, isNotNull);
      expect(DateTime.now().difference(newAuthTime!).inSeconds < 5, isTrue);
    });
  });
}
