import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sos_safe_family/data/models/medical_card.dart';
import 'package:sos_safe_family/data/services/crypto_service.dart';
import 'package:sos_safe_family/data/services/secure_storage_service.dart';
import 'package:url_launcher/url_launcher.dart';

/// Trạng thái đồng bộ lối tắt Thẻ Y tế trên màn hình khóa.
///
/// Phân biệt rõ "đã lưu cache mã hóa" với "thông báo lối tắt đã đăng được":
/// thiếu quyền thông báo hoặc channel bị chặn thì không được báo thành công.
enum MedicalCardLockSyncStatus {
  /// Đang chờ hệ thống xác nhận thông báo đã đăng.
  postedPending,

  /// Thông báo lối tắt đã đăng ở mức hiển thị bình thường.
  posted,

  /// Đã gửi yêu cầu đăng nhưng chưa xác nhận được trong thời gian chờ.
  /// Không đồng nghĩa thất bại và không bảo đảm hiện trên màn hình khóa.
  postedUnconfirmed,

  /// Thông báo đã đăng nhưng channel bị người dùng hạ mức, có thể nằm trong
  /// nhóm thông báo im lặng ở màn hình khóa.
  postedLowImportance,

  /// Chưa được cấp quyền POST_NOTIFICATIONS (Android 13+).
  permissionDenied,

  /// Thông báo của ứng dụng đang bị tắt trong Cài đặt.
  notificationsDisabled,

  /// Channel thông báo Thẻ Y tế đang bị chặn (importance NONE).
  channelBlocked,

  /// Đã tắt hiển thị và xóa cache/thông báo.
  cleared,

  /// Lưu thẻ mã hóa cục bộ thất bại.
  saveFailed,

  /// Đồng bộ native thất bại vì lý do khác.
  failed,

  /// Bị hủy giữa chừng (tắt opt-in/wipe trong lúc chờ xác nhận).
  cancelled,
}

/// Kết quả một lần đồng bộ Thẻ Y tế lên màn hình khóa.
class MedicalCardLockSyncResult {
  const MedicalCardLockSyncResult({
    required this.status,
    this.cacheSaved = false,
    this.notificationPosted = false,
    this.hasPostPermission,
    this.notificationsEnabled,
    this.channelImportance,
    this.notificationActive,
    this.deviceManufacturer,
  });

  factory MedicalCardLockSyncResult.fromNative(Object? raw) {
    if (raw is Map) {
      final status = switch (raw['status']?.toString()) {
        'posted' => MedicalCardLockSyncStatus.posted,
        'posted_pending' => MedicalCardLockSyncStatus.postedPending,
        'posted_unconfirmed' => MedicalCardLockSyncStatus.postedUnconfirmed,
        'cancelled' => MedicalCardLockSyncStatus.cancelled,
        'posted_low_importance' =>
          MedicalCardLockSyncStatus.postedLowImportance,
        'permission_denied' => MedicalCardLockSyncStatus.permissionDenied,
        'notifications_disabled' =>
          MedicalCardLockSyncStatus.notificationsDisabled,
        'channel_blocked' => MedicalCardLockSyncStatus.channelBlocked,
        'cleared' => MedicalCardLockSyncStatus.cleared,
        _ => MedicalCardLockSyncStatus.failed,
      };
      return MedicalCardLockSyncResult(
        status: status,
        cacheSaved: raw['cacheSaved'] == true,
        notificationPosted: raw['notificationPosted'] == true,
        hasPostPermission: raw['hasPostPermission'] as bool?,
        notificationsEnabled: raw['notificationsEnabled'] as bool?,
        channelImportance: (raw['channelImportance'] as num?)?.toInt(),
        notificationActive: raw['notificationActive'] as bool?,
        deviceManufacturer: raw['deviceManufacturer']?.toString(),
      );
    }
    // Tương thích ngược nếu native cũ chỉ trả Boolean.
    return MedicalCardLockSyncResult(
      status: raw == true
          ? MedicalCardLockSyncStatus.posted
          : MedicalCardLockSyncStatus.failed,
      cacheSaved: raw == true,
      notificationPosted: raw == true,
    );
  }

