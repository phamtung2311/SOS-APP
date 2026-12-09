import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sos_safe_family/data/services/crypto_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final crypto = CryptoService();
  final key = Uint8List.fromList(List<int>.generate(32, (i) => i));

  group('Security fuzzing: malformed encrypted inputs', () {
    test('transport parser rejects empty and truncated byte sequences', () {
      for (final length in <int>[0, 1, 11, 12, 27]) {
        expect(
          () => EncryptedPayload.fromTransportBytes(Uint8List(length)),
          throwsFormatException,
          reason: 'transport length=$length',
        );
      }
    });

    test(
      'text decryptor rejects empty, invalid base64 and corrupted ciphertext',
      () async {
        final samples = <String>['', 'not base64!', 'AA==', 'A' * 64];
        for (final sample in samples) {
          await expectLater(
            () async {
              final payload = EncryptedPayload.fromBase64(
                ciphertextBase64: sample,
                nonceBase64: 'AA==',
                macBase64: 'AA==',
              );
              await crypto.decryptTextMessage(payload, key);
            },
            throwsA(anything),
            reason: 'malformed ciphertext should fail closed',
          );
        }
      },
    );

    test(
      'location decryptor rejects malformed nonce, MAC and ciphertext',
      () async {
        for (final nonce in <String>['', 'bad-base64', 'AA==']) {
          await expectLater(
            crypto.decryptLocationPayload(
              encryptedBase64: nonce,
              key: SecretKey(key),
            ),
            throwsA(anything),
          );
        }
      },
    );
  });
}
