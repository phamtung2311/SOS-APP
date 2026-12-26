import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_foreground_task/flutter_foreground_task.dart';
import 'package:geolocator/geolocator.dart';
import 'package:sos_safe_family/data/models/family.dart';
import 'package:sos_safe_family/data/services/backend_api_client.dart';

/// Mức độ sức khỏe bảo vệ của thiết bị.
abstract final class ProtectionHealthStatus {
  static const String healthy = 'healthy';
  static const String degraded = 'degraded';
  static const String critical = 'critical';

  static String label(String status) => switch (status) {
        critical => 'Nghiêm trọng',
        degraded => 'Cảnh báo',
        _ => 'An toàn',
      };
}

/// Mã sự cố bảo vệ chuẩn hóa (khớp backend & UI khắc phục).
abstract final class ProtectionIssueCode {
  static const String gpsDisabled = 'gps_disabled';
  static const String locationPermissionDenied = 'location_permission_denied';
  static const String backgroundLocationMissing = 'background_location_missing';
  static const String notificationsDisabled = 'notifications_disabled';
  static const String batteryOptimizationActive = 'battery_optimization_active';
  static const String backgroundServiceStopped = 'background_service_stopped';

  static String label(String code) => switch (code.trim()) {
        gpsDisabled => 'Thiết bị đang tắt dịch vụ định vị vị trí.',
        locationPermissionDenied =>
          'Ứng dụng chưa được cấp quyền truy cập vị trí.',
        backgroundLocationMissing =>
          'Chưa cho phép ứng dụng truy cập vị trí khi chạy nền.',
        notificationsDisabled =>
          'Thông báo khẩn cấp đang bị tắt trên thiết bị.',
        batteryOptimizationActive =>
          'Chế độ tiết kiệm pin có thể làm gián đoạn cập nhật vị trí.',
        backgroundServiceStopped =>
          'Chức năng cập nhật vị trí chạy nền đang tạm dừng.',
        _ => 'Cần kiểm tra cài đặt quyền và pin trên thiết bị.',
      };
}

enum ProtectionLocationPermission {
  always,
  whileInUse,
  denied,
  deniedForever,
  unableToDetermine,
}

@immutable
class NativeHealthSignals {
  const NativeHealthSignals({
    required this.notificationsEnabled,
    required this.batteryOptimizationExempt,
    required this.oemManufacturer,
    required this.deviceModel,
    required this.sdkInt,
    required this.hasOemAutoStartSettings,
  });

  final bool notificationsEnabled;
  final bool batteryOptimizationExempt;
  final String oemManufacturer;
  final String deviceModel;
  final int sdkInt;
  final bool hasOemAutoStartSettings;

  factory NativeHealthSignals.fromMap(Map<dynamic, dynamic> map) {
    return NativeHealthSignals(
      notificationsEnabled: map['notificationsEnabled'] != false,
      batteryOptimizationExempt: map['batteryOptimizationExempt'] == true,
      oemManufacturer: (map['oemManufacturer'] ?? '').toString().trim(),
      deviceModel: (map['deviceModel'] ?? '').toString().trim(),
      sdkInt: (map['sdkInt'] as num?)?.toInt() ?? 0,
      hasOemAutoStartSettings: map['hasOemAutoStartSettings'] == true,
    );
  }
}

enum ProtectionRemediationKind {
  locationSettings,
  appPermissions,
  batteryOptimization,
  oemAutoStart,
  restartBackgroundService,
}

@immutable
class ProtectionCheckItem {
  const ProtectionCheckItem({
    required this.code,
    required this.title,
    required this.description,
    required this.passed,
    required this.isCritical,
    required this.remediationKind,
  });

  final String code;
  final String title;
  final String description;
  final bool passed;
  final bool isCritical;
  final ProtectionRemediationKind remediationKind;
}

@immutable
class OemProtectionGuide {
  const OemProtectionGuide({
    required this.oemDisplayName,
    required this.steps,
    required this.supportsAutoStartDeepLink,
  });

  final String oemDisplayName;
  final List<String> steps;
  final bool supportsAutoStartDeepLink;
}

