// ignore_for_file: deprecated_member_use

import 'package:socket_io_client/socket_io_client.dart' as sio;
import 'package:sos_safe_family/data/services/certificate_pinning_service.dart';

abstract class PinnedSocketHttpClientAdapter implements sio.HttpClientAdapter {
  void dispose();
}

bool isFatalTransportSecurityError(Object error) {
  if (error is CertificatePinningException ||
      error is InsecureTransportException) {
    return true;
  }
  final text = error.toString();
  return text.contains('CertificatePinningException') ||
      text.contains('InsecureTransportException');
}

PinnedSocketHttpClientAdapter? createPinnedSocketAdapter({
  required CertificatePinningService pinningService,
  required bool requirePinForHttps,
  required bool requireSecureScheme,
  void Function()? onTransportVerified,
  void Function(Object error)? onSecurityViolation,
}) {
  return null;
}
