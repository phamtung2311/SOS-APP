import 'dart:convert';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sos_safe_family/data/models/journey_session.dart';
import 'package:sos_safe_family/data/services/crypto_service.dart';
import 'package:sos_safe_family/data/services/journey_share_link_service.dart';
import 'package:sos_safe_family/data/services/journey_stream_service.dart';

void main() {
  group('JourneyShareLinkService (Task 2.2 Web Guest E2EE Sync)', () {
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
      expect(encoded.length, 43); // 32 bytes in unpadded base64url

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

    test('AES-256-GCM wire layout matches CryptoService & JourneyStreamService and fails closed on tamper', () async {
      final rawKey = service.generateJourneyKeyBytes();
      final secretKey = SecretKey(rawKey);
      final crypto = CryptoService();
      final streamService = JourneyStreamService(cryptoService: crypto);

      // 1. Cross-verify CryptoService.encryptLocationPayload -> JourneyShareLinkService.decryptJsonForGuest
      final encryptedLoc = await crypto.encryptLocationPayload(
        lat: 21.0285,
        lng: 105.8542,
        key: secretKey,
        extra: <String, dynamic>{'destinationName': 'Hồ Hoàn Kiếm'},
      );
      final rawTransport = base64Decode(encryptedLoc);
      // Wire layout: nonce (12B) || mac (16B) || ciphertext (>=1B)
      expect(rawTransport.length, greaterThan(28));

      final decryptedLoc = await service.decryptJsonForGuest(
        transportBase64: encryptedLoc,
        rawKeyBytes: rawKey,
      ) as Map<String, dynamic>;
      expect(decryptedLoc['lat'], 21.0285);
      expect(decryptedLoc['lng'], 105.8542);
      expect(decryptedLoc['destinationName'], 'Hồ Hoàn Kiếm');

      // 2. Cross-verify JourneyStreamService.encryptWaypoints -> decryptJsonForGuest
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

      // 3. Fail-Closed on wrong key
      final wrongKey = service.generateJourneyKeyBytes();
      await expectLater(
        service.decryptJsonForGuest(
          transportBase64: encryptedLoc,
          rawKeyBytes: wrongKey,
        ),
        throwsA(isA<SecretBoxAuthenticationError>()),
      );

      // 4. Fail-Closed on 1-byte ciphertext tampering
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
