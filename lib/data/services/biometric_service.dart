import 'dart:async';
import 'dart:io' show Platform;
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:local_auth/local_auth.dart';
import 'package:sos_safe_family/data/services/crypto_service.dart';
import 'package:sos_safe_family/data/services/secure_storage_service.dart';

/// Kết quả của một lần xác thực sinh trắc học.
enum BiometricResult {
  /// Xác thực thành công.
  success,

  /// Người dùng hủy (bấm Hủy / dùng back).
  cancelled,

  /// Thiết bị không có sinh trắc học hoặc chưa đăng ký, cần dùng mã PIN fallback.
  unavailableNeedsPin,

  /// Thiết bị gặp lỗi phần cứng tạm thời.
  unavailable,

  /// Lỗi khác (khóa tạm thời, quá nhiều lần thất bại, lỗi hệ thống...).
  failed,
}

/// Kết quả xác minh mã PIN hỗ trợ đồng thời PIN chính và Duress PIN (chống cưỡng bức).
enum PinVerificationOutcome {
  /// Khớp PIN chính an toàn.
  normal,

  /// Khớp Duress PIN (cưỡng bức) -> mở khóa / hủy ngụy trang trên UI, kích hoạt SOS ngầm.
  duress,

  /// Không khớp bất kỳ PIN nào.
  invalid,
}

/// Dịch vụ quản lý xác thực sinh trắc học cho các **vùng dữ liệu nhạy cảm**.
///
/// Theo nguyên tắc *Emergency Bypass*, service này **không** bảo vệ Bản đồ hay
/// nút SOS — nó chỉ được gọi khi người dùng truy cập gia đình, tin nhắn hoặc
/// nhật ký di chuyển.
///
/// Trạng thái mở khoá được duy trì an toàn trong **7 ngày (1 tuần)**: sau một lần
/// quét thành công, người dùng không bị hỏi lại liên tục. Khoá lại khi:
///  - phiên mở khóa quá [sessionTimeout] (7 ngày), hoặc
///  - người dùng đăng xuất / chủ động khoá (`lock()`).
class PinLockoutException implements Exception {
  const PinLockoutException(
    this.remainingSeconds, [
    this.message = 'Mã PIN đã bị khóa do nhập sai quá nhiều lần.',
  ]);

  final int remainingSeconds;
  final String message;

  @override
  String toString() => message;
}

class BiometricService extends ChangeNotifier {
  BiometricService({
    LocalAuthentication? localAuthentication,
    SecureStorageService? secureStorage,
    CryptoService? cryptoService,
    this.onBruteForceLockout,
  }) : _localAuth = localAuthentication ?? LocalAuthentication(),
       _storage = secureStorage ?? SecureStorageService(),
       _crypto = cryptoService ?? CryptoService() {
    _initPersistedSession();
  }

  final LocalAuthentication _localAuth;
  final SecureStorageService _storage;
  final CryptoService _crypto;

  /// Hook telemetry khi nhập sai PIN đạt ngưỡng khóa (5 lần) -> báo `BRUTE_FORCE`.
  void Function(int attempts)? onBruteForceLockout;

  /// Thời gian tối đa duy trì trạng thái "đã mở khoá" (1 tuần = 7 ngày).
  static const Duration sessionTimeout = Duration(days: 7);
  static const int maxFailedPinAttempts = 5;
  static const Duration defaultLockoutDuration = Duration(minutes: 15);

  bool _unlockedThisSession = false;
  DateTime? _lastAuthenticatedAt;
  bool _hasDuressPin = false;

  /// Trạng thái đồng bộ trong RAM cho biết thiết bị đã bật Duress PIN hay chưa.
  bool get hasDuressPinSync => _hasDuressPin;

  Future<void> _initPersistedSession() async {
    try {
      _hasDuressPin = await _storage.hasDuressPin();
    } catch (_) {}
    try {
      final last = await _storage.getLastBiometricAuthTime();
      if (last != null) {
        if (DateTime.now().difference(last) < sessionTimeout) {
          _unlockedThisSession = true;
          _lastAuthenticatedAt = last;
          notifyListeners();
        } else {
          await _storage.clearLastBiometricAuthTime();
        }
      }
    } catch (e) {
      debugPrint('[BiometricService] initPersistedSession skipped: $e');
    }
  }