@immutable
class ProtectionHealthSnapshot {
  const ProtectionHealthSnapshot({
    required this.status,
    required this.issues,
    required this.checks,
    required this.gpsEnabled,
    required this.locationPermission,
    required this.backgroundLocationGranted,
    required this.notificationsEnabled,
    required this.batteryOptimizationExempt,
    required this.backgroundServiceRunning,
    required this.oemManufacturer,
    required this.deviceModel,
    required this.sdkInt,
    required this.hasOemAutoStartSettings,
    required this.checkedAt,
  });

  final String status;
  final List<String> issues;
  final List<ProtectionCheckItem> checks;
  final bool gpsEnabled;
  final ProtectionLocationPermission locationPermission;
  final bool backgroundLocationGranted;
  final bool notificationsEnabled;
  final bool batteryOptimizationExempt;
  final bool backgroundServiceRunning;
  final String oemManufacturer;
  final String deviceModel;
  final int sdkInt;
  final bool hasOemAutoStartSettings;
  final DateTime checkedAt;

  bool get isHealthy => status == ProtectionHealthStatus.healthy;
  bool get isDegraded => status == ProtectionHealthStatus.degraded;
  bool get isCritical => status == ProtectionHealthStatus.critical;

  Map<String, dynamic> toSyncPayload() => <String, dynamic>{
        'status': status,
        'issues': issues,
        'oemManufacturer': oemManufacturer,
        'batteryOptExempt': batteryOptimizationExempt,
        'gpsEnabled': gpsEnabled,
        'backgroundLocationGranted': backgroundLocationGranted,
        'notificationsEnabled': notificationsEnabled,
        'backgroundServiceRunning': backgroundServiceRunning,
        'checkedAt': checkedAt.toUtc().toIso8601String(),
      };
}

/// Giao diện lấy tín hiệu sức khỏe từ hệ điều hành (dễ mock trong test).
abstract interface class ProtectionHealthProbe {
  Future<bool> isGpsEnabled();
  Future<ProtectionLocationPermission> checkLocationPermission();
  Future<bool> isBackgroundServiceRunning();
  Future<NativeHealthSignals> getNativeHealthSignals();
  Future<bool> openBatteryOptimizationSettings();
  Future<bool> openOemAutoStartSettings();
  Future<bool> openLocationSettings();
  Future<bool> openAppPermissionsSettings();
}

/// Triển khai mặc định qua Android `MethodChannel('vn.atbm.sos/health')` & Geolocator.
class MethodChannelProtectionHealthProbe implements ProtectionHealthProbe {
  MethodChannelProtectionHealthProbe({MethodChannel? channel})
      : _channel = channel ?? const MethodChannel('vn.atbm.sos/health');

  final MethodChannel _channel;

  @override
  Future<bool> isGpsEnabled() async {
    try {
      return await Geolocator.isLocationServiceEnabled();
    } catch (_) {
      return false;
    }
  }

  @override
  Future<ProtectionLocationPermission> checkLocationPermission() async {
    try {
      final perm = await Geolocator.checkPermission();
      return switch (perm) {
        LocationPermission.always => ProtectionLocationPermission.always,
        LocationPermission.whileInUse => ProtectionLocationPermission.whileInUse,
        LocationPermission.denied => ProtectionLocationPermission.denied,
        LocationPermission.deniedForever =>
          ProtectionLocationPermission.deniedForever,
        LocationPermission.unableToDetermine =>
          ProtectionLocationPermission.unableToDetermine,
      };
    } catch (_) {
      return ProtectionLocationPermission.unableToDetermine;
    }
  }

  @override
  Future<bool> isBackgroundServiceRunning() async {
    try {
      return await FlutterForegroundTask.isRunningService;
    } catch (_) {
      return false;
    }
  }

  @override
  Future<NativeHealthSignals> getNativeHealthSignals() async {
    try {
      final raw = await _channel.invokeMethod<Map<dynamic, dynamic>>(
        'getNativeHealthSignals',
      );
      if (raw != null) {
        return NativeHealthSignals.fromMap(raw);
      }
    } catch (e) {
      debugPrint(
        '[ProtectionHealthProbe] getNativeHealthSignals skipped: $e',
      );
    }
    return const NativeHealthSignals(
      notificationsEnabled: true,
      batteryOptimizationExempt: false,
      oemManufacturer: '',
      deviceModel: '',
      sdkInt: 0,
      hasOemAutoStartSettings: false,
    );
  }