  static const MedicalCardLockSyncResult cleared = MedicalCardLockSyncResult(
    status: MedicalCardLockSyncStatus.cleared,
  );

  final MedicalCardLockSyncStatus status;
  final bool cacheSaved;
  final bool notificationPosted;
  final bool? hasPostPermission;
  final bool? notificationsEnabled;
  final int? channelImportance;
  final bool? notificationActive;

  /// Hãng máy (ví dụ Xiaomi/Redmi) để UI chọn hướng dẫn cài đặt phù hợp.
  /// Ứng dụng không đọc được công tắc thông báo màn hình khóa riêng của
  /// MIUI, nên trạng thái đó luôn là "cần kiểm tra".
  final String? deviceManufacturer;

  bool get isMiuiFamilyDevice {
    final maker = (deviceManufacturer ?? '').toLowerCase();
    return maker.contains('xiaomi') ||
        maker.contains('redmi') ||
        maker.contains('poco');
  }

  /// Đã tạo được thông báo lối tắt.
  ///
  /// Lưu ý: tạo được thông báo không đồng nghĩa thông báo chắc chắn hiện
  /// trên màn hình khóa — còn phụ thuộc cài đặt của thiết bị/hãng máy mà
  /// ứng dụng không đọc được đầy đủ.
  bool get isPosted => status == MedicalCardLockSyncStatus.posted;

  bool get isPending => status == MedicalCardLockSyncStatus.postedPending;

  MedicalCardLockSyncResult copyWithStatus(MedicalCardLockSyncStatus next) {
    return MedicalCardLockSyncResult(
      status: next,
      cacheSaved: cacheSaved,
      notificationPosted:
          next == MedicalCardLockSyncStatus.posted || notificationPosted,
      hasPostPermission: hasPostPermission,
      notificationsEnabled: notificationsEnabled,
      channelImportance: channelImportance,
      notificationActive: next == MedicalCardLockSyncStatus.posted
          ? true
          : notificationActive,
      deviceManufacturer: deviceManufacturer,
    );
  }

  /// Cần hướng dẫn người dùng vào Cài đặt thông báo để khắc phục.
  bool get needsNotificationSettings =>
      status == MedicalCardLockSyncStatus.postedLowImportance ||
      status == MedicalCardLockSyncStatus.permissionDenied ||
      status == MedicalCardLockSyncStatus.notificationsDisabled ||
      status == MedicalCardLockSyncStatus.channelBlocked;