  /// Người dùng đã xác thực thành công và còn trong thời hạn 7 ngày.
  bool get isUnlockedThisSession {
    if (!_unlockedThisSession) return false;
    final last = _lastAuthenticatedAt;
    if (last == null) return false;
    if (DateTime.now().difference(last) >= sessionTimeout) {
      _unlockedThisSession = false;
      unawaited(_storage.clearLastBiometricAuthTime());
      return false;
    }
    return true;
  }

  /// Thời điểm xác thực thành công gần nhất.
  DateTime? get lastAuthenticatedAt => _lastAuthenticatedAt;

  /// Thiết bị có hỗ trợ sinh trắc học (vân tay / khuôn mặt) hay không.
  Future<bool> canAuthenticate() async {
    try {
      if (!kIsWeb && !(Platform.isAndroid || Platform.isIOS)) {
        return false;
      }
      if (!await _localAuth.isDeviceSupported()) return false;
      if (!await _localAuth.canCheckBiometrics) return false;
      final List<BiometricType> enrolled = await _localAuth
          .getAvailableBiometrics();
      return enrolled.isNotEmpty;
    } catch (_) {
      return false;
    }
  }

  /// Kiểm tra xem người dùng đã đăng ký mã PIN fallback trong SecureStorage hay chưa.
  Future<bool> hasRegisteredPin() async {
    try {
      final stored = await _storage.getPinHash();
      return stored != null && stored.isNotEmpty;
    } catch (_) {
      return false;
    }
  }

  /// Kiểm tra xem người dùng đã đăng ký Duress PIN hay chưa.
  Future<bool> hasDuressPin() async {
    try {
      final value = await _storage.hasDuressPin();
      _hasDuressPin = value;
      return value;
    } catch (_) {
      return _hasDuressPin;
    }
  }

  /// Xóa Duress PIN khỏi Android Keystore.
  Future<void> clearDuressPin() async {
    await _storage.clearDuressPin();
    _hasDuressPin = false;
    notifyListeners();
  }

  /// Sinh cặp `(saltHex, '$saltHex:$hashHex')` theo chuẩn SHA-256 + 16-byte CSPRNG salt.
  Future<(String, String)> _hashPinWithRandomSalt(String pin) async {
    final rnd = Random.secure();
    final saltBytes = Uint8List.fromList(
      List<int>.generate(16, (_) => rnd.nextInt(256)),
    );
    final saltHex = saltBytes
        .map((b) => b.toRadixString(16).padLeft(2, '0'))
        .join();
    final hashHex = await _computePinDigest(saltHex, pin);
    return (saltHex, '$saltHex:$hashHex');
  }

  Future<String> _computePinDigest(String saltHex, String pin) async {
    final hashObj = await _crypto.sha256Hash('$saltHex$pin');
    return hashObj.bytes
        .map((b) => b.toRadixString(16).padLeft(2, '0'))
        .join();
  }

  Future<bool> _matchesStoredHash(String? stored, String candidatePin) async {
    // Luôn thực hiện phép băm giả ngay cả khi stored null để giữ thời gian chạy đồng nhất.
    const dummySalt = '00000000000000000000000000000000';
    const dummyHash =
        '0000000000000000000000000000000000000000000000000000000000000000';
    final hasValidFormat = stored != null && stored.contains(':');
    final parts = hasValidFormat ? stored.split(':') : <String>[dummySalt, dummyHash];
    final salt = parts.length == 2 ? parts[0] : dummySalt;
    final expected = parts.length == 2 ? parts[1] : dummyHash;
    final calculated = await _computePinDigest(salt, candidatePin);
    final eq = _constantTimeEquals(calculated, expected);
    return hasValidFormat && parts.length == 2 && eq;
  }

