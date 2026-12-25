import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Nguồn kích hoạt SOS từ bên ngoài (không cần mở app).
abstract final class ExternalSosTriggerSource {
  static const String widget = 'widget';
  static const String quickTile = 'quick_tile';
  static const String wearable = 'wearable';
  static const String bluetoothButton = 'bluetooth_button';

  static const Set<String> validSources = <String>{
    widget,
    quickTile,
    wearable,
    bluetoothButton,
  };

  static bool isValid(String? source) =>
      source != null && validSources.contains(source.trim());

  static String label(String source) => switch (source.trim()) {
        widget => 'Widget màn hình chính / khóa',
        quickTile => 'Ô Cài đặt nhanh (Quick Settings)',
        wearable => 'Đồng hồ thông minh (Wear OS)',
        bluetoothButton => 'Nút Bluetooth / Móc khóa BLE',
        _ => source,
      };
}

/// Sự kiện kích hoạt SOS nhận từ bề mặt hệ thống / phần cứng ngoài.
@immutable
class ExternalSosTriggerEvent {
  const ExternalSosTriggerEvent({
    required this.source,
    required this.triggeredAtMs,
    required this.requestId,
  });

  final String source;
  final int triggeredAtMs;
  final String requestId;

  factory ExternalSosTriggerEvent.fromMap(Map<dynamic, dynamic> map) {
    return ExternalSosTriggerEvent(
      source: (map['source'] ?? '').toString().trim(),
      triggeredAtMs: (map['triggeredAtMs'] as num?)?.toInt() ?? 0,
      requestId: (map['requestId'] ?? '').toString().trim(),
    );
  }

  Map<String, dynamic> toMap() => <String, dynamic>{
        'source': source,
        'triggeredAtMs': triggeredAtMs,
        'requestId': requestId,
      };
}

/// Khả năng hỗ trợ kích hoạt SOS nhanh của thiết bị hiện tại.
@immutable
class ExternalTriggerCapabilities {
  const ExternalTriggerCapabilities({
    this.supportsWidget = false,
    this.supportsQuickTile = false,
    this.supportsBleKeyfob = false,
    this.supportsWearable = false,
    this.bluetoothPermissionsGranted = false,
    this.isTileSupported = false,
  });

  final bool supportsWidget;
  final bool supportsQuickTile;
  final bool supportsBleKeyfob;
  final bool supportsWearable;
  final bool bluetoothPermissionsGranted;
  final bool isTileSupported;

  factory ExternalTriggerCapabilities.fromMap(Map<dynamic, dynamic> map) {
    return ExternalTriggerCapabilities(
      supportsWidget: map['supportsWidget'] == true,
      supportsQuickTile: map['supportsQuickTile'] == true,
      supportsBleKeyfob: map['supportsBleKeyfob'] == true,
      supportsWearable: map['supportsWearable'] == true,
      bluetoothPermissionsGranted: map['bluetoothPermissionsGranted'] == true,
      isTileSupported: map['isTileSupported'] == true,
    );
  }
}

/// Trừu tượng kênh nền tảng để dễ thay bằng mock/fake trong kiểm thử tự động.
abstract interface class ExternalTriggerTransport {
  Future<List<ExternalSosTriggerEvent>> consumePendingTriggers();
  Future<ExternalTriggerCapabilities> getTriggerCapabilities();
  Future<bool> requestPinWidget();
  Future<bool> requestBluetoothPermissions();
  Future<bool> configureBluetoothTrigger({
    required bool enabled,
    required bool hidTriplePressEnabled,
    String? bleDeviceAddress,
    String? bleCharacteristicUuid,
  });
  Future<bool> configureWearableMirror({required bool enabled});
  Future<bool> simulateExternalTrigger({required String source});
  Stream<ExternalSosTriggerEvent> get triggerEvents;
}

