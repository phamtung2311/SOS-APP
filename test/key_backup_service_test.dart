import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:sos_safe_family/data/services/crypto_service.dart';
import 'package:sos_safe_family/data/services/key_backup_service.dart';
import 'package:sos_safe_family/data/services/secure_storage_service.dart';

import 'helper/fake_backend_client.dart';

class FakeSecureStorageService extends SecureStorageService {
  final Map<String, String> _storage = {};

  @override
  bool get isKeystoreBacked => false;

  @override
  Future<void> saveUserPrivateKey(String uid, String privateKeyBase64) async {
    _storage['x25519_priv_$uid'] = privateKeyBase64;
  }

  @override
  Future<String?> getUserPrivateKey(String uid) async {
    return _storage['x25519_priv_$uid'];
  }

  @override
  Future<void> saveUserPublicKey(String uid, String publicKeyBase64) async {
    _storage['x25519_pub_$uid'] = publicKeyBase64;
  }

  @override
  Future<String?> getUserPublicKey(String uid) async {
    return _storage['x25519_pub_$uid'];
  }

  @override
  Future<void> deleteUserKeys(String uid) async {
    _storage.remove('x25519_priv_$uid');
    _storage.remove('x25519_pub_$uid');
  }

  void clear() => _storage.clear();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('KeyBackupService Unit Tests — E2EE Key Backup & Recovery', () {
    late FakeBackendStore store;
    late FakeBackendApiClient apiClient;
    late FakeSecureStorageService fakeStorage;
    late CryptoService crypto;
    late KeyBackupService backupService;

    const testUid = 'user_alice_test_123';
    const testPassphrase = 'SuperSecurePassphrase123!';

    late String rawPrivateKey;
    late String rawPublicKey;

    setUp(() async {
      store = FakeBackendStore();
      apiClient = store.clientFor(uid: testUid);
      fakeStorage = FakeSecureStorageService();
      crypto = CryptoService();
      KeyBackupService.clearRateLimitHistory();

      backupService = KeyBackupService(
        apiClient: apiClient,
        secureStorage: fakeStorage,
        cryptoService: crypto,
      );

      final keyPair = await crypto.generateKeyPairX25519();
      rawPrivateKey = await crypto.exportPrivateKey(keyPair);
      rawPublicKey = await crypto.exportPublicKey(keyPair);
    });

    test('1. hasRemoteBackup trả về false khi chưa tạo bản sao lưu', () async {
      expect(await backupService.hasRemoteBackup(testUid), isFalse);
      expect(await backupService.hasRemoteBackup(''), isFalse);
      expect(await backupService.hasRemoteBackup('   '), isFalse);
    });

    test('2. createBackup ném StateError nếu thiết bị chưa có private key trong Keystore', () async {
      expect(
        () => backupService.createBackup(
          uid: testUid,
          passphrase: testPassphrase,
        ),
        throwsA(isA<StateError>()),
      );
    });

    test('3. createBackup xác thực mật mã tối thiểu 6 ký tự', () async {
      await fakeStorage.saveUserPrivateKey(testUid, rawPrivateKey);
      await fakeStorage.saveUserPublicKey(testUid, rawPublicKey);

      expect(
        () => backupService.createBackup(uid: testUid, passphrase: ''),
        throwsA(isA<InvalidPassphraseException>()),
      );
      expect(
        () => backupService.createBackup(uid: testUid, passphrase: '12345'),
        throwsA(isA<InvalidPassphraseException>()),
      );
      expect(
        () => backupService.createBackup(uid: '', passphrase: testPassphrase),
        throwsA(isA<InvalidPassphraseException>()),
      );
    });

    test('4. createBackup mã hóa và tải lên MySQL Backend đầy đủ AAD và metadata bảo mật', () async {
      await fakeStorage.saveUserPrivateKey(testUid, rawPrivateKey);
      await fakeStorage.saveUserPublicKey(testUid, rawPublicKey);

      final success = await backupService.createBackup(
        uid: testUid,
        passphrase: testPassphrase,
      );
      expect(success, isTrue);
      expect(await backupService.hasRemoteBackup(testUid), isTrue);

      final data = store.keyBackups[testUid];
      expect(data, isNotNull);
      expect(data!['version'], equals(KeyBackupService.backupVersion));
      expect(data['version'], equals('v2'));
      expect(data['alg'], equals('PBKDF2-HMAC-SHA256-AES-256-GCM'));
      expect(data['iterations'], equals(100000));

      expect(base64Decode(data['salt'] as String).length, equals(16));
      expect(base64Decode(data['nonce'] as String).length, equals(12));
      expect(base64Decode(data['mac'] as String).length, equals(16));

      final ciphertextB64 = data['ciphertext'] as String;
      expect(ciphertextB64, isNotEmpty);
      expect(ciphertextB64, isNot(contains(rawPrivateKey)));
      expect(ciphertextB64, isNot(contains(testPassphrase)));
      expect(data.containsKey('passphrase'), isFalse);
      expect(data.containsKey('password'), isFalse);
      expect(data['publicKey'], equals(rawPublicKey));
      expect(data['publicKeyFingerprint'], isNotEmpty);
    });

    test('4b. createBackup ném ExistingBackupConflictException khi ghi đè mà overwriteExisting == false', () async {
      await fakeStorage.saveUserPrivateKey(testUid, rawPrivateKey);
      await fakeStorage.saveUserPublicKey(testUid, rawPublicKey);
      await backupService.createBackup(uid: testUid, passphrase: testPassphrase);

      await expectLater(
        backupService.createBackup(uid: testUid, passphrase: testPassphrase),
        throwsA(isA<ExistingBackupConflictException>()),
      );

      final overwritten = await backupService.createBackup(
        uid: testUid,
        passphrase: testPassphrase,
        overwriteExisting: true,
      );
      expect(overwritten, isTrue);
    });

    test('5. restoreBackup giải mã chính xác private key khi cung cấp đúng passphrase (thiết bị mới)', () async {
      await fakeStorage.saveUserPrivateKey(testUid, rawPrivateKey);
      await fakeStorage.saveUserPublicKey(testUid, rawPublicKey);
      await backupService.createBackup(uid: testUid, passphrase: testPassphrase);

      fakeStorage.clear();
      expect(await fakeStorage.getUserPrivateKey(testUid), isNull);

      final restoredPriv = await backupService.restoreBackup(
        uid: testUid,
        passphrase: testPassphrase,
      );

      expect(restoredPriv, equals(rawPrivateKey));
      expect(await fakeStorage.getUserPrivateKey(testUid), equals(rawPrivateKey));
      expect(await fakeStorage.getUserPublicKey(testUid), equals(rawPublicKey));
    });

    test('6. restoreBackup ném InvalidPassphraseException khi nhập sai mật mã và không ghi vào Keystore', () async {
      await fakeStorage.saveUserPrivateKey(testUid, rawPrivateKey);
      await fakeStorage.saveUserPublicKey(testUid, rawPublicKey);
      await backupService.createBackup(uid: testUid, passphrase: testPassphrase);

      fakeStorage.clear();

      expect(
        () => backupService.restoreBackup(
          uid: testUid,
          passphrase: 'WrongPassword999!',
        ),
        throwsA(isA<InvalidPassphraseException>()),
      );

      expect(await fakeStorage.getUserPrivateKey(testUid), isNull);
      expect(await fakeStorage.getUserPublicKey(testUid), isNull);
    });

    test('7. Tấn công can thiệp Ciphertext, MAC hoặc AAD Metadata bị từ chối an toàn', () async {
      await fakeStorage.saveUserPrivateKey(testUid, rawPrivateKey);
      await fakeStorage.saveUserPublicKey(testUid, rawPublicKey);
      await backupService.createBackup(uid: testUid, passphrase: testPassphrase);

      final validData = Map<String, dynamic>.from(store.keyBackups[testUid]!);

      final cipherBytes = base64Decode(validData['ciphertext'] as String);
      cipherBytes[0] ^= 0x01;
      store.keyBackups[testUid] = <String, dynamic>{
        ...validData,
        'ciphertext': base64Encode(cipherBytes),
      };

      fakeStorage.clear();
      expect(
        () => backupService.restoreBackup(uid: testUid, passphrase: testPassphrase),
        throwsA(isA<InvalidPassphraseException>()),
      );
      expect(await fakeStorage.getUserPrivateKey(testUid), isNull);

      final macBytes = base64Decode(validData['mac'] as String);
      macBytes[0] ^= 0xFF;
      store.keyBackups[testUid] = <String, dynamic>{
        ...validData,
        'mac': base64Encode(macBytes),
      };
      KeyBackupService.clearRateLimitHistory();

      expect(
        () => backupService.restoreBackup(uid: testUid, passphrase: testPassphrase),
        throwsA(isA<InvalidPassphraseException>()),
      );

      final fakeKp = await crypto.generateKeyPairX25519();
      final fakePubKey = await crypto.exportPublicKey(fakeKp);
      store.keyBackups[testUid] = <String, dynamic>{
        ...validData,
        'publicKey': fakePubKey,
      };
      KeyBackupService.clearRateLimitHistory();

      expect(
        () => backupService.restoreBackup(uid: testUid, passphrase: testPassphrase),
        throwsA(isA<InvalidPassphraseException>()),
      );
    });

    test('8. Mismatched Key Pair: Khóa riêng giải mã không khớp với public key thì restore bị từ chối', () async {
      await fakeStorage.saveUserPrivateKey(testUid, rawPrivateKey);
      await fakeStorage.saveUserPublicKey(testUid, rawPublicKey);
      await backupService.createBackup(uid: testUid, passphrase: testPassphrase);

      fakeStorage.clear();

      final differentKp = await crypto.generateKeyPairX25519();
      final differentPubB64 = await crypto.exportPublicKey(differentKp);

      expect(
        () => backupService.restoreBackup(
          uid: testUid,
          passphrase: testPassphrase,
          expectedPublicKey: differentPubB64,
        ),
        throwsA(isA<KeyMismatchException>()),
      );
      expect(await fakeStorage.getUserPrivateKey(testUid), isNull);
    });

    test('9. Khóa đang tồn tại trên thiết bị không bị ghi đè nếu overwriteExisting == false', () async {
      await fakeStorage.saveUserPrivateKey(testUid, rawPrivateKey);
      await fakeStorage.saveUserPublicKey(testUid, rawPublicKey);
      await backupService.createBackup(uid: testUid, passphrase: testPassphrase);

      final localKp = await crypto.generateKeyPairX25519();
      final localPriv = await crypto.exportPrivateKey(localKp);
      final localPub = await crypto.exportPublicKey(localKp);

      await fakeStorage.saveUserPrivateKey(testUid, localPriv);
      await fakeStorage.saveUserPublicKey(testUid, localPub);

      expect(
        () => backupService.restoreBackup(
          uid: testUid,
          passphrase: testPassphrase,
          overwriteExisting: false,
        ),
        throwsA(isA<ExistingKeyConflictException>()),
      );
      expect(await fakeStorage.getUserPrivateKey(testUid), equals(localPriv));

      final restored = await backupService.restoreBackup(
        uid: testUid,
        passphrase: testPassphrase,
        overwriteExisting: true,
      );
      expect(restored, equals(rawPrivateKey));
      expect(await fakeStorage.getUserPrivateKey(testUid), equals(rawPrivateKey));
    });

    test('10. Kiểm thử liên tiếp sai mật mã kích hoạt Rate Limiting (Chống Brute-Force)', () async {
      await fakeStorage.saveUserPrivateKey(testUid, rawPrivateKey);
      await fakeStorage.saveUserPublicKey(testUid, rawPublicKey);
      await backupService.createBackup(uid: testUid, passphrase: testPassphrase);

      fakeStorage.clear();

      for (int i = 0; i < 4; i++) {
        await expectLater(
          backupService.restoreBackup(uid: testUid, passphrase: 'wrong_$i'),
          throwsA(isA<InvalidPassphraseException>()),
        );
      }

      await expectLater(
        backupService.restoreBackup(uid: testUid, passphrase: testPassphrase),
        throwsA(isA<BackupRateLimitException>()),
      );
    });

    test('11. Tin nhắn E2EE mã hóa trước đó giải mã thành công sau khi khôi phục khóa trên thiết bị mới', () async {
      await fakeStorage.saveUserPrivateKey(testUid, rawPrivateKey);
      await fakeStorage.saveUserPublicKey(testUid, rawPublicKey);
      await backupService.createBackup(uid: testUid, passphrase: testPassphrase);

      final bobKp = await crypto.generateKeyPairX25519();
      final bobPubB64 = await crypto.exportPublicKey(bobKp);

      final bobSharedKey = await crypto.deriveChatKeyForPeer(
        myKeyPair: bobKp,
        theirPublicKeyB64: rawPublicKey,
      );

      const secretMessage =
          'Báo cáo khẩn cấp: Tọa độ an toàn là 10.762622, 106.660172';
      final encryptedPayload =
          await crypto.encryptTextMessage(secretMessage, bobSharedKey);

      fakeStorage.clear();

      final dummyKp = await crypto.generateKeyPairX25519();
      final dummySharedKey = await crypto.deriveChatKeyForPeer(
        myKeyPair: dummyKp,
        theirPublicKeyB64: bobPubB64,
      );
      expect(
        () => crypto.decryptTextMessage(encryptedPayload, dummySharedKey),
        throwsException,
      );

      final restoredPriv = await backupService.restoreBackup(
        uid: testUid,
        passphrase: testPassphrase,
      );
      final restoredKeyPair = await crypto.importKeyPair(
        privateKeyB64: restoredPriv,
        publicKeyB64: rawPublicKey,
      );
      final aliceRestoredSharedKey = await crypto.deriveChatKeyForPeer(
        myKeyPair: restoredKeyPair,
        theirPublicKeyB64: bobPubB64,
      );
      expect(aliceRestoredSharedKey, equals(bobSharedKey));

      final decryptedText = await crypto.decryptTextMessage(
        encryptedPayload,
        aliceRestoredSharedKey,
      );
      expect(decryptedText, equals(secretMessage));
    });

    test('12. Các trường hợp biên: Phiên bản không hỗ trợ, thiếu trường, không có backup', () async {
      store.keyBackups[testUid] = <String, dynamic>{
        'version': 'v99',
        'salt': base64Encode(Uint8List(16)),
        'nonce': base64Encode(Uint8List(12)),
        'ciphertext': base64Encode(utf8.encode('cipher')),
        'mac': base64Encode(Uint8List(16)),
      };

      expect(
        () => backupService.restoreBackup(uid: testUid, passphrase: testPassphrase),
        throwsA(isA<BackupTamperedException>()),
      );

      store.keyBackups[testUid] = <String, dynamic>{
        'version': 'v2',
        'salt': base64Encode(Uint8List(16)),
        'ciphertext': base64Encode(utf8.encode('cipher')),
        'mac': base64Encode(Uint8List(16)),
      };
      KeyBackupService.clearRateLimitHistory();

      expect(
        () => backupService.restoreBackup(uid: testUid, passphrase: testPassphrase),
        throwsA(isA<BackupTamperedException>()),
      );

      final otherBackupService = KeyBackupService(
        apiClient: store.clientFor(uid: 'no_such_uid'),
        secureStorage: fakeStorage,
        cryptoService: crypto,
      );
      expect(
        () => otherBackupService.restoreBackup(
          uid: 'no_such_uid',
          passphrase: testPassphrase,
        ),
        throwsA(isA<StateError>()),
      );
    });

    test('13. deleteBackup xóa sạch bản sao lưu khỏi Backend', () async {
      await fakeStorage.saveUserPrivateKey(testUid, rawPrivateKey);
      await fakeStorage.saveUserPublicKey(testUid, rawPublicKey);
      await backupService.createBackup(uid: testUid, passphrase: testPassphrase);

      expect(await backupService.hasRemoteBackup(testUid), isTrue);

      await backupService.deleteBackup(testUid);
      expect(await backupService.hasRemoteBackup(testUid), isFalse);
    });
  });
}