  /// Đăng ký mã PIN mới (yêu cầu đúng 6 chữ số).
  ///
  /// Sinh salt 16-byte từ Random.secure() và tính SHA-256(salt + pin) bằng CryptoService.
  /// Từ chối nếu trùng với Duress PIN hiện đang lưu.
  Future<void> registerPin(String pin) async {
    if (!RegExp(r'^\d{6}$').hasMatch(pin)) {
      throw ArgumentError('Mã PIN phải gồm đúng 6 chữ số');
    }
    final existingDuress = await _storage.getDuressPinHash();
    if (await _matchesStoredHash(existingDuress, pin)) {
      throw ArgumentError(
        'Mã PIN chính không được trùng với mã PIN khẩn cấp (Duress PIN).',
      );
    }

    final (_, formatted) = await _hashPinWithRandomSalt(pin);
    await _storage.savePinHash(formatted);

    final now = DateTime.now();
    _unlockedThisSession = true;
    _lastAuthenticatedAt = now;
    try {
      await _storage.saveLastBiometricAuthTime(now);
    } catch (_) {}
    notifyListeners();
  }

  /// Đăng ký mã PIN Khẩn cấp (Duress PIN — đúng 6 chữ số).
  ///
  /// Bắt buộc đã có PIN chính và tuyệt đối KHÔNG được trùng PIN chính.
  Future<void> registerDuressPin(String duressPin) async {
    if (!RegExp(r'^\d{6}$').hasMatch(duressPin)) {
      throw ArgumentError('Mã PIN khẩn cấp phải gồm đúng 6 chữ số');
    }
    final primaryStored = await _storage.getPinHash();
    if (primaryStored == null || primaryStored.isEmpty) {
      throw StateError('Vui lòng thiết lập mã PIN chính trước khi tạo Duress PIN.');
    }
    if (await _matchesStoredHash(primaryStored, duressPin)) {
      throw ArgumentError(
        'Mã PIN khẩn cấp (Duress PIN) không được trùng với mã PIN chính.',
      );
    }

    final (saltHex, formatted) = await _hashPinWithRandomSalt(duressPin);
    await _storage.saveDuressPinHash(formatted, salt: saltHex);
    _hasDuressPin = true;
    notifyListeners();
  }

  Future<bool> isPinLockedOut() async {
    final until = await _storage.getPinLockoutUntil();
    return until != null && DateTime.now().isBefore(until);
  }

  Future<int> getRemainingPinLockoutSeconds() async {
    final until = await _storage.getPinLockoutUntil();
    if (until == null) return 0;
    final seconds = until.difference(DateTime.now()).inSeconds;
    return seconds > 0 ? seconds : 0;
  }

  bool _constantTimeEquals(String a, String b) {
    if (a.length != b.length) return false;
    var result = 0;
    for (var i = 0; i < a.length; i++) {
      result |= a.codeUnitAt(i) ^ b.codeUnitAt(i);
    }
    return result == 0;
  }

  /// Xác minh mã PIN đồng thời với cả PIN chính và Duress PIN theo cơ chế constant-time.
  ///
  /// Luôn tính và so khớp cả 2 hash trước khi phân nhánh để chống timing side-channel.
  Future<PinVerificationOutcome> verifyPinWithDuress(String pin) async {
    if (await isPinLockedOut()) {
      throw PinLockoutException(await getRemainingPinLockoutSeconds());
    }
    if (!RegExp(r'^\d{6}$').hasMatch(pin)) {
      return PinVerificationOutcome.invalid;
    }

    final primaryStored = await _storage.getPinHash();
    final duressStored = await _storage.getDuressPinHash();

    // Tính & so khớp constant-time cho CẢ HAI trước khi phân nhánh
    final isPrimaryMatch = await _matchesStoredHash(primaryStored, pin);
    final isDuressMatch = await _matchesStoredHash(duressStored, pin);

    if (isPrimaryMatch) {
      await _storage.clearPinLockout();
      final now = DateTime.now();
      _unlockedThisSession = true;
      _lastAuthenticatedAt = now;
      try {
        await _storage.saveLastBiometricAuthTime(now);
      } catch (_) {}
      notifyListeners();
      return PinVerificationOutcome.normal;
    }

    if (isDuressMatch) {
      // Ngụy trang hoàn toàn: mở khóa phiên bình thường, không khóa brute-force
      await _storage.clearPinLockout();
      final now = DateTime.now();
      _unlockedThisSession = true;
      _lastAuthenticatedAt = now;
      try {
        await _storage.saveLastBiometricAuthTime(now);
      } catch (_) {}
      notifyListeners();
      return PinVerificationOutcome.duress;
    }

    final attempts = await _storage.getPinFailedAttempts() + 1;
    await _storage.savePinFailedAttempts(attempts);
    if (attempts >= maxFailedPinAttempts) {
      await _storage.savePinLockoutUntil(
        DateTime.now().add(defaultLockoutDuration),
      );
      onBruteForceLockout?.call(attempts);
    }
    return PinVerificationOutcome.invalid;
  }

