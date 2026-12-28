// ignore_for_file: deprecated_member_use

import 'dart:io' as io;

import 'package:socket_io_client/socket_io_client.dart' as sio;
import 'package:sos_safe_family/data/services/certificate_pinning_service.dart';
import 'package:sos_safe_family/data/services/pinned_http_client_io.dart';

/// Adapter kết nối WebSocket có tích hợp xác minh HTTPS/WSS + Certificate Pinning
/// cho `socket_io_client` trên nền tảng `dart:io` (Android / Windows / Linux / iOS).
///
/// Mỗi lần kết nối ban đầu, nâng cấp transport hay `reconnect`, adapter đều:
/// 1. Kiểm tra giao thức `wss://` (cấm tự hạ cấp xuống `ws://` khi base URL là `https://`).
/// 2. Khởi tạo `HttpClient` gắn `connectionFactory` xác minh SHA-256 Pin ngay sau
///    TLS handshake — **trước khi gửi HTTP `Upgrade: websocket` và trước khi gửi
///    gói tin xác thực `40{"token":...}`**.
class PinnedSocketHttpClientAdapter implements sio.HttpClientAdapter {
  PinnedSocketHttpClientAdapter({
    required this.pinningService,
    required this.requirePinForHttps,
    required this.requireSecureScheme,
    this.onTransportVerified,
    this.onSecurityViolation,
  });

  final CertificatePinningService pinningService;
  final bool requirePinForHttps;
  final bool requireSecureScheme;
  final void Function()? onTransportVerified;
  final void Function(Object error)? onSecurityViolation;

  final List<io.HttpClient> _managedClients = <io.HttpClient>[];

  @override
  Future<dynamic> connect(
    String uri, {
    Map<String, dynamic>? headers,
  }) async {
    final parsed = Uri.parse(uri);
    final scheme = parsed.scheme.toLowerCase();

    try {
      if (requireSecureScheme && scheme != 'wss' && scheme != 'https') {
        throw InsecureTransportException(
          parsed,
          'Blocked WebSocket downgrade to insecure scheme "$scheme" for "$parsed".',
          code: 'WS_DOWNGRADE_BLOCKED',
        );
      }

      pinningService.validateEndpointUri(
        parsed,
        requirePin: requirePinForHttps,
      );

      final customClient = createPinnedDartIoHttpClient(
        pinningService: pinningService,
        requirePinForHttps: requirePinForHttps,
      );
      _managedClients.add(customClient);

      final ws = await io.WebSocket.connect(
        uri,
        headers: headers,
        customClient: customClient,
      );
      onTransportVerified?.call();
      return ws;
    } catch (e) {
      if (isFatalTransportSecurityError(e)) {
        onSecurityViolation?.call(e);
      }
      rethrow;
    }
  }

  void dispose() {
    for (final client in _managedClients) {
      client.close(force: true);
    }
    _managedClients.clear();
  }
}

bool isFatalTransportSecurityError(Object error) {
  if (error is CertificatePinningException ||
      error is InsecureTransportException ||
      error is io.HandshakeException ||
      error is io.TlsException ||
      error is io.CertificateException) {
    return true;
  }
  final text = error.toString();
  return text.contains('CertificatePinningException') ||
      text.contains('InsecureTransportException') ||
      text.contains('HandshakeException') ||
      text.contains('CERTIFICATE_VERIFY_FAILED');
}

PinnedSocketHttpClientAdapter? createPinnedSocketAdapter({
  required CertificatePinningService pinningService,
  required bool requirePinForHttps,
  required bool requireSecureScheme,
  void Function()? onTransportVerified,
  void Function(Object error)? onSecurityViolation,
}) {
  return PinnedSocketHttpClientAdapter(
    pinningService: pinningService,
    requirePinForHttps: requirePinForHttps,
    requireSecureScheme: requireSecureScheme,
    onTransportVerified: onTransportVerified,
    onSecurityViolation: onSecurityViolation,
  );
}
