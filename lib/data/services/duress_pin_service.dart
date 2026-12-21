import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:sos_safe_family/data/services/biometric_service.dart';
import 'package:sos_safe_family/data/services/device_mdm_service.dart';

/// Điểm kích hoạt luồng Duress PIN (cưỡng bức ngầm).
enum DuressEntryPoint {
  appLock,
  sosCancel,
  deadManCancel,
}

/// Callback gửi/nâng cấp phiên SOS ngầm (`triggerSource: 'duress_pin'`).
/// Trả về `sosId` đang hoạt động để gắn bản ghi âm ngầm.
typedef CovertDuressSosDispatcher = Future<String?> Function({
  required DuressEntryPoint entryPoint,
  String? activeSosId,
  double? lat,
  double? lng,
});

/// Callback gửi lệnh ngụy trang hủy Dead Man's Switch lên Backend (`duress-fake-cancel`).
typedef CovertDeadManFakeCancelDispatcher = Future<void> Function(
  String timerId,
);

/// Callback ghi âm ngầm 15s qua `vn.atbm.sos/audio`, mã hóa AES-256-GCM và đính kèm SOS.
typedef CovertAudioRecorder = Future<void> Function(String? sosId);

/// Callback kết thúc phiên SOS ngầm khi nạn nhân đã an toàn và nhập đúng PIN chính.
typedef CovertDuressResolver = Future<void> Function(String? covertSosId);

/// Dịch vụ quản lý luồng **Duress PIN (Mã PIN cưỡng bức)** độc lập khỏi `AppState`.
///
/// Nguyên tắc vận hành chống cưỡng bức:
/// 1. Khi nhận Duress PIN, UI lập tức ngụy trang về trạng thái an toàn 100%
///    (tắt banner SOS giả, hủy hẹn giờ giả, không rung, không còi, không Toast/SnackBar).
/// 2. Chạy ngầm: nâng cấp/tạo SOS `triggerSource: 'duress_pin'`, ghi âm ngầm 15 giây,
///    và đẩy sự kiện Zero-Knowledge `DURESS_SOS` (`CRITICAL`) về Mini-SOC.
/// 3. Chỉ kết thúc được chế độ ngầm bằng **PIN chính** trong Cài đặt Bảo mật.
class DuressPinService extends ChangeNotifier {
  DuressPinService({
    required this._biometricService,
    this._deviceMdmService,
    this.onDispatchCovertSos,
    this.onDispatchDeadManFakeCancel,
    this.onRecordCovertAudio,
    this.onResolveCovertSos,
  });

  final BiometricService _biometricService;
  final DeviceMdmService? _deviceMdmService;

  CovertDuressSosDispatcher? onDispatchCovertSos;
  CovertDeadManFakeCancelDispatcher? onDispatchDeadManFakeCancel;
  CovertAudioRecorder? onRecordCovertAudio;
  CovertDuressResolver? onResolveCovertSos;

  bool _isCovertDuressActive = false;
  bool _isUiCamouflagedSosOff = false;
  String? _activeCovertSosId;
  DateTime? _triggeredAt;

  /// Trạng thái nội bộ cho biết luồng SOS cưỡng bức ngầm đang chạy.
  /// TUYỆT ĐỐI không dùng cờ này để hiển thị banner đỏ hay thông báo lộ liễu.
  bool get isCovertDuressActive => _isCovertDuressActive;

  /// Cờ ngụy trang UI: khi bật, giao diện ẩn banner SOS như thể đã tắt an toàn.
  bool get isUiCamouflagedSosOff => _isUiCamouflagedSosOff;

  String? get activeCovertSosId => _activeCovertSosId;
  DateTime? get triggeredAt => _triggeredAt;

  Future<bool> hasDuressPin() => _biometricService.hasDuressPin();

  Future<void> configureDuressPin({
    required String currentPrimaryPin,
    required String newDuressPin,
  }) async {
    final primaryOutcome = await _biometricService.verifyPinWithDuress(
      currentPrimaryPin,
    );
    if (primaryOutcome != PinVerificationOutcome.normal) {
      throw ArgumentError('Mã PIN chính hiện tại không đúng.');
    }
    await _biometricService.registerDuressPin(newDuressPin);
    notifyListeners();
  }

