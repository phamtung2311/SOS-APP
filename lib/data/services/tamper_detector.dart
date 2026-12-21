import 'package:geolocator/geolocator.dart';
import 'package:sos_safe_family/data/services/native_security_service.dart';

/// Kết quả kiểm tra toàn vẹn thiết bị (kết hợp RASP native & chống giả mạo GPS).
class TamperReport {
  const TamperReport({
    required this.isRooted,
    required this.isMockLocation,
    required this.isScreenCaptureProtected,
    this.integrityReport,
  });

  /// Thiết bị đã root hay chưa.
  final bool isRooted;

  /// GPS hiện tại có phải vị trí giả lập (mock) hay không.
  final bool isMockLocation;

  /// Cờ `FLAG_SECURE` đang bật (chống chụp/quay màn hình).
  final bool isScreenCaptureProtected;

  /// Chi tiết báo cáo RASP từ tầng native (Frida, Debugger, APK Tampered, Emulator...).
  final DeviceIntegrityReport? integrityReport;

  bool get isFridaDetected => integrityReport?.frida ?? false;
  bool get isDebuggerAttached => integrityReport?.debugger ?? false;
  bool get isApkTampered => integrityReport?.tampered ?? false;
  bool get isEmulator => integrityReport?.emulator ?? false;

  /// Thiết bị có đáng tin cậy hay không.
  bool get isTrusted =>
      !isRooted &&
      !isMockLocation &&
      !isFridaDetected &&
      !isDebuggerAttached &&
      !isApkTampered;

  /// Tóm tắt ngắn gọn để hiển thị trên UI.
  String get rootLabel =>
      isRooted ? 'Phát hiện Root' : 'An toàn (Không phát hiện)';
  String get gpsLabel => isMockLocation
      ? 'Phát hiện GPS giả lập'
      : 'GPS thực tế (Không phát hiện giả lập)';
  String get screenCaptureLabel => isScreenCaptureProtected
      ? 'Đang bảo vệ (FLAG_SECURE)'
      : 'Chưa bảo vệ (FLAG_SECURE tắt)';
}

/// Phát hiện các dấu hiệu can thiệp: root, RASP (Frida/Debugger/Tamper), GPS giả lập
/// và trạng thái chống chụp màn hình.
class TamperDetector {
  TamperDetector({
    NativeSecurityService? nativeService,
    this.onFakeGpsDetected,
  }) : _native = nativeService ?? const NativeSecurityService();

  final NativeSecurityService _native;

  /// Hook telemetry khi phát hiện GPS giả lập (`isMocked == true`).
  void Function()? onFakeGpsDetected;

  /// Vị trí GPS hiện tại có phải mock hay không.
  bool isMockLocation(Position position) {
    if (position.isMocked) {
      onFakeGpsDetected?.call();
      return true;
    }
    return false;
  }

  /// Kiểm tra thiết bị đã root hay không (gọi xuống native).
  Future<bool> checkRoot() async {
    return _native.checkDeviceIntegrity();
  }

  /// Kiểm tra đầy đủ RASP từ tầng native.
  Future<DeviceIntegrityReport> checkIntegrityReport() async {
    return _native.checkDeviceIntegrityReport();
  }

  /// Bật/tắt chống chụp màn hình (native `FLAG_SECURE`).
  Future<bool> setFlagSecure(bool enabled) async {
    return _native.setFlagSecure(enabled);
  }

  /// Thu thập toàn bộ trạng thái toàn vẹn thiết bị.
  Future<TamperReport> inspect({
    Position? position,
    bool screenCaptureProtected = true,
  }) async {
    final DeviceIntegrityReport integrity =
        await _native.checkDeviceIntegrityReport();
    // Giữ tương thích với các mock chỉ override `checkDeviceIntegrity()`.
    final bool rooted = integrity.rooted || await checkRoot();
    final bool mocked = position != null && isMockLocation(position);

    return TamperReport(
      isRooted: rooted,
      isMockLocation: mocked,
      isScreenCaptureProtected: screenCaptureProtected,
      integrityReport: integrity,
    );
  }
}
