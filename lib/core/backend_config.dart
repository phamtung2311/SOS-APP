import 'dart:async';

import 'package:flutter/foundation.dart'
    show kDebugMode, kIsWeb, kReleaseMode;
import 'package:http/http.dart' as http;
import 'package:sos_safe_family/data/services/certificate_pinning_service.dart';
import 'package:sos_safe_family/data/services/pinned_http_client.dart';

/// Lỗi cấu hình bảo mật Backend theo nguyên tắc Fail-Closed khi thiếu hoặc sai
/// cấu hình bắt buộc cho môi trường Production / Release.
class BackendConfigurationException implements Exception {
  const BackendConfigurationException(
    this.message, {
    this.code = 'BACKEND_CONFIG_INVALID',
  });

  final String message;
  final String code;

  @override
  String toString() =>
      'BackendConfigurationException(code: $code, message: $message)';
}

class BackendConfig {
  const BackendConfig._();

  static const _envApiBaseUrl = String.fromEnvironment('API_BASE_URL');

  /// Task 4.2: Cờ cho phép Demo Auth mặc định TẮT (`false`) theo nguyên tắc Fail-Closed.
  /// Bản release (`kReleaseMode`) luôn cưỡng chế `false` kể cả khi truyền `--dart-define`.
  static const bool _envAllowDemoAuth = bool.fromEnvironment(
    'ALLOW_DEMO_AUTH',
    defaultValue: false,
  );
  static const bool _envEnableDemoMode = bool.fromEnvironment(
    'ENABLE_DEMO_MODE',
    defaultValue: false,
  );

  static bool get allowDemoAuth =>
      !kReleaseMode && (_envAllowDemoAuth || _envEnableDemoMode);

  /// Chỉ giữ loopback (`adb reverse`) và Android Emulator NAT (`10.0.2.2`) cho Debug;
  /// đã loại bỏ hoàn toàn IP LAN hard-code để tránh phát tán token cleartext trên mạng nội bộ.
  static const List<String> _nativeDebugCandidates = <String>[
    'http://127.0.0.1:3001',
    'http://10.0.2.2:3001',
  ];

  static String? _resolvedBaseUrl;
  static Future<String>? _inFlightProbe;

  /// Chỉ cho phép dò ứng viên HTTP cục bộ (`adb reverse` / Emulator) ở bản **Debug**
  /// (`kDebugMode`) khi người dùng CHƯA chỉ định `API_BASE_URL`.
  /// Trong bản Profile và Release luôn trả về `false`.
  static bool get hasDynamicCandidates =>
      kDebugMode && !kIsWeb && _envApiBaseUrl.trim().isEmpty;

  static bool get needsLocalProbe =>
      hasDynamicCandidates && _resolvedBaseUrl == null;

  static List<String> get candidates =>
      hasDynamicCandidates ? _nativeDebugCandidates : <String>[apiBaseUrl];

  static void setResolvedBaseUrl(String url) {
    if (kReleaseMode) return;
    final normalized = _normalizeUrl(url);
    if (normalized.isEmpty || !hasDynamicCandidates) return;
    _resolvedBaseUrl = normalized;
  }

  static void resetResolvedBaseUrlForTesting() {
    _resolvedBaseUrl = null;
    _inFlightProbe = null;
  }

  static String _normalizeUrl(String raw) {
    var trimmed = raw.trim();
    while (trimmed.endsWith('/')) {
      trimmed = trimmed.substring(0, trimmed.length - 1);
    }
    return trimmed;
  }

  /// Tạo dịch vụ Certificate Pinning chuẩn cho kết nối tới Backend, tự động
  /// gắn host của `API_BASE_URL` vào danh sách bắt buộc phải có pin trong Release.
  static CertificatePinningService createBackendPinningService({
    bool isReleaseMode = kReleaseMode,
    String? apiBaseUrlOverride,
    CertificatePinConfig? pinConfigOverride,
  }) {
    if (pinConfigOverride != null) {
      return CertificatePinningService(config: pinConfigOverride);
    }
    final rawBase = (apiBaseUrlOverride ?? _envApiBaseUrl).trim();
    return CertificatePinningService(
      config: CertificatePinConfig.fromEnvironment(
        apiBaseUrl: rawBase,
        isReleaseMode: isReleaseMode,
      ),
    );
  }

