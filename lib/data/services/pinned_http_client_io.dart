import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show debugPrint;
import 'package:http/http.dart' as http;
import 'package:sos_safe_family/data/services/certificate_pinning_service.dart';

/// Tạo HTTP Client có tích hợp xác minh HTTPS + Ghim Chứng Chỉ (Certificate Pinning)
/// trên Android / Linux / Windows / iOS thông qua `dart:io` [HttpClient].
///
/// Đặc tính bảo mật cốt lõi:
/// - Kiểm tra chính sách HTTPS & sự tồn tại của Pin **trước khi mở TCP socket**.
/// - Thực hiện xác minh SHA-256 Pin (Leaf SPKI) ngay trong `connectionFactory`
///   **ngay sau TLS handshake và TRƯỚC KHI gửi bất kỳ byte HTTP request line,
///   header `Authorization`/token hay dữ liệu nghiệp vụ nào lên đường truyền**.
http.Client createPinnedHttpClient({
  CertificatePinningService? pinningService,
  bool requirePinForHttps = false,
  bool allowCrossOriginRedirects = true,
}) {
  final service =
      pinningService ??
      CertificatePinningService(config: CertificatePinConfig.fromEnvironment());
  return PinnedIOHttpClient(
    pinningService: service,
    requirePinForHttps: requirePinForHttps,
    allowCrossOriginRedirects: allowCrossOriginRedirects,
  );
}

typedef RawHttpClientFactory = HttpClient Function(SecurityContext? context);

/// Truy cập trực tiếp `HttpOverrides.createHttpClient` gốc của Dart SDK
/// (`_HttpClient(context)`) mà không đi vòng lại qua `HttpOverrides.current` /
/// `HttpOverrides.global`, giúp triệt tiêu hoàn toàn đệ quy vô hạn và ngăn việc
/// áp dụng cấu hình Certificate Pinning hai lần.
class _RawDartIoHttpOverrides extends HttpOverrides {
  HttpClient createRawHttpClient(SecurityContext? context) =>
      super.createHttpClient(context);
}

final _RawDartIoHttpOverrides _rawDartIoHttpOverrides =
    _RawDartIoHttpOverrides();

final Expando<bool> _pinnedClientConfiguredMarker = Expando<bool>(
  'sos_pinned_dart_io_http_client',
);

/// Kiểm tra một [HttpClient] đã được gắn cấu hình Certificate Pinning hay chưa.
bool isPinnedDartIoHttpClientConfigured(HttpClient client) =>
    _pinnedClientConfiguredMarker[client] == true;

