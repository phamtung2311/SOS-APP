import 'dart:convert';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sos_safe_family/data/services/auth_service.dart';
import 'package:sos_safe_family/data/services/crypto_service.dart';
import 'package:sos_safe_family/data/services/key_backup_service.dart';
import 'package:sos_safe_family/data/services/secure_storage_service.dart';

import 'helper/fake_backend_client.dart';

/// Bộ lưu trữ giả lập trong bộ nhớ để kiểm thử Key Provisioning không cần thiết bị thật.
class FakeSecureStorageService extends SecureStorageService {
  final Map<String, String> _memory = {};

  @override
  bool get isKeystoreBacked => false;

  @override
  Future<void> saveUserPrivateKey(String uid, String privateKeyBase64) async {
    _memory['x25519_priv_$uid'] = privateKeyBase64;
  }

  @override
  Future<String?> getUserPrivateKey(String uid) async {
    return _memory['x25519_priv_$uid'];
  }

  @override
  Future<void> saveUserPublicKey(String uid, String publicKeyBase64) async {
    _memory['x25519_pub_$uid'] = publicKeyBase64;
  }

  @override
  Future<String?> getUserPublicKey(String uid) async {
    return _memory['x25519_pub_$uid'];
  }

  @override
  Future<void> deleteUserKeys(String uid) async {
    _memory.remove('x25519_priv_$uid');
    _memory.remove('x25519_pub_$uid');
  }
}