  @override
  Future<bool> openBatteryOptimizationSettings() async {
    try {
      return (await _channel.invokeMethod<bool>(
            'openBatteryOptimizationSettings',
          )) ==
          true;
    } catch (_) {
      return false;
    }
  }

  @override
  Future<bool> openOemAutoStartSettings() async {
    try {
      return (await _channel.invokeMethod<bool>(
            'openOemAutoStartSettings',
          )) ==
          true;
    } catch (_) {
      return false;
    }
  }

  @override
  Future<bool> openLocationSettings() async {
    try {
      return (await _channel.invokeMethod<bool>('openLocationSettings')) ==
          true;
    } catch (_) {
      return false;
    }
  }

  @override
  Future<bool> openAppPermissionsSettings() async {
    try {
      return (await _channel.invokeMethod<bool>(
            'openAppPermissionsSettings',
          )) ==
          true;
    } catch (_) {
      return false;
    }
  }
}

/// Dịch vụ kiểm tra **"Sức khỏe bảo vệ" (R3.3)**:
/// phát hiện tắt GPS, thu hồi quyền, hoặc bị OEM Xiaomi/Oppo/Vivo tắt chạy nền.
class ProtectionHealthService extends ChangeNotifier {
  ProtectionHealthService({
    ProtectionHealthProbe? probe,
    BackendApiClient? Function()? apiProvider,
    bool Function()? isLocationSharingActive,
    this.onRestartBackgroundService,
    DateTime Function()? clock,
  })  : _probe = probe ?? MethodChannelProtectionHealthProbe(),
        _apiProvider = apiProvider ?? (() => null),
        _isLocationSharingActive = isLocationSharingActive ?? (() => false),
        _clock = clock ?? DateTime.now;

  final ProtectionHealthProbe _probe;
  final BackendApiClient? Function() _apiProvider;
  final bool Function() _isLocationSharingActive;
  final Future<void> Function()? onRestartBackgroundService;
  final DateTime Function() _clock;

  ProtectionHealthSnapshot? _snapshot;
  List<FamilyMemberProtectionHealth> _familyMembersHealth =
      const <FamilyMemberProtectionHealth>[];
  String? _lastSyncedSignature;
  DateTime? _lastSyncedAt;
  bool _isDisposed = false;

  ProtectionHealthSnapshot? get snapshot => _snapshot;
  List<FamilyMemberProtectionHealth> get familyMembersHealth =>
      List<FamilyMemberProtectionHealth>.unmodifiable(_familyMembersHealth);

  FamilyMemberProtectionHealth? healthForMember(String uid) {
    for (final m in _familyMembersHealth) {
      if (m.uid == uid) return m;
    }
    return null;
  }

