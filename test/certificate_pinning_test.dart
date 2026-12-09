import 'dart:convert';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sos_safe_family/data/services/certificate_pinning_service.dart';

void main() {
  group('CertificatePinningService — TLS & Certificate Pinning', () {
    test('sha256BytesSync matches package:cryptography Sha256 digest', () async {
      final sampleDer = Uint8List.fromList(
        utf8.encode('X509-DER-CERTIFICATE-SAMPLE-PAYLOAD-ATBM-GROUP-17'),
      );
      final syncDigest = CertificatePinningService.sha256BytesSync(sampleDer);
      final asyncDigest = (await Sha256().hash(sampleDer)).bytes;

      expect(syncDigest, equals(Uint8List.fromList(asyncDigest)));
    });

    test('accepts matching Base64 pin and Hex pin (exact & wildcard host)', () {
      final serverCert = Uint8List.fromList(
        utf8.encode('VALID-PRODUCTION-CERT-DER-BYTES'),
      );
      final base64Pin = CertificatePinningService.computePinBase64(serverCert);
      final hexPin = CertificatePinningService.computeFingerprintHex(serverCert);

      final service = CertificatePinningService(
        config: CertificatePinConfig(
          hostPins: <String, Set<String>>{
            'sos-api.atbm.vn': <String>{'sha256/$base64Pin'},
            '*.googleapis.com': <String>{hexPin},
          },
        ),
      );

      expect(service.verifyCertificateDer('sos-api.atbm.vn', serverCert), isTrue);
      expect(
        service.verifyCertificateDer('securetoken.googleapis.com', serverCert),
        isTrue,
      );
      expect(
        () => service.assertCertificateDerValid('sos-api.atbm.vn', serverCert),
        returnsNormally,
      );
    });

    test('rejects spoofed/MITM certificate with CertificatePinningException', () {
      final genuineCert = Uint8List.fromList(utf8.encode('GENUINE-SERVER-CERT'));
      final mitmCert = Uint8List.fromList(utf8.encode('ROGUE-PROXY-MITM-CERT'));
      final genuinePin = CertificatePinningService.computePinBase64(genuineCert);

      final service = CertificatePinningService(
        config: CertificatePinConfig(
          hostPins: <String, Set<String>>{
            'sos-api.atbm.vn': <String>{genuinePin},
          },
        ),
      );

      expect(service.verifyCertificateDer('sos-api.atbm.vn', mitmCert), isFalse);
      expect(
        () => service.assertCertificateDerValid('sos-api.atbm.vn', mitmCert),
        throwsA(isA<CertificatePinningException>()),
      );
    });

    test('enforces HTTPS for remote hosts while allowing local dev loopback', () {
      const service = CertificatePinningService(
        config: CertificatePinConfig(enforceHttpsForRemoteHosts: true),
      );

      // Local dev loopback/emulator allowed
      expect(
        () => service.validateEndpointUri(Uri.parse('http://127.0.0.1:3001/health')),
        returnsNormally,
      );
      expect(
        () => service.validateEndpointUri(Uri.parse('http://10.0.2.2:3001/api/locations')),
        returnsNormally,
      );

      // Remote HTTPS allowed
      expect(
        () => service.validateEndpointUri(Uri.parse('https://sos-api.atbm.vn/api/sos-events')),
        returnsNormally,
      );

      // Remote cleartext HTTP rejected
      expect(
        () => service.validateEndpointUri(Uri.parse('http://sos-api.atbm.vn/api/sos-events')),
        throwsA(isA<InsecureTransportException>()),
      );
    });

    test('parses TLS_CERT_PINS environment syntax with multiple pins per host', () {
      final certA = Uint8List.fromList(utf8.encode('PRIMARY-CERT'));
      final certB = Uint8List.fromList(utf8.encode('BACKUP-CERT'));
      final pinA = CertificatePinningService.computePinBase64(certA);
      final pinB = CertificatePinningService.computePinBase64(certB);

      final config = CertificatePinConfig.fromEnvironment(
        rawPins: 'sos-api.atbm.vn=$pinA|$pinB,*.firebaseapp.com=$pinB',
      );
      final service = CertificatePinningService(config: config);

      expect(service.verifyCertificateDer('sos-api.atbm.vn', certA), isTrue);
      expect(service.verifyCertificateDer('sos-api.atbm.vn', certB), isTrue);
      expect(service.verifyCertificateDer('app.firebaseapp.com', certB), isTrue);
      expect(service.verifyCertificateDer('app.firebaseapp.com', certA), isFalse);
    });
  });
}
