import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sos_safe_family/data/models/medical_card.dart';
import 'package:sos_safe_family/data/services/crypto_service.dart';
import 'package:sos_safe_family/data/services/secure_storage_service.dart';
import 'package:url_launcher/url_launcher.dart';

/// Giao diện đồng bộ Thẻ Y Tế lên màn hình khóa (Android Keystore AES/GCM).
abstract interface class MedicalCardLockTransport {
  Future<bool> syncLockScreenCard(Map<String, dynamic> cardSummary);
  Future<bool> clearLockScreenCard();
  Future<bool> isLockScreenCardActive();
}

/// Giao diện mở trình quay số khẩn cấp (`ACTION_DIAL` — không tự gọi thẳng).
abstract interface class EmergencyDialer {
  Future<bool> dialNumber(String number, {bool dryRun = false});
}

/// Triển khai mặc định qua `MethodChannel('vn.atbm.sos/medical_card')`.
class MethodChannelMedicalCardLockTransport
    implements MedicalCardLockTransport {
  MethodChannelMedicalCardLockTransport({MethodChannel? channel})
      : _channel = channel ?? const MethodChannel('vn.atbm.sos/medical_card');

  final MethodChannel _channel;

  @override
  Future<bool> syncLockScreenCard(Map<String, dynamic> cardSummary) async {
    try {
      final payload = <String, dynamic>{
        ...cardSummary,
        'showOnLockScreen': cardSummary['showOnLockScreen'] == true,
      };
      return (await _channel.invokeMethod<bool>(
            'syncLockScreenCard',
            payload,
          )) ==
          true;
    } catch (e) {
      debugPrint('[MedicalCardLockTransport] syncLockScreenCard skipped: $e');
      return false;
    }
  }

  @override
  Future<bool> clearLockScreenCard() async {
    try {
      return (await _channel.invokeMethod<bool>('clearLockScreenCard')) == true;
    } catch (e) {
      debugPrint('[MedicalCardLockTransport] clearLockScreenCard skipped: $e');
      return false;
    }
  }

  @override
  Future<bool> isLockScreenCardActive() async {
    try {
      return (await _channel.invokeMethod<bool>('isLockScreenCardActive')) ==
          true;
    } catch (_) {
      return false;
    }
  }
}

/// Triển khai mở trình quay số an toàn qua `MethodChannel('vn.atbm.sos/medical_card')`
/// (`Intent.ACTION_DIAL`) và fallback `url_launcher`.
class PlatformEmergencyDialer implements EmergencyDialer {
  PlatformEmergencyDialer({MethodChannel? channel})
      : _channel = channel ?? const MethodChannel('vn.atbm.sos/medical_card');

  final MethodChannel _channel;

  @override
  Future<bool> dialNumber(String number, {bool dryRun = false}) async {
    try {
      final res = await _channel.invokeMethod<Map<dynamic, dynamic>>(
        'openDialer',
        <String, dynamic>{'number': number, 'dryRun': dryRun},
      );
      if (res != null) {
        return res['ok'] == true;
      }
    } catch (e) {
      debugPrint('[PlatformEmergencyDialer] native openDialer skipped: $e');
    }
    if (dryRun) return true;
    try {
      return await launchUrl(Uri(scheme: 'tel', path: number));
    } catch (_) {
      return false;
    }
  }
}

/// Dịch vụ **Thẻ Y Tế Khẩn Cấp (R4.2)** — Zero-Server-PHI.
///
/// - Lưu trữ hoàn toàn cục bộ, mã hóa AES-256-GCM bằng khóa DEK từ `SecureStorageService`.
/// - Không bao giờ gửi dữ liệu y tế lên server (`BackendApiClient` không tồn tại ở đây).
/// - Hiển thị màn hình khóa mặc định TẮT (`false`); chỉ đồng bộ xuống cache AndroidKeyStore
///   khi người dùng chủ động bật, và xóa ngay lập tức khi tắt hoặc `wipe()`.
class EmergencyMedicalCardService extends ChangeNotifier {
  EmergencyMedicalCardService({
    MedicalCardLockTransport? lockTransport,
    EmergencyDialer? dialer,
    SecureStorageService? secureStorage,
    CryptoService? cryptoService,
    DateTime Function()? clock,
  })  : _lockTransport =
            lockTransport ?? MethodChannelMedicalCardLockTransport(),
        _dialer = dialer ?? PlatformEmergencyDialer(),
        _secureStorage = secureStorage ?? SecureStorageService(),
        _crypto = cryptoService ?? CryptoService(),
        _clock = clock ?? DateTime.now;

  static const String prefEncryptedCardKey = 'medical_card_cipher_v1';
  static const Set<String> emergencyNumbers = <String>{
    '112',
    '113',
    '114',
    '115',
  };