void main() {
  group('M8 Key Provisioning & Android Keystore integration tests', () {
    late CryptoService cryptoService;
    late FakeSecureStorageService fakeStorage;
    late FakeBackendStore store;
    late AuthService authService;

    setUp(() {
      cryptoService = CryptoService();
      fakeStorage = FakeSecureStorageService();
      store = FakeBackendStore();
      authService = AuthService(
        apiClient: store.clientFor(uid: 'google_user_test_123'),
        cryptoService: cryptoService,
        secureStorage: fakeStorage,
      );
    });

    test('Tự động sinh cặp khóa X25519 và lưu vào Keystore khi lần đầu đăng nhập',
        () async {
      const uid = 'google_user_test_123';
      const displayName = 'Phạm Văn Tùng';
      const email = 'tung@example.com';

      expect(await fakeStorage.getUserPrivateKey(uid), isNull);
      expect(await fakeStorage.getUserPublicKey(uid), isNull);

      final profile = await authService.provisionOrLoadUserKeys(
        uid: uid,
        displayName: displayName,
        email: email,
      );

      expect(profile.uid, equals(uid));
      expect(profile.displayName, equals(displayName));
      expect(profile.email, equals(email));
      expect(profile.isKeystoreProtected, isFalse);

      expect(profile.publicKeyB64, isNotEmpty);
      final pubBytes = base64Decode(profile.publicKeyB64);
      expect(pubBytes.length, equals(32));

      final savedPrivB64 = await fakeStorage.getUserPrivateKey(uid);
      expect(savedPrivB64, isNotNull);
      final privBytes = base64Decode(savedPrivB64!);
      expect(privBytes.length, equals(32));

      expect(
        profile.publicKeyFingerprint,
        matches(r'^([0-9A-F]{2}:){7}[0-9A-F]{2}$'),
      );
    });

    test('Tái sử dụng khóa X25519 đã có trong Keystore ở lần đăng nhập tiếp theo (Idempotent)',
        () async {
      const uid = 'google_user_returning_456';

      final profile1 = await authService.provisionOrLoadUserKeys(
        uid: uid,
        displayName: 'Người Dùng Cũ',
        email: 'returning@example.com',
      );

      final firstPriv = await fakeStorage.getUserPrivateKey(uid);
      final firstPub = profile1.publicKeyB64;
      final firstFingerprint = profile1.publicKeyFingerprint;

      final profile2 = await authService.provisionOrLoadUserKeys(
        uid: uid,
        displayName: 'Người Dùng Cũ (Đổi tên)',
        email: 'returning@example.com',
      );

      expect(profile2.publicKeyB64, equals(firstPub));
      expect(profile2.publicKeyFingerprint, equals(firstFingerprint));
      expect(await fakeStorage.getUserPrivateKey(uid), equals(firstPriv));
    });

    test('X25519 Key Agreement (ECDH) giữa 2 người dùng tạo ra cùng Shared Secret',
        () async {
      final profileA = await authService.provisionOrLoadUserKeys(
        uid: 'user_alice',
        displayName: 'Alice',
        email: 'alice@family.vn',
      );
      final privA = await fakeStorage.getUserPrivateKey('user_alice');
      final keyPairA = await cryptoService.importKeyPair(
        privateKeyB64: privA!,
        publicKeyB64: profileA.publicKeyB64,
      );

      final profileB = await authService.provisionOrLoadUserKeys(
        uid: 'user_bob',
        displayName: 'Bob',
        email: 'bob@family.vn',
      );
      final privB = await fakeStorage.getUserPrivateKey('user_bob');
      final keyPairB = await cryptoService.importKeyPair(
        privateKeyB64: privB!,
        publicKeyB64: profileB.publicKeyB64,
      );

      final bobPublicKey =
          await cryptoService.importPublicKey(profileB.publicKeyB64);
      final secretA = await cryptoService.deriveSharedKey(
        myKeyPair: keyPairA,
        theirPublicKey: bobPublicKey,
      );

      final alicePublicKey =
          await cryptoService.importPublicKey(profileA.publicKeyB64);
      final secretB = await cryptoService.deriveSharedKey(
        myKeyPair: keyPairB,
        theirPublicKey: alicePublicKey,
      );

      final bytesA = await secretA.extractBytes();
      final bytesB = await secretB.extractBytes();
      expect(bytesA, equals(bytesB));
    });

    test('Xóa khóa an toàn khi người dùng thu hồi tài khoản', () async {
      const uid = 'user_to_delete';
      await authService.provisionOrLoadUserKeys(
        uid: uid,
        displayName: 'Tạm thời',
        email: 'temp@family.vn',
      );

      expect(await fakeStorage.getUserPrivateKey(uid), isNotNull);
      expect(await fakeStorage.getUserPublicKey(uid), isNotNull);

      await fakeStorage.deleteUserKeys(uid);

      expect(await fakeStorage.getUserPrivateKey(uid), isNull);
      expect(await fakeStorage.getUserPublicKey(uid), isNull);
    });

    test('Default SecureStorageService is Keystore-backed', () {
      final realStorage = SecureStorageService();
      expect(realStorage.isKeystoreBacked, isTrue);
    });

    test('config mặc định trên Android sử dụng AndroidOptions chuẩn v11 với RSA OAEP + AES-GCM', () {
      final opts = SecureStorageService.androidOptions.toMap();
      expect(opts['resetOnError'], equals('true'));
      expect(
        opts['keyCipherAlgorithm'],
        equals(KeyCipherAlgorithm.RSA_ECB_OAEPwithSHA_256andMGF1Padding.name),
      );
      expect(
        opts['storageCipherAlgorithm'],
        equals(StorageCipherAlgorithm.AES_GCM_NoPadding.name),
      );
    });

    test('Thiết bị mới đăng nhập: Nếu đã có Public Key và Backup trên cloud -> needsKeyRecovery = true, không tự ý ghi đè public key', () async {
      const uid = 'user_cross_device_1';
      const passphrase = 'MySecretPassphrase123';
      final sharedStore = FakeBackendStore();
      final api = sharedStore.clientFor(uid: uid, email: 'userA@family.vn');

      final storageDeviceA = FakeSecureStorageService();
      final authServiceDeviceA = AuthService(
        apiClient: api,
        cryptoService: cryptoService,
        secureStorage: storageDeviceA,
      );

      final profileA = await authServiceDeviceA.provisionOrLoadUserKeys(
        uid: uid,
        displayName: 'User Device A',
        email: 'userA@family.vn',
      );
      expect(await storageDeviceA.getUserPrivateKey(uid), isNotNull);
      final pubA = profileA.publicKeyB64;

      final backupServiceA = KeyBackupService(
        apiClient: api,
        secureStorage: storageDeviceA,
        cryptoService: cryptoService,
      );
      await backupServiceA.createBackup(uid: uid, passphrase: passphrase);

      final storageDeviceB = FakeSecureStorageService();
      final authServiceDeviceB = AuthService(
        apiClient: api,
        cryptoService: cryptoService,
        secureStorage: storageDeviceB,
      );

      final profileB = await authServiceDeviceB.provisionOrLoadUserKeys(
        uid: uid,
        displayName: 'User Device B',
        email: 'userA@family.vn',
      );

      expect(profileB.needsKeyRecovery, isTrue);
      expect(profileB.hasRemoteBackup, isTrue);
      expect(profileB.hasUnrecoverableHistory, isFalse);
      expect(profileB.publicKeyB64, equals(pubA));
      expect(await storageDeviceB.getUserPrivateKey(uid), isNull);

      expect(sharedStore.users[uid]!['publicKey'], equals(pubA));
    });

    test('Thiết bị mới khôi phục thành công bằng mật mã -> cập nhật hồ sơ, needsKeyRecovery = false, private key nạp vào Keystore', () async {
      const uid = 'user_cross_device_2';
      const passphrase = 'MySecretPassphrase456';
      final sharedStore = FakeBackendStore();
      final api = sharedStore.clientFor(uid: uid, email: 'user2@family.vn');

      final storageDeviceA = FakeSecureStorageService();
      final authServiceDeviceA = AuthService(
        apiClient: api,
        cryptoService: cryptoService,
        secureStorage: storageDeviceA,
      );

      final profileA = await authServiceDeviceA.provisionOrLoadUserKeys(
        uid: uid,
        displayName: 'User 2',
        email: 'user2@family.vn',
      );
      final privA = await storageDeviceA.getUserPrivateKey(uid);

      final backupServiceA = KeyBackupService(
        apiClient: api,
        secureStorage: storageDeviceA,
        cryptoService: cryptoService,
      );
      await backupServiceA.createBackup(uid: uid, passphrase: passphrase);

      final storageDeviceB = FakeSecureStorageService();
      final authServiceDeviceB = AuthService(
        apiClient: api,
        cryptoService: cryptoService,
        secureStorage: storageDeviceB,
      );

      await authServiceDeviceB.provisionOrLoadUserKeys(
        uid: uid,
        displayName: 'User 2',
        email: 'user2@family.vn',
      );

      final restoredProfile =
          await authServiceDeviceB.restoreUserKeyWithPassphrase(
        passphrase: passphrase,
      );

      expect(restoredProfile.needsKeyRecovery, isFalse);
      expect(restoredProfile.hasUnrecoverableHistory, isFalse);
      expect(restoredProfile.publicKeyB64, equals(profileA.publicKeyB64));

      final privB = await storageDeviceB.getUserPrivateKey(uid);
      expect(privB, equals(privA));
    });

    test('Thiết bị mới không có bản sao lưu trên cloud -> hasUnrecoverableHistory = true, sinh khóa mới', () async {
      const uid = 'user_cross_device_no_backup';
      final sharedStore = FakeBackendStore();
      final api = sharedStore.clientFor(uid: uid, email: 'nobackup@family.vn');

      final storageDeviceA = FakeSecureStorageService();
      final authServiceDeviceA = AuthService(
        apiClient: api,
        cryptoService: cryptoService,
        secureStorage: storageDeviceA,
      );

      await authServiceDeviceA.provisionOrLoadUserKeys(
        uid: uid,
        displayName: 'User No Backup',
        email: 'nobackup@family.vn',
      );

      final storageDeviceB = FakeSecureStorageService();
      final authServiceDeviceB = AuthService(
        apiClient: api,
        cryptoService: cryptoService,
        secureStorage: storageDeviceB,
      );

      final profileB = await authServiceDeviceB.provisionOrLoadUserKeys(
        uid: uid,
        displayName: 'User No Backup',
        email: 'nobackup@family.vn',
      );

      expect(profileB.needsKeyRecovery, isFalse);
      expect(profileB.hasRemoteBackup, isFalse);
      expect(profileB.hasUnrecoverableHistory, isTrue);
      expect(await storageDeviceB.getUserPrivateKey(uid), isNotNull);
    });
  });
}