  /// Thông điệp đúng tình trạng để hiển thị cho người dùng.
  String get userMessage => switch (status) {
    MedicalCardLockSyncStatus.postedPending => 'Đang tạo lối tắt Thẻ Y tế…',
    MedicalCardLockSyncStatus.posted =>
      'Đã tạo lối tắt Thẻ Y tế. Hãy khóa máy để kiểm tra thông báo có hiện '
          'trên màn hình khóa không.',
    MedicalCardLockSyncStatus.postedUnconfirmed =>
      'Đã gửi yêu cầu tạo lối tắt Thẻ Y tế nhưng chưa xác nhận được. '
          'Hãy khóa máy để kiểm tra; nếu không thấy, mở lại màn hình này.',
    MedicalCardLockSyncStatus.postedLowImportance =>
      'Thông báo Thẻ Y tế đang bị hạ mức hiển thị nên có thể nằm trong '
          'nhóm thông báo im lặng ở màn hình khóa. Hãy mở cài đặt thông báo '
          'và đặt mức hiển thị của "Thẻ Y tế Khẩn cấp trên màn hình khóa" '
          'thành mặc định.',
    MedicalCardLockSyncStatus.permissionDenied =>
      'Thẻ đã lưu mã hóa trên máy nhưng chưa đăng được lối tắt vì ứng dụng '
          'chưa có quyền thông báo. Hãy cấp quyền thông báo cho ứng dụng '
          'trong Cài đặt, rồi quay lại màn hình này.',
    MedicalCardLockSyncStatus.notificationsDisabled =>
      'Thẻ đã lưu mã hóa trên máy nhưng thông báo của ứng dụng đang bị tắt '
          'nên lối tắt chưa xuất hiện trên màn hình khóa. Hãy bật thông báo '
          'cho ứng dụng trong Cài đặt, rồi quay lại màn hình này.',
    MedicalCardLockSyncStatus.channelBlocked =>
      'Thẻ đã lưu mã hóa trên máy nhưng kênh thông báo Thẻ Y tế đang bị '
          'chặn nên lối tắt chưa xuất hiện. Hãy mở cài đặt thông báo và bật '
          'lại "Thẻ Y tế Khẩn cấp trên màn hình khóa".',
    MedicalCardLockSyncStatus.cleared =>
      'Đã tắt và xóa Thẻ Y tế khỏi màn hình khóa.',
    MedicalCardLockSyncStatus.saveFailed =>
      'Chưa lưu được Thẻ Y tế mã hóa trên máy. Hãy thử lại.',
    MedicalCardLockSyncStatus.failed =>
      'Chưa đồng bộ được lối tắt Thẻ Y tế lên màn hình khóa. '
          'Hãy thử tắt rồi bật lại, hoặc kiểm tra cài đặt thông báo.',
    MedicalCardLockSyncStatus.cancelled => 'Đã hủy đồng bộ lối tắt Thẻ Y tế.',
  };
}

/// Giao diện đồng bộ Thẻ Y Tế lên màn hình khóa (Android Keystore AES/GCM).
abstract interface class MedicalCardLockTransport {
  Future<MedicalCardLockSyncResult> syncLockScreenCard(
    Map<String, dynamic> cardSummary,
  );
  Future<bool> clearLockScreenCard();

  /// Hủy xác nhận bất đồng bộ đang chờ của lượt đồng bộ trước.
  void cancelPendingConfirmation();
  Future<bool> isLockScreenCardActive();

  /// Mở cài đặt thông báo (của ứng dụng hoặc của channel Thẻ Y tế).
  Future<bool> openNotificationSettings();

  /// Yêu cầu quyền thông báo theo thao tác chủ động của người dùng.
  /// Trả về true nếu quyền đã được cấp sau yêu cầu.
  Future<bool> requestNotificationPermission();
}

/// Giao diện mở trình quay số khẩn cấp (`ACTION_DIAL` — không tự gọi thẳng).
abstract interface class EmergencyDialer {
  Future<bool> dialNumber(String number, {bool dryRun = false});
}

/// Xác nhận bất đồng bộ thông báo đã đăng, với thời gian chờ hữu hạn.
///
/// `notify()` là IPC bất đồng bộ nên kiểm tra `activeNotifications` ngay có
/// thể đọc sớm và kết luận sai là thất bại. Bộ xác nhận này chờ theo các mốc
/// ngắn, không chặn main thread, và có thể bị hủy khi tắt opt-in/wipe.
class MedicalCardNotificationConfirmer {
  MedicalCardNotificationConfirmer({
    required Future<bool> Function() isNotificationActive,
    List<Duration> checkDelays = const <Duration>[
      Duration(milliseconds: 100),
      Duration(milliseconds: 200),
      Duration(milliseconds: 400),
      Duration(milliseconds: 800),
      Duration(milliseconds: 1500),
    ],
  }) : _isNotificationActive = isNotificationActive,
       _checkDelays = checkDelays;

  final Future<bool> Function() _isNotificationActive;
  final List<Duration> _checkDelays;
  int _generation = 0;