/// Tạo `dart:io` [HttpClient] gốc đã gắn `connectionFactory` xác minh Certificate Pinning
/// đúng một lần duy nhất trước khi gửi dữ liệu HTTP / WebSocket Upgrade.
HttpClient createPinnedDartIoHttpClient({
  required CertificatePinningService pinningService,
  bool requirePinForHttps = false,
  SecurityContext? baseContext,
  RawHttpClientFactory? rawClientFactory,
}) {
  final securityContext =
      baseContext ?? _buildSecurityContext(pinningService.config);
  final factory =
      rawClientFactory ?? _rawDartIoHttpOverrides.createRawHttpClient;
  final client = factory(securityContext);

  if (_pinnedClientConfiguredMarker[client] == true) {
    return client;
  }
  _pinnedClientConfiguredMarker[client] = true;

  // Ngăn chặn việc lạm dụng cấu hình HTTP Proxy hệ thống để dẫn lưu lượng vào
  // đường hầm CONNECT không qua kiểm soát của connectionFactory.
  client.findProxy = null;

  bool evaluateBadCertificate(X509Certificate cert, String host, int port) {
    // Bản Release: TUYỆT ĐỐI từ chối mọi chứng chỉ không qua được chuỗi CA chuẩn
    // hoặc sai hostname/hết hạn — không bao giờ dùng callback bỏ qua lỗi TLS.
    if (pinningService.config.isReleaseMode) {
      return false;
    }
    if (!pinningService.config.allowPinnedSelfSigned) {
      return false;
    }
    if (!pinningService.config.hasPinsForHost(host)) {
      return false;
    }
    final now = DateTime.now().toUtc();
    if (now.isBefore(cert.startValidity.toUtc()) ||
        now.isAfter(cert.endValidity.toUtc())) {
      return false;
    }
    if (!_matchesBasicSubjectHost(cert, host)) {
      return false;
    }
    return pinningService.verifyCertificateDer(
      host,
      cert.der,
      requirePin: true,
    );
  }

  client.badCertificateCallback = evaluateBadCertificate;

  client.connectionFactory = (
    Uri url,
    String? proxyHost,
    int? proxyPort,
  ) async {
    if (proxyHost != null) {
      throw CertificatePinningException(
        url.host,
        'Untrusted proxy tunnel ($proxyHost:$proxyPort) is prohibited for pinned connections.',
        code: 'PROXY_TUNNEL_FORBIDDEN',
      );
    }

    // 1. Kiểm tra giao thức HTTPS/WSS và sự tồn tại của Pin TRƯỚC khi mở kết nối TCP.
    pinningService.validateEndpointUri(url, requirePin: requirePinForHttps);

    final scheme = url.scheme.toLowerCase();
    final isSecure = scheme == 'https' || scheme == 'wss';
    final targetHost = url.host;
    final targetPort =
        (url.hasPort && url.port != 0) ? url.port : (isSecure ? 443 : 80);

    if (!isSecure) {
      return Socket.startConnect(targetHost, targetPort);
    }

    // 2. Thực hiện TLS 1.2/1.3 handshake (xác minh chuỗi CA, hạn chứng chỉ & SAN/hostname).
    // Tại thời điểm này CHƯA CÓ BẤT KỲ byte HTTP request, header hay token nào được gửi.
    final rawTask = await SecureSocket.startConnect(
      targetHost,
      targetPort,
      context: securityContext,
      onBadCertificate: (X509Certificate cert) =>
          evaluateBadCertificate(cert, targetHost, targetPort),
    );

    // 3. Kiểm tra SHA-256 Certificate Pin ngay trên peerCertificate trước khi trả
    // SecureSocket về cho HttpClient ghi HTTP headers/body.
    final verifiedSocketFuture = rawTask.socket.then<Socket>((
      SecureSocket secureSocket,
    ) {
      try {
        final peerCert = secureSocket.peerCertificate;
        if (peerCert == null) {
          throw CertificatePinningException(
            targetHost,
            'Missing TLS peer certificate during HTTPS handshake with "$targetHost".',
            code: 'MISSING_PEER_CERT',
          );
        }
        final mustVerifyPin =
            requirePinForHttps ||
            pinningService.config.requiresPinForHost(targetHost) ||
            pinningService.config.hasPinsForHost(targetHost);
        if (mustVerifyPin) {
          pinningService.assertCertificateDerValid(
            targetHost,
            peerCert.der,
            requirePin:
                requirePinForHttps ||
                pinningService.config.requiresPinForHost(targetHost),
          );
        }
        return secureSocket;
      } catch (_) {
        // Hủy kết nối TLS ngay lập tức để đảm bảo 0 byte dữ liệu ứng dụng bị rò rỉ.
        secureSocket.destroy();
        rethrow;
      }
    });

    return ConnectionTask.fromSocket(verifiedSocketFuture, rawTask.cancel);
  };

  return client;
}

SecurityContext _buildSecurityContext(CertificatePinConfig config) {
  final ctx = SecurityContext(withTrustedRoots: true);
  final demoCaPem = config.trustedCaPem;
  if (!config.isReleaseMode && demoCaPem != null && demoCaPem.isNotEmpty) {
    ctx.setTrustedCertificatesBytes(utf8.encode(demoCaPem));
  }
  return ctx;
}

bool _matchesBasicSubjectHost(X509Certificate cert, String expectedHost) {
  final normalizedHost = expectedHost.trim().toLowerCase();
  if (normalizedHost.isEmpty) return false;
  final subject = cert.subject.toLowerCase();
  // Nếu subject chứa CN=..., kiểm tra khớp chính xác hoặc wildcard cho chế độ lab self-signed.
  final cnMatch = RegExp(r'cn=([^,/]+)').firstMatch(subject);
  if (cnMatch == null) return false;
  final cn = cnMatch.group(1)!.trim();
  if (cn == normalizedHost) return true;
  if (cn.startsWith('*.')) {
    final suffix = cn.substring(1);
    return normalizedHost.endsWith(suffix);
  }
  return false;
}

/// `HttpOverrides` bảo vệ các kết nối `HttpClient` ngầm định của Flutter
/// (ví dụ `Image.network` / `NetworkImage` tải `/api/avatars/<uid>`), đảm bảo
/// chúng cũng đi qua chính sách cấm HTTP cleartext và Certificate Pinning.
class PinnedBackendHttpOverrides extends HttpOverrides {
  PinnedBackendHttpOverrides({
    required this.pinningServiceProvider,
  });

  final CertificatePinningService Function() pinningServiceProvider;

