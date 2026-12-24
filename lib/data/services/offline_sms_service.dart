import 'dart:convert';
import 'dart:io' show Platform;
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sos_safe_family/data/services/crypto_service.dart';
import 'package:sos_safe_family/data/services/secure_storage_service.dart';

/// Chế độ gửi SMS dự phòng khi mất mạng.
abstract final class OfflineSmsSendMode {
  /// Mặc định an toàn Google Play (không cần quyền nhạy cảm `SEND_SMS`):
  /// mở trình soạn tin nhắn hệ thống điền sẵn nội dung & danh sách số.
  static const String intentComposer = 'intent_composer';

  /// Gửi ngầm trực tiếp trên Android (yêu cầu Prominent Disclosure + quyền `SEND_SMS`).
  /// Nếu bị từ chối hoặc chạy trên iOS, tự động hạ về `intent_composer`.
  static const String directSms = 'direct_sms';

  static const Set<String> validModes = <String>{
    intentComposer,
    directSms,
  };
}

/// Liên hệ nhận SMS dự phòng khi SOS mất mạng (lưu mã hóa cục bộ, không đồng bộ server).
@immutable
class OfflineSmsContact {
  const OfflineSmsContact({
    required this.name,
    required this.phone,
  });

  final String name;
  final String phone;

  Map<String, dynamic> toJson() => <String, dynamic>{
        'name': name,
        'phone': phone,
      };

  factory OfflineSmsContact.fromJson(Map<String, dynamic> json) {
    return OfflineSmsContact(
      name: (json['name'] ?? '').toString().trim(),
      phone: (json['phone'] ?? '').toString().trim(),
    );
  }
}

/// Mô hình hóa năng lực & giới hạn gửi SMS của từng hệ điều hành (Android vs iOS).
@immutable
class PlatformSmsCapability {
  const PlatformSmsCapability({
    required this.hasTelephony,
    required this.sendSmsPermissionGranted,
    required this.canSendSilently,
    required this.requiresUserComposer,
    required this.platform,
    this.osRestrictionNote = '',
  });

  final bool hasTelephony;
  final bool sendSmsPermissionGranted;
  final bool canSendSilently;
  final bool requiresUserComposer;
  final String platform;
  final String osRestrictionNote;

  static const String iosRestrictionMessage =
      'Hệ điều hành iOS không cho phép ứng dụng bên thứ ba gửi SMS ngầm trong nền (chỉ mở giao diện soạn tin nhắn MFMessageComposeViewController / sms: để người dùng bấm gửi).';

  static const String androidPlayStoreNote =
      'Trên Android, gửi SMS ngầm yêu cầu Công bố nổi bật (Prominent Disclosure) và quyền SEND_SMS theo chính sách Google Play; nếu không cấp quyền sẽ tự chuyển sang mở trình soạn SMS (ACTION_SENDTO).';

  factory PlatformSmsCapability.forIos({bool hasTelephony = true}) {
    return const PlatformSmsCapability(
      hasTelephony: true,
      sendSmsPermissionGranted: false,
      canSendSilently: false,
      requiresUserComposer: true,
      platform: 'ios',
      osRestrictionNote: iosRestrictionMessage,
    );
  }

  factory PlatformSmsCapability.current({
    bool hasTelephony = true,
    bool sendSmsPermissionGranted = false,
  }) {
    if (!kIsWeb && Platform.isIOS) {
      return PlatformSmsCapability.forIos(hasTelephony: hasTelephony);
    }
    if (!kIsWeb && Platform.isAndroid) {
      return PlatformSmsCapability(
        hasTelephony: hasTelephony,
        sendSmsPermissionGranted: sendSmsPermissionGranted,
        canSendSilently: hasTelephony && sendSmsPermissionGranted,
        requiresUserComposer: !(hasTelephony && sendSmsPermissionGranted),
        platform: 'android',
        osRestrictionNote: androidPlayStoreNote,
      );
    }
    return const PlatformSmsCapability(
      hasTelephony: false,
      sendSmsPermissionGranted: false,
      canSendSilently: false,
      requiresUserComposer: true,
      platform: 'other',
      osRestrictionNote:
          'Nền tảng hiện tại không hỗ trợ gửi SMS trực tiếp qua phần cứng di động.',
    );
  }

