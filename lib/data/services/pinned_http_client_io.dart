import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:sos_safe_family/data/services/certificate_pinning_service.dart';

/// Tạo HTTP Client có tích hợp xác minh HTTPS + Ghim Chứng Chỉ (Certificate Pinning)
/// trên Android / Linux / Desktop thông qua `dart:io` [HttpClient].
http.Client createPinnedHttpClient({
  CertificatePinningService? pinningService,
}) {
  final service = pinningService ??
      CertificatePinningService(config: CertificatePinConfig.fromEnvironment());
  return PinnedIOHttpClient(pinningService: service);
}

/// [http.BaseClient] bọc `dart:io` [HttpClient] để:
/// 1. Chặn HTTP cleartext ra máy chủ từ xa ([CertificatePinningService.validateEndpointUri]).
/// 2. Kiểm tra SHA-256 Certificate Pin ngay trên `X509Certificate.der` của kết nối TLS.
/// 3. Ngay cả khi thiết bị bị cài đặt CA giả (Burp/Charles MITM), chứng chỉ không khớp
///    pin vẫn bị chặn tức thì với [CertificatePinningException].
class PinnedIOHttpClient extends http.BaseClient {
  PinnedIOHttpClient({
    required CertificatePinningService pinningService,
    HttpClient? inner,
  }) : _pinning = pinningService,
       _httpClient = inner ?? _buildHttpClient(pinningService);

  final CertificatePinningService _pinning;
  final HttpClient _httpClient;

  static HttpClient _buildHttpClient(CertificatePinningService pinning) {
    final client = HttpClient(context: SecurityContext(withTrustedRoots: true));
    client.badCertificateCallback =
        (X509Certificate cert, String host, int port) {
          // Mặc định từ chối mọi chứng chỉ lỗi/self-signed.
          // Chỉ cho phép khi cấu hình lab bật `allowPinnedSelfSigned` VÀ pin khớp tuyệt đối.
          if (!pinning.config.allowPinnedSelfSigned) {
            return false;
          }
          if (!pinning.config.hasPinsForHost(host)) {
            return false;
          }
          return pinning.verifyCertificateDer(host, cert.der);
        };
    return client;
  }

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    _pinning.validateEndpointUri(request.url);

    final ioRequest = await _httpClient.openUrl(request.method, request.url);
    ioRequest.followRedirects = request.followRedirects;
    ioRequest.maxRedirects = request.maxRedirects;
    ioRequest.persistentConnection = request.persistentConnection;

    request.headers.forEach((key, value) {
      ioRequest.headers.set(key, value);
    });

    final bodyBytes = await request.finalize().toBytes();
    if (bodyBytes.isNotEmpty) {
      ioRequest.contentLength = bodyBytes.length;
      ioRequest.add(bodyBytes);
    }

    final ioResponse = await ioRequest.close();

    // Xác minh pin trên chứng chỉ TLS thực tế ngay sau handshake (chống Rogue CA / MITM).
    if (request.url.scheme.toLowerCase() == 'https' &&
        _pinning.config.hasPinsForHost(request.url.host)) {
      final cert = ioResponse.certificate;
      if (cert == null) {
        await ioResponse.drain<void>();
        throw CertificatePinningException(
          request.url.host,
          'Missing TLS peer certificate during HTTPS handshake.',
        );
      }
      if (!_pinning.verifyCertificateDer(request.url.host, cert.der)) {
        final observed = CertificatePinningService.computePinBase64(cert.der);
        await ioResponse.drain<void>();
        throw CertificatePinningException(
          request.url.host,
          'TLS certificate pin mismatch for host "${request.url.host}".',
          observedPin: observed,
        );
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
      isRedirect: ioResponse.isRedirect,
      persistentConnection: ioResponse.persistentConnection,
      reasonPhrase: ioResponse.reasonPhrase,
    );
  }

  @override
  void close() {
    _httpClient.close(force: true);
    super.close();
  }
}
