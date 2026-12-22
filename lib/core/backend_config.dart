import 'dart:async';

import 'package:flutter/foundation.dart' show kIsWeb, kReleaseMode;
import 'package:http/http.dart' as http;
import 'package:sos_safe_family/data/services/pinned_http_client.dart';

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

  static const List<String> _nativeCandidates = <String>[
    'http://127.0.0.1:3001',
    'http://10.0.2.2:3001',
    'http://192.168.0.102:3001',
  ];

  static String? _resolvedBaseUrl;
  static Future<String>? _inFlightProbe;

  static bool get hasDynamicCandidates =>
      !kIsWeb && _envApiBaseUrl.isEmpty;

  static List<String> get candidates =>
      hasDynamicCandidates ? _nativeCandidates : <String>[apiBaseUrl];

  static void setResolvedBaseUrl(String url) {
    final normalized = url.trim();
    if (normalized.isEmpty || !hasDynamicCandidates) return;
    _resolvedBaseUrl = normalized;
  }

  /// Web reaches the host machine via 127.0.0.1; native prefers 127.0.0.1
  /// (adb reverse) and falls back across 10.0.2.2 (emulator) and LAN IP.
  /// Override with --dart-define=API_BASE_URL=... for a custom deployment.
  static String get apiBaseUrl {
    if (_envApiBaseUrl.isNotEmpty) return _envApiBaseUrl;
    if (kIsWeb) return 'http://127.0.0.1:3001';
    return _resolvedBaseUrl ?? _nativeCandidates.first;
  }

  /// Chuẩn hóa URL ảnh đại diện: avatar tự tải lên được backend lưu dạng
  /// đường dẫn tương đối `/api/avatars/<uid>?v=<hash>` để không phụ thuộc
  /// host lúc tải lên (127.0.0.1 / 10.0.2.2 / LAN). URL tuyệt đối của
  /// Google/Firebase giữ nguyên.
  static String resolvePhotoUrl(String url) {
    final trimmed = url.trim();
    if (trimmed.startsWith('/')) return '$apiBaseUrl$trimmed';
    return trimmed;
  }

  static Future<String> probeReachableBaseUrl() {
    if (!hasDynamicCandidates) {
      return Future<String>.value(apiBaseUrl);
    }
    return _inFlightProbe ??= _doProbe().whenComplete(() {
      _inFlightProbe = null;
    });
  }

  static Future<bool> _isHealthy(http.Client client, String baseUrl, Duration timeout) async {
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
      final localCandidate = _nativeCandidates.first;
      if (await _isHealthy(client, localCandidate, const Duration(milliseconds: 800))) {
        _resolvedBaseUrl = localCandidate;
        return localCandidate;
      }

      // 2. Đua song song các ứng viên còn lại (Emulator NAT 10.0.2.2 & Wi-Fi LAN)
      final remaining = _nativeCandidates.skip(1).toList();
      final completer = Completer<String>();
      int pending = remaining.length;

      for (final candidate in remaining) {
        _isHealthy(client, candidate, const Duration(milliseconds: 1800)).then((ok) {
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
