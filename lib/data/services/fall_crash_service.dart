import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sos_safe_family/data/services/fall_crash_detector.dart';

/// Giao diện luồng cảm biến IMU + rung cảnh báo (dễ mock bằng stream tổng hợp).
abstract interface class SensorStreamTransport {
  Stream<SensorSample> get sensorStream;
  Future<Map<String, dynamic>> getSensorCapabilities();
  Future<bool> triggerHapticAlert();
  Future<bool> stopHapticAlert();
}

/// Triển khai mặc định qua Android `EventChannel('vn.atbm.sos/sensors')`
/// và `MethodChannel('vn.atbm.sos/sensors_control')`.
class MethodChannelSensorStreamTransport implements SensorStreamTransport {
  MethodChannelSensorStreamTransport({
    EventChannel? eventChannel,
    MethodChannel? controlChannel,
    this.speedMpsProvider,
  })  : _eventChannel =
            eventChannel ?? const EventChannel('vn.atbm.sos/sensors'),
        _controlChannel =
            controlChannel ?? const MethodChannel('vn.atbm.sos/sensors_control');

  final EventChannel _eventChannel;
  final MethodChannel _controlChannel;
  final double? Function()? speedMpsProvider;
  Stream<SensorSample>? _cachedStream;

  @override
  Stream<SensorSample> get sensorStream {
    _cachedStream ??= _eventChannel
        .receiveBroadcastStream()
        .where((e) => e is Map<dynamic, dynamic>)
        .map(
          (e) => SensorSample.fromMap(
            e as Map<dynamic, dynamic>,
            fallbackSpeedMps: speedMpsProvider?.call(),
          ),
        )
        .asBroadcastStream();
    return _cachedStream!;
  }

  @override
  Future<Map<String, dynamic>> getSensorCapabilities() async {
    try {
      final raw = await _controlChannel.invokeMethod<Map<dynamic, dynamic>>(
        'getSensorCapabilities',
      );
      return raw == null
          ? const <String, dynamic>{}
          : Map<String, dynamic>.from(raw);
    } catch (e) {
      debugPrint(
        '[SensorStreamTransport] getSensorCapabilities skipped: $e',
      );
      return const <String, dynamic>{};
    }
  }

  @override
  Future<bool> triggerHapticAlert() async {
    try {
      return (await _controlChannel.invokeMethod<bool>(
            'triggerHapticAlert',
          )) ==
          true;
    } catch (e) {
      debugPrint('[SensorStreamTransport] triggerHapticAlert skipped: $e');
      return false;
    }
  }

  @override
  Future<bool> stopHapticAlert() async {
    try {
      return (await _controlChannel.invokeMethod<bool>('stopHapticAlert')) ==
          true;
    } catch (e) {
      debugPrint('[SensorStreamTransport] stopHapticAlert skipped: $e');
      return false;
    }
  }
}

/// Dịch vụ **Phát hiện Ngã & Va chạm xe máy (R3.4)**:
/// - Mặc định TẮT cho tới khi người dùng chủ động bật (`fall_crash_enabled_v1`).
/// - Đếm ngược cấu hình từ `10..30s` (mặc định `20s`), rung + báo động,
///   cho phép `"TÔI ỔN — HỦY"` hoặc `"GỬI SOS NGAY"`, hết 0s tự phát SOS.
class FallCrashService extends ChangeNotifier {
  FallCrashService({
    SensorStreamTransport? transport,
    FallCrashDetector? detector,
    this.onAutoSos,
    this.onCountdownStarted,
    double? Function()? speedMpsProvider,
  })  : _transport =
            transport ??
            MethodChannelSensorStreamTransport(
              speedMpsProvider: speedMpsProvider,
            ),
        _detector = detector ?? FallCrashDetector(),
        _speedMpsProvider = speedMpsProvider;

  static const String prefEnabledKey = 'fall_crash_enabled_v1';
  static const String prefCountdownSecKey = 'fall_crash_countdown_sec_v1';
  static const int minCountdownSec = 10;
  static const int maxCountdownSec = 30;
  static const int defaultCountdownSec = 20;

  final SensorStreamTransport _transport;
  final FallCrashDetector _detector;
  final double? Function()? _speedMpsProvider;

  Future<void> Function(FallCrashDetectionEvent event)? onAutoSos;
  void Function(FallCrashDetectionEvent event)? onCountdownStarted;

  bool _enabled = false;
  int _countdownSeconds = defaultCountdownSec;
  bool _initialized = false;
  bool _isDisposed = false;

  StreamSubscription<SensorSample>? _sensorSub;
  Timer? _countdownTimer;
  FallCrashDetectionEvent? _activeEvent;
  FallCrashDetectionEvent? _lastDetectedEvent;
  int _remainingSeconds = 0;
  double? _latestSpeedMps;
  Map<String, dynamic> _capabilities = const <String, dynamic>{};