  factory PlatformSmsCapability.fromMap(Map<dynamic, dynamic> map) {
    final platform = (map['platform'] ?? 'other').toString().toLowerCase();
    if (platform == 'ios') {
      return PlatformSmsCapability.forIos(
        hasTelephony: map['hasTelephony'] != false,
      );
    }
    final hasTelephony = map['hasTelephony'] == true;
    final permGranted = map['sendSmsPermissionGranted'] == true;
    final canSilent = map['canSendSilently'] == true && platform != 'ios';
    final reqComposer =
        map['requiresUserComposer'] != false || !canSilent;
    return PlatformSmsCapability(
      hasTelephony: hasTelephony,
      sendSmsPermissionGranted: permGranted,
      canSendSilently: canSilent,
      requiresUserComposer: reqComposer,
      platform: platform,
      osRestrictionNote: platform == 'android'
          ? androidPlayStoreNote
          : iosRestrictionMessage,
    );
  }
}

/// Cấu hình tính năng SMS dự phòng khi mất mạng (mặc định tắt).
@immutable
class OfflineSmsConfig {
  const OfflineSmsConfig({
    this.enabled = false,
    this.userOptInConfirmedAt,
    this.sendMode = OfflineSmsSendMode.intentComposer,
    this.emergencyContacts = const <OfflineSmsContact>[],
  });

  final bool enabled;
  final DateTime? userOptInConfirmedAt;
  final String sendMode;
  final List<OfflineSmsContact> emergencyContacts;

  OfflineSmsConfig copyWith({
    bool? enabled,
    DateTime? userOptInConfirmedAt,
    bool clearOptIn = false,
    String? sendMode,
    List<OfflineSmsContact>? emergencyContacts,
  }) {
    return OfflineSmsConfig(
      enabled: enabled ?? this.enabled,
      userOptInConfirmedAt: clearOptIn
          ? null
          : (userOptInConfirmedAt ?? this.userOptInConfirmedAt),
      sendMode: sendMode ?? this.sendMode,
      emergencyContacts: emergencyContacts ?? this.emergencyContacts,
    );
  }
}

enum SmsDispatchStatus {
  disabled,
  noContacts,
  duplicate,
  sentDirect,
  openedComposer,
  failed,
}

@immutable
class SmsDispatchResult {
  const SmsDispatchResult({
    required this.status,
    this.sentCount = 0,
    this.mode,
    this.reason,
    this.message,
  });

  const SmsDispatchResult.disabled()
      : status = SmsDispatchStatus.disabled,
        sentCount = 0,
        mode = null,
        reason = 'offline_sms_disabled',
        message = null;

  const SmsDispatchResult.noContacts()
      : status = SmsDispatchStatus.noContacts,
        sentCount = 0,
        mode = null,
        reason = 'no_emergency_contacts',
        message = null;

  const SmsDispatchResult.duplicate(String sosId)
      : status = SmsDispatchStatus.duplicate,
        sentCount = 0,
        mode = null,
        reason = 'already_dispatched:$sosId',
        message = null;

  final SmsDispatchStatus status;
  final int sentCount;
  final String? mode;
  final String? reason;
  final String? message;

  bool get ok =>
      status == SmsDispatchStatus.sentDirect ||
      status == SmsDispatchStatus.openedComposer;
}

/// Giao diện trừu tượng tầng gửi SMS gốc để kiểm thử an toàn bằng FakeSmsTransport.
abstract interface class SmsTransport {
  Future<PlatformSmsCapability> getSmsCapabilities();
  Future<bool> requestSmsPermission();
  Future<Map<String, dynamic>> sendDirectSms({
    required List<String> recipients,
    required String message,
    bool dryRun = false,
  });
  Future<Map<String, dynamic>> openSmsComposer({
    required List<String> recipients,
    required String message,
    bool dryRun = false,
  });
}

/// Triển khai mặc định qua Android `MethodChannel('vn.atbm.sos/sms')`.
class MethodChannelSmsTransport implements SmsTransport {
  MethodChannelSmsTransport({MethodChannel? channel})
      : _channel = channel ?? const MethodChannel('vn.atbm.sos/sms');

  final MethodChannel _channel;

  @override
  Future<PlatformSmsCapability> getSmsCapabilities() async {
    if (!kIsWeb && Platform.isIOS) {
      return PlatformSmsCapability.forIos();
    }
    try {
      final raw = await _channel.invokeMethod<Map<dynamic, dynamic>>(
        'getSmsCapabilities',
      );
      if (raw == null) return PlatformSmsCapability.current();
      return PlatformSmsCapability.fromMap(raw);
    } catch (e) {
      debugPrint('[MethodChannelSmsTransport] getSmsCapabilities skipped: $e');
      return PlatformSmsCapability.current();
    }
  }