  /// Đánh giá thuần túy 6 tín hiệu thành [ProtectionHealthSnapshot].
  ProtectionHealthSnapshot evaluateSignals({
    required bool gpsEnabled,
    required ProtectionLocationPermission locationPermission,
    required NativeHealthSignals nativeSignals,
    required bool backgroundServiceRunning,
    bool? sharingActiveOverride,
  }) {
    final sharingActive = sharingActiveOverride ?? _isLocationSharingActive();
    final hasAnyLocationPerm =
        locationPermission == ProtectionLocationPermission.always ||
        locationPermission == ProtectionLocationPermission.whileInUse;
    final bgLocationGranted =
        locationPermission == ProtectionLocationPermission.always;
    final bgServiceOk = !sharingActive || backgroundServiceRunning;

    final checks = <ProtectionCheckItem>[
      ProtectionCheckItem(
        code: ProtectionIssueCode.gpsDisabled,
        title: 'Dịch vụ định vị (GPS)',
        description: gpsEnabled
            ? 'GPS đang bật để cập nhật tọa độ khẩn cấp.'
            : 'GPS đang tắt — gia đình không thể nhận vị trí SOS chính xác.',
        passed: gpsEnabled,
        isCritical: true,
        remediationKind: ProtectionRemediationKind.locationSettings,
      ),
      ProtectionCheckItem(
        code: ProtectionIssueCode.locationPermissionDenied,
        title: 'Quyền truy cập vị trí',
        description: hasAnyLocationPerm
            ? 'Ứng dụng đã có quyền truy cập vị trí.'
            : 'Quyền vị trí bị từ chối — cần cấp lại trong Cài đặt ứng dụng.',
        passed: hasAnyLocationPerm,
        isCritical: true,
        remediationKind: ProtectionRemediationKind.appPermissions,
      ),
      ProtectionCheckItem(
        code: ProtectionIssueCode.backgroundLocationMissing,
        title: 'Vị trí chạy nền ("Luôn cho phép")',
        description: bgLocationGranted
            ? 'Đã cấp quyền vị trí luôn chạy kể cả khi tắt màn hình.'
            : 'Chỉ cho phép khi dùng app — vùng an toàn & SOS nền sẽ bị gián đoạn.',
        passed: bgLocationGranted,
        isCritical: false,
        remediationKind: ProtectionRemediationKind.appPermissions,
      ),
      ProtectionCheckItem(
        code: ProtectionIssueCode.notificationsDisabled,
        title: 'Thông báo khẩn cấp',
        description: nativeSignals.notificationsEnabled
            ? 'Thông báo SOS & cảnh báo gia đình đang bật.'
            : 'Thông báo bị tắt — bạn có thể bỏ lỡ báo động SOS từ người thân.',
        passed: nativeSignals.notificationsEnabled,
        isCritical: false,
        remediationKind: ProtectionRemediationKind.appPermissions,
      ),
      ProtectionCheckItem(
        code: ProtectionIssueCode.batteryOptimizationActive,
        title: 'Miễn trừ tối ưu hóa pin',
        description: nativeSignals.batteryOptimizationExempt
            ? 'Đã đặt "Không hạn chế" để hệ điều hành không đóng app.'
            : 'Đang bị tối ưu hóa pin — hệ thống (đặc biệt Xiaomi/Oppo/Vivo) có thể tắt chạy nền.',
        passed: nativeSignals.batteryOptimizationExempt,
        isCritical: false,
        remediationKind: ProtectionRemediationKind.batteryOptimization,
      ),
      ProtectionCheckItem(
        code: ProtectionIssueCode.backgroundServiceStopped,
        title: 'Dịch vụ bảo vệ chạy nền',
        description: bgServiceOk
            ? (sharingActive
                ? 'Foreground Service bảo vệ đang hoạt động ổn định.'
                : 'Chưa cần chạy nền do bạn chưa bật chia sẻ / DMS.')
            : 'Dịch vụ nền đã bị tắt trong lúc đang chia sẻ vị trí hoặc hẹn giờ DMS.',
        passed: bgServiceOk,
        isCritical: false,
        remediationKind: ProtectionRemediationKind.restartBackgroundService,
      ),
    ];

    final issues = checks
        .where((c) => !c.passed)
        .map((c) => c.code)
        .toList(growable: false);

    final String status;
    if (!gpsEnabled || !hasAnyLocationPerm) {
      status = ProtectionHealthStatus.critical;
    } else if (issues.isNotEmpty) {
      status = ProtectionHealthStatus.degraded;
    } else {
      status = ProtectionHealthStatus.healthy;
    }

    return ProtectionHealthSnapshot(
      status: status,
      issues: issues,
      checks: checks,
      gpsEnabled: gpsEnabled,
      locationPermission: locationPermission,
      backgroundLocationGranted: bgLocationGranted,
      notificationsEnabled: nativeSignals.notificationsEnabled,
      batteryOptimizationExempt: nativeSignals.batteryOptimizationExempt,
      backgroundServiceRunning: backgroundServiceRunning,
      oemManufacturer: nativeSignals.oemManufacturer,
      deviceModel: nativeSignals.deviceModel,
      sdkInt: nativeSignals.sdkInt,
      hasOemAutoStartSettings: nativeSignals.hasOemAutoStartSettings,
      checkedAt: _clock(),
    );
  }