/// Triển khai mặc định qua Android `MethodChannel` & `EventChannel`.
class MethodChannelExternalTriggerTransport
    implements ExternalTriggerTransport {
  MethodChannelExternalTriggerTransport({
    MethodChannel? methodChannel,
    EventChannel? eventChannel,
  })  : _methodChannel =
            methodChannel ?? const MethodChannel('vn.atbm.sos/triggers'),
        _eventChannel =
            eventChannel ?? const EventChannel('vn.atbm.sos/trigger_events');

  final MethodChannel _methodChannel;
  final EventChannel _eventChannel;
  Stream<ExternalSosTriggerEvent>? _broadcastStream;

  @override
  Future<List<ExternalSosTriggerEvent>> consumePendingTriggers() async {
    try {
      final raw = await _methodChannel.invokeMethod<List<dynamic>>(
        'consumePendingTriggers',
      );
      if (raw == null) return const <ExternalSosTriggerEvent>[];
      return raw
          .whereType<Map<dynamic, dynamic>>()
          .map(ExternalSosTriggerEvent.fromMap)
          .toList();
    } catch (e) {
      debugPrint(
        '[ExternalTriggerTransport] consumePendingTriggers skipped: $e',
      );
      return const <ExternalSosTriggerEvent>[];
    }
  }

  @override
  Future<ExternalTriggerCapabilities> getTriggerCapabilities() async {
    try {
      final raw = await _methodChannel.invokeMethod<Map<dynamic, dynamic>>(
        'getTriggerCapabilities',
      );
      if (raw == null) return const ExternalTriggerCapabilities();
      return ExternalTriggerCapabilities.fromMap(raw);
    } catch (e) {
      debugPrint(
        '[ExternalTriggerTransport] getTriggerCapabilities skipped: $e',
      );
      return const ExternalTriggerCapabilities();
    }
  }

  @override
  Future<bool> requestPinWidget() async {
    try {
      final res = await _methodChannel.invokeMethod<bool>('requestPinWidget');
      return res == true;
    } catch (e) {
      debugPrint('[ExternalTriggerTransport] requestPinWidget skipped: $e');
      return false;
    }
  }

  @override
  Future<bool> requestBluetoothPermissions() async {
    try {
      final res = await _methodChannel.invokeMethod<bool>(
        'requestBluetoothPermissions',
      );
      return res == true;
    } catch (e) {
      debugPrint(
        '[ExternalTriggerTransport] requestBluetoothPermissions skipped: $e',
      );
      return false;
    }
  }

  @override
  Future<bool> configureBluetoothTrigger({
    required bool enabled,
    required bool hidTriplePressEnabled,
    String? bleDeviceAddress,
    String? bleCharacteristicUuid,
  }) async {
    try {
      final res = await _methodChannel.invokeMethod<bool>(
        'configureBluetoothTrigger',
        <String, dynamic>{
          'enabled': enabled,
          'hidTriplePressEnabled': hidTriplePressEnabled,
          if (bleDeviceAddress != null && bleDeviceAddress.trim().isNotEmpty)
            'bleDeviceAddress': bleDeviceAddress.trim(),
          if (bleCharacteristicUuid != null &&
              bleCharacteristicUuid.trim().isNotEmpty)
            'bleCharacteristicUuid': bleCharacteristicUuid.trim(),
        },
      );
      return res == true;
    } catch (e) {
      debugPrint(
        '[ExternalTriggerTransport] configureBluetoothTrigger skipped: $e',
      );
      return false;
    }
  }

  @override
  Future<bool> configureWearableMirror({required bool enabled}) async {
    try {
      final res = await _methodChannel.invokeMethod<bool>(
        'configureWearableMirror',
        <String, dynamic>{'enabled': enabled},
      );
      return res == true;
    } catch (e) {
      debugPrint(
        '[ExternalTriggerTransport] configureWearableMirror skipped: $e',
      );
      return false;
    }
  }

  @override
  Future<bool> simulateExternalTrigger({required String source}) async {
    try {
      final res = await _methodChannel.invokeMethod<bool>(
        'simulateExternalTrigger',
        <String, dynamic>{'source': source},
      );
      return res == true;
    } catch (e) {
      debugPrint(
        '[ExternalTriggerTransport] simulateExternalTrigger skipped: $e',
      );
      return false;
    }
  }

  @override
  Stream<ExternalSosTriggerEvent> get triggerEvents {
    if (_broadcastStream != null) return _broadcastStream!;
    try {
      ServicesBinding.instance;
    } catch (_) {
      return const Stream<ExternalSosTriggerEvent>.empty();
    }
    _broadcastStream = _eventChannel
        .receiveBroadcastStream()
        .where((event) => event is Map<dynamic, dynamic>)
        .map(
          (event) =>
              ExternalSosTriggerEvent.fromMap(event as Map<dynamic, dynamic>),
        )
        .asBroadcastStream();
    return _broadcastStream!;
  }
}

/// Callback xử lý khi nhận được kích hoạt SOS từ bên ngoài hợp lệ.
typedef ExternalSosTriggerCallback = Future<void> Function(
  ExternalSosTriggerEvent event,
);

/// Dịch vụ quản lý kích hoạt **SOS không cần mở app** (R3.1):
/// - Widget màn hình chính / màn hình khóa (`widget`)
/// - Ô Cài đặt nhanh Quick Settings (`quick_tile`)
/// - Đồng hồ thông minh / Wear OS (`wearable`)
/// - Nút Bluetooth gắn móc khóa / HID triple-press (`bluetooth_button`)
class ExternalSosTriggerService extends ChangeNotifier {
  ExternalSosTriggerService({
    ExternalTriggerTransport? transport,
    this.onTrigger,
    this.dedupeWindow = const Duration(seconds: 10),
    DateTime Function()? clock,
  })  : _transport = transport ?? MethodChannelExternalTriggerTransport(),
        _clock = clock ?? DateTime.now;