  @override
  HttpClient createHttpClient(SecurityContext? context) {
    final pinning = pinningServiceProvider();
    return createPinnedDartIoHttpClient(
      pinningService: pinning,
      requirePinForHttps: false,
      baseContext: context,
      rawClientFactory: super.createHttpClient,
    );
  }
}

void installPinnedBackendHttpOverrides({
  required CertificatePinningService Function() pinningServiceProvider,
}) {
  final existing = HttpOverrides.current;
  if (existing != null) {
    if (existing is! PinnedBackendHttpOverrides) {
      debugPrint(
        '[SECURITY WARNING] Existing HttpOverrides (${existing.runtimeType}) detected; '
        'PinnedBackendHttpOverrides was not installed over it.',
      );
    }
    return;
  }
  HttpOverrides.global = PinnedBackendHttpOverrides(
    pinningServiceProvider: pinningServiceProvider,
  );
}

/// [http.BaseClient] bọc `dart:io` [HttpClient] đã gắn `connectionFactory`:
/// 1. Chặn HTTP cleartext và kiểm tra thiếu Pin trước khi kết nối.
/// 2. Xác minh SHA-256 Certificate Pin ngay sau TLS handshake và **trước khi gửi
///    HTTP headers/token/body**.
/// 3. Tự kiểm soát redirect:
///    - Cấm tuyệt đối downgrade `https://` -> `http://`.
///    - Cấm tuyệt đối redirect khác origin khi request có header xác thực (`Authorization`/cookie),
///      có body dữ liệu, phương thức khác `GET`/`HEAD`, hoặc khi `allowCrossOriginRedirects == false`.
///    - Với `GET`/`HEAD` công khai không mang xác thực/body: chỉ giữ danh sách trắng header an toàn.
class PinnedIOHttpClient extends http.BaseClient {
  PinnedIOHttpClient({
    required CertificatePinningService pinningService,
    this.requirePinForHttps = false,
    this.allowCrossOriginRedirects = true,
    HttpClient? inner,
  }) : _pinning = pinningService,
       _httpClient =
           inner ??
           createPinnedDartIoHttpClient(
             pinningService: pinningService,
             requirePinForHttps: requirePinForHttps,
           );

  final CertificatePinningService _pinning;
  final bool requirePinForHttps;
  final bool allowCrossOriginRedirects;
  final HttpClient _httpClient;

  static const Set<String> _sensitiveRedirectHeaders = <String>{
    'authorization',
    'proxy-authorization',
    'cookie',
    'cookie2',
    'www-authenticate',
  };

  static const Set<String> _safeCrossOriginGetHeaders = <String>{
    'accept',
    'accept-encoding',
    'accept-language',
    'user-agent',
    'range',
    'if-none-match',
    'if-modified-since',
    'cache-control',
  };

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    _pinning.validateEndpointUri(
      request.url,
      requirePin: requirePinForHttps,
    );

    final bodyBytes = await request.finalize().toBytes();
    var currentMethod = request.method.toUpperCase();
    var currentUri = request.url;
    var currentHeaders = Map<String, String>.from(request.headers);
    var currentBody = bodyBytes;
    final hadSensitiveRequestContext =
        bodyBytes.isNotEmpty ||
        (currentMethod != 'GET' && currentMethod != 'HEAD') ||
        request.headers.keys.any(
          (k) => _sensitiveRedirectHeaders.contains(k.toLowerCase()),
        );
    final maxRedirects = request.followRedirects ? request.maxRedirects : 0;

