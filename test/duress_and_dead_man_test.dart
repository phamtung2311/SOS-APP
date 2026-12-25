import 'dart:convert';

import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:geolocator/geolocator.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sos_safe_family/core/app_state.dart';
import 'package:sos_safe_family/data/services/auth_service.dart';
import 'package:sos_safe_family/data/services/backend_api_client.dart';
import 'package:sos_safe_family/data/services/biometric_service.dart';
import 'package:sos_safe_family/data/services/crypto_service.dart';
import 'package:sos_safe_family/data/services/dead_man_switch_service.dart';
import 'package:sos_safe_family/data/services/device_mdm_service.dart';
import 'package:sos_safe_family/data/services/duress_pin_service.dart';
import 'package:sos_safe_family/data/services/encrypted_local_db_service.dart';
import 'package:sos_safe_family/data/services/push_service.dart';
import 'package:sos_safe_family/data/services/secure_storage_service.dart';
import 'package:sos_safe_family/data/services/sos_audio_service.dart';

import 'helper/fake_backend_client.dart';

class _InMemoryFlutterSecureStorage extends FlutterSecureStorage {
  _InMemoryFlutterSecureStorage();

  final Map<String, String> _store = <String, String>{};

  @override
  Future<void> write({
    required String key,
    required String? value,
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) async {
    if (value == null) {
      _store.remove(key);
    } else {
      _store[key] = value;
    }
  }

  @override
  Future<String?> read({
    required String key,
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) async {
    return _store[key];
  }

  @override
  Future<void> delete({
    required String key,
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) async {
    _store.remove(key);
  }

  @override
  Future<Map<String, String>> readAll({
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) async {
    return Map<String, String>.from(_store);
  }

  @override
  Future<void> deleteAll({
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) async {
    _store.clear();
  }
}

class _RecordedCall {
  _RecordedCall(this.method, this.path, this.body);
  final String method;
  final String path;
  final Map<String, dynamic>? body;
}

class _FakeBackendApiClient implements BackendApiClient {
  final List<_RecordedCall> calls = <_RecordedCall>[];
  Map<String, dynamic>? activeTimerRecord;

  @override
  Future<Map<String, dynamic>> get(String path) async {
    calls.add(_RecordedCall('GET', path, null));
    if (path == '/api/dead-man-switches/active') {
      return <String, dynamic>{'timer': activeTimerRecord};
    }
    return <String, dynamic>{};
  }

  @override
  Future<Map<String, dynamic>> post(
    String path, [
    Map<String, dynamic>? body,
  ]) async {
    final safeBody = body ?? const <String, dynamic>{};
    calls.add(_RecordedCall('POST', path, Map<String, dynamic>.from(safeBody)));
    if (path == '/api/dead-man-switches') {
      final durationSec = (safeBody['durationSec'] as num?)?.toInt() ?? 900;
      activeTimerRecord = <String, dynamic>{
        'id': 'dms_test_1',
        'status': 'armed',
        'durationSec': durationSec,
        'gracePeriodSec': (safeBody['gracePeriodSec'] as num?)?.toInt() ?? 60,
        'expiresAt': DateTime.now()
            .add(Duration(seconds: durationSec))
            .toIso8601String(),
      };
      return <String, dynamic>{'timer': activeTimerRecord};
    }
    if (path.endsWith('/extend')) {
      final addSec = (safeBody['addSeconds'] as num?)?.toInt() ?? 900;
      final prevDuration = (activeTimerRecord?['durationSec'] as num?)?.toInt() ?? 900;
      activeTimerRecord = <String, dynamic>{
        ...?activeTimerRecord,
        'durationSec': prevDuration + addSec,
        'expiresAt': DateTime.now()
            .add(Duration(seconds: prevDuration + addSec))
            .toIso8601String(),
      };
      return <String, dynamic>{'timer': activeTimerRecord};
    }
    if (path.endsWith('/checkin')) {
      activeTimerRecord = <String, dynamic>{
        ...?activeTimerRecord,
        'status': 'checked_in',
      };
      return <String, dynamic>{'ok': true, 'timer': activeTimerRecord};
    }
    if (path.endsWith('/cancel') || path.endsWith('/duress-fake-cancel')) {
      activeTimerRecord = <String, dynamic>{
        ...?activeTimerRecord,
        'status': 'cancelled',
      };
      return <String, dynamic>{'ok': true, 'status': 'cancelled'};
    }
    return <String, dynamic>{'ok': true};
  }

  @override
  Future<Map<String, dynamic>> patch(
    String path, [
    Map<String, dynamic>? body,
  ]) async {
    final safeBody = body ?? const <String, dynamic>{};
    calls.add(_RecordedCall('PATCH', path, Map<String, dynamic>.from(safeBody)));
    if (path.endsWith('/heartbeat')) {
      return <String, dynamic>{'timer': activeTimerRecord};
    }
    return <String, dynamic>{'ok': true};
  }

  @override
  Future<Map<String, dynamic>> put(
    String path, [
    Map<String, dynamic>? body,
  ]) async {
    final safeBody = body ?? const <String, dynamic>{};
    calls.add(_RecordedCall('PUT', path, Map<String, dynamic>.from(safeBody)));
    return <String, dynamic>{'ok': true};
  }

  @override
  Future<Map<String, dynamic>> delete(String path) async {
    calls.add(_RecordedCall('DELETE', path, null));
    return <String, dynamic>{'ok': true};
  }
}

void main() {
  group('Task 3.1: Duress PIN & BiometricService', () {
    test('rejects Duress PIN equal to primary PIN, verifies normal/duress/invalid, and wipes on Remote Wipe', () async {
      final rawStorage = _InMemoryFlutterSecureStorage();
      final secureStorage = SecureStorageService(storage: rawStorage);
      final crypto = CryptoService();
      final bio = BiometricService(
        secureStorage: secureStorage,
        cryptoService: crypto,
      );

      // Must register primary PIN before Duress PIN
      await expectLater(
        () => bio.registerDuressPin('999999'),
        throwsStateError,
      );

      await bio.registerPin('123456');

      // Duress PIN MUST NOT equal primary PIN
      await expectLater(
        () => bio.registerDuressPin('123456'),
        throwsArgumentError,
      );

      await bio.registerDuressPin('987654');
      expect(await bio.hasDuressPin(), isTrue);

      // Cannot change primary PIN to match Duress PIN
      await expectLater(
        () => bio.registerPin('987654'),
        throwsArgumentError,
      );

      // Constant-time 3-way verification
      expect(
        await bio.verifyPinWithDuress('123456'),
        PinVerificationOutcome.normal,
      );
      expect(
        await bio.verifyPinWithDuress('987654'),
        PinVerificationOutcome.duress,
      );
      expect(
        await bio.verifyPinWithDuress('000000'),
        PinVerificationOutcome.invalid,
      );

      // Remote Wipe clears BOTH pin_hash_v1 and duress_pin_hash_v1 / duress_pin_salt_v1
      await secureStorage.wipeAllSensitiveData('uid_test_1');
      expect(await secureStorage.getPinHash(), isNull);
      expect(await secureStorage.getDuressPinHash(), isNull);
      expect(await secureStorage.getDuressPinSalt(), isNull);
      expect(await bio.hasDuressPin(), isFalse);
    });

    test('DuressPinService covertly dispatches SOS, covert audio, and Zero-Knowledge DURESS_SOS telemetry', () async {
      final rawStorage = _InMemoryFlutterSecureStorage();
      final secureStorage = SecureStorageService(storage: rawStorage);
      final crypto = CryptoService();
      final bio = BiometricService(
        secureStorage: secureStorage,
        cryptoService: crypto,
      );
      final fakeApi = _FakeBackendApiClient();
      final localDb = EncryptedLocalDbService(
        crypto: crypto,
        secureStorage: secureStorage,
      );
      final mdm = DeviceMdmService(
        apiClientProvider: () => fakeApi,
        secureStorage: secureStorage,
        encryptedLocalDb: localDb,
        currentUidProvider: () => 'uid_victim',
      );

      await bio.registerPin('123456');
      await bio.registerDuressPin('987654');

      String? dispatchedSosId;
      bool audioRecorded = false;
      bool resolvedCovert = false;

      final duressService = DuressPinService(
        biometricService: bio,
        deviceMdmService: mdm,
        onDispatchCovertSos: ({
          required DuressEntryPoint entryPoint,
          String? activeSosId,
          double? lat,
          double? lng,
        }) async {
          dispatchedSosId = activeSosId ?? 'sos_covert_1';
          return dispatchedSosId;
        },
        onRecordCovertAudio: (String? sosId) async {
          audioRecorded = sosId == 'sos_active_42';
        },
        onResolveCovertSos: (String? sosId) async {
          resolvedCovert = sosId == 'sos_active_42';
        },
      );

      // Victim enters Duress PIN when forced to cancel SOS
      final outcome = await duressService.evaluatePinInput(
        inputPin: '987654',
        entryPoint: DuressEntryPoint.sosCancel,
        activeSosId: 'sos_active_42',
        lat: 21.0285,
        lng: 105.8542,
      );
      expect(outcome, PinVerificationOutcome.duress);
      expect(duressService.isCovertDuressActive, isTrue);
      expect(duressService.isUiCamouflagedSosOff, isTrue);
      expect(dispatchedSosId, 'sos_active_42');

      // Allow unawaited covert audio task to complete
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(audioRecorded, isTrue);

      // Telemetry event DURESS_SOS posted with ZERO plaintext PIN or GPS coordinates
      final secCall = fakeApi.calls.firstWhere(
        (c) => c.method == 'POST' && c.path == '/api/security-events',
      );
      expect(secCall.body?['eventType'], 'DURESS_SOS');
      expect(secCall.body?['severity'], 'CRITICAL');
      final rawJson = jsonEncode(secCall.body);
      expect(rawJson.contains('987654'), isFalse);
      expect(rawJson.contains('21.0285'), isFalse);
      expect(rawJson.contains('105.8542'), isFalse);

      // Re-entering Duress PIN CANNOT disable covert mode; ONLY primary PIN can
      expect(
        await duressService.resolveCovertDuressSafely(primaryPin: '987654'),
        isFalse,
      );
      expect(duressService.isCovertDuressActive, isTrue);

      expect(
        await duressService.resolveCovertDuressSafely(primaryPin: '123456'),
        isTrue,
      );
      expect(duressService.isCovertDuressActive, isFalse);
      expect(resolvedCovert, isTrue);
    });
  });

  group('Task 3.1: DeadManSwitchService (E2EE Zero-Knowledge + Duress Cancel)', () {
    test('arms with E2EE ciphertext (zero plaintext coords/note), sends heartbeat, extends, and checks in', () async {
      final rawStorage = _InMemoryFlutterSecureStorage();
      final secureStorage = SecureStorageService(storage: rawStorage);
      final crypto = CryptoService();
      final bio = BiometricService(
        secureStorage: secureStorage,
        cryptoService: crypto,
      );
      final fakeApi = _FakeBackendApiClient();
      final duressService = DuressPinService(biometricService: bio);

      final dms = DeadManSwitchService(
        apiProvider: () => fakeApi,
        biometricService: bio,
        duressPinService: duressService,
        cryptoService: crypto,
        wrapSessionKeyForPeers: (Uint8List rawKey) async => <String, String>{
          'bob_uid': base64Encode(rawKey),
        },
      );

      const secretNote = 'Dang di xe bien so 29A-99999 ve nha';
      final armed = await dms.armTimer(
        duration: const Duration(minutes: 15),
        safetyNote: secretNote,
        lat: 21.028511,
        lng: 105.804817,
      );
      expect(armed.isArmed, isTrue);
      expect(dms.isArmed, isTrue);

      // Assert Zero-Knowledge: POST body has encryptedLocation & encryptedNote, ZERO plaintext
      final postCall = fakeApi.calls.firstWhere(
        (c) => c.method == 'POST' && c.path == '/api/dead-man-switches',
      );
      final serialized = jsonEncode(postCall.body);
      expect(postCall.body?['encryptedLocation'], isA<String>());
      expect(postCall.body?['encryptedNote'], isA<String>());
      expect(serialized.contains(secretNote), isFalse);
      expect(serialized.contains('21.028511'), isFalse);
      expect(serialized.contains('105.804817'), isFalse);

      // Heartbeat updates encryptedLocation without plaintext
      await dms.sendEncryptedHeartbeat(lat: 21.031111, lng: 105.812222);
      final hbCall = fakeApi.calls.firstWhere(
        (c) => c.method == 'PATCH' && c.path.endsWith('/heartbeat'),
      );
      final hbStr = jsonEncode(hbCall.body);
      expect(hbStr.contains('21.031111'), isFalse);
      expect(hbStr.contains('105.812222'), isFalse);

      // Extend +15 minutes
      final extended = await dms.extendTimer(const Duration(minutes: 15));
      expect(extended?.durationSec, 1800);

      // Check-in safe
      final checkOutcome = await dms.checkInSafe();
      expect(checkOutcome, PinVerificationOutcome.normal);
      expect(dms.isArmed, isFalse);

      dms.dispose();
    });

    test('cancelTimerWithPin with Duress PIN hides timer on UI and invokes duress-fake-cancel covertly', () async {
      final rawStorage = _InMemoryFlutterSecureStorage();
      final secureStorage = SecureStorageService(storage: rawStorage);
      final crypto = CryptoService();
      final bio = BiometricService(
        secureStorage: secureStorage,
        cryptoService: crypto,
      );
      final fakeApi = _FakeBackendApiClient();
      await bio.registerPin('111111');
      await bio.registerDuressPin('999999');

      final duressService = DuressPinService(biometricService: bio);
      final dms = DeadManSwitchService(
        apiProvider: () => fakeApi,
        biometricService: bio,
        duressPinService: duressService,
        cryptoService: crypto,
        locationProvider: () async => (21.0285, 105.8542),
      );
      duressService.onDispatchDeadManFakeCancel =
          dms.dispatchDuressFakeCancelToBackend;

      await dms.armTimer(duration: const Duration(minutes: 30));
      expect(dms.isArmed, isTrue);

      // Coerced victim enters Duress PIN to cancel timer
      final outcome = await dms.cancelTimerWithPin(pin: '999999');
      expect(outcome, PinVerificationOutcome.duress);
      // UI camouflaged: timer is cleared as if cancelled
      expect(dms.isArmed, isFalse);
      // Covert duress active + duress-fake-cancel called (NOT normal /cancel!)
      expect(duressService.isCovertDuressActive, isTrue);
      expect(
        fakeApi.calls.any(
          (c) => c.method == 'POST' && c.path.endsWith('/duress-fake-cancel'),
        ),
        isTrue,
      );
      expect(
        fakeApi.calls.any(
          (c) => c.method == 'POST' && c.path.endsWith('/cancel'),
        ),
        isFalse,
      );

      dms.dispose();
    });
  });

  group('R2: Dead Man Switch Server Sync, Throttled Heartbeat & No-Duplicate Expiry', () {
    setUp(() {
      TestWidgetsFlutterBinding.ensureInitialized();
      SharedPreferences.setMockInitialValues(<String, Object>{});
    });

    AppState createTestAppState({
      required FakeBackendStore store,
      required FakeBackendApiClient api,
      required SecureStorageService secureStorage,
    }) {
      final crypto = CryptoService();
      return AppState(
        authService: AuthService(
          apiClient: api,
          cryptoService: crypto,
          secureStorage: secureStorage,
        ),
        cryptoService: crypto,
        apiClient: api,
        realtimeService: store.realtime,
        secureStorage: secureStorage,
        pushService: _NoopPushService(),
        sosAudioService: SosAudioService(backend: _SilentAudioBackend()),
        batteryLevelReader: () async => 88,
      );
    }

    test('armed timer syncs from server after simulated app restart and socket reconnect', () async {
      final store = FakeBackendStore();
      const uid = 'demo_m1';
      final api1 = store.clientFor(uid: uid, email: 'm1@gmail.com');
      final storage1 = SecureStorageService(
        storage: _InMemoryFlutterSecureStorage(),
      );

      final app1 = createTestAppState(
        store: store,
        api: api1,
        secureStorage: storage1,
      );
      await app1.signInWithTestAccount(
        email: 'm1@gmail.com',
        displayName: 'Minh',
        uid: uid,
      );
      final armed = await app1.deadManSwitchService.armTimer(
        duration: const Duration(minutes: 15),
        lat: 21.0285,
        lng: 105.8542,
      );
      expect(app1.deadManSwitchService.isArmed, isTrue);
      app1.dispose();

      // Clear local cache to prove restoration comes from server `/api/dead-man-switches/active`
      SharedPreferences.setMockInitialValues(<String, Object>{});

      final api2 = store.clientFor(uid: uid, email: 'm1@gmail.com');
      final storage2 = SecureStorageService(
        storage: _InMemoryFlutterSecureStorage(),
      );
      final app2 = createTestAppState(
        store: store,
        api: api2,
        secureStorage: storage2,
      );
      await app2.signInWithTestAccount(
        email: 'm1@gmail.com',
        displayName: 'Minh',
        uid: uid,
      );
      // Allow unawaited syncActiveTimer() scheduled in _syncCurrentUserInvitationState to settle
      await Future<void>.delayed(const Duration(milliseconds: 50));

      expect(app2.deadManSwitchService.isArmed, isTrue);
      expect(app2.deadManSwitchService.activeTimer?.id, armed.id);
      expect(
        api2.recordedCalls.any(
          (c) =>
              c.method == 'GET' && c.path == '/api/dead-man-switches/active',
        ),
        isTrue,
      );

      // Socket reconnect also re-syncs server state
      api2.recordedCalls.clear();
      store.realtime.emit('socket:connected', <String, dynamic>{});
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(
        api2.recordedCalls.any(
          (c) =>
              c.method == 'GET' && c.path == '/api/dead-man-switches/active',
        ),
        isTrue,
      );

      app2.dispose();
    });

    test('throttled encrypted heartbeat updates location while armed without extending expiresAt', () async {
      final store = FakeBackendStore();
      var currentNow = DateTime.utc(2026, 12, 24, 10, 0, 0);
      store.nowProvider = () => currentNow;

      final api = store.clientFor(uid: 'user_hb', email: 'hb@gmail.com');
      final storage = SecureStorageService(
        storage: _InMemoryFlutterSecureStorage(),
      );
      final crypto = CryptoService();
      final bio = BiometricService(
        secureStorage: storage,
        cryptoService: crypto,
      );
      final duress = DuressPinService(biometricService: bio);

      final dms = DeadManSwitchService(
        apiProvider: () => api,
        biometricService: bio,
        duressPinService: duress,
        cryptoService: crypto,
        clock: () => currentNow,
        wrapSessionKeyForPeers: (Uint8List key) async => <String, String>{
          'parent_1': base64Encode(key),
        },
      );

      final armed = await dms.armTimer(
        duration: const Duration(minutes: 10),
        lat: 21.02850,
        lng: 105.85420,
      );
      final originalExpiresAt = armed.expiresAt;
      final initialCipherLoc =
          store.deadManSwitches[armed.id]?['encryptedLocation'];

      // Within 60s and < 50m movement -> throttled (no PATCH sent)
      currentNow = currentNow.add(const Duration(seconds: 20));
      final sentTooSoon = await dms.sendEncryptedHeartbeatIfNeeded(
        lat: 21.02855,
        lng: 105.85425,
      );
      expect(sentTooSoon, isFalse);
      expect(
        api.recordedCalls.where((c) => c.method == 'PATCH').length,
        0,
      );

      // Move >= 50m (~110m north) before 60s -> allowed immediately
      currentNow = currentNow.add(const Duration(seconds: 5));
      final sentOnMove = await dms.sendEncryptedHeartbeatIfNeeded(
        lat: 21.02950,
        lng: 105.85420,
      );
      expect(sentOnMove, isTrue);
      expect(
        api.recordedCalls.where((c) => c.method == 'PATCH').length,
        1,
      );
      expect(
        store.deadManSwitches[armed.id]?['encryptedLocation'],
        isNot(equals(initialCipherLoc)),
      );
      expect(store.deadManSwitches[armed.id]?['lastHeartbeatAt'], isNotNull);
      // expiresAt MUST NOT be extended by heartbeat
      expect(dms.activeTimer?.expiresAt, originalExpiresAt);
      expect(
        DateTime.parse(
          store.deadManSwitches[armed.id]!['expiresAt'] as String,
        ),
        originalExpiresAt,
      );

      // Stationary for >= 60s -> allowed by time threshold
      currentNow = currentNow.add(const Duration(seconds: 61));
      final sentOnInterval = await dms.sendEncryptedHeartbeatIfNeeded(
        lat: 21.02950,
        lng: 105.85420,
      );
      expect(sentOnInterval, isTrue);
      expect(
        api.recordedCalls.where((c) => c.method == 'PATCH').length,
        2,
      );
      expect(dms.activeTimer?.expiresAt, originalExpiresAt);

      // Also verify AppState.updatePosition forwards throttled heartbeat when armed
      final appState = createTestAppState(
        store: store,
        api: api,
        secureStorage: storage,
      );
      await appState.signInWithTestAccount(
        email: 'hb@gmail.com',
        displayName: 'HB',
        uid: 'user_hb',
      );
      await Future<void>.delayed(const Duration(milliseconds: 30));
      currentNow = currentNow.add(const Duration(seconds: 65));
      appState.updatePosition(
        Position(
          latitude: 21.03100,
          longitude: 105.85500,
          timestamp: currentNow,
          accuracy: 5,
          altitude: 0,
          altitudeAccuracy: 0,
          heading: 0,
          headingAccuracy: 0,
          speed: 0,
          speedAccuracy: 0,
        ),
      );
      await Future<void>.delayed(const Duration(milliseconds: 40));
      expect(
        api.recordedCalls.where(
          (c) => c.method == 'PATCH' && c.path.endsWith('/heartbeat'),
        ),
        isNotEmpty,
      );

      appState.dispose();
      dms.dispose();
    });

    test('local expiry when online syncs server state and NEVER fires duplicate POST /api/sos-events', () async {
      final store = FakeBackendStore();
      var currentNow = DateTime.utc(2026, 12, 24, 10, 0, 0);
      store.nowProvider = () => currentNow;

      final api = store.clientFor(uid: 'user_exp', email: 'exp@gmail.com');
      final storage = SecureStorageService(
        storage: _InMemoryFlutterSecureStorage(),
      );
      final crypto = CryptoService();
      final bio = BiometricService(
        secureStorage: storage,
        cryptoService: crypto,
      );
      final duress = DuressPinService(biometricService: bio);

      var offlineFallbackInvoked = false;
      final dms = DeadManSwitchService(
        apiProvider: () => api,
        biometricService: bio,
        duressPinService: duress,
        cryptoService: crypto,
        clock: () => currentNow,
        isOfflineSmsEnabled: () => false,
        onOfflineSmsFallback: (_) async {
          offlineFallbackInvoked = true;
        },
      );

      final armed = await dms.armTimer(
        duration: const Duration(minutes: 5),
        lat: 21.0285,
        lng: 105.8542,
      );

      // Case 1: Device clock skewed ahead of server (server says still 45s remaining)
      currentNow = armed.expiresAt.add(const Duration(seconds: 5));
      store.nowProvider = () =>
          armed.expiresAt.subtract(const Duration(seconds: 45));
      await dms.handleServerBackedExpiry(armed);
      expect(dms.isArmed, isTrue);
      expect(
        dms.remainingDuration.inSeconds,
        closeTo(45, 2),
      );
      expect(
        api.recordedCalls.any(
          (c) => c.method == 'POST' && c.path == '/api/sos-events',
        ),
        isFalse,
      );

      // Case 2: Server watchdog already triggered the authoritative SOS
      store.nowProvider = () => armed.expiresAt.add(const Duration(seconds: 5));
      final swept = store.sweepExpiredDeadManSwitches();
      expect(swept.length, 1);
      expect(store.sosEvents.length, 1);

      api.recordedCalls.clear();
      await dms.handleServerBackedExpiry(armed);

      // Synced `/active` & `/sos-events`, cleared local armed timer, ZERO duplicate POST /api/sos-events
      expect(dms.isArmed, isFalse);
      expect(store.sosEvents.length, 1);
      expect(
        api.recordedCalls.any(
          (c) =>
              c.method == 'GET' && c.path == '/api/dead-man-switches/active',
        ),
        isTrue,
      );
      expect(
        api.recordedCalls.any(
          (c) => c.method == 'GET' && c.path == '/api/sos-events',
        ),
        isTrue,
      );
      expect(
        api.recordedCalls.any(
          (c) => c.method == 'POST' && c.path == '/api/sos-events',
        ),
        isFalse,
      );
      expect(offlineFallbackInvoked, isFalse);

      // Case 3: Offline local expiry NEVER posts/queues POST /api/sos-events and keeps default-OFF SMS disabled
      await dms.armTimer(duration: const Duration(minutes: 5));
      api.simulateOffline = true;
      api.recordedCalls.clear();
      await dms.handleServerBackedExpiry(dms.activeTimer!);
      expect(
        api.recordedCalls.any(
          (c) => c.method == 'POST' && c.path == '/api/sos-events',
        ),
        isFalse,
      );
      expect(offlineFallbackInvoked, isFalse);

      dms.dispose();
    });

    test('FakeBackendApiClient returns serverNow on arm, active, and extend, and DeadManSwitchService compensates clock skew', () async {
      final store = FakeBackendStore();
      final serverNow = DateTime.utc(2026, 12, 24, 10, 0, 0);
      var deviceNow = serverNow.add(const Duration(minutes: 10));
      store.nowProvider = () => serverNow;

      final api = store.clientFor(uid: 'user_skew', email: 'skew@gmail.com');

      // Verify raw FakeBackendApiClient responses include serverNow on arm, active, and extend
      final armedResp = await api.post('/api/dead-man-switches', <String, dynamic>{
        'durationSec': 300,
        'gracePeriodSec': 60,
        'recipientKeys': <String, String>{},
      });
      expect(armedResp['serverNow'], serverNow.toIso8601String());
      final timerId = (armedResp['timer'] as Map)['id'] as String;

      final activeResp = await api.get('/api/dead-man-switches/active');
      expect(activeResp['serverNow'], serverNow.toIso8601String());

      final extendResp = await api.post(
        '/api/dead-man-switches/$timerId/extend',
        <String, dynamic>{'addSeconds': 300},
      );
      expect(extendResp['serverNow'], serverNow.toIso8601String());

      await api.post('/api/dead-man-switches/$timerId/cancel', <String, dynamic>{});

      // Verify DeadManSwitchService compensates +10m device clock skew on arm, syncActiveTimer, and extend
      final storage = SecureStorageService(
        storage: _InMemoryFlutterSecureStorage(),
      );
      final crypto = CryptoService();
      final bio = BiometricService(
        secureStorage: storage,
        cryptoService: crypto,
      );
      final duress = DuressPinService(biometricService: bio);
      final dms = DeadManSwitchService(
        apiProvider: () => api,
        biometricService: bio,
        duressPinService: duress,
        cryptoService: crypto,
        clock: () => deviceNow,
      );

      await dms.armTimer(duration: const Duration(minutes: 5));
      expect(dms.remainingDuration.inSeconds, closeTo(300, 2));

      await dms.syncActiveTimer();
      expect(dms.remainingDuration.inSeconds, closeTo(300, 2));

      await dms.extendTimer(const Duration(minutes: 5));
      expect(dms.remainingDuration.inSeconds, closeTo(600, 2));

      dms.dispose();
    });
  });
}

class _NoopPushService extends PushService {
  @override
  Future<void> initialize({
    required String? currentUserUid,
    void Function(RemoteMessage message)? onForegroundMessage,
    void Function(RemoteMessage message)? onMessageOpenedApp,
  }) async {}

  @override
  void dispose() {}
}

class _SilentAudioBackend implements SosAudioHardwareBackend {
  @override
  Future<bool> playAudio(Uint8List bytes) async => true;

  @override
  void setOnPlaybackCompleted(VoidCallback? callback) {}

  @override
  Future<bool> startRecording({required int maxSeconds}) async => false;

  @override
  Future<void> stopAudio() async {}

  @override
  Future<Uint8List?> stopRecording() async => null;
}