  Future<void> removeDuressPin({required String currentPrimaryPin}) async {
    final primaryOutcome = await _biometricService.verifyPinWithDuress(
      currentPrimaryPin,
    );
    if (primaryOutcome != PinVerificationOutcome.normal) {
      throw ArgumentError('Mã PIN chính hiện tại không đúng.');
    }
    await _biometricService.clearDuressPin();
    notifyListeners();
  }

  /// Xác minh mã PIN ở các điểm nhạy cảm (mở app, tắt SOS, hủy Dead Man's Switch).
  /// Nếu khớp Duress PIN, lập tức kích hoạt phản ứng ngầm và trả về [PinVerificationOutcome.duress].
  Future<PinVerificationOutcome> evaluatePinInput({
    required String inputPin,
    required DuressEntryPoint entryPoint,
    String? activeSosId,
    String? deadManTimerId,
    double? lat,
    double? lng,
  }) async {
    final outcome = await _biometricService.verifyPinWithDuress(inputPin);
    if (outcome == PinVerificationOutcome.duress) {
      await triggerCovertDuress(
        entryPoint: entryPoint,
        activeSosId: activeSosId,
        deadManTimerId: deadManTimerId,
        lat: lat,
        lng: lng,
      );
    }
    return outcome;
  }

  /// Kích hoạt luồng Duress ngầm (không rung, không âm thanh, không thông báo UI).
  Future<void> triggerCovertDuress({
    required DuressEntryPoint entryPoint,
    String? activeSosId,
    String? deadManTimerId,
    double? lat,
    double? lng,
  }) async {
    _isCovertDuressActive = true;
    _isUiCamouflagedSosOff = true;
    _triggeredAt = DateTime.now();
    notifyListeners();

    String? covertSosId = activeSosId;

    // 1. Gửi tín hiệu cưỡng bức lên Backend (Zero-Knowledge ciphertext)
    try {
      if (entryPoint == DuressEntryPoint.deadManCancel &&
          deadManTimerId != null &&
          deadManTimerId.isNotEmpty) {
        await onDispatchDeadManFakeCancel?.call(deadManTimerId);
      } else {
        covertSosId = await onDispatchCovertSos?.call(
              entryPoint: entryPoint,
              activeSosId: activeSosId,
              lat: lat,
              lng: lng,
            ) ??
            covertSosId;
      }
      _activeCovertSosId = covertSosId;
    } catch (e) {
      debugPrint('[DuressPinService] Covert SOS dispatch error (suppressed): $e');
    }

    // 2. Bắn Telemetry Zero-Knowledge DURESS_SOS (CRITICAL) về Mini-SOC + SQLite mã hóa
    try {
      await _deviceMdmService?.reportSecurityEvent(
        eventType: 'DURESS_SOS',
        severity: 'CRITICAL',
        metadata: <String, dynamic>{
          'entryPoint': entryPoint.name,
          'sosId': ?covertSosId,
          'timerId': ?deadManTimerId,
        },
        bypassThrottle: true,
      );
    } catch (e) {
      debugPrint('[DuressPinService] Telemetry error (suppressed): $e');
    }

    // 3. Kích hoạt ghi âm ngầm 15 giây (không hiển thị bất kỳ UI ghi âm nào)
    if (onRecordCovertAudio != null) {
      unawaited(
        Future<void>(() async {
          try {
            await onRecordCovertAudio!(covertSosId);
          } catch (e) {
            debugPrint('[DuressPinService] Covert audio error (suppressed): $e');
          }
        }),
      );
    }
  }

  /// Kết thúc chế độ Duress ngầm an toàn — BẮT BUỘC nhập đúng **PIN chính**.
  Future<bool> resolveCovertDuressSafely({required String primaryPin}) async {
    final outcome = await _biometricService.verifyPinWithDuress(primaryPin);
    if (outcome != PinVerificationOutcome.normal) {
      return false;
    }
    final sosIdToResolve = _activeCovertSosId;
    _isCovertDuressActive = false;
    _isUiCamouflagedSosOff = false;
    _activeCovertSosId = null;
    _triggeredAt = null;
    notifyListeners();

    try {
      await onResolveCovertSos?.call(sosIdToResolve);
    } catch (e) {
      debugPrint('[DuressPinService] Resolve covert SOS skipped: $e');
    }
    return true;
  }

  @visibleForTesting
  void resetForTesting() {
    _isCovertDuressActive = false;
    _isUiCamouflagedSosOff = false;
    _activeCovertSosId = null;
    _triggeredAt = null;
    notifyListeners();
  }
}
