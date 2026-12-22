import 'package:flutter_test/flutter_test.dart';
import 'package:geolocator/geolocator.dart';
import 'package:sos_safe_family/core/app_state.dart';
import 'package:sos_safe_family/data/services/auth_service.dart';
import 'package:sos_safe_family/data/services/crypto_service.dart';
import 'package:sos_safe_family/data/services/secure_storage_service.dart';

import 'helper/fake_backend_client.dart';

class _FakeMemoryStorage extends SecureStorageService {
  final Map<String, String> _mem = {};

  @override
  bool get isKeystoreBacked => false;

  @override
  Future<void> saveUserPrivateKey(String uid, String val) async =>
      _mem['p_$uid'] = val;

  @override
  Future<String?> getUserPrivateKey(String uid) async => _mem['p_$uid'];

  @override
  Future<void> saveUserPublicKey(String uid, String val) async =>
      _mem['pub_$uid'] = val;

  @override
  Future<String?> getUserPublicKey(String uid) async => _mem['pub_$uid'];

  @override
  Future<void> deleteUserKeys(String uid) async {
    _mem.remove('p_$uid');
    _mem.remove('pub_$uid');
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('AppState Mã mời gia đình & SessionKeyMode Security Tests', () {
    late FakeBackendStore store;
    late FakeBackendApiClient apiA;
    late FakeBackendApiClient apiB;
    late CryptoService crypto;
    late _FakeMemoryStorage fakeStorage;
    late AuthService authServiceA;
    late AuthService authServiceB;
    late AppState appStateUserA;
    late AppState appStateUserB;

    const uidA = 'AliceFirebaseUid1234567890Aa';
    const emailA = 'alice@example.com';
    const uidB = 'BobFirebaseUid098765432101Bb';
    const emailB = 'bob@example.com';

    setUp(() async {
      store = FakeBackendStore();
      apiA = store.clientFor(uid: uidA, email: emailA);
      apiB = store.clientFor(uid: uidB, email: emailB);
      crypto = CryptoService();
      fakeStorage = _FakeMemoryStorage();

      authServiceA = AuthService(
        apiClient: apiA,
        cryptoService: crypto,
        secureStorage: fakeStorage,
      );
      authServiceB = AuthService(
        apiClient: apiB,
        cryptoService: crypto,
        secureStorage: fakeStorage,
      );

      appStateUserA = AppState(
        authService: authServiceA,
        cryptoService: crypto,
        apiClient: apiA,
        realtimeService: store.realtime,
        secureStorage: fakeStorage,
      );
      await appStateUserA.signInWithTestAccount(
        uid: uidA,
        email: emailA,
        displayName: 'Alice Test',
      );

      appStateUserB = AppState(
        authService: authServiceB,
        cryptoService: crypto,
        apiClient: apiB,
        realtimeService: store.realtime,
        secureStorage: fakeStorage,
      );
      await appStateUserB.signInWithTestAccount(
        uid: uidB,
        email: emailB,
        displayName: 'Bob Test',
      );
    });

    test('1. generatePairingCode sinh mã 6 số CSPRNG và lưu Backend với expiresAt 10 phút', () async {
      final code = await appStateUserA.generatePairingCode();

      expect(code.length, equals(6));
      expect(int.tryParse(code), isNotNull);
      final numVal = int.parse(code);
      expect(numVal >= 100000 && numVal <= 999999, isTrue);
      expect(appStateUserA.myPairingCode, equals(code));

      final data = store.familyInviteCodes[code];
      expect(data, isNotNull);
      expect(data!['code'], equals(code));
      expect(data['uid'], equals(uidA));
      expect(data['status'], equals('active'));

      final expiresAt = DateTime.parse(data['expiresAt'] as String);
      final diff = expiresAt.difference(DateTime.now());
      expect(diff.inMinutes, inInclusiveRange(9, 10));
    });

    test('2. CSPRNG Entropy: các mã sinh liên tiếp có tính ngẫu nhiên và phân tán cao', () async {
      final generatedCodes = <String>{};
      for (var i = 0; i < 50; i++) {
        final code = await appStateUserA.generatePairingCode();
        generatedCodes.add(code);
      }
      expect(generatedCodes.length, inInclusiveRange(48, 50));
    });

    test('3. connectWithPairingCode kết nối thành công với mã hợp lệ và chuyển status sang used', () async {
      final code = await appStateUserA.generatePairingCode();

      final success = await appStateUserB.connectWithPairingCode(
        code: code,
        memberName: 'Alice Test',
      );
      expect(success, isTrue);

      final foundInBob = appStateUserB.familyMembers.any(
        (m) => m.id == uidA || m.email == emailA,
      );
      expect(foundInBob, isTrue);

      final updated = store.familyInviteCodes[code]!;
      expect(updated['status'], equals('used'));
      expect(updated['usedByUid'], equals(uidB));
    });

    test(
      '4. connectWithPairingCode từ chối mã đã hết hạn (> 10 phút)',
      () async {
        const expiredCode = '123456';
        await appStateUserA.createFamily('Gia đình Alice');
        store.familyInviteCodes[expiredCode] = <String, dynamic>{
          'familyId': appStateUserA.myFamily!.id,
          'role': 'child',
          'code': expiredCode,
          'uid': uidA,
          'name': 'Alice Test',
          'email': emailA,
          'status': 'active',
          'createdAt': DateTime.now().toIso8601String(),
          'expiresAt': DateTime.now()
              .subtract(const Duration(seconds: 10))
              .toIso8601String(),
        };

        final initialCount = appStateUserB.familyMembers.length;
        final success = await appStateUserB.connectWithPairingCode(
          code: expiredCode,
        );

        expect(success, isFalse);
        expect(appStateUserB.familyMembers.length, equals(initialCount));
      },
    );

    test(
      '5. connectWithPairingCode từ chối mã thiếu trường expiresAt',
      () async {
        const corruptCode = '654321';
        await appStateUserA.createFamily('Gia đình Alice');
        store.familyInviteCodes[corruptCode] = <String, dynamic>{
          'familyId': appStateUserA.myFamily!.id,
          'role': 'child',
          'code': corruptCode,
          'uid': uidA,
          'name': 'Alice Test',
          'email': emailA,
          'status': 'active',
        };

        final success = await appStateUserB.connectWithPairingCode(
          code: corruptCode,
        );
        expect(success, isFalse);
      },
    );

    test(
      '6. connectWithPairingCode từ chối mã đã được sử dụng (status == used)',
      () async {
        const usedCode = '777888';
        await appStateUserA.createFamily('Gia đình Alice');
        store.familyInviteCodes[usedCode] = <String, dynamic>{
          'familyId': appStateUserA.myFamily!.id,
          'role': 'child',
          'code': usedCode,
          'uid': uidA,
          'name': 'Alice Test',
          'email': emailA,
          'status': 'used',
          'usedByUid': 'someone_else_uid_123456',
          'expiresAt': DateTime.now()
              .add(const Duration(minutes: 5))
              .toIso8601String(),
        };

        final success = await appStateUserB.connectWithPairingCode(
          code: usedCode,
        );
        expect(success, isFalse);
      },
    );

    test(
      '7. connectWithPairingCode từ chối tự vào gia đình của chính mình',
      () async {
        final code = await appStateUserA.generatePairingCode();
        final success = await appStateUserA.connectWithPairingCode(code: code);
        expect(success, isFalse);
      },
    );

    test('8. connectWithPairingCode từ chối mã sai độ dài', () async {
      expect(await appStateUserB.connectWithPairingCode(code: '123'), isFalse);
      expect(
        await appStateUserB.connectWithPairingCode(code: '1234567'),
        isFalse,
      );
      expect(await appStateUserB.connectWithPairingCode(code: ''), isFalse);
    });

    test('9. Fail-Closed: ném MissingPeerPublicKeyException khi chưa có public key của đối phương', () async {
      await expectLater(
        () => appStateUserA.resolveSosSessionKeyWithMode(
          targetUid: 'non_existent_peer',
        ),
        throwsA(isA<MissingPeerPublicKeyException>()),
      );
    });

    test(
      '10. SessionKeyMode: trả về e2eeX25519 khi có đủ cặp khóa ECDH',
      () async {
        final keyPairAlice = await crypto.generateKeyPairX25519();
        final privB64Alice = await crypto.exportPrivateKey(keyPairAlice);
        final pubB64Alice = await crypto.exportPublicKey(keyPairAlice);
        await fakeStorage.saveUserPrivateKey(uidA, privB64Alice);
        await fakeStorage.saveUserPublicKey(uidA, pubB64Alice);

        final keyPairBob = await crypto.generateKeyPairX25519();
        final pubB64Bob = await crypto.exportPublicKey(keyPairBob);
        store.users[uidB] = <String, dynamic>{
          'uid': uidB,
          'publicKey': pubB64Bob,
          'email': emailB,
        };

        final resolved = await appStateUserA.resolveSosSessionKeyWithMode(
          targetUid: uidB,
        );
        expect(resolved.mode, equals(SessionKeyMode.e2eeX25519));
        expect(resolved.keyBytes.length, equals(32));
      },
    );

    test('11. startJourney và updateJourneyLocation không rò rỉ tọa độ plaintext lên Backend', () async {
      await appStateUserA.startJourney(
        destinationName: 'Sân bay Nội Bài',
        destLatitude: 21.2212,
        destLongitude: 105.8072,
      );

      final journeyId = appStateUserA.currentJourney!.id;
      final data1 = store.journeys[journeyId];
      expect(data1, isNotNull);
      expect(data1!.containsKey('destLatitude'), isFalse);
      expect(data1.containsKey('destLongitude'), isFalse);
      expect(data1['encryptedDestination'], isA<String>());
      expect(data1['encryptedWaypoints'], isA<String>());

      final pos = Position(
        latitude: 21.1111,
        longitude: 105.8222,
        timestamp: DateTime.now(),
        accuracy: 5.0,
        altitude: 10.0,
        altitudeAccuracy: 1.0,
        heading: 0.0,
        headingAccuracy: 1.0,
        speed: 12.0,
        speedAccuracy: 0.5,
      );
      await appStateUserA.updateJourneyLocation(pos);

      final data2 = store.journeys[journeyId]!;
      expect(data2.containsKey('latestLatitude'), isFalse);
      expect(data2.containsKey('latestLongitude'), isFalse);
      expect(data2['encryptedLatestLocation'], isA<String>());

      final decodedLatest = await appStateUserA.journeyStreamService.crypto
          .decryptLocationPayload(
            encryptedBase64: data2['encryptedLatestLocation'] as String,
            key: appStateUserA.currentJourneyKey!,
          );
      expect(decodedLatest['lat'], closeTo(21.1111, 0.0001));
      expect(decodedLatest['lng'], closeTo(105.8222, 0.0001));

      final decodedDest = await appStateUserA.journeyStreamService.crypto
          .decryptLocationPayload(
            encryptedBase64: data1['encryptedDestination'] as String,
            key: appStateUserA.currentJourneyKey!,
          );
      expect(decodedDest['lat'], closeTo(21.2212, 0.0001));
      expect(decodedDest['lng'], closeTo(105.8072, 0.0001));
    });
  });
}
