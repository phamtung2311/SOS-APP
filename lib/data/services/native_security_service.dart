import 'dart:io' show Platform;

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/services.dart';

/// Báo cáo toàn vẹn & RASP (Runtime Application Self-Protection) từ tầng native Android.
class DeviceIntegrityReport {
  const DeviceIntegrityReport({
    this.rooted = false,
    this.frida = false,
    this.debugger = false,
    this.tampered = false,
    this.emulator = false,
    this.apkSignatureSha256 = '',
    this.deviceModel = '',
    this.osVersion = '',
  });

  static const DeviceIntegrityReport safe = DeviceIntegrityReport();

  final bool rooted;
  final bool frida;
  final bool debugger;
  final bool tampered;
  final bool emulator;
  final String apkSignatureSha256;
  final String deviceModel;
  final String osVersion;

  /// Thiết bị có dấu hiệu bị xâm phạm RASP nghiêm trọng hay không.
  bool get isCompromised => rooted || frida || debugger || tampered;

  /// Chuyển đổi sang định dạng `raspFlags` đồng bộ hợp đồng `POST /api/devices/register`.
  Map<String, bool> toRaspFlags() => <String, bool>{
        'rooted': rooted,
        'frida': frida,
        'debugger': debugger,
        'tampered': tampered,
        'emulator': emulator,
      };

  factory DeviceIntegrityReport.fromMap(Map<dynamic, dynamic> raw) {
    return DeviceIntegrityReport(
      rooted: raw['rooted'] == true,
      frida: raw['frida'] == true,
      debugger: raw['debugger'] == true,
      tampered: raw['tampered'] == true,
      emulator: raw['emulator'] == true,
      apkSignatureSha256: (raw['apkSignatureSha256'] ?? '').toString(),
      deviceModel: (raw['deviceModel'] ?? '').toString(),
      osVersion: (raw['osVersion'] ?? '').toString(),
    );
  }
}

/// Thông tin phần cứng/hệ điều hành cơ bản từ tầng native.
class DeviceInfo {
  const DeviceInfo({
    this.deviceModel = 'unknown',
    this.manufacturer = 'unknown',
    this.osVersion = 'unknown',
    this.sdkInt = 0,
  });

  static const DeviceInfo unknown = DeviceInfo();

  final String deviceModel;
  final String manufacturer;
  final String osVersion;
  final int sdkInt;

  String get displayName {
    final m = manufacturer.trim();
    final model = deviceModel.trim();
    if (m.isEmpty || m == 'unknown') return model;
    if (model.toLowerCase().startsWith(m.toLowerCase())) return model;
    return '$m $model'.trim();
  }

  factory DeviceInfo.fromMap(Map<dynamic, dynamic> raw) {
    return DeviceInfo(
      deviceModel: (raw['deviceModel'] ?? 'unknown').toString(),
      manufacturer: (raw['manufacturer'] ?? 'unknown').toString(),
      osVersion: (raw['osVersion'] ?? 'unknown').toString(),
      sdkInt: (raw['sdkInt'] as num?)?.toInt() ?? 0,
    );
  }
}

/// Thông tin cặp khóa ký số phần cứng ECDSA P-256 nằm trong Android Keystore (Task 3.2).
class HardwareSigningKeyInfo {
  const HardwareSigningKeyInfo({
    required this.publicKeySpkiBase64,
    required this.fingerprintSha256,
    this.algorithm = 'ECDSA_P256_SHA256',
    this.hardwareBacked = false,
    this.alias = NativeSecurityService.defaultSigningKeyAlias,
  });

  final String publicKeySpkiBase64;
  final String fingerprintSha256;
  final String algorithm;
  final bool hardwareBacked;
  final String alias;

  factory HardwareSigningKeyInfo.fromMap(Map<dynamic, dynamic> raw) {
    return HardwareSigningKeyInfo(
      publicKeySpkiBase64: (raw['publicKeySpkiBase64'] ?? '').toString(),
      fingerprintSha256: (raw['fingerprintSha256'] ?? '').toString().toLowerCase(),
      algorithm: (raw['algorithm'] ?? 'ECDSA_P256_SHA256').toString(),
      hardwareBacked: raw['hardwareBacked'] == true,
      alias: (raw['alias'] ?? NativeSecurityService.defaultSigningKeyAlias)
          .toString(),
    );
  }
}

/// Cầu nối tới lớp bảo mật native Android (`MainActivity.kt`).
///
/// MethodChannel: `vn.atbm.sos/security`
///  - `setFlagSecure(enabled)`: bật/tắt `FLAG_SECURE` → chống chụp/quay màn hình.
///  - `checkDeviceIntegrity({expectedApkSha256})`: kiểm tra RASP toàn diện (Root/Magisk, Frida, Debugger, APK Tamper, Emulator).
///  - `getDeviceInfo()`: lấy thông tin model, nhà sản xuất, phiên bản OS.
///  - `getBatteryLevel()`: đọc phần trăm pin.
///  - `ensureSigningKeyPair({alias})`: tạo/lấy cặp khóa ECDSA P-256 trong Android Keystore.
///  - `signEvidenceHash({alias, entryHashHex})`: ký ECDSA P-256 xuất IEEE P1363 raw 64-byte Base64.
///  - `deleteSigningKeyPair({alias})`: xóa khóa ký số trong Android Keystore khi Remote Wipe.
class NativeSecurityService {
  const NativeSecurityService({MethodChannel? channel})
      : _channel = channel ?? defaultChannel;