  /// Hướng dẫn chi tiết theo hãng máy (Xiaomi, Oppo, Vivo, Huawei, Samsung...).
  static OemProtectionGuide oemGuideFor(
    String manufacturer, {
    bool hasAutoStartDeepLink = false,
  }) {
    final m = manufacturer.trim().toLowerCase();
    if (m.contains('xiaomi') || m.contains('redmi') || m.contains('poco')) {
      return OemProtectionGuide(
        oemDisplayName: 'Xiaomi / Redmi / POCO (MIUI / HyperOS)',
        supportsAutoStartDeepLink: hasAutoStartDeepLink,
        steps: const <String>[
          '1. Vào Bảo mật (Security) → Quản lý ứng dụng → Quyền → Tự khởi chạy (AutoStart) và BẬT cho SOS An Toàn Gia Đình.',
          '2. Vào Cài đặt → Ứng dụng → SOS An Toàn Gia Đình → Tiết kiệm pin → Chọn "Không hạn chế" (No restrictions).',
          '3. Mở màn hình đa nhiệm (Recents), nhấn giữ thẻ ứng dụng và bấm biểu tượng Ổ khóa để không bị dọn RAM.',
        ],
      );
    }
    if (m.contains('oppo') || m.contains('realme') || m.contains('oneplus')) {
      return OemProtectionGuide(
        oemDisplayName: 'OPPO / realme (ColorOS)',
        supportsAutoStartDeepLink: hasAutoStartDeepLink,
        steps: const <String>[
          '1. Vào Quản lý điện thoại → Quyền riêng tư → Quản lý khởi động → BẬT "Cho phép tự khởi chạy" và "Cho phép hoạt động nền".',
          '2. Vào Pin → Tối ưu hóa pin → Chọn SOS An Toàn Gia Đình → "Không tối ưu hóa" / "Cho phép hoạt động nền".',
          '3. Khóa ứng dụng trong trình đa nhiệm để ColorOS không đóng tiến trình khi tắt màn hình.',
        ],
      );
    }
    if (m.contains('vivo') || m.contains('iqoo')) {
      return OemProtectionGuide(
        oemDisplayName: 'Vivo / iQOO (FuntouchOS / OriginOS)',
        supportsAutoStartDeepLink: hasAutoStartDeepLink,
        steps: const <String>[
          '1. Vào iManager → Quản lý ứng dụng → Quản lý quyền → Tự khởi chạy (Autostart) → BẬT SOS An Toàn Gia Đình.',
          '2. Vào Cài đặt → Pin → Mức tiêu thụ pin nền (Background power consumption) → Chọn "Cho phép tiêu thụ pin nền cao".',
        ],
      );
    }
    if (m.contains('huawei') || m.contains('honor')) {
      return OemProtectionGuide(
        oemDisplayName: 'Huawei / Honor (EMUI / MagicOS)',
        supportsAutoStartDeepLink: hasAutoStartDeepLink,
        steps: const <String>[
          '1. Vào Cài đặt → Pin → Khởi chạy ứng dụng → Tắt "Quản lý tự động" cho SOS An Toàn Gia Đình.',
          '2. Bật đủ cả 3 mục: Tự khởi chạy, Khởi chạy thứ cấp và Chạy trong nền.',
        ],
      );
    }
    if (m.contains('samsung')) {
      return OemProtectionGuide(
        oemDisplayName: 'Samsung (One UI)',
        supportsAutoStartDeepLink: hasAutoStartDeepLink,
        steps: const <String>[
          '1. Vào Cài đặt → Chăm sóc thiết bị → Pin → Giới hạn sử dụng nền → Thêm SOS An Toàn Gia Đình vào "Ứng dụng không bao giờ ngủ".',
          '2. Vào Cài đặt ứng dụng → Pin → Chọn "Không giới hạn".',
        ],
      );
    }
    return OemProtectionGuide(
      oemDisplayName: manufacturer.trim().isEmpty
          ? 'Android Tiêu chuẩn'
          : manufacturer.trim(),
      supportsAutoStartDeepLink: hasAutoStartDeepLink,
      steps: const <String>[
        '1. Vào Cài đặt ứng dụng → Pin → Chọn "Không hạn chế" (Unrestricted) để Android không tạm dừng dịch vụ SOS.',
        '2. Đảm bảo Quyền vị trí ở mức "Luôn cho phép" và Thông báo được bật.',
      ],
    );
  }