  bool get isEnabled => _enabled;
  int get countdownSeconds => _countdownSeconds;
  bool get isCountdownActive => _activeEvent != null;
  int get remainingSeconds => _remainingSeconds;
  FallCrashDetectionEvent? get activeEvent => _activeEvent;
  FallCrashDetectionEvent? get lastDetectedEvent => _lastDetectedEvent;
  Map<String, dynamic> get capabilities => _capabilities;

  void updateLatestSpeedMps(double? speedMps) {
    _latestSpeedMps = speedMps;
  }

  Future<void> initialize() async {
    if (_isDisposed || _initialized) return;
    _initialized = true;
    try {
      final prefs = await SharedPreferences.getInstance();
      _enabled = prefs.getBool(prefEnabledKey) ?? false;
      final savedSec = prefs.getInt(prefCountdownSecKey) ?? defaultCountdownSec;
      _countdownSeconds = savedSec.clamp(minCountdownSec, maxCountdownSec);
    } catch (e) {
      debugPrint('[FallCrashService] load prefs skipped: $e');
    }
    _capabilities = await _transport.getSensorCapabilities();
    if (_enabled) {
      _startListening();
    }
    if (!_isDisposed) notifyListeners();
  }

  Future<void> setEnabled(bool enabled) async {
    _enabled = enabled;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(prefEnabledKey, enabled);
    } catch (_) {}
    if (enabled) {
      _detector.reset();
      _startListening();
    } else {
      await _stopListening();
      await cancelCountdown();
    }
    if (!_isDisposed) notifyListeners();
  }

  Future<void> setCountdownSeconds(int seconds) async {
    _countdownSeconds = seconds.clamp(minCountdownSec, maxCountdownSec);
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setInt(prefCountdownSecKey, _countdownSeconds);
    } catch (_) {}
    if (!_isDisposed) notifyListeners();
  }

  void _startListening() {
    if (_sensorSub != null || _isDisposed) return;
    _sensorSub = _transport.sensorStream.listen(
      ingestSample,
      onError: (Object err) {
        debugPrint('[FallCrashService] sensor stream error: $err');
      },
    );
  }

  Future<void> _stopListening() async {
    await _sensorSub?.cancel();
    _sensorSub = null;
  }

  /// Đưa một mẫu cảm biến vào bộ phân tích (khi đang bật và chưa có đếm ngược active).
  void ingestSample(SensorSample sample) {
    if (_isDisposed || !_enabled || isCountdownActive) return;
    final effectiveSample = sample.speedMps != null
        ? sample
        : SensorSample(
            timestampMs: sample.timestampMs,
            ax: sample.ax,
            ay: sample.ay,
            az: sample.az,
            gx: sample.gx,
            gy: sample.gy,
            gz: sample.gz,
            speedMps: _latestSpeedMps ?? _speedMpsProvider?.call(),
          );
    final event = _detector.processSample(effectiveSample);
    if (event != null) {
      startCountdownForEvent(event);
    }
  }

  /// Bắt đầu đếm ngược cảnh báo (có thể gọi trực tiếp khi mô phỏng hoặc khi detector kích hoạt).
  void startCountdownForEvent(FallCrashDetectionEvent event) {
    if (_isDisposed || isCountdownActive) return;
    _activeEvent = event;
    _lastDetectedEvent = event;
    _remainingSeconds = _countdownSeconds;
    unawaited(_transport.triggerHapticAlert());
    onCountdownStarted?.call(event);
    notifyListeners();

    _countdownTimer?.cancel();
    _countdownTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (_isDisposed || _activeEvent == null) {
        timer.cancel();
        return;
      }
      _remainingSeconds--;
      if (_remainingSeconds <= 0) {
        timer.cancel();
        unawaited(triggerNow());
      } else {
        notifyListeners();
      }
    });
  }

  /// Người dùng bấm "TÔI ỔN — HỦY": dừng rung/chuông và hủy SOS tự động.
  Future<void> cancelCountdown() async {
    final hadActive = _activeEvent != null;
    _countdownTimer?.cancel();
    _countdownTimer = null;
    _activeEvent = null;
    _remainingSeconds = 0;
    if (hadActive) {
      await _transport.stopHapticAlert();
    }
    if (!_isDisposed) notifyListeners();
  }

  /// Hết giờ đếm ngược hoặc người dùng bấm "GỬI SOS NGAY".
  Future<void> triggerNow() async {
    final event = _activeEvent;
    if (event == null) return;
    _countdownTimer?.cancel();
    _countdownTimer = null;
    _activeEvent = null;
    _remainingSeconds = 0;
    await _transport.stopHapticAlert();
    if (!_isDisposed) notifyListeners();
    await onAutoSos?.call(event);
  }

  @override
  void dispose() {
    _isDisposed = true;
    _countdownTimer?.cancel();
    _countdownTimer = null;
    unawaited(_stopListening());
    super.dispose();
  }
}
