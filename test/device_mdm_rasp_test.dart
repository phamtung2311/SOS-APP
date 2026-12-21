import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:geolocator/geolocator.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sos_safe_family/core/app_state.dart';
import 'package:sos_safe_family/data/models/sos_event.dart';
import 'package:sos_safe_family/data/services/auth_service.dart';
import 'package:sos_safe_family/data/services/backend_api_client.dart';
import 'package:sos_safe_family/data/services/biometric_service.dart';
import 'package:sos_safe_family/data/services/crypto_service.dart';
import 'package:sos_safe_family/data/services/device_mdm_service.dart';
import 'package:sos_safe_family/data/services/encrypted_local_db_service.dart';
import 'package:sos_safe_family/data/services/native_security_service.dart';
import 'package:sos_safe_family/data/services/secure_storage_service.dart';
import 'helper/fake_backend_client.dart';
import 'helper/mock_services.dart';

class _RecordingMdmApiClient implements BackendApiClient {
  final List<Map<String, dynamic>> requests = <Map<String, dynamic>>[];
  List<Map<String, dynamic>> pendingCommands = <Map<String, dynamic>>[];
  bool simulateAccountLocked = false;

  @override
  Future<Map<String, dynamic>> get(String path) async {
    requests.add(<String, dynamic>{'method': 'GET', 'path': path});
    if (simulateAccountLocked) {
      throw const AccountLockedException(
        403,
        'Account has been locked by administrator',
        code: 'ACCOUNT_LOCKED',
      );
    }
    if (path.startsWith('/api/devices/commands/pending')) {
      return <String, dynamic>{'commands': pendingCommands};
    }
    return <String, dynamic>{};
  }

  @override
  Future<Map<String, dynamic>> post(
    String path, [
    Map<String, dynamic>? body,
  ]) async {
    requests.add(<String, dynamic>{
      'method': 'POST',
      'path': path,
      'body': body == null ? null : Map<String, dynamic>.from(body),
    });
    if (simulateAccountLocked) {
      throw const AccountLockedException(
        403,
        'Account has been locked by administrator',
        code: 'ACCOUNT_LOCKED',
      );
    }
    return <String, dynamic>{'ok': true};
  }

  @override
  Future<Map<String, dynamic>> put(
    String path, [
    Map<String, dynamic>? body,
  ]) async => <String, dynamic>{'ok': true};

  @override
  Future<Map<String, dynamic>> patch(
    String path, [
    Map<String, dynamic>? body,
  ]) async => <String, dynamic>{'ok': true};

  @override
  Future<void> delete(String path) async {}
}

class _StubNativeSecurityService extends NativeSecurityService {
  const _StubNativeSecurityService({
    required this.report,
  });

  final DeviceIntegrityReport report;

  @override
  Future<DeviceIntegrityReport> checkDeviceIntegrityReport({
    String? expectedApkSha256Override,
  }) async => report;

  @override
  Future<DeviceInfo> getDeviceInfo() async => const DeviceInfo(
        deviceModel: 'Pixel 9 Pro',
        manufacturer: 'Google',
        osVersion: '15',
        sdkInt: 35,
      );
}

class _InMemoryKeyValueStorage extends SecureStorageService {
  final Map<String, String> store = <String, String>{};

  @override
  Future<String?> getDeviceId() async => store['device_id_v1'];

  @override
  Future<String> getOrCreateDeviceId() async {
    return store.putIfAbsent('device_id_v1', () => 'dev-uuid-fixed-0001');
  }

  @override
  Future<void> saveUserPrivateKey(String uid, String privateKeyBase64) async {
    store['x25519_priv_$uid'] = privateKeyBase64;
  }

  @override
  Future<String?> getUserPrivateKey(String uid) async =>
      store['x25519_priv_$uid'];

  @override
  Future<void> saveUserPublicKey(String uid, String publicKeyBase64) async {
    store['x25519_pub_$uid'] = publicKeyBase64;
  }