  /// Thu thập 6 tín hiệu trên thiết bị và đồng bộ lên Backend khi thay đổi (hoặc khi `forceSync = true`).
  Future<ProtectionHealthSnapshot> checkHealth({bool forceSync = false}) async {
    final results = await Future.wait<dynamic>(<Future<dynamic>>[
      _probe.isGpsEnabled(),
      _probe.checkLocationPermission(),
      _probe.getNativeHealthSignals(),
      _probe.isBackgroundServiceRunning(),
    ]);
    final snap = evaluateSignals(
      gpsEnabled: results[0] as bool,
      locationPermission: results[1] as ProtectionLocationPermission,
      nativeSignals: results[2] as NativeHealthSignals,
      backgroundServiceRunning: results[3] as bool,
    );
    _snapshot = snap;
    if (!_isDisposed) notifyListeners();

    final signature = '${snap.status}|${snap.issues.join(',')}';
    final staleSync = _lastSyncedAt == null ||
        _clock().difference(_lastSyncedAt!) >= const Duration(minutes: 15);
    if (forceSync || signature != _lastSyncedSignature || staleSync) {
      await syncHealth(snapshot: snap);
    }
    return snap;
  }

  Future<void> syncHealth({ProtectionHealthSnapshot? snapshot}) async {
    final target = snapshot ?? _snapshot;
    final api = _apiProvider();
    if (target == null || api == null) return;

    try {
      await api.put('/api/users/me/protection-health', target.toSyncPayload());
      _lastSyncedSignature = '${target.status}|${target.issues.join(',')}';
      _lastSyncedAt = _clock();
    } catch (e) {
      debugPrint('[ProtectionHealthService] syncHealth skipped: $e');
    }
  }

  Future<List<FamilyMemberProtectionHealth>> fetchFamilyProtectionHealth(
    String familyId,
  ) async {
    final api = _apiProvider();
    if (api == null || familyId.trim().isEmpty) {
      return const <FamilyMemberProtectionHealth>[];
    }
    try {
      final resp = await api.get('/api/families/$familyId/protection-health');
      final rawMembers = resp['members'];
      final list = rawMembers is List
          ? rawMembers
                .whereType<Map<dynamic, dynamic>>()
                .map(
                  (m) => FamilyMemberProtectionHealth.fromJson(
                    Map<String, dynamic>.from(m),
                  ),
                )
                .toList(growable: false)
          : const <FamilyMemberProtectionHealth>[];
      _familyMembersHealth = list;
      if (!_isDisposed) notifyListeners();
      return list;
    } catch (e) {
      debugPrint(
        '[ProtectionHealthService] fetchFamilyProtectionHealth skipped: $e',
      );
      return _familyMembersHealth;
    }
  }

  Future<bool> openBatteryOptimizationSettings() =>
      _probe.openBatteryOptimizationSettings();

  Future<bool> openOemAutoStartSettings() => _probe.openOemAutoStartSettings();

  Future<bool> openLocationSettings() => _probe.openLocationSettings();

  Future<bool> openAppPermissionsSettings() =>
      _probe.openAppPermissionsSettings();

  Future<bool> remediateIssue(String issueCode) async {
    switch (issueCode) {
      case ProtectionIssueCode.gpsDisabled:
        return openLocationSettings();
      case ProtectionIssueCode.locationPermissionDenied:
      case ProtectionIssueCode.backgroundLocationMissing:
      case ProtectionIssueCode.notificationsDisabled:
        return openAppPermissionsSettings();
      case ProtectionIssueCode.batteryOptimizationActive:
        return openBatteryOptimizationSettings();
      case ProtectionIssueCode.backgroundServiceStopped:
        if (onRestartBackgroundService != null) {
          await onRestartBackgroundService!();
          await checkHealth();
          return true;
        }
        return openOemAutoStartSettings();
      default:
        return openAppPermissionsSettings();
    }
  }

  void clearSession() {
    _familyMembersHealth = const <FamilyMemberProtectionHealth>[];
    _lastSyncedSignature = null;
    _lastSyncedAt = null;
    if (!_isDisposed) notifyListeners();
  }

  @override
  void dispose() {
    _isDisposed = true;
    super.dispose();
  }
}