  /// Hủy mọi lượt xác nhận đang chờ (tắt opt-in/wipe).
  void cancel() => _generation++;

  /// Chờ xác nhận cho kết quả đang ở trạng thái chờ.
  ///
  /// Trả `posted` khi hệ thống xác nhận, `postedUnconfirmed` khi hết thời
  /// gian chờ mà chưa thấy, `cancelled` nếu bị hủy giữa chừng. Kết quả
  /// không ở trạng thái chờ được trả nguyên trạng.
  Future<MedicalCardLockSyncResult> confirm(
    MedicalCardLockSyncResult pending,
  ) async {
    // Lượt mới nhất luôn hủy lượt xác nhận cũ đang chờ, kể cả khi lượt mới
    // trả ngay posted/permissionDenied mà không cần chờ.
    final generation = ++_generation;
    if (!pending.isPending) return pending;
    for (final delay in _checkDelays) {
      await Future<void>.delayed(delay);
      if (generation != _generation) {
        return pending.copyWithStatus(MedicalCardLockSyncStatus.cancelled);
      }
      bool active = false;
      try {
        active = await _isNotificationActive();
      } catch (_) {
        active = false;
      }
      if (generation != _generation) {
        return pending.copyWithStatus(MedicalCardLockSyncStatus.cancelled);
      }
      if (active) {
        return pending.copyWithStatus(MedicalCardLockSyncStatus.posted);
      }
    }
    return pending.copyWithStatus(MedicalCardLockSyncStatus.postedUnconfirmed);
  }
}

