import 'package:http/http.dart' as http;
import 'package:sos_safe_family/data/services/certificate_pinning_service.dart';

/// Fallback cho nền tảng Web (trình duyệt quản lý TLS & HSTS trực tiếp,
/// kết hợp kiểm tra chính sách HTTPS/pin fail-closed trước khi gửi request).
http.Client createPinnedHttpClient({
  CertificatePinningService? pinningService,
  bool requirePinForHttps = false,
  bool allowCrossOriginRedirects = true,
}) {
  return _WebValidatedHttpClient(
    http.Client(),
    pinningService ??
        CertificatePinningService(config: CertificatePinConfig.fromEnvironment()),
    requirePinForHttps: requirePinForHttps,
  );
}

void installPinnedBackendHttpOverrides({
  required CertificatePinningService Function() pinningServiceProvider,
}) {
  // No-op on Web platform (browser XHR/Fetch stack).
}

class _WebValidatedHttpClient extends http.BaseClient {
  _WebValidatedHttpClient(
    this._inner,
    this._pinning, {
    required this.requirePinForHttps,
  });

  final http.Client _inner;
  final CertificatePinningService _pinning;
  final bool requirePinForHttps;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) {
    _pinning.validateEndpointUri(request.url, requirePin: requirePinForHttps);
    return _inner.send(request);
  }

  @override
  void close() {
    _inner.close();
    super.close();
  }
}