  /// Xác minh mã PIN chính đã đăng ký (tương thích ngược với các luồng cũ).
  Future<bool> verifyPin(String pin) async {
    final outcome = await verifyPinWithDuress(pin);
    return outcome == PinVerificationOutcome.normal;
  }

  /// Xác thực sinh trắc học để truy cập vùng dữ liệu nhạy cảm.
  ///
  /// Nếu phiên đã được mở khoá ([isUnlockedThisSession]) thì trả về
  /// [BiometricResult.success] ngay mà không hiện popup.
  ///
  /// [localizedReason] là thông điệp hiển thị trên popup của hệ điều hành.
  Future<BiometricResult> authenticateSensitiveAccess({
    required String localizedReason,
  }) async {
    // Đã mở khoá trong phiên và còn hạn TTL → không hỏi lại.
    if (isUnlockedThisSession) return BiometricResult.success;

    if (!await canAuthenticate()) {
      // Không có sinh trắc học → chuyển sang luồng mã PIN fallback
      return BiometricResult.unavailableNeedsPin;
    }

    try {
      final bool ok = await _localAuth.authenticate(
        localizedReason: localizedReason,
        persistAcrossBackgrounding: true,
      );
      if (ok) {
        final now = DateTime.now();
        _unlockedThisSession = true;
        _lastAuthenticatedAt = now;
        try {
          await _storage.saveLastBiometricAuthTime(now);
        } catch (_) {}
        notifyListeners();
        return BiometricResult.success;
      }
      return BiometricResult.cancelled;
    } on LocalAuthException catch (e) {
      switch (e.code) {
        case LocalAuthExceptionCode.userCanceled:
        case LocalAuthExceptionCode.systemCanceled:
        case LocalAuthExceptionCode.userRequestedFallback:
          return BiometricResult.cancelled;
        case LocalAuthExceptionCode.noBiometricHardware:
        case LocalAuthExceptionCode.noBiometricsEnrolled:
        case LocalAuthExceptionCode.noCredentialsSet:
          return BiometricResult.unavailableNeedsPin;
        default:
          return BiometricResult.failed;
      }
    } catch (_) {
      return BiometricResult.failed;
    }
  }

  /// Khoá thủ công — lần truy cập nhạy cảm kế tiếp sẽ phải xác thực lại.
  Future<void> lock() async {
    _unlockedThisSession = false;
    _lastAuthenticatedAt = null;
    try {
      await _storage.clearLastBiometricAuthTime();
    } catch (_) {}
    notifyListeners();
  }

  /// Gọi khi ứng dụng chuyển sang background.
  ///
  /// Nếu ứng dụng ở background quá [sessionTimeout] thì khoá lại, buộc người
  /// dùng phải xác thực cho lần truy cập nhạy cảm kế tiếp.
  void onBackgrounded() {
    final DateTime? last = _lastAuthenticatedAt;
    if (last == null) return;
    if (DateTime.now().difference(last) > sessionTimeout) {
      lock();
    }
  }

  /// Reset toàn bộ trạng thái (dùng cho test).
  @visibleForTesting
  void reset() {
    _unlockedThisSession = false;
    _lastAuthenticatedAt = null;
    notifyListeners();
  }

  /// Cài đặt trạng thái phiên (dùng cho test — không gọi popup thật).
  @visibleForTesting
  void setUnlockedForTesting(bool unlocked) {
    _unlockedThisSession = unlocked;
    _lastAuthenticatedAt = unlocked ? DateTime.now() : null;
    notifyListeners();
  }

  /// Cài đặt thời điểm xác thực (dùng cho test TTL).
  @visibleForTesting
  void setLastAuthenticatedAtForTesting(DateTime? time) {
    _lastAuthenticatedAt = time;
  }
}