  @override
  Future<bool> requestSmsPermission() async {
    if (!kIsWeb && Platform.isIOS) return false;
    try {
      final res = await _channel.invokeMethod<bool>('requestSmsPermission');
      return res == true;
    } catch (e) {
      debugPrint('[MethodChannelSmsTransport] requestSmsPermission skipped: $e');
      return false;
    }
  }

  @override
  Future<Map<String, dynamic>> sendDirectSms({
    required List<String> recipients,
    required String message,
    bool dryRun = false,
  }) async {
    if (!kIsWeb && Platform.isIOS) {
      return const <String, dynamic>{
        'ok': false,
        'sentCount': 0,
        'mode': 'direct_sms',
        'reason': 'ios_prohibits_silent_sms',
      };
    }
    try {
      final raw = await _channel.invokeMethod<Map<dynamic, dynamic>>(
        'sendDirectSms',
        <String, dynamic>{
          'recipients': recipients,
          'message': message,
          'dryRun': dryRun,
        },
      );
      return raw == null
          ? const <String, dynamic>{'ok': false, 'sentCount': 0}
          : Map<String, dynamic>.from(raw);
    } catch (e) {
      debugPrint('[MethodChannelSmsTransport] sendDirectSms error: $e');
      return <String, dynamic>{
        'ok': false,
        'sentCount': 0,
        'mode': 'direct_sms',
        'reason': e.toString(),
      };
    }
  }

  @override
  Future<Map<String, dynamic>> openSmsComposer({
    required List<String> recipients,
    required String message,
    bool dryRun = false,
  }) async {
    try {
      final raw = await _channel.invokeMethod<Map<dynamic, dynamic>>(
        'openSmsComposer',
        <String, dynamic>{
          'recipients': recipients,
          'message': message,
          'dryRun': dryRun,
        },
      );
      return raw == null
          ? const <String, dynamic>{'ok': false, 'sentCount': 0}
          : Map<String, dynamic>.from(raw);
    } catch (e) {
      debugPrint('[MethodChannelSmsTransport] openSmsComposer error: $e');
      return <String, dynamic>{
        'ok': false,
        'sentCount': 0,
        'mode': 'intent_composer',
        'reason': e.toString(),
      };
    }
  }
}

/// Dịch vụ **SOS khi mất mạng chuyển sang SMS (R3.2)**.
///
/// Bảo đảm tuyệt đối (Fail-Closed):
/// - `isEnabled` khởi tạo đồng bộ là `false` trước cả khi đọc SharedPreferences.
/// - Tính năng SMS chứa vị trí mặc định TẮT trên cài đặt mới; chỉ bật khi người dùng
///   xác nhận Công bố nổi bật (Prominent Disclosure) và gạt công tắc BẬT.
/// - Danh bạ SMS dự phòng được mã hóa AES-256-GCM bằng khóa DEK từ `SecureStorageService`.
class OfflineSmsService extends ChangeNotifier {
  OfflineSmsService({
    SmsTransport? transport,
    SecureStorageService? secureStorage,
    CryptoService? cryptoService,
    DateTime Function()? clock,
  })  : _transport = transport ?? MethodChannelSmsTransport(),
        _secureStorage = secureStorage ?? SecureStorageService(),
        _crypto = cryptoService ?? CryptoService(),
        _clock = clock ?? DateTime.now;

  static const String prefEnabledKey = 'offline_sms_fallback_enabled_v1';
  static const String prefOptInAtKey = 'offline_sms_opt_in_at_v1';
  static const String prefSendModeKey = 'offline_sms_send_mode_v1';
  static const String prefEncryptedContactsKey =
      'offline_sms_contacts_cipher_v1';

  final SmsTransport _transport;
  final SecureStorageService _secureStorage;
  final CryptoService _crypto;
  final DateTime Function() _clock;

  // Fail-closed synchronous default OFF
  OfflineSmsConfig _config = const OfflineSmsConfig(enabled: false);
  PlatformSmsCapability _capabilities = PlatformSmsCapability.current();
  bool _initialized = false;
  bool _isDisposed = false;
  final Set<String> _dispatchedSosIds = <String>{};