/// Triển khai mặc định qua `MethodChannel('vn.atbm.sos/medical_card')`.
class MethodChannelMedicalCardLockTransport
    implements MedicalCardLockTransport {
  MethodChannelMedicalCardLockTransport({
    MethodChannel? channel,
    FlutterLocalNotificationsPlugin? notificationsPlugin,
  }) : _channel = channel ?? const MethodChannel('vn.atbm.sos/medical_card'),
       _notificationsPlugin =
           notificationsPlugin ?? FlutterLocalNotificationsPlugin();

  final MethodChannel _channel;
  final FlutterLocalNotificationsPlugin _notificationsPlugin;
  late final MedicalCardNotificationConfirmer _confirmer =
      MedicalCardNotificationConfirmer(
        isNotificationActive: _isLockNotificationActive,
      );

  Future<bool> _isLockNotificationActive() async {
    try {
      return (await _channel.invokeMethod<bool>('isLockNotificationActive')) ==
          true;
    } catch (_) {
      return false;
    }
  }

  @override
  Future<MedicalCardLockSyncResult> syncLockScreenCard(
    Map<String, dynamic> cardSummary,
  ) async {
    try {
      final payload = <String, dynamic>{
        ...cardSummary,
        'showOnLockScreen': cardSummary['showOnLockScreen'] == true,
      };
      final raw = await _channel.invokeMethod<dynamic>(
        'syncLockScreenCard',
        payload,
      );
      final result = MedicalCardLockSyncResult.fromNative(raw);
      return await _confirmer.confirm(result);
    } catch (e) {
      debugPrint('[MedicalCardLockTransport] syncLockScreenCard failed: $e');
      return const MedicalCardLockSyncResult(
        status: MedicalCardLockSyncStatus.failed,
      );
    }
  }

  @override
  void cancelPendingConfirmation() => _confirmer.cancel();

  @override
  Future<bool> clearLockScreenCard() async {
    // Tắt opt-in/wipe hủy xác nhận đang chờ trước khi xóa cache/thông báo.
    _confirmer.cancel();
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

  @override
  Future<bool> openNotificationSettings() async {
    try {
      return (await _channel.invokeMethod<bool>('openNotificationSettings')) ==
          true;
    } catch (e) {
      debugPrint(
        '[MedicalCardLockTransport] openNotificationSettings failed: $e',
      );
      return false;
    }
  }

  @override
  Future<bool> requestNotificationPermission() async {
    try {
      final androidPlugin = _notificationsPlugin
          .resolvePlatformSpecificImplementation<
            AndroidFlutterLocalNotificationsPlugin
          >();
      if (androidPlugin == null) return false;
      final granted = await androidPlugin.requestNotificationsPermission();
      return granted == true;
    } catch (e) {
      debugPrint(
        '[MedicalCardLockTransport] requestNotificationPermission failed: $e',
      );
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
  }) : _lockTransport =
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

  MedicalCardLockSyncResult? _lastLockSyncResult;

  /// Thế hệ đồng bộ: mỗi lượt initialize/save/resync/wipe mới tăng bộ đếm
  /// và hủy xác nhận cũ; lượt hết hiệu lực không được ghi đè kết quả mới.
  int _syncGeneration = 0;

  int _beginSyncGeneration() {
    _lockTransport.cancelPendingConfirmation();
    return ++_syncGeneration;
  }

  bool _isCurrentGeneration(int generation) => generation == _syncGeneration;

  void _publishSyncResult(int generation, MedicalCardLockSyncResult result) {
    if (!_isCurrentGeneration(generation)) return;
    _lastLockSyncResult = result;
    if (!_isDisposed) notifyListeners();
  }

  MedicalCard get card => _card;
  bool get isLockScreenEnabled => _card.showOnLockScreen;

  /// Kết quả đồng bộ màn hình khóa gần nhất (null nếu chưa từng đồng bộ).
  MedicalCardLockSyncResult? get lastLockSyncResult => _lastLockSyncResult;

  Future<void> initialize({bool forceReload = false}) async {
    if (_isDisposed) return;
    if (_initialized && !forceReload) return;
    _initialized = true;
    final generation = _beginSyncGeneration();

    try {
      final prefs = await SharedPreferences.getInstance();
      final blob = prefs.getString(prefEncryptedCardKey);
      if (blob != null && blob.isNotEmpty) {
        final dekB64 = await _secureStorage.getLocalDbKey();
        if (dekB64 != null && dekB64.isNotEmpty) {
          final dek = Uint8List.fromList(base64Decode(dekB64));
          final payload = EncryptedPayload.fromTransportBytes(
            base64Decode(blob),
          );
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
    // Nếu đã opt-in, đồng bộ lại để lối tắt được đăng lại sau khi khởi động
    // lại máy/cập nhật ứng dụng và để chuyển khỏi channel cũ mức LOW.
    if (!_card.showOnLockScreen) {
      await _lockTransport.clearLockScreenCard();
      _publishSyncResult(generation, MedicalCardLockSyncResult.cleared);
    } else {
      final result = await _lockTransport.syncLockScreenCard(
        _card.toLockScreenSummaryMap(),
      );
      _publishSyncResult(generation, result);
    }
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
  ///
  /// Trả về kết quả đồng bộ thật để UI không báo thành công giả khi thiếu
  /// quyền thông báo hoặc đồng bộ native thất bại.
  Future<MedicalCardLockSyncResult> saveCard(
    MedicalCard nextCard, {
    bool requestNotificationPermissionIfNeeded = false,
  }) async {
    final generation = _beginSyncGeneration();
    final previousCard = _card;
    final stamped = nextCard.copyWith(updatedAt: _clock().toUtc());

    try {
      final dek = await _getOrCreateDek();
      final encrypted = await _crypto.encryptTextMessage(
        jsonEncode(stamped.toJson()),
        dek,
      );
      final prefs = await SharedPreferences.getInstance();
      final saved = await prefs.setString(
        prefEncryptedCardKey,
        base64Encode(encrypted.toTransportBytes()),
      );
      if (!saved) {
        throw StateError('SharedPreferences.setString returned false');
      }
    } catch (e) {
      debugPrint('[EmergencyMedicalCardService] saveCard encrypt error: $e');
      const result = MedicalCardLockSyncResult(
        status: MedicalCardLockSyncStatus.saveFailed,
      );
      if (!stamped.showOnLockScreen) {
        // Fail-closed: đích là tắt thì luôn xóa cache PHI native,
        // notification và callback đăng lại, kể cả khi lưu local thất bại.
        _card = stamped;
        if (_isCurrentGeneration(generation)) {
          await _lockTransport.clearLockScreenCard();
        }
      } else {
        // Bật opt-in mà lưu local thất bại: khôi phục trạng thái cũ để
        // switch không lệch với dữ liệu thật.
        _card = previousCard;
      }
      _publishSyncResult(generation, result);
      return result;
    }
    _card = stamped;

    MedicalCardLockSyncResult result;
    if (stamped.showOnLockScreen) {
      // Phân biệt trạng thái đang chờ xác nhận với đã xác nhận/thất bại.
      _publishSyncResult(
        generation,
        const MedicalCardLockSyncResult(
          status: MedicalCardLockSyncStatus.postedPending,
          cacheSaved: true,
        ),
      );
      result = await _lockTransport.syncLockScreenCard(
        stamped.toLockScreenSummaryMap(),
      );
      // Chỉ xin quyền theo thao tác chủ động bật opt-in của người dùng,
      // không tự xin khi khởi tạo/đồng bộ lại. Bị từ chối thì giữ nguyên
      // trạng thái permissionDenied để UI hướng dẫn mở Cài đặt.
      if (requestNotificationPermissionIfNeeded &&
          result.status == MedicalCardLockSyncStatus.permissionDenied) {
        final granted = await _lockTransport.requestNotificationPermission();
        if (granted) {
          result = await _lockTransport.syncLockScreenCard(
            stamped.toLockScreenSummaryMap(),
          );
        }
      }
    } else {
      final cleared = await _lockTransport.clearLockScreenCard();
      result = cleared
          ? MedicalCardLockSyncResult.cleared
          : const MedicalCardLockSyncResult(
              status: MedicalCardLockSyncStatus.failed,
            );
    }
    _publishSyncResult(generation, result);
    return result;
  }

  /// Bật/tắt hiển thị Thẻ Y Tế trên màn hình khóa và đồng bộ/xóa cache ngay lập tức.
  Future<MedicalCardLockSyncResult> setShowOnLockScreen(bool enabled) {
    return saveCard(
      _card.copyWith(showOnLockScreen: enabled),
      requestNotificationPermissionIfNeeded: enabled,
    );
  }

  /// Đồng bộ lại lối tắt màn hình khóa (ví dụ sau khi người dùng cấp quyền
  /// thông báo trong Cài đặt rồi quay lại ứng dụng). Không làm gì khi chưa
  /// opt-in, để không lộ thông tin y tế.
  Future<MedicalCardLockSyncResult?> resyncLockScreenCard() async {
    final generation = _beginSyncGeneration();
    if (!_card.showOnLockScreen) return null;
    final result = await _lockTransport.syncLockScreenCard(
      _card.toLockScreenSummaryMap(),
    );
    _publishSyncResult(generation, result);
    return result;
  }

  /// Mở cài đặt thông báo để người dùng cấp quyền/bật lại channel.
  Future<bool> openLockScreenNotificationSettings() {
    return _lockTransport.openNotificationSettings();
  }

  /// Xóa sạch Thẻ Y Tế cục bộ & cache màn hình khóa (dùng khi đăng xuất / Remote Wipe).
  Future<void> wipe() async {
    final generation = _beginSyncGeneration();
    _card = const MedicalCard(showOnLockScreen: false);
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(prefEncryptedCardKey);
    } catch (_) {}
    await _lockTransport.clearLockScreenCard();
    _publishSyncResult(generation, MedicalCardLockSyncResult.cleared);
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