  @override
  Future<String?> getUserPublicKey(String uid) async =>
      store['x25519_pub_$uid'];

  @override
  Future<void> savePrivateKey(String privateKeyBase64) async {
    store['private_key'] = privateKeyBase64;
  }

  @override
  Future<String?> getPrivateKey() async => store['private_key'];

  @override
  Future<void> saveLocalDbKey(String base64Key) async {
    store['local_db_dek_v1'] = base64Key;
  }

  @override
  Future<String?> getLocalDbKey() async => store['local_db_dek_v1'];

  @override
  Future<void> savePinHash(String hash) async {
    store['pin_hash_v1'] = hash;
  }

  @override
  Future<String?> getPinHash() async => store['pin_hash_v1'];

  @override
  Future<int> getPinFailedAttempts() async =>
      int.tryParse(store['pin_failed_attempts'] ?? '') ?? 0;

  @override
  Future<void> savePinFailedAttempts(int count) async {
    store['pin_failed_attempts'] = count.toString();
  }

  @override
  Future<DateTime?> getPinLockoutUntil() async {
    final raw = store['pin_lockout_until'];
    return raw == null ? null : DateTime.tryParse(raw);
  }

  @override
  Future<void> savePinLockoutUntil(DateTime? time) async {
    if (time == null) {
      store.remove('pin_lockout_until');
    } else {
      store['pin_lockout_until'] = time.toIso8601String();
    }
  }

  @override
  Future<void> clearPinLockout() async {
    store.remove('pin_failed_attempts');
    store.remove('pin_lockout_until');
  }

  @override
  Future<void> saveVerifiedPeerFingerprint(
    String peerUid,
    String fingerprint,
  ) async {
    store['verified_fp_$peerUid'] = fingerprint;
  }

  @override
  Future<String?> getVerifiedPeerFingerprint(String peerUid) async =>
      store['verified_fp_$peerUid'];