  OfflineSmsConfig get config => _config;
  PlatformSmsCapability get capabilities => _capabilities;
  List<OfflineSmsContact> get emergencyContacts =>
      List<OfflineSmsContact>.unmodifiable(_config.emergencyContacts);
  String get sendMode => _config.sendMode;
  DateTime? get userOptInConfirmedAt => _config.userOptInConfirmedAt;

  /// Trạng thái bật an toàn (Fail-Closed): chỉ `true` khi cả `enabled` và `userOptInConfirmedAt` hợp lệ.
  bool get isEnabled =>
      _config.enabled && _config.userOptInConfirmedAt != null;

  /// Khởi tạo và đọc cấu hình đã lưu (mặc định tắt trên cài đặt mới).
  Future<void> initialize({bool forceReload = false}) async {
    if (_isDisposed) return;
    if (_initialized && !forceReload) return;
    _initialized = true;

    try {
      final prefs = await SharedPreferences.getInstance();
      final rawEnabled = prefs.getBool(prefEnabledKey) ?? false;
      final rawOptIn = prefs.getString(prefOptInAtKey);
      final parsedOptIn = rawOptIn != null ? DateTime.tryParse(rawOptIn) : null;
      final rawMode =
          prefs.getString(prefSendModeKey) ?? OfflineSmsSendMode.intentComposer;
      final safeMode = OfflineSmsSendMode.validModes.contains(rawMode)
          ? rawMode
          : OfflineSmsSendMode.intentComposer;
      final contacts = await _loadEncryptedContacts(prefs);

      // Fail-closed: nếu không có timestamp opt-in hợp lệ thì ép tắt.
      final effectiveEnabled = rawEnabled && parsedOptIn != null;
      _config = OfflineSmsConfig(
        enabled: effectiveEnabled,
        userOptInConfirmedAt: effectiveEnabled ? parsedOptIn : null,
        sendMode: safeMode,
        emergencyContacts: contacts,
      );
    } catch (e) {
      debugPrint('[OfflineSmsService] initialize error (fail-closed OFF): $e');
      _config = const OfflineSmsConfig(enabled: false);
    }

    await refreshCapabilities();
    if (!_isDisposed) notifyListeners();
  }

  Future<PlatformSmsCapability> refreshCapabilities() async {
    _capabilities = await _transport.getSmsCapabilities();
    if (!_isDisposed) notifyListeners();
    return _capabilities;
  }

  Future<bool> requestSmsPermission() async {
    final granted = await _transport.requestSmsPermission();
    await refreshCapabilities();
    return granted;
  }

