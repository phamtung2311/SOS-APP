import 'package:http/http.dart' as http;
import 'package:sos_safe_family/data/services/certificate_pinning_service.dart';

/// Fallback cho nền tảng Web (trình duyệt quản lý TLS & HSTS trực tiếp).
http.Client createPinnedHttpClient({
  CertificatePinningService? pinningService,
}) {
  return _WebValidatedHttpClient(
    http.Client(),
    pinningService ?? CertificatePinningService(config: CertificatePinConfig.fromEnvironment()),
  );
}

class _WebValidatedHttpClient extends http.BaseClient {
  _WebValidatedHttpClient(this._inner, this._pinning);

  final http.Client _inner;
  final CertificatePinningService _pinning;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) {
    _pinning.validateEndpointUri(request.url);
    return _inner.send(request);
  }

  @override
  void close() {
    _inner.close();
    super.close();
  }
}