  @override
  Future<void> wipeAllSensitiveData(String uid) async {
    store.remove('x25519_priv_$uid');
    store.remove('x25519_pub_$uid');
    store.remove('private_key');
    store.remove('local_db_dek_v1');
    store.remove('pin_hash_v1');
    store.remove('pin_failed_attempts');
    store.remove('pin_lockout_until');
    store.remove('last_biometric_auth_time');
    store.removeWhere((k, _) => k.startsWith('verified_fp_'));
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Task 1.2 — RASP DeviceIntegrityReport & NativeSecurityService', () {
    test('DeviceIntegrityReport parses Frida/Root/Debugger/Tamper/Emulator flags accurately', () {
      final report = DeviceIntegrityReport.fromMap(<String, dynamic>{
        'rooted': true,
        'frida': true,
        'debugger': true,
        'tampered': true,
        'emulator': false,
        'apkSignatureSha256': 'AABBCCDD',
        'deviceModel': 'Google Pixel 9',
        'osVersion': 'Android 15 (API 35)',
      });

      expect(report.rooted, isTrue);
      expect(report.frida, isTrue);
      expect(report.debugger, isTrue);
      expect(report.tampered, isTrue);
      expect(report.emulator, isFalse);
      expect(report.isCompromised, isTrue);
      expect(report.apkSignatureSha256, equals('AABBCCDD'));
      expect(report.toRaspFlags(), equals(<String, bool>{
        'rooted': true,
        'frida': true,
        'debugger': true,
        'tampered': true,
        'emulator': false,
      }));
    });

    test('NativeSecurityService parses MethodChannel Map response and falls back safely', () async {
      const channel = MethodChannel('vn.atbm.sos/security_test');
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (MethodCall call) async {
        if (call.method == 'checkDeviceIntegrity') {
          return <String, dynamic>{
            'rooted': false,
            'frida': true,
            'debugger': false,
            'tampered': true,
            'emulator': true,
            'apkSignatureSha256': 'DEADBEEF',
            'deviceModel': 'Emulator X',
            'osVersion': 'Android 14 (API 34)',
          };
        }
        if (call.method == 'getDeviceInfo') {
          return <String, dynamic>{
            'deviceModel': 'Pixel 8',
            'manufacturer': 'Google',
            'osVersion': '14',
            'sdkInt': 34,
          };
        }
        return null;
      });
      addTearDown(() {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, null);
      });

      const native = NativeSecurityService(channel: channel);
      final report = await native.checkDeviceIntegrityReport();
      final info = await native.getDeviceInfo();

      expect(report.frida, isTrue);
      expect(report.tampered, isTrue);
      expect(report.isCompromised, isTrue);
      expect(info.displayName, equals('Google Pixel 8'));
      expect(info.sdkInt, equals(34));
    });
  });

  group('Task 1.2 — DeviceMdmService (Register, Telemetry, Remote Wipe & Account Lock)', () {
    test('registerCurrentDevice sends exact backend contract with RASP flags', () async {
      final api = _RecordingMdmApiClient();
      final storage = _InMemoryKeyValueStorage();
      final localDb = EncryptedLocalDbService(
        backend: InMemoryEncryptedDbBackend(),
        fixedKeyForTesting: Uint8List.fromList(List<int>.generate(32, (i) => i)),
      );
      final mdm = DeviceMdmService(
        apiClientProvider: () => api,
        secureStorage: storage,
        encryptedLocalDb: localDb,
        nativeSecurity: const _StubNativeSecurityService(
          report: DeviceIntegrityReport(
            rooted: true,
            frida: true,
            debugger: false,
            tampered: false,
            emulator: false,
            deviceModel: 'Google Pixel 9 Pro',
          ),
        ),
        currentUidProvider: () => 'AliceUidMdm00000000001',
        publicKeyFingerprintProvider: () => '11:22:33:44:55:66:77:88',
      );

      await mdm.registerCurrentDevice();

      final regReq = api.requests.singleWhere(
        (r) => r['method'] == 'POST' && r['path'] == '/api/devices/register',
      );
      final body = regReq['body'] as Map<String, dynamic>;
      expect(body['deviceId'], equals('dev-uuid-fixed-0001'));
      expect(body['deviceName'], equals('Google Pixel 9 Pro'));
      expect(body['publicKeyFingerprint'], equals('11:22:33:44:55:66:77:88'));
      expect(body['isRooted'], isTrue);
      expect(body['raspFlags'], equals(<String, bool>{
        'rooted': true,
        'frida': true,
        'debugger': false,
        'tampered': false,
        'emulator': false,
      }));
    });

    test('REMOTE_WIPE clears SecureStorage, wipes SQLite owner data, clears nicknames, sends ACK, and triggers forced logout', () async {
      SharedPreferences.setMockInitialValues(<String, Object>{
        'member_nickname_bob': 'Anh Bob',
        'other_pref_key': 'keep_me',
      });
      final prefs = await SharedPreferences.getInstance();

      const uid = 'BobUidWipe000000000002';
      final api = _RecordingMdmApiClient()
        ..pendingCommands = <Map<String, dynamic>>[
          <String, dynamic>{
            'commandId': 'cmd-wipe-001',
            'targetUid': uid,
            'targetDeviceId': 'dev-uuid-fixed-0001',
            'commandType': 'REMOTE_WIPE',
            'status': 'pending',
            'reason': 'Lost phone remote wipe',
          },
        ];

      final storage = _InMemoryKeyValueStorage();
      await storage.getOrCreateDeviceId();
      await storage.saveUserPrivateKey(uid, 'secret-priv-b64');
      await storage.saveUserPublicKey(uid, 'secret-pub-b64');
      await storage.saveLocalDbKey('dek-b64');
      await storage.savePinHash('salt:hash');
      await storage.saveVerifiedPeerFingerprint('peer1', 'AA:BB:CC');

      final dbBackend = InMemoryEncryptedDbBackend();
      final localDb = EncryptedLocalDbService(
        backend: dbBackend,
        fixedKeyForTesting: Uint8List.fromList(List<int>.generate(32, (i) => i + 5)),
      );
      await localDb.saveSosEvent(
        ownerUid: uid,
        event: SosEvent(
          sosId: 'sos-wipe-test',
          senderName: 'Bob',
          lat: 21.0285,
          lng: 105.8542,
          isMocked: false,
          timestamp: DateTime.now(),
        ),
      );
      await localDb.appendSecurityLog(
        ownerUid: uid,
        logId: 'log-1',
        message: 'Sensitive audit entry',
      );
      expect((await localDb.loadSosHistory(uid)).length, equals(1));
      expect((await localDb.loadSecurityLogs(uid)).length, equals(1));

      String? logoutReason;
      final mdm = DeviceMdmService(
        apiClientProvider: () => api,
        secureStorage: storage,
        encryptedLocalDb: localDb,
        prefsProvider: () async => prefs,
        currentUidProvider: () => uid,
        onForceWipeLogout: (reason) async {
          logoutReason = reason;
        },
      );

      final executed = await mdm.syncAndExecutePendingCommands();
      expect(executed, equals(1));

      // 1) SQLite owner data wiped completely
      expect(await localDb.loadSosHistory(uid), isEmpty);
      expect(await localDb.loadSecurityLogs(uid), isEmpty);

      // 2) SecureStorage sensitive keys wiped while device_id_v1 kept for ACK
      expect(await storage.getUserPrivateKey(uid), isNull);
      expect(await storage.getUserPublicKey(uid), isNull);
      expect(await storage.getLocalDbKey(), isNull);
      expect(await storage.getPinHash(), isNull);
      expect(await storage.getVerifiedPeerFingerprint('peer1'), isNull);
      expect(await storage.getDeviceId(), equals('dev-uuid-fixed-0001'));

      // 3) SharedPreferences nicknames removed
      expect(prefs.getString('member_nickname_bob'), isNull);
      expect(prefs.getString('other_pref_key'), equals('keep_me'));

      // 4) ACK posted with deviceId
      final ackReq = api.requests.singleWhere(
        (r) =>
            r['method'] == 'POST' &&
            r['path'] == '/api/devices/commands/cmd-wipe-001/ack',
      );
      expect((ackReq['body'] as Map<String, dynamic>)['deviceId'],
          equals('dev-uuid-fixed-0001'));

      // 5) Forced logout callback invoked with reason
      expect(logoutReason, equals('Lost phone remote wipe'));
    });

    test('reportSecurityEvent strips sensitive Zero-Knowledge keys, throttles FAKE_GPS, and persists encrypted_security_logs', () async {
      const uid = 'AliceUidTelemetry00001';
      DateTime fakeNow = DateTime(2026, 12, 16, 23, 0, 0);
      final api = _RecordingMdmApiClient();
      final storage = _InMemoryKeyValueStorage();
      final dbBackend = InMemoryEncryptedDbBackend();
      final localDb = EncryptedLocalDbService(
        backend: dbBackend,
        fixedKeyForTesting: Uint8List.fromList(List<int>.generate(32, (i) => i + 9)),
      );

      final mdm = DeviceMdmService(
        apiClientProvider: () => api,
        secureStorage: storage,
        encryptedLocalDb: localDb,
        currentUidProvider: () => uid,
        clock: () => fakeNow,
      );

      final sent1 = await mdm.reportSecurityEvent(
        eventType: 'FAKE_GPS',
        severity: 'HIGH',
        metadata: <String, dynamic>{
          'source': 'geolocator',
          'lat': 21.0285,
          'lng': 105.8542,
          'plaintext': 'secret chat text',
          'nested': <String, dynamic>{
            'privateKey': 'NEVER_SEND',
            'safeFlag': true,
          },
        },
      );
      expect(sent1, isTrue);

      // Verify API request had all sensitive keys stripped
      final secReq = api.requests.singleWhere(
        (r) => r['method'] == 'POST' && r['path'] == '/api/security-events',
      );
      final body = secReq['body'] as Map<String, dynamic>;
      final meta = body['metadata'] as Map<String, dynamic>;
      expect(meta['source'], equals('geolocator'));
      expect(meta.containsKey('lat'), isFalse);
      expect(meta.containsKey('lng'), isFalse);
      expect(meta.containsKey('plaintext'), isFalse);
      expect((meta['nested'] as Map<String, dynamic>).containsKey('privateKey'), isFalse);
      expect((meta['nested'] as Map<String, dynamic>)['safeFlag'], isTrue);

      // Verify persisted encrypted in SQLite `encrypted_security_logs`
      final logs = await localDb.loadSecurityLogs(uid);
      expect(logs.length, equals(1));
      expect(logs.first, contains('FAKE_GPS'));

      // Throttle: second FAKE_GPS within 5 minutes is suppressed
      fakeNow = fakeNow.add(const Duration(minutes: 2));
      final sent2 = await mdm.reportSecurityEvent(
        eventType: 'FAKE_GPS',
        severity: 'HIGH',
      );
      expect(sent2, isFalse);

      // After 5 minutes throttle window passes -> allowed again
      fakeNow = fakeNow.add(const Duration(minutes: 4));
      final sent3 = await mdm.reportSecurityEvent(
        eventType: 'FAKE_GPS',
        severity: 'HIGH',
      );
      expect(sent3, isTrue);
    });

    test('403 ACCOUNT_LOCKED triggers onAccountLockedLogout callback', () async {
      final api = _RecordingMdmApiClient()..simulateAccountLocked = true;
      final storage = _InMemoryKeyValueStorage();
      final localDb = EncryptedLocalDbService(
        backend: InMemoryEncryptedDbBackend(),
        fixedKeyForTesting: Uint8List.fromList(List<int>.generate(32, (i) => i + 2)),
      );

      String? lockedNotice;
      final mdm = DeviceMdmService(
        apiClientProvider: () => api,
        secureStorage: storage,
        encryptedLocalDb: localDb,
        currentUidProvider: () => 'LockedUid000000000001',
        onAccountLockedLogout: (reason) async {
          lockedNotice = reason;
        },
      );

      await mdm.registerCurrentDevice();
      expect(lockedNotice, contains('locked'));
    });
  });

  group('Task 1.2 — Fail-Closed E2EE, SQLite Persistence & Telemetry Hooks', () {
    test('Fail-Closed: AppState rejects missing peer Public Key without falling back to demo/room key', () async {
      final store = FakeBackendStore();
      final crypto = CryptoService();
      final storage = FakeSecureStorageService();
      const myUid = 'AliceFailClosed0000001';
      const missingPeerUid = 'PeerMissingKey00000002';

      final myKp = await crypto.generateKeyPairX25519();
      await storage.saveUserPrivateKey(myUid, await crypto.exportPrivateKey(myKp));
      await storage.saveUserPublicKey(myUid, await crypto.exportPublicKey(myKp));

      final api = store.clientFor(uid: myUid, email: 'alice@test.vn');
      final appState = AppState(
        authService: AuthService(
          apiClient: api,
          cryptoService: crypto,
          secureStorage: storage,
        ),
        cryptoService: crypto,
        secureStorage: storage,
        apiClient: api,
        realtimeService: store.realtime,
      );
      addTearDown(appState.dispose);
      await appState.signInWithTestAccount(
        uid: myUid,
        email: 'alice@test.vn',
        displayName: 'Alice',
      );

      // SOS / Location session key must throw MissingPeerPublicKeyException
      await expectLater(
        () => appState.resolveSosSessionKeyWithMode(targetUid: missingPeerUid),
        throwsA(isA<MissingPeerPublicKeyException>()),
      );

      // Chat session key must throw MissingPeerPublicKeyException
      await expectLater(
        () => appState.resolveChatKeyForPeerWithMode(
          peerUid: missingPeerUid,
          chatId: 'chat_${myUid}_$missingPeerUid',
        ),
        throwsA(isA<MissingPeerPublicKeyException>()),
      );

      // Ensure no legacy global demo key string is returned
      expect(appState.getCircleRoomId(), isNot(equals('sos_safe_family_global_demo_key')));
    });

    test('AppState persists audit logs and location snapshots to encrypted SQLite and reloads offline', () async {
      final dbBackend = InMemoryEncryptedDbBackend();
      final fixedKey = Uint8List.fromList(List<int>.generate(32, (i) => i + 11));
      final localDb = EncryptedLocalDbService(
        backend: dbBackend,
        fixedKeyForTesting: fixedKey,
      );
      const uid = 'PersistUid000000000001';

      final store = FakeBackendStore();
      final api = store.clientFor(uid: uid, email: 'persist@test.vn');
      final storage = FakeSecureStorageService();

      final state1 = AppState(
        authService: AuthService(apiClient: api, secureStorage: storage),
        secureStorage: storage,
        apiClient: api,
        realtimeService: store.realtime,
        encryptedLocalDb: localDb,
      );
      addTearDown(state1.dispose);
      await state1.signInWithTestAccount(
        uid: uid,
        email: 'persist@test.vn',
        displayName: 'Persist User',
      );

      state1.addAuditLog('23:10 - Kiểm tra bảo mật bền vững SQLite');
      state1.updatePosition(
        Position(
          latitude: 21.0285,
          longitude: 105.8542,
          timestamp: DateTime.now(),
          accuracy: 5,
          altitude: 10,
          altitudeAccuracy: 1,
          heading: 0,
          headingAccuracy: 1,
          speed: 0,
          speedAccuracy: 0,
          isMocked: false,
        ),
      );
      await Future<void>.delayed(const Duration(milliseconds: 50));

      // Khởi tạo AppState mới dùng chung backend SQLite (mô phỏng mở lại app offline)
      final state2 = AppState(
        authService: AuthService(apiClient: api, secureStorage: storage),
        secureStorage: storage,
        apiClient: api,
        realtimeService: store.realtime,
        encryptedLocalDb: EncryptedLocalDbService(
          backend: dbBackend,
          fixedKeyForTesting: fixedKey,
        ),
      );
      addTearDown(state2.dispose);
      await state2.signInWithTestAccount(
        uid: uid,
        email: 'persist@test.vn',
        displayName: 'Persist User',
      );
      await state2.loadLocalEncryptedCaches();

      expect(
        state2.auditLogs,
        contains('23:10 - Kiểm tra bảo mật bền vững SQLite'),
      );
      expect(state2.currentLocation, isNotNull);
      expect(state2.currentLocation!.latitude, closeTo(21.0285, 0.0001));
      expect(state2.currentLocation!.longitude, closeTo(105.8542, 0.0001));
    });

    test('BiometricService triggers onBruteForceLockout callback after 5 failed PIN attempts', () async {
      final storage = _InMemoryKeyValueStorage();
      int? reportedAttempts;
      final biometric = BiometricService(
        secureStorage: storage,
        onBruteForceLockout: (attempts) {
          reportedAttempts = attempts;
        },
      );
      await biometric.registerPin('123456');
      await biometric.lock();

      for (var i = 0; i < 5; i++) {
        final ok = await biometric.verifyPin('000000');
        expect(ok, isFalse);
      }

      expect(reportedAttempts, equals(5));
      expect(await biometric.isPinLockedOut(), isTrue);
    });
  });
}