  /// Bật/tắt gửi SMS vị trí khi mất mạng. Bắt buộc xác nhận Công bố nổi bật khi bật.
  Future<void> setEnabled({
    required bool enabled,
    required bool prominentDisclosureAccepted,
  }) async {
    if (enabled && !prominentDisclosureAccepted) {
      throw StateError(
        'Người dùng phải đồng ý Công bố nổi bật trước khi bật SMS chứa vị trí.',
      );
    }

    final optInTime = enabled ? _clock().toUtc() : null;
    _config = _config.copyWith(
      enabled: enabled,
      userOptInConfirmedAt: optInTime,
      clearOptIn: !enabled,
    );

    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(prefEnabledKey, enabled);
      if (optInTime != null) {
        await prefs.setString(prefOptInAtKey, optInTime.toIso8601String());
      } else {
        await prefs.remove(prefOptInAtKey);
      }
    } catch (e) {
      debugPrint('[OfflineSmsService] save enabled error: $e');
    }
    if (!_isDisposed) notifyListeners();
  }

  Future<void> setSendMode(String mode) async {
    if (!OfflineSmsSendMode.validModes.contains(mode)) {
      throw ArgumentError.value(mode, 'mode', 'Chế độ gửi SMS không hợp lệ');
    }
    _config = _config.copyWith(sendMode: mode);
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(prefSendModeKey, mode);
    } catch (e) {
      debugPrint('[OfflineSmsService] save sendMode error: $e');
    }
    if (!_isDisposed) notifyListeners();
  }

  Future<void> setEmergencyContacts(List<OfflineSmsContact> contacts) async {
    final cleaned = contacts
        .map(
          (c) => OfflineSmsContact(
            name: c.name.trim(),
            phone: c.phone.trim(),
          ),
        )
        .where((c) => c.phone.isNotEmpty)
        .toList();
    _config = _config.copyWith(emergencyContacts: cleaned);
    await _saveEncryptedContacts(cleaned);
    if (!_isDisposed) notifyListeners();
  }

  Future<void> addEmergencyContact(OfflineSmsContact contact) async {
    final phone = contact.phone.trim();
    if (phone.isEmpty) return;
    final next = List<OfflineSmsContact>.from(_config.emergencyContacts)
      ..removeWhere((c) => c.phone.trim() == phone)
      ..add(
        OfflineSmsContact(
          name: contact.name.trim().isEmpty ? 'Người thân' : contact.name.trim(),
          phone: phone,
        ),
      );
    await setEmergencyContacts(next);
  }

  Future<void> removeEmergencyContactAt(int index) async {
    if (index < 0 || index >= _config.emergencyContacts.length) return;
    final next = List<OfflineSmsContact>.from(_config.emergencyContacts)
      ..removeAt(index);
    await setEmergencyContacts(next);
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

  Future<void> _saveEncryptedContacts(
    List<OfflineSmsContact> contacts,
  ) async {
    try {
      final dek = await _getOrCreateDek();
      final plaintext = jsonEncode(contacts.map((c) => c.toJson()).toList());
      final encrypted = await _crypto.encryptTextMessage(plaintext, dek);
      final blob = base64Encode(encrypted.toTransportBytes());
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(prefEncryptedContactsKey, blob);
    } catch (e) {
      debugPrint('[OfflineSmsService] encrypt contacts error: $e');
    }
  }

  Future<List<OfflineSmsContact>> _loadEncryptedContacts(
    SharedPreferences prefs,
  ) async {
    final blob = prefs.getString(prefEncryptedContactsKey);
    if (blob == null || blob.isEmpty) return const <OfflineSmsContact>[];
    final dekB64 = await _secureStorage.getLocalDbKey();
    if (dekB64 == null || dekB64.isEmpty) {
      return const <OfflineSmsContact>[];
    }
    try {
      final dek = Uint8List.fromList(base64Decode(dekB64));
      final payload = EncryptedPayload.fromTransportBytes(base64Decode(blob));
      final plaintext = await _crypto.decryptTextMessage(payload, dek);
      final decoded = jsonDecode(plaintext);
      if (decoded is! List) return const <OfflineSmsContact>[];
      return decoded
          .whereType<Map<dynamic, dynamic>>()
          .map(
            (m) => OfflineSmsContact.fromJson(Map<String, dynamic>.from(m)),
          )
          .where((c) => c.phone.isNotEmpty)
          .toList();
    } catch (e) {
      debugPrint('[OfflineSmsService] decrypt contacts fail-closed: $e');
      return const <OfflineSmsContact>[];
    }
  }

  /// Tạo nội dung SMS chuẩn GSM-7 không dấu, tối đa 160 ký tự,
  /// chứa tên (ASCII), tọa độ (hoặc "khong ro vi tri"), giờ HH:mm và % pin.
  static String buildSosSmsMessage({
    required String senderName,
    double? lat,
    double? lng,
    DateTime? timestamp,
    int? batteryPercent,
  }) {
    final time = timestamp ?? DateTime.now();
    final hh = time.hour.toString().padLeft(2, '0');
    final mm = time.minute.toString().padLeft(2, '0');
    final hhmm = '$hh:$mm';
    final batStr = batteryPercent == null
        ? '?%'
        : '${batteryPercent.clamp(0, 100)}%';

    final asciiName = _toAsciiSafe(senderName).trim();
    var displayName = asciiName.isEmpty ? 'Thanh vien' : asciiName;

    String buildWith(String namePart, {required bool includeMapUrl}) {
      if (lat != null && lng != null) {
        final coords = '${lat.toStringAsFixed(5)},${lng.toStringAsFixed(5)}';
        final mapPart = includeMapUrl ? ' maps.google.com/?q=$coords' : '';
        return '[SOS KHAN CAP] $namePart can giup! Vi tri: $coords$mapPart Luc:$hhmm Pin:$batStr';
      }
      return '[SOS KHAN CAP] $namePart can giup! Vi tri: khong ro vi tri Luc:$hhmm Pin:$batStr';
    }

    var candidate = buildWith(displayName, includeMapUrl: true);
    if (candidate.length <= 160) return candidate;

    // Thu gọn tên trước để ưu tiên giữ nguyên tọa độ + link bản đồ
    final overheadWithMap = buildWith('', includeMapUrl: true).length;
    final maxNameWithMap = 160 - overheadWithMap;
    if (maxNameWithMap >= 3) {
      displayName = displayName.substring(
        0,
        displayName.length > maxNameWithMap ? maxNameWithMap : displayName.length,
      ).trim();
      candidate = buildWith(displayName, includeMapUrl: true);
      if (candidate.length <= 160) return candidate;
    }

    // Nếu vẫn vượt 160 ký tự, bỏ URL dài để giữ nguyên tọa độ số, giờ và % pin
    final overheadNoMap = buildWith('', includeMapUrl: false).length;
    final maxNameNoMap = max(1, 160 - overheadNoMap);
    final shortName = asciiName.isEmpty
        ? 'TV'
        : asciiName
              .substring(
                0,
                asciiName.length > maxNameNoMap
                    ? maxNameNoMap
                    : asciiName.length,
              )
              .trim();
    final finalMsg = buildWith(
      shortName.isEmpty ? 'TV' : shortName,
      includeMapUrl: false,
    );
    return finalMsg.length <= 160 ? finalMsg : finalMsg.substring(0, 160);
  }

  static String _toAsciiSafe(String input) {
    const replacements = <String, String>{
      'à': 'a', 'á': 'a', 'ạ': 'a', 'ả': 'a', 'ã': 'a',
      'â': 'a', 'ầ': 'a', 'ấ': 'a', 'ậ': 'a', 'ẩ': 'a', 'ẫ': 'a',
      'ă': 'a', 'ằ': 'a', 'ắ': 'a', 'ặ': 'a', 'ẳ': 'a', 'ẵ': 'a',
      'À': 'A', 'Á': 'A', 'Ạ': 'A', 'Ả': 'A', 'Ã': 'A',
      'Â': 'A', 'Ầ': 'A', 'Ấ': 'A', 'Ậ': 'A', 'Ẩ': 'A', 'Ẫ': 'A',
      'Ă': 'A', 'Ằ': 'A', 'Ắ': 'A', 'Ặ': 'A', 'Ẳ': 'A', 'Ẵ': 'A',
      'è': 'e', 'é': 'e', 'ẹ': 'e', 'ẻ': 'e', 'ẽ': 'e',
      'ê': 'e', 'ề': 'e', 'ế': 'e', 'ệ': 'e', 'ể': 'e', 'ễ': 'e',
      'È': 'E', 'É': 'E', 'Ẹ': 'E', 'Ẻ': 'E', 'Ẽ': 'E',
      'Ê': 'E', 'Ề': 'E', 'Ế': 'E', 'Ệ': 'E', 'Ể': 'E', 'Ễ': 'E',
      'ì': 'i', 'í': 'i', 'ị': 'i', 'ỉ': 'i', 'ĩ': 'i',
      'Ì': 'I', 'Í': 'I', 'Ị': 'I', 'Ỉ': 'I', 'Ĩ': 'I',
      'ò': 'o', 'ó': 'o', 'ọ': 'o', 'ỏ': 'o', 'õ': 'o',
      'ô': 'o', 'ồ': 'o', 'ố': 'o', 'ộ': 'o', 'ổ': 'o', 'ỗ': 'o',
      'ơ': 'o', 'ờ': 'o', 'ớ': 'o', 'ợ': 'o', 'ở': 'o', 'ỡ': 'o',
      'Ò': 'O', 'Ó': 'O', 'Ọ': 'O', 'Ỏ': 'O', 'Õ': 'O',
      'Ô': 'O', 'Ồ': 'O', 'Ố': 'O', 'Ộ': 'O', 'Ổ': 'O', 'Ỗ': 'O',
      'Ơ': 'O', 'Ờ': 'O', 'Ớ': 'O', 'Ợ': 'O', 'Ở': 'O', 'Ỡ': 'O',
      'ù': 'u', 'ú': 'u', 'ụ': 'u', 'ủ': 'u', 'ũ': 'u',
      'ư': 'u', 'ừ': 'u', 'ứ': 'u', 'ự': 'u', 'ử': 'u', 'ữ': 'u',
      'Ù': 'U', 'Ú': 'U', 'Ụ': 'U', 'Ủ': 'U', 'Ũ': 'U',
      'Ư': 'U', 'Ừ': 'U', 'Ứ': 'U', 'Ự': 'U', 'Ử': 'U', 'Ữ': 'U',
      'ỳ': 'y', 'ý': 'y', 'ỵ': 'y', 'ỷ': 'y', 'ỹ': 'y',
      'Ỳ': 'Y', 'Ý': 'Y', 'Ỵ': 'Y', 'Ỷ': 'Y', 'Ỹ': 'Y',
      'đ': 'd', 'Đ': 'D',
    };
    final sb = StringBuffer();
    for (var i = 0; i < input.length; i++) {
      final ch = input[i];
      final mapped = replacements[ch];
      if (mapped != null) {
        sb.write(mapped);
      } else {
        final code = ch.codeUnitAt(0);
        if (code >= 0x20 && code <= 0x7E) {
          sb.write(ch);
        }
      }
    }
    return sb.toString().replaceAll(RegExp(r'\s+'), ' ');
  }

  /// Phát SMS dự phòng khi mất mạng cho một `sosId`.
  ///
  /// - Khi `!isEnabled`: lập tức trả về `disabled`, KHÔNG chạm vào `SmsTransport`.
  /// - Chống gửi trùng theo `sosId` (`_dispatchedSosIds`).
  /// - Tự động hạ từ `direct_sms` về `openSmsComposer` nếu thiếu quyền hoặc bị OS giới hạn (như iOS).
  Future<SmsDispatchResult> sendOfflineSos({
    required String sosId,
    required String senderName,
    double? lat,
    double? lng,
    DateTime? timestamp,
    int? batteryPercent,
    bool dryRun = false,
  }) async {
    if (!isEnabled) {
      return const SmsDispatchResult.disabled();
    }
    final cleanSosId = sosId.trim();
    if (!dryRun && cleanSosId.isNotEmpty && _dispatchedSosIds.contains(cleanSosId)) {
      return SmsDispatchResult.duplicate(cleanSosId);
    }

    final recipients = _config.emergencyContacts
        .map((c) => c.phone.trim())
        .where((p) => p.isNotEmpty)
        .toList();
    if (recipients.isEmpty) {
      return const SmsDispatchResult.noContacts();
    }

    final msg = buildSosSmsMessage(
      senderName: senderName,
      lat: lat,
      lng: lng,
      timestamp: timestamp,
      batteryPercent: batteryPercent,
    );

    final caps = await refreshCapabilities();

    if (_config.sendMode == OfflineSmsSendMode.directSms &&
        caps.canSendSilently) {
      final directResp = await _transport.sendDirectSms(
        recipients: recipients,
        message: msg,
        dryRun: dryRun,
      );
      if (directResp['ok'] == true) {
        if (!dryRun && cleanSosId.isNotEmpty) {
          _dispatchedSosIds.add(cleanSosId);
        }
        return SmsDispatchResult(
          status: SmsDispatchStatus.sentDirect,
          sentCount:
              (directResp['sentCount'] as num?)?.toInt() ?? recipients.length,
          mode: (directResp['mode'] ?? OfflineSmsSendMode.directSms).toString(),
          reason: directResp['reason']?.toString(),
          message: msg,
        );
      }
    }

    // Fallback hoặc chế độ intent_composer (an toàn cho iOS & Play Store không có SEND_SMS)
    final composerResp = await _transport.openSmsComposer(
      recipients: recipients,
      message: msg,
      dryRun: dryRun,
    );
    if (composerResp['ok'] == true) {
      if (!dryRun && cleanSosId.isNotEmpty) {
        _dispatchedSosIds.add(cleanSosId);
      }
      return SmsDispatchResult(
        status: SmsDispatchStatus.openedComposer,
        sentCount:
            (composerResp['sentCount'] as num?)?.toInt() ?? recipients.length,
        mode:
            (composerResp['mode'] ?? OfflineSmsSendMode.intentComposer)
                .toString(),
        reason: composerResp['reason']?.toString(),
        message: msg,
      );
    }

    return SmsDispatchResult(
      status: SmsDispatchStatus.failed,
      sentCount: 0,
      mode: composerResp['mode']?.toString(),
      reason: composerResp['reason']?.toString() ?? 'sms_dispatch_failed',
      message: msg,
    );
  }

  @override
  void dispose() {
    _isDisposed = true;
    super.dispose();
  }
}