  static const String _prefHidTriplePress = 'ext_sos_hid_triple_press_v1';
  static const String _prefBleAddress = 'ext_sos_ble_address_v1';
  static const String _prefBleUuid = 'ext_sos_ble_uuid_v1';
  static const String _prefWearableMirror = 'ext_sos_wearable_mirror_v1';

  static bool isValidExternalSource(String? source) =>
      ExternalSosTriggerSource.isValid(source);

  final ExternalTriggerTransport _transport;
  ExternalSosTriggerCallback? onTrigger;
  final Duration dedupeWindow;
  final DateTime Function() _clock;

  StreamSubscription<ExternalSosTriggerEvent>? _streamSub;
  bool _initialized = false;
  bool _isDisposed = false;

  ExternalTriggerCapabilities _capabilities =
      const ExternalTriggerCapabilities();
  bool _hidTriplePressEnabled = false;
  String _bleDeviceAddress = '';
  String _bleCharacteristicUuid = '';
  bool _wearableMirrorEnabled = false;
  String? _lastDryRunMessage;

  final Map<String, int> _seenRequestIds = <String, int>{};
  final Map<String, int> _recentEmptyReqBySource = <String, int>{};

  ExternalTriggerCapabilities get capabilities => _capabilities;
  bool get hidTriplePressEnabled => _hidTriplePressEnabled;
  String get bleDeviceAddress => _bleDeviceAddress;
  String get bleCharacteristicUuid => _bleCharacteristicUuid;
  bool get wearableMirrorEnabled => _wearableMirrorEnabled;
  bool get bluetoothTriggerEnabled =>
      _hidTriplePressEnabled || _bleDeviceAddress.trim().isNotEmpty;
  String? get lastDryRunMessage => _lastDryRunMessage;

  /// Khởi tạo: nạp cấu hình đã lưu, kết nối luồng sự kiện và tiêu thụ hàng đợi khởi chạy nguội.
  Future<void> initialize() async {
    if (_isDisposed) return;
    if (!_initialized) {
      _initialized = true;
      await _loadSettings();
      try {
        _streamSub = _transport.triggerEvents.listen(
          (event) {
            unawaited(_processIncomingEvent(event));
          },
          onError: (Object err) {
            debugPrint('[ExternalSosTriggerService] stream error: $err');
          },
        );
      } catch (e) {
        debugPrint('[ExternalSosTriggerService] triggerEvents skipped: $e');
      }
      try {
        await _pushSavedConfigToTransport();
      } catch (_) {}
      try {
        await refreshCapabilities();
      } catch (_) {}
    }
    await consumePendingTriggers();
  }