  /// Giải quyết và kiểm định `API_BASE_URL` theo nguyên tắc Fail-Closed:
  /// - **Release**: Bắt buộc có `API_BASE_URL` sử dụng `https://` hợp lệ và có
  ///   khai báo SHA-256 Certificate Pin đã xác minh cho host đó. Không bao giờ
  ///   fallback về HTTP hay ứng viên cục bộ.
  /// - **Debug**: Nếu có `API_BASE_URL`, kiểm tra chính sách HTTPS/local-host và
  ///   không tự downgrade về HTTP khi `API_BASE_URL` là `https://`. Nếu để trống,
  ///   giữ tương thích demo HTTP cục bộ (`127.0.0.1:3001`, `10.0.2.2:3001`).
  static String resolveApiBaseUrl({
    bool isRelease = kReleaseMode,
    bool isWeb = kIsWeb,
    String? envApiBaseUrl,
    CertificatePinConfig? pinConfig,
  }) {
    final rawEnvUrl = _normalizeUrl(envApiBaseUrl ?? _envApiBaseUrl);

    if (isRelease) {
      if (rawEnvUrl.isEmpty) {
        throw const BackendConfigurationException(
          'Thiếu cấu hình API_BASE_URL cho bản Release. '
          'Vui lòng truyền --dart-define=API_BASE_URL=https://<domain> và '
          '--dart-define=TLS_CERT_PINS=<domain>=<primary_pin>|<backup_pin>. '
          'Ứng dụng đã chặn kết nối theo nguyên tắc Fail-Closed.',
          code: 'MISSING_PRODUCTION_API_BASE_URL',
        );
      }

      final uri = Uri.tryParse(rawEnvUrl);
      if (uri == null || !uri.hasAuthority || uri.host.trim().isEmpty) {
        throw BackendConfigurationException(
          'Giá trị API_BASE_URL không hợp lệ trong bản Release: "$rawEnvUrl".',
          code: 'INVALID_PRODUCTION_API_BASE_URL',
        );
      }

      if (uri.scheme.toLowerCase() != 'https') {
        throw InsecureTransportException(
          uri,
          'Bản Release bắt buộc sử dụng HTTPS cho Backend ("$rawEnvUrl"). '
          'Tuyệt đối không cho phép HTTP hoặc tự fallback về HTTP.',
          code: 'RELEASE_HTTPS_REQUIRED',
        );
      }

      final effectivePinConfig =
          pinConfig ??
          CertificatePinConfig.fromEnvironment(
            apiBaseUrl: rawEnvUrl,
            isReleaseMode: true,
          );
      final pinningService = CertificatePinningService(
        config: effectivePinConfig,
      );
      pinningService.validateEndpointUri(uri, requirePin: true);
      return rawEnvUrl;
    }

    // Chế độ Debug / Profile
    if (rawEnvUrl.isNotEmpty) {
      final uri = Uri.tryParse(rawEnvUrl);
      if (uri == null || !uri.hasAuthority || uri.host.trim().isEmpty) {
        throw BackendConfigurationException(
          'Giá trị API_BASE_URL không hợp lệ: "$rawEnvUrl".',
          code: 'INVALID_API_BASE_URL',
        );
      }
      final effectivePinConfig =
          pinConfig ??
          CertificatePinConfig.fromEnvironment(
            apiBaseUrl: rawEnvUrl,
            isReleaseMode: false,
          );
      CertificatePinningService(
        config: effectivePinConfig,
      ).validateEndpointUri(uri);
      return rawEnvUrl;
    }

    if (isWeb) return 'http://127.0.0.1:3001';
    return _resolvedBaseUrl ?? _nativeDebugCandidates.first;
  }

  /// Kiểm tra sẵn sàng bảo mật khi khởi động ứng dụng.
  /// Trả về thông báo lỗi rõ ràng bằng tiếng Việt nếu bản Release thiếu cấu hình
  /// HTTPS hoặc Certificate Pinning; trả về `null` nếu hợp lệ.
  static String? checkProductionReadiness({
    bool isRelease = kReleaseMode,
    String? envApiBaseUrl,
    CertificatePinConfig? pinConfig,
  }) {
    if (!isRelease) return null;
    try {
      resolveApiBaseUrl(
        isRelease: true,
        envApiBaseUrl: envApiBaseUrl,
        pinConfig: pinConfig,
      );
      return null;
    } on BackendConfigurationException catch (e) {
      return e.message;
    } on InsecureTransportException catch (e) {
      return e.message;
    } on CertificatePinningException catch (e) {
      return e.message;
    }
  }

  /// Địa chỉ Backend hiện hành (tự động thực thi Fail-Closed trong bản Release).
  static String get apiBaseUrl => resolveApiBaseUrl();

