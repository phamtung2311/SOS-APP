import 'dart:convert';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sos_safe_family/core/backend_config.dart';
import 'package:sos_safe_family/data/models/journey_session.dart';
import 'package:sos_safe_family/data/services/certificate_pinning_service.dart';
import 'package:sos_safe_family/data/services/crypto_service.dart';
import 'package:sos_safe_family/data/services/journey_share_link_service.dart';
import 'package:sos_safe_family/data/services/journey_stream_service.dart';

void main() {
  group('JourneyShareLinkService (Web Guest E2EE Sync & Release HTTPS Enforcement)', () {
    final service = JourneyShareLinkService(
      webPortalBaseUrl: 'https://sos.atbm.vn/',
    );

    test('generates 32-byte CSPRNG key and encodes/decodes unpadded base64url', () {
      final key = service.generateJourneyKeyBytes();
      expect(key.length, 32);

      final encoded = service.encodeKeyBase64Url(key);
      expect(encoded.contains('='), isFalse);
      expect(encoded.contains('+'), isFalse);
      expect(encoded.contains('/'), isFalse);
      expect(encoded.length, 43);

      final decoded = service.decodeKeyBase64Url(encoded);
      expect(decoded, equals(key));
    });

    test('builds valid /track/<shareCode>#key=<base64url> URL and rejects invalid inputs', () async {
      final rawKey = service.generateJourneyKeyBytes();
      final url = await service.buildGuestShareUrlFromSecretKey(
        shareCode: '654321',
        journeyKey: SecretKey(rawKey),
      );

      final uri = Uri.parse(url);
      expect(uri.scheme, 'https');
      expect(uri.host, 'sos.atbm.vn');
      expect(uri.path, '/track/654321');
      expect(uri.query, isEmpty);
      expect(uri.fragment.startsWith('key='), isTrue);

      final extractedKey = service.decodeKeyBase64Url(
        uri.fragment.substring(4),
      );
      expect(extractedKey, equals(rawKey));

      expect(
        () => service.buildGuestShareUrl(
          shareCode: '12345',
          rawKeyBytes: rawKey,
        ),
        throwsArgumentError,
      );
      expect(
        () => service.buildGuestShareUrl(
          shareCode: '654321',
          rawKeyBytes: Uint8List(16),
        ),
        throwsArgumentError,
      );
    });

    test('Release mode strictly enforces remote HTTPS WEB_PORTAL_URL and blocks missing/HTTP/localhost defaults', () {
      // 1. Missing WEB_PORTAL_URL in Release -> Fail-Closed (no localhost HTTP fallback!)
      expect(
        () => JourneyShareLinkService(
          webPortalBaseUrl: '',
          isReleaseMode: true,
        ),
        throwsA(
          isA<BackendConfigurationException>().having(
            (e) => e.code,
            'code',
            'MISSING_PRODUCTION_WEB_PORTAL_URL',
          ),
        ),
      );

      // 2. Cleartext HTTP URL in Release -> Fail-Closed
      expect(
        () => JourneyShareLinkService(
          webPortalBaseUrl: 'http://portal.sos-prod.vn',
          isReleaseMode: true,
        ),
        throwsA(
          isA<InsecureTransportException>().having(
            (e) => e.code,
            'code',
            'RELEASE_WEB_PORTAL_HTTPS_REQUIRED',
          ),
        ),
      );

      // 3. Localhost/loopback URL in Release (even with https://) -> Fail-Closed
      for (final localUrl in <String>[
        'https://localhost:5173',
        'https://127.0.0.1:5173',
        'https://10.0.2.2:5173',
      ]) {
        expect(
          () => JourneyShareLinkService(
            webPortalBaseUrl: localUrl,
            isReleaseMode: true,
          ),
          throwsA(
            isA<BackendConfigurationException>().having(
              (e) => e.code,
              'code',
              'INVALID_PRODUCTION_WEB_PORTAL_HOST',
            ),
          ),
        );
      }

      // 4. Valid remote HTTPS URL in Release -> Accepted
      final releaseService = JourneyShareLinkService(
        webPortalBaseUrl: 'https://portal.sos-prod.vn/',
        isReleaseMode: true,
      );
      final rawKey = releaseService.generateJourneyKeyBytes();
      final shareUrl = releaseService.buildGuestShareUrl(
        shareCode: '123456',
        rawKeyBytes: rawKey,
      );
      expect(shareUrl, startsWith('https://portal.sos-prod.vn/track/123456#key='));

      // Override in buildGuestShareUrl cannot downgrade to HTTP either
      expect(
        () => releaseService.buildGuestShareUrl(
          shareCode: '123456',
          rawKeyBytes: rawKey,
          webPortalBaseUrl: 'http://portal.sos-prod.vn',
        ),
        throwsA(isA<InsecureTransportException>()),
      );

      // 5. Debug mode keeps localhost HTTP convenience, but blocks remote HTTP
      final debugDefault = JourneyShareLinkService(
        webPortalBaseUrl: '',
        isReleaseMode: false,
      );
      expect(debugDefault.webPortalBaseUrl, equals('http://localhost:5173'));

      expect(
        () => JourneyShareLinkService(
          webPortalBaseUrl: 'http://portal.sos-prod.vn',
          isReleaseMode: false,
        ),
        throwsA(
          isA<InsecureTransportException>().having(
            (e) => e.code,
            'code',
            'REMOTE_CLEARTEXT_WEB_PORTAL_FORBIDDEN',
          ),
        ),
      );
    });

    test('AES-256-GCM wire layout matches CryptoService & JourneyStreamService and fails closed on tamper', () async {
      final rawKey = service.generateJourneyKeyBytes();
      final secretKey = SecretKey(rawKey);
      final crypto = CryptoService();
      final streamService = JourneyStreamService(cryptoService: crypto);

      final encryptedLoc = await crypto.encryptLocationPayload(
        lat: 21.0285,
        lng: 105.8542,
        key: secretKey,
        extra: <String, dynamic>{'destinationName': 'Hồ Hoàn Kiếm'},
      );
      final rawTransport = base64Decode(encryptedLoc);
      expect(rawTransport.length, greaterThan(28));

      final decryptedLoc = await service.decryptJsonForGuest(
        transportBase64: encryptedLoc,
        rawKeyBytes: rawKey,
      ) as Map<String, dynamic>;
      expect(decryptedLoc['lat'], 21.0285);
      expect(decryptedLoc['lng'], 105.8542);
      expect(decryptedLoc['destinationName'], 'Hồ Hoàn Kiếm');

      final encryptedWps = await streamService.encryptWaypoints(
        <JourneyWaypoint>[
          JourneyWaypoint(
            latitude: 21.0285,
            longitude: 105.8542,
            timestamp: DateTime.utc(2026, 12, 17, 0, 0, 0),
          ),
        ],
        secretKey,
      );
      final wpsTransportB64 = base64Encode(encryptedWps.toTransportBytes());
      final decryptedWps = await service.decryptJsonForGuest(
        transportBase64: wpsTransportB64,
        rawKeyBytes: rawKey,
      ) as List<dynamic>;
      expect(decryptedWps.length, 1);
      expect((decryptedWps.first as Map<String, dynamic>)['latitude'], 21.0285);

      final wrongKey = service.generateJourneyKeyBytes();
      await expectLater(
        service.decryptJsonForGuest(
          transportBase64: encryptedLoc,
          rawKeyBytes: wrongKey,
        ),
        throwsA(isA<SecretBoxAuthenticationError>()),
      );

      final tampered = Uint8List.fromList(rawTransport);
      tampered[tampered.length - 1] ^= 0x01;
      await expectLater(
        service.decryptJsonForGuest(
          transportBase64: base64Encode(tampered),
          rawKeyBytes: rawKey,
        ),
        throwsA(isA<SecretBoxAuthenticationError>()),
      );
    });
  });
}