  Future<void> _loadSettings() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      _hidTriplePressEnabled = prefs.getBool(_prefHidTriplePress) ?? false;
      _bleDeviceAddress = prefs.getString(_prefBleAddress) ?? '';
      _bleCharacteristicUuid = prefs.getString(_prefBleUuid) ?? '';
      _wearableMirrorEnabled = prefs.getBool(_prefWearableMirror) ?? false;
    } catch (e) {
      debugPrint('[ExternalSosTriggerService] loadSettings skipped: $e');
    }
  }

  Future<void> _pushSavedConfigToTransport() async {
    if (bluetoothTriggerEnabled) {
      await _transport.configureBluetoothTrigger(
        enabled: true,
        hidTriplePressEnabled: _hidTriplePressEnabled,
        bleDeviceAddress: _bleDeviceAddress,
        bleCharacteristicUuid: _bleCharacteristicUuid,
      );
    }
    if (_wearableMirrorEnabled) {
      await _transport.configureWearableMirror(enabled: true);
    }
  }

  Future<void> refreshCapabilities() async {
    if (_isDisposed) return;
    try {
      _capabilities = await _transport.getTriggerCapabilities();
    } catch (e) {
      debugPrint('[ExternalSosTriggerService] refreshCapabilities skipped: $e');
    }
    if (!_isDisposed) notifyListeners();
  }

  /// Tiêu thụ các sự kiện kích hoạt chờ sẵn (cold-start) trước khi lắng nghe trực tiếp.
  Future<int> consumePendingTriggers() async {
    if (_isDisposed) return 0;
    try {
      final pending = await _transport.consumePendingTriggers();
      var dispatched = 0;
      for (final event in pending) {
        if (await _processIncomingEvent(event)) {
          dispatched++;
        }
      }
      return dispatched;
    } catch (e) {
      debugPrint('[ExternalSosTriggerService] consumePendingTriggers skipped: $e');
      return 0;
    }
  }

  bool _isDuplicateAndRecord(ExternalSosTriggerEvent event) {
    final nowMs = _clock().millisecondsSinceEpoch;
    final windowMs = dedupeWindow.inMilliseconds;

    // Dọn các bản ghi quá hạn để tránh phình bộ nhớ.
    _seenRequestIds.removeWhere((_, ts) => nowMs - ts > windowMs * 6);
    _recentEmptyReqBySource.removeWhere((_, ts) => nowMs - ts > windowMs);

    final reqId = event.requestId.trim();
    if (reqId.isNotEmpty) {
      if (_seenRequestIds.containsKey(reqId)) {
        return true;
      }
      _seenRequestIds[reqId] = nowMs;
      return false;
    }

    // Nếu không có requestId, chống trùng lặp theo (source, cửa sổ thời gian).
    final eventTs = event.triggeredAtMs > 0 ? event.triggeredAtMs : nowMs;
    final prevTs = _recentEmptyReqBySource[event.source];
    if (prevTs != null && (eventTs - prevTs).abs() <= windowMs) {
      return true;
    }
    _recentEmptyReqBySource[event.source] = eventTs;
    return false;
  }

  Future<bool> _processIncomingEvent(ExternalSosTriggerEvent event) async {
    if (_isDisposed) return false;
    if (!isValidExternalSource(event.source)) {
      debugPrint(
        '[ExternalSosTriggerService] Ignored invalid source: ${event.source}',
      );
      return false;
    }
    if (_isDuplicateAndRecord(event)) {
      debugPrint(
        '[ExternalSosTriggerService] Deduplicated trigger ${event.source} (${event.requestId})',
      );
      return false;
    }
    await onTrigger?.call(event);
    return true;
  }

  Future<bool> requestPinWidget() => _transport.requestPinWidget();

  Future<bool> requestBluetoothPermissions() async {
    final granted = await _transport.requestBluetoothPermissions();
    await refreshCapabilities();
    return granted;
  }

  Future<bool> updateBluetoothConfig({
    required bool hidTriplePressEnabled,
    String? bleDeviceAddress,
    String? bleCharacteristicUuid,
  }) async {
    final cleanAddr = (bleDeviceAddress ?? '').trim();
    final cleanUuid = (bleCharacteristicUuid ?? '').trim();
    _hidTriplePressEnabled = hidTriplePressEnabled;
    _bleDeviceAddress = cleanAddr;
    _bleCharacteristicUuid = cleanUuid;

    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(_prefHidTriplePress, _hidTriplePressEnabled);
      await prefs.setString(_prefBleAddress, _bleDeviceAddress);
      await prefs.setString(_prefBleUuid, _bleCharacteristicUuid);
    } catch (e) {
      debugPrint('[ExternalSosTriggerService] save Bluetooth prefs error: $e');
    }

    final ok = await _transport.configureBluetoothTrigger(
      enabled: bluetoothTriggerEnabled,
      hidTriplePressEnabled: _hidTriplePressEnabled,
      bleDeviceAddress: _bleDeviceAddress,
      bleCharacteristicUuid: _bleCharacteristicUuid,
    );
    if (!_isDisposed) notifyListeners();
    return ok;
  }

  Future<bool> updateWearableMirrorEnabled(bool enabled) async {
    _wearableMirrorEnabled = enabled;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(_prefWearableMirror, enabled);
    } catch (e) {
      debugPrint('[ExternalSosTriggerService] save wearable prefs error: $e');
    }
    final ok = await _transport.configureWearableMirror(enabled: enabled);
    if (!_isDisposed) notifyListeners();
    return ok;
  }

  /// Kích hoạt kiểm thử cầu nối nền tảng (chỉ dùng cho kiểm tra phần cứng / tích hợp).
  Future<bool> simulateExternalTrigger(String source) {
    if (!isValidExternalSource(source)) {
      throw ArgumentError.value(source, 'source', 'Nguồn kích hoạt không hợp lệ');
    }
    return _transport.simulateExternalTrigger(source: source);
  }

  /// Kiểm thử mô phỏng an toàn trên UI: tuyệt đối KHÔNG phát SOS/SMS thật tới người thân.
  Future<String> runSafeDryRun(String source) async {
    if (!isValidExternalSource(source)) {
      throw ArgumentError.value(source, 'source', 'Nguồn kích hoạt không hợp lệ');
    }
    await refreshCapabilities();
    final hhmm = _clock().toIso8601String().substring(11, 19);
    final label = ExternalSosTriggerSource.label(source);
    final msg =
        '[$hhmm] Mô phỏng an toàn "$label" thành công (CHẾ ĐỘ THỬ NGHIỆM — không gửi SOS hay SMS thật).';
    _lastDryRunMessage = msg;
    if (!_isDisposed) notifyListeners();
    return msg;
  }

  @override
  void dispose() {
    _isDisposed = true;
    _streamSub?.cancel();
    _streamSub = null;
    super.dispose();
  }
}