  /// Chuẩn hóa URL ảnh đại diện an toàn cho tầng UI (KHÔNG bao giờ ném ngoại lệ
  /// trong `Widget.build()`):
  /// - Đường dẫn tương đối `/api/avatars/<uid>?v=<hash>` được ghép vào `apiBaseUrl` hợp lệ.
  /// - Trả về chuỗi rỗng `''` (để UI hiển thị avatar chữ cái/icon dự phòng an toàn)
  ///   khi URL rỗng, sai cú pháp, dùng scheme lạ (`file:`, `javascript:`, `data:`),
  ///   dùng `http://` ra máy chủ từ xa, hoặc dùng `http://` bất kỳ trong bản Release.
  static String resolvePhotoUrl(
    String? url, {
    bool isRelease = kReleaseMode,
    String? baseUrlOverride,
  }) {
    final trimmed = (url ?? '').trim();
    if (trimmed.isEmpty) return '';

    if (trimmed.startsWith('/')) {
      if (trimmed.startsWith('//')) return '';
      String base;
      try {
        base =
            baseUrlOverride != null
                ? _normalizeUrl(baseUrlOverride)
                : resolveApiBaseUrl(isRelease: isRelease);
      } catch (_) {
        return '';
      }
      final parsedBase = Uri.tryParse(base);
      if (parsedBase == null ||
          !parsedBase.hasAuthority ||
          parsedBase.host.trim().isEmpty) {
        return '';
      }
      final baseScheme = parsedBase.scheme.toLowerCase();
      if (isRelease && baseScheme != 'https') {
        return '';
      }
      if (!isRelease &&
          baseScheme != 'https' &&
          !(baseScheme == 'http' &&
              CertificatePinConfig.defaultLocalDevHosts.contains(
                parsedBase.host.toLowerCase(),
              ))) {
        return '';
      }
      final combined = '$base$trimmed';
      final parsedCombined = Uri.tryParse(combined);
      if (parsedCombined == null || !parsedCombined.hasAuthority) {
        return '';
      }
      return combined;
    }

    final parsed = Uri.tryParse(trimmed);
    if (parsed == null ||
        !parsed.hasAuthority ||
        parsed.host.trim().isEmpty) {
      return '';
    }
    final scheme = parsed.scheme.toLowerCase();
    if (scheme == 'https') {
      return trimmed;
    }
    if (!isRelease &&
        scheme == 'http' &&
        CertificatePinConfig.defaultLocalDevHosts.contains(
          parsed.host.toLowerCase(),
        )) {
      return trimmed;
    }
    return '';
  }

  static Future<String> probeReachableBaseUrl({
    bool isRelease = kReleaseMode,
    String? envApiBaseUrl,
    CertificatePinConfig? pinConfig,
  }) {
    if (isRelease ||
        !kDebugMode ||
        kIsWeb ||
        (envApiBaseUrl ?? _envApiBaseUrl).trim().isNotEmpty) {
      return Future<String>.sync(
        () => resolveApiBaseUrl(
          isRelease: isRelease,
          envApiBaseUrl: envApiBaseUrl,
          pinConfig: pinConfig,
        ),
      );
    }
    return _inFlightProbe ??= _doProbe().whenComplete(() {
      _inFlightProbe = null;
    });
  }

  static Future<bool> _isHealthy(
    http.Client client,
    String baseUrl,
    Duration timeout,
  ) async {
    try {
      final resp = await client
          .get(Uri.parse('$baseUrl/health'))
          .timeout(timeout);
      return resp.statusCode == 200;
    } catch (_) {
      return false;
    }
  }

  static Future<String> _doProbe() async {
    final client = createPinnedHttpClient();
    try {
      // 1. Ưu tiên loopback 127.0.0.1 (adb reverse cho cả máy thật & máy ảo)
      final localCandidate = _nativeDebugCandidates.first;
      if (await _isHealthy(
        client,
        localCandidate,
        const Duration(milliseconds: 800),
      )) {
        _resolvedBaseUrl = localCandidate;
        return localCandidate;
      }

      // 2. Đua song song các ứng viên còn lại (Emulator NAT 10.0.2.2 & Wi-Fi LAN)
      final remaining = _nativeDebugCandidates.skip(1).toList();
      final completer = Completer<String>();
      int pending = remaining.length;

      for (final candidate in remaining) {
        _isHealthy(client, candidate, const Duration(milliseconds: 1800)).then((
          ok,
        ) {
          if (ok && !completer.isCompleted) {
            _resolvedBaseUrl = candidate;
            completer.complete(candidate);
          } else {
            pending -= 1;
            if (pending == 0 && !completer.isCompleted) {
              completer.complete(apiBaseUrl);
            }
          }
        });
      }

      return await completer.future;
    } finally {
      client.close();
    }
  }
}