    for (int redirectCount = 0; ; redirectCount++) {
      _pinning.validateEndpointUri(
        currentUri,
        requirePin: requirePinForHttps,
      );

      // `openUrl` kích hoạt `connectionFactory`: hoàn tất TLS handshake + xác minh
      // Certificate Pin TRƯỚC khi trả về `ioRequest`. Nếu sai pin, hàm ném
      // `CertificatePinningException` tại đây mà chưa gửi một byte HTTP nào.
      final ioRequest = await _httpClient.openUrl(currentMethod, currentUri);
      ioRequest.followRedirects = false;
      ioRequest.persistentConnection = request.persistentConnection;

      currentHeaders.forEach((key, value) {
        ioRequest.headers.set(key, value);
      });

      if (currentBody.isNotEmpty &&
          currentMethod != 'GET' &&
          currentMethod != 'HEAD') {
        ioRequest.contentLength = currentBody.length;
        ioRequest.add(currentBody);
      }

      final ioResponse = await ioRequest.close();

      // Chốt chặn phòng thủ chiều sâu (Defense-in-Depth): kiểm tra lại chứng chỉ
      // trên response đối với cả trường hợp dùng lại kết nối keep-alive hoặc custom inner HttpClient.
      if (currentUri.scheme.toLowerCase() == 'https' &&
          (requirePinForHttps ||
              _pinning.config.requiresPinForHost(currentUri.host) ||
              _pinning.config.hasPinsForHost(currentUri.host))) {
        final cert = ioResponse.certificate;
        if (cert == null) {
          await ioResponse.drain<void>();
          throw CertificatePinningException(
            currentUri.host,
            'Missing TLS peer certificate during HTTPS response.',
            code: 'MISSING_PEER_CERT',
          );
        }
        try {
          _pinning.assertCertificateDerValid(
            currentUri.host,
            cert.der,
            requirePin:
                requirePinForHttps ||
                _pinning.config.requiresPinForHost(currentUri.host),
          );
        } catch (_) {
          await ioResponse.drain<void>();
          rethrow;
        }
      }

      final isRedirectStatus =
          ioResponse.statusCode == HttpStatus.movedPermanently ||
          ioResponse.statusCode == HttpStatus.found ||
          ioResponse.statusCode == HttpStatus.seeOther ||
          ioResponse.statusCode == HttpStatus.temporaryRedirect ||
          ioResponse.statusCode == HttpStatus.permanentRedirect;

      if (request.followRedirects &&
          isRedirectStatus &&
          redirectCount < maxRedirects) {
        final location = ioResponse.headers.value(HttpHeaders.locationHeader);
        if (location != null && location.trim().isNotEmpty) {
          final nextUri = currentUri.resolve(location.trim());
          await ioResponse.drain<void>();

          // Cấm tuyệt đối redirect downgrade từ HTTPS xuống HTTP!
          if (currentUri.scheme.toLowerCase() == 'https' &&
              nextUri.scheme.toLowerCase() != 'https') {
            throw InsecureTransportException(
              nextUri,
              'Blocked insecure HTTPS-to-HTTP redirect downgrade from "$currentUri" to "$nextUri".',
              code: 'HTTPS_DOWNGRADE_BLOCKED',
            );
          }

          final currentEffectivePort =
              currentUri.hasPort && currentUri.port != 0
                  ? currentUri.port
                  : (currentUri.scheme.toLowerCase() == 'https' ? 443 : 80);
          final nextEffectivePort =
              nextUri.hasPort && nextUri.port != 0
                  ? nextUri.port
                  : (nextUri.scheme.toLowerCase() == 'https' ? 443 : 80);
          final sameOrigin =
              currentUri.scheme.toLowerCase() == nextUri.scheme.toLowerCase() &&
              currentUri.host.toLowerCase() == nextUri.host.toLowerCase() &&
              currentEffectivePort == nextEffectivePort;

          if (!sameOrigin) {
            if (!allowCrossOriginRedirects ||
                requirePinForHttps ||
                hadSensitiveRequestContext) {
              throw InsecureTransportException(
                nextUri,
                'Blocked cross-origin redirect from "$currentUri" to "$nextUri" '
                'to prevent credential or request payload forwarding.',
                code: 'CROSS_ORIGIN_REDIRECT_BLOCKED',
              );
            }
            // Chỉ giữ lại các header đọc công khai an toàn cho GET/HEAD không xác thực
            currentHeaders.removeWhere(
              (k, _) => !_safeCrossOriginGetHeaders.contains(k.toLowerCase()),
            );
            currentBody = Uint8List(0);
          }

          if (ioResponse.statusCode == HttpStatus.seeOther ||
              ((ioResponse.statusCode == HttpStatus.movedPermanently ||
                      ioResponse.statusCode == HttpStatus.found) &&
                  currentMethod == 'POST')) {
            if (currentMethod != 'HEAD') {
              currentMethod = 'GET';
            }
            currentBody = Uint8List(0);
            currentHeaders.remove('content-length');
            currentHeaders.remove('Content-Length');
            currentHeaders.remove('content-type');
            currentHeaders.remove('Content-Type');
          }

          currentUri = nextUri;
          continue;
        }
      }

      final responseHeaders = <String, String>{};
      ioResponse.headers.forEach((name, values) {
        responseHeaders[name] = values.join(',');
      });

      return http.StreamedResponse(
        ioResponse,
        ioResponse.statusCode,
        contentLength:
            ioResponse.contentLength == -1 ? null : ioResponse.contentLength,
        request: request,
        headers: responseHeaders,
        isRedirect: isRedirectStatus,
        persistentConnection: ioResponse.persistentConnection,
        reasonPhrase: ioResponse.reasonPhrase,
      );
    }
  }

  @override
  void close() {
    _httpClient.close(force: true);
    super.close();
  }
}