  static const MethodChannel defaultChannel =
      MethodChannel('vn.atbm.sos/security');

  static const String defaultSigningKeyAlias = 'sos_evidence_signing_ec_p256_v1';

  static const String expectedApkSha256 =
      String.fromEnvironment('EXPECTED_APK_SHA256');

  final MethodChannel _channel;

  /// Bật/tắt cờ `FLAG_SECURE` trên cửa sổ Activity.
  Future<bool> setFlagSecure(bool enabled) async {
    try {
      final bool? result = await _channel.invokeMethod<bool>(
        'setFlagSecure',
        <String, dynamic>{'enabled': enabled},
      );
      return result ?? false;
    } on PlatformException {
      return false;
    } on MissingPluginException {
      return false;
    } catch (_) {
      return false;
    }
  }

  /// Trả về báo cáo RASP chi tiết từ tầng native Android.
  ///
  /// Tự động fallback an toàn về [DeviceIntegrityReport.safe] trên nền tảng
  /// không hỗ trợ (Web/Desktop/Unit Test).
  Future<DeviceIntegrityReport> checkDeviceIntegrityReport({
    String? expectedApkSha256Override,
  }) async {
    try {
      final expected = expectedApkSha256Override ?? expectedApkSha256;
      final dynamic raw = await _channel.invokeMethod<dynamic>(
        'checkDeviceIntegrity',
        expected.isNotEmpty
            ? <String, dynamic>{'expectedApkSha256': expected}
            : null,
      );
      if (raw is Map) {
        return DeviceIntegrityReport.fromMap(raw);
      }
      if (raw is bool) {
        return DeviceIntegrityReport(rooted: raw);
      }
      return DeviceIntegrityReport.safe;
    } on PlatformException {
      return DeviceIntegrityReport.safe;
    } on MissingPluginException {
      return DeviceIntegrityReport.safe;
    } catch (_) {
      return DeviceIntegrityReport.safe;
    }
  }

  /// Kiểm tra nhanh thiết bị đã root hay chưa (giữ tương thích ngược với caller cũ).
  Future<bool> checkDeviceIntegrity() async {
    final report = await checkDeviceIntegrityReport();
    return report.rooted;
  }

  /// Lấy thông tin thiết bị (`deviceModel`, `manufacturer`, `osVersion`, `sdkInt`).
  Future<DeviceInfo> getDeviceInfo() async {
    try {
      final dynamic raw = await _channel.invokeMethod<dynamic>('getDeviceInfo');
      if (raw is Map) {
        return DeviceInfo.fromMap(raw);
      }
      return DeviceInfo.unknown;
    } on PlatformException {
      return DeviceInfo.unknown;
    } on MissingPluginException {
      return DeviceInfo.unknown;
    } catch (_) {
      return DeviceInfo.unknown;
    }
  }

  /// Đọc mức pin hiện tại của thiết bị (0..100) qua Android `BatteryManager`.
  Future<int?> getBatteryLevel() async {
    if (kIsWeb || !Platform.isAndroid) {
      return null;
    }
    try {
      final int? result = await _channel.invokeMethod<int>('getBatteryLevel');
      if (result == null || result < 0) return null;
      return result.clamp(0, 100);
    } catch (_) {
      return null;
    }
  }

  /// Tạo hoặc đọc khóa công khai ECDSA P-256 (X.509 SPKI Base64) từ Android Keystore.
  Future<HardwareSigningKeyInfo?> ensureSigningKeyPair({
    String alias = defaultSigningKeyAlias,
  }) async {
    try {
      final dynamic raw = await _channel.invokeMethod<dynamic>(
        'ensureSigningKeyPair',
        <String, dynamic>{'alias': alias},
      );
      if (raw is Map) {
        final info = HardwareSigningKeyInfo.fromMap(raw);
        if (info.publicKeySpkiBase64.isNotEmpty &&
            info.fingerprintSha256.length == 64) {
          return info;
        }
      }
      return null;
    } on PlatformException {
      return null;
    } on MissingPluginException {
      return null;
    } catch (_) {
      return null;
    }
  }

  /// Ký `entryHashHex` (64 ký tự hex ASCII UTF-8) bằng khóa riêng ECDSA P-256 trong Android Keystore.
  /// Trả về chữ ký Base64 định dạng IEEE P1363 raw 64 bytes (`r[32] || s[32]`).
  Future<String?> signEvidenceHash({
    required String entryHashHex,
    String alias = defaultSigningKeyAlias,
  }) async {
    try {
      final String? sig = await _channel.invokeMethod<String>(
        'signEvidenceHash',
        <String, dynamic>{
          'alias': alias,
          'entryHashHex': entryHashHex,
        },
      );
      if (sig != null && sig.trim().isNotEmpty) {
        return sig.trim();
      }
      return null;
    } on PlatformException {
      return null;
    } on MissingPluginException {
      return null;
    } catch (_) {
      return null;
    }
  }

  /// Xóa cặp khóa ký số ECDSA P-256 trong Android Keystore (phục vụ Remote Wipe).
  Future<bool> deleteSigningKeyPair({
    String alias = defaultSigningKeyAlias,
  }) async {
    try {
      final bool? deleted = await _channel.invokeMethod<bool>(
        'deleteSigningKeyPair',
        <String, dynamic>{'alias': alias},
      );
      return deleted == true;
    } on PlatformException {
      return false;
    } on MissingPluginException {
      return false;
    } catch (_) {
      return false;
    }
  }
}
