import 'dart:convert';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sos_safe_family/core/backend_config.dart';
import 'package:sos_safe_family/data/services/certificate_pinning_service.dart';

void main() {
  group('CertificatePinningService — TLS & Certificate Pinning Policy', () {
    test('sha256BytesSync matches package:cryptography Sha256 across boundary block lengths', () async {
      for (final len in <int>[0, 1, 50, 55, 56, 63, 64, 65, 119, 120, 512]) {
        final sample = Uint8List.fromList(
          List<int>.generate(len, (i) => (i * 31 + 7) & 0xff),
        );
        final syncDigest = CertificatePinningService.sha256BytesSync(sample);
        final asyncDigest = (await Sha256().hash(sample)).bytes;
        expect(
          syncDigest,
          equals(Uint8List.fromList(asyncDigest)),
          reason: 'SHA-256 mismatch at byte length $len',
        );
      }
    });

    test('accepts matching Primary Pin and Backup Pin (Base64 & Hex, exact & wildcard host)', () {
      final primaryCert = Uint8List.fromList(
        utf8.encode('VALID-PRIMARY-CERT-DER-BYTES'),
      );
      final backupCert = Uint8List.fromList(
        utf8.encode('VALID-BACKUP-CERT-DER-BYTES'),
      );
      final primaryPin = CertificatePinningService.computePinBase64(primaryCert);
      final backupHexPin = CertificatePinningService.computeFingerprintHex(
        backupCert,
      );

      final config = CertificatePinConfig(
        isReleaseMode: false,
        hostPins: <String, Set<String>>{
          'api.sos-prod.vn': <String>{'sha256/$primaryPin', backupHexPin},
          '*.googleapis.com': <String>{backupHexPin},
        },
      );
      final service = CertificatePinningService(config: config);

      expect(config.primaryPinForHost('api.sos-prod.vn'), equals(primaryPin));
      expect(
        config.backupPinsForHost('api.sos-prod.vn'),
        equals(<String>[CertificatePinningService.computePinBase64(backupCert)]),
      );
      expect(service.verifyCertificateDer('api.sos-prod.vn', primaryCert), isTrue);
      expect(service.verifyCertificateDer('api.sos-prod.vn', backupCert), isTrue);
      expect(
        service.verifyCertificateDer('securetoken.googleapis.com', backupCert),
        isTrue,
      );
      expect(
        () => service.assertCertificateDerValid('api.sos-prod.vn', backupCert),
        returnsNormally,
      );
    });

    test('rejects spoofed/MITM certificate with CertificatePinningException(PIN_MISMATCH)', () {
      final genuineCert = Uint8List.fromList(utf8.encode('GENUINE-SERVER-CERT'));
      final mitmCert = Uint8List.fromList(utf8.encode('ROGUE-PROXY-MITM-CERT'));
      final genuinePin = CertificatePinningService.computePinBase64(genuineCert);

      final service = CertificatePinningService(
        config: CertificatePinConfig(
          isReleaseMode: false,
          hostPins: <String, Set<String>>{
            'api.sos-prod.vn': <String>{genuinePin},
          },
        ),
      );

      expect(service.verifyCertificateDer('api.sos-prod.vn', mitmCert), isFalse);
      expect(
        () => service.assertCertificateDerValid('api.sos-prod.vn', mitmCert),
        throwsA(
          isA<CertificatePinningException>().having(
            (e) => e.code,
            'code',
            'PIN_MISMATCH',
          ),
        ),
      );
    });

    test('Release requires >= 2 distinct Leaf SPKI pins (rejects missing pin, single pin, duplicate pins, and cert: pins)', () {
      final pinA = CertificatePinningService.computePinBase64(
        Uint8List.fromList(utf8.encode('LEAF-PRIMARY-KEY')),
      );
      final pinB = CertificatePinningService.computePinBase64(
        Uint8List.fromList(utf8.encode('LEAF-BACKUP-KEY')),
      );

      // 1. Missing pin -> PIN_MISSING
      final missingService = CertificatePinningService(
        config: CertificatePinConfig(
          isReleaseMode: true,
          requiredPinHosts: const <String>{'api.sos-prod.vn'},
        ),
      );
      expect(
        () => missingService.validateEndpointUri(
          Uri.parse('https://api.sos-prod.vn/api/users/me'),
          requirePin: true,
        ),
        throwsA(
          isA<CertificatePinningException>().having(
            (e) => e.code,
            'code',
            'PIN_MISSING',
          ),
        ),
      );

      // 2. Single pin only -> BACKUP_PIN_REQUIRED
      final singlePinService = CertificatePinningService(
        config: CertificatePinConfig(
          isReleaseMode: true,
          hostPins: <String, Set<String>>{
            'api.sos-prod.vn': <String>{pinA},
          },
          requiredPinHosts: const <String>{'api.sos-prod.vn'},
        ),
      );
      expect(
        () => singlePinService.validateEndpointUri(
          Uri.parse('https://api.sos-prod.vn/api/users/me'),
          requirePin: true,
        ),
        throwsA(
          isA<CertificatePinningException>().having(
            (e) => e.code,
            'code',
            'BACKUP_PIN_REQUIRED',
          ),
        ),
      );

      // 3. Duplicate pins (even when one has `spki:` prefix and one is bare) -> BACKUP_PIN_REQUIRED
      final duplicatePinService = CertificatePinningService(
        config: CertificatePinConfig.fromEnvironment(
          apiBaseUrl: 'https://api.sos-prod.vn',
          rawPins: 'api.sos-prod.vn=$pinA|spki:$pinA',
          isReleaseMode: true,
        ),
      );
      expect(
        () => duplicatePinService.validateEndpointUri(
          Uri.parse('https://api.sos-prod.vn/api/users/me'),
          requirePin: true,
        ),
        throwsA(
          isA<CertificatePinningException>().having(
            (e) => e.code,
            'code',
            'BACKUP_PIN_REQUIRED',
          ),
        ),
      );

      // 4. Full-cert DER `cert:` pin in Release -> RELEASE_SPKI_PIN_REQUIRED
      final certOnlyService = CertificatePinningService(
        config: CertificatePinConfig.fromEnvironment(
          apiBaseUrl: 'https://api.sos-prod.vn',
          rawPins: 'api.sos-prod.vn=cert:$pinA|spki:$pinB',
          isReleaseMode: true,
        ),
      );
      expect(
        () => certOnlyService.validateEndpointUri(
          Uri.parse('https://api.sos-prod.vn/api/users/me'),
          requirePin: true,
        ),
        throwsA(
          isA<CertificatePinningException>().having(
            (e) => e.code,
            'code',
            'RELEASE_SPKI_PIN_REQUIRED',
          ),
        ),
      );

      // 5. Two distinct valid SPKI pins -> Accepted
      final validDualService = CertificatePinningService(
        config: CertificatePinConfig.fromEnvironment(
          apiBaseUrl: 'https://api.sos-prod.vn',
          rawPins: 'api.sos-prod.vn=spki:$pinA|spki:$pinB',
          isReleaseMode: true,
        ),
      );
      expect(
        () => validDualService.validateEndpointUri(
          Uri.parse('https://api.sos-prod.vn/api/users/me'),
          requirePin: true,
        ),
        returnsNormally,
      );
    });

    test('rejects malformed, placeholder, all-zero, and unverified public Root CA sample pins in Release', () {
      expect(CertificatePinningService.normalizePin('not-a-valid-pin'), isEmpty);
      expect(CertificatePinningService.normalizePin('PLACEHOLDER_PIN'), isEmpty);
      expect(
        CertificatePinningService.normalizePin(base64Encode(Uint8List(32))),
        isEmpty,
      );

      const isrgRootSamplePin = 'C5+lpZ7tcVwmwQIMcRtPbsQtWLABXhQzejna0wHFr8M=';
      final validLeafPin = CertificatePinningService.computePinBase64(
        Uint8List.fromList(utf8.encode('VALID-LEAF-SPKI')),
      );
      final releaseService = CertificatePinningService(
        config: CertificatePinConfig(
          isReleaseMode: true,
          hostPins: <String, Set<String>>{
            'api.sos-prod.vn': <String>{validLeafPin, isrgRootSamplePin},
          },
          requiredPinHosts: const <String>{'api.sos-prod.vn'},
        ),
      );

      expect(
        () => releaseService.validateEndpointUri(
          Uri.parse('https://api.sos-prod.vn/api/sos-events'),
          requirePin: true,
        ),
        throwsA(
          isA<CertificatePinningException>().having(
            (e) => e.code,
            'code',
            'UNVERIFIED_SAMPLE_PIN',
          ),
        ),
      );
    });

    test('Debug allows only loopback & emulator (127.0.0.1 / localhost / 10.0.2.2) HTTP and blocks LAN 192.168.0.102; Release blocks ALL HTTP/WS', () {
      final debugService = CertificatePinningService(
        config: CertificatePinConfig(
          isReleaseMode: false,
          enforceHttpsForRemoteHosts: true,
        ),
      );

      expect(
        CertificatePinConfig.defaultLocalDevHosts,
        equals(const <String>{'127.0.0.1', 'localhost', '10.0.2.2'}),
      );
      expect(
        BackendConfig.candidates,
        isNot(contains('http://192.168.0.102:3001')),
      );

      // Debug: loopback & emulator allowed
      expect(
        () => debugService.validateEndpointUri(
          Uri.parse('http://127.0.0.1:3001/health'),
        ),
        returnsNormally,
      );
      expect(
        () => debugService.validateEndpointUri(
          Uri.parse('http://10.0.2.2:3001/api/locations'),
        ),
        returnsNormally,
      );

      // Debug: hard-coded LAN IP & remote hosts over cleartext HTTP are blocked!
      expect(
        () => debugService.validateEndpointUri(
          Uri.parse('http://192.168.0.102:3001/api/users/me'),
        ),
        throwsA(isA<InsecureTransportException>()),
      );
      expect(
        () => debugService.validateEndpointUri(
          Uri.parse('http://api.sos-prod.vn/api/sos-events'),
        ),
        throwsA(isA<InsecureTransportException>()),
      );

      // Release: blocks ALL cleartext HTTP/WS (including 127.0.0.1 and 10.0.2.2)
      final pin1 = CertificatePinningService.computePinBase64(
        Uint8List.fromList(utf8.encode('PROD-LEAF-KEY-1')),
      );
      final pin2 = CertificatePinningService.computePinBase64(
        Uint8List.fromList(utf8.encode('PROD-LEAF-KEY-2')),
      );
      final releaseService = CertificatePinningService(
        config: CertificatePinConfig(
          isReleaseMode: true,
          allowPinnedSelfSigned: true,
          trustedCaPem: '-----BEGIN CERTIFICATE-----\nFAKE\n-----END CERTIFICATE-----',
          hostPins: <String, Set<String>>{
            'api.sos-prod.vn': <String>{pin1, pin2},
          },
        ),
      );

      expect(releaseService.config.allowPinnedSelfSigned, isFalse);
      expect(releaseService.config.trustedCaPem, isNull);
      expect(releaseService.config.allowedCleartextHosts, isEmpty);

      for (final insecureUrl in <String>[
        'http://127.0.0.1:3001/health',
        'http://10.0.2.2:3001/api/users/me',
        'http://192.168.0.102:3001/api/sos-events',
        'ws://api.sos-prod.vn/socket.io/',
        'http://api.sos-prod.vn/api/users/me',
      ]) {
        expect(
          () => releaseService.validateEndpointUri(Uri.parse(insecureUrl)),
          throwsA(isA<InsecureTransportException>()),
          reason: 'Expected release mode to block $insecureUrl',
        );
      }
    });

    test('BackendConfig.resolveApiBaseUrl enforces fail-closed HTTPS + 2 distinct Pins in Release and preserves HTTP debug local', () {
      final primaryPin = CertificatePinningService.computePinBase64(
        Uint8List.fromList(utf8.encode('PROD-PRIMARY-KEY')),
      );
      final backupPin = CertificatePinningService.computePinBase64(
        Uint8List.fromList(utf8.encode('PROD-BACKUP-KEY')),
      );

      expect(
        () => BackendConfig.resolveApiBaseUrl(
          isRelease: true,
          envApiBaseUrl: '',
        ),
        throwsA(
          isA<BackendConfigurationException>().having(
            (e) => e.code,
            'code',
            'MISSING_PRODUCTION_API_BASE_URL',
          ),
        ),
      );

      expect(
        () => BackendConfig.resolveApiBaseUrl(
          isRelease: true,
          envApiBaseUrl: 'http://api.sos-prod.vn:3001',
        ),
        throwsA(isA<InsecureTransportException>()),
      );

      // Single pin in Release -> rejected with BACKUP_PIN_REQUIRED
      final singlePinCfg = CertificatePinConfig.fromEnvironment(
        apiBaseUrl: 'https://api.sos-prod.vn',
        rawPins: 'api.sos-prod.vn=$primaryPin',
        isReleaseMode: true,
      );
      expect(
        () => BackendConfig.resolveApiBaseUrl(
          isRelease: true,
          envApiBaseUrl: 'https://api.sos-prod.vn',
          pinConfig: singlePinCfg,
        ),
        throwsA(
          isA<CertificatePinningException>().having(
            (e) => e.code,
            'code',
            'BACKUP_PIN_REQUIRED',
          ),
        ),
      );

      // Two distinct pins in Release -> Accepted
      final validReleasePinCfg = CertificatePinConfig.fromEnvironment(
        apiBaseUrl: 'https://api.sos-prod.vn/',
        rawPins: 'api.sos-prod.vn=$primaryPin|$backupPin',
        isReleaseMode: true,
      );
      expect(
        BackendConfig.resolveApiBaseUrl(
          isRelease: true,
          envApiBaseUrl: 'https://api.sos-prod.vn/',
          pinConfig: validReleasePinCfg,
        ),
        equals('https://api.sos-prod.vn'),
      );
      expect(
        BackendConfig.checkProductionReadiness(
          isRelease: true,
          envApiBaseUrl: 'https://api.sos-prod.vn',
          pinConfig: validReleasePinCfg,
        ),
        isNull,
      );

      // Debug without API_BASE_URL -> keeps local HTTP 127.0.0.1:3001
      BackendConfig.resetResolvedBaseUrlForTesting();
      expect(
        BackendConfig.resolveApiBaseUrl(
          isRelease: false,
          isWeb: false,
          envApiBaseUrl: '',
        ),
        equals('http://127.0.0.1:3001'),
      );
    });
  });
}