  final MedicalCardLockTransport _lockTransport;
  final EmergencyDialer _dialer;
  final SecureStorageService _secureStorage;
  final CryptoService _crypto;
  final DateTime Function() _clock;

  // Fail-closed synchronous default OFF
  MedicalCard _card = const MedicalCard(showOnLockScreen: false);
  bool _initialized = false;
  bool _isDisposed = false;

  MedicalCard get card => _card;
  bool get isLockScreenEnabled => _card.showOnLockScreen;

  Future<void> initialize({bool forceReload = false}) async {
    if (_isDisposed) return;
    if (_initialized && !forceReload) return;
    _initialized = true;

    try {
      final prefs = await SharedPreferences.getInstance();
      final blob = prefs.getString(prefEncryptedCardKey);
      if (blob != null && blob.isNotEmpty) {
        final dekB64 = await _secureStorage.getLocalDbKey();
        if (dekB64 != null && dekB64.isNotEmpty) {
          final dek = Uint8List.fromList(base64Decode(dekB64));
          final payload = EncryptedPayload.fromTransportBytes(base64Decode(blob));
          final plaintext = await _crypto.decryptTextMessage(payload, dek);
          final decoded = jsonDecode(plaintext);
          if (decoded is Map) {
            _card = MedicalCard.fromJson(Map<String, dynamic>.from(decoded));
          }
        }
      }
    } catch (e) {
      debugPrint('[EmergencyMedicalCardService] load fail-closed: $e');
      _card = const MedicalCard(showOnLockScreen: false);
    }

    // Đảm bảo nhất quán: nếu tắt trên màn hình khóa thì xóa cache native ngay.
    if (!_card.showOnLockScreen) {
      await _lockTransport.clearLockScreenCard();
    }
    if (!_isDisposed) notifyListeners();
  }

  Future<Uint8List> _getOrCreateDek() async {
    final existingB64 = await _secureStorage.getLocalDbKey();
    if (existingB64 != null && existingB64.isNotEmpty) {
      try {
        final decoded = base64Decode(existingB64);
        if (decoded.length == 32) {
          return Uint8List.fromList(decoded);
        }
      } catch (_) {}
    }
    final rng = Random.secure();
    final fresh = Uint8List.fromList(
      List<int>.generate(32, (_) => rng.nextInt(256)),
    );
    await _secureStorage.saveLocalDbKey(base64Encode(fresh));
    return fresh;
  }

  /// Lưu Thẻ Y Tế mã hóa cục bộ; chỉ đồng bộ màn hình khóa khi `showOnLockScreen == true`.
  Future<void> saveCard(MedicalCard nextCard) async {
    final stamped = nextCard.copyWith(updatedAt: _clock().toUtc());
    _card = stamped;

    try {
      final dek = await _getOrCreateDek();
      final encrypted = await _crypto.encryptTextMessage(
        jsonEncode(stamped.toJson()),
        dek,
      );
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        prefEncryptedCardKey,
        base64Encode(encrypted.toTransportBytes()),
      );
    } catch (e) {
      debugPrint('[EmergencyMedicalCardService] saveCard encrypt error: $e');
    }

    if (stamped.showOnLockScreen) {
      await _lockTransport.syncLockScreenCard(stamped.toLockScreenSummaryMap());
    } else {
      await _lockTransport.clearLockScreenCard();
    }

    if (!_isDisposed) notifyListeners();
  }

  /// Bật/tắt hiển thị Thẻ Y Tế trên màn hình khóa và đồng bộ/xóa cache ngay lập tức.
  Future<void> setShowOnLockScreen(bool enabled) async {
    await saveCard(_card.copyWith(showOnLockScreen: enabled));
  }

  /// Xóa sạch Thẻ Y Tế cục bộ & cache màn hình khóa (dùng khi đăng xuất / Remote Wipe).
  Future<void> wipe() async {
    _card = const MedicalCard(showOnLockScreen: false);
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(prefEncryptedCardKey);
    } catch (_) {}
    await _lockTransport.clearLockScreenCard();
    if (!_isDisposed) notifyListeners();
  }

  /// Quay số khẩn cấp (`112`, `113`, `114`, `115` hoặc số liên hệ) qua `ACTION_DIAL`.
  Future<bool> dialEmergencyNumber(String number, {bool dryRun = false}) async {
    final clean = number.replaceAll(RegExp(r'[^0-9+]'), '').trim();
    if (clean.isEmpty ||
        (!emergencyNumbers.contains(clean) && clean.length < 3)) {
      throw ArgumentError.value(number, 'number', 'Số điện thoại không hợp lệ');
    }
    return _dialer.dialNumber(clean, dryRun: dryRun);
  }

  @override
  void dispose() {
    _isDisposed = true;
    super.dispose();
  }
}
