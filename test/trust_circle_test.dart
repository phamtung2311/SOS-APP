import 'dart:typed_data';

import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sos_safe_family/core/app_state.dart';
import 'package:sos_safe_family/data/services/auth_service.dart';
import 'package:sos_safe_family/data/services/backend_api_client.dart';
import 'package:sos_safe_family/data/services/crypto_service.dart';
import 'package:sos_safe_family/data/services/external_sos_trigger_service.dart';
import 'package:sos_safe_family/data/services/push_service.dart';
import 'package:sos_safe_family/data/services/secure_storage_service.dart';
import 'package:sos_safe_family/data/services/sos_audio_service.dart';
import 'package:sos_safe_family/data/services/trust_circle_service.dart';
import 'package:sos_safe_family/presentation/screens/trust_circle_screen.dart';

import 'helper/fake_backend_client.dart';

class _InMemoryFlutterSecureStorage extends FlutterSecureStorage {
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
  }) async => _store[key];

  @override
  Future<void> delete({
    required String key,
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) async => _store.remove(key);

  @override
  Future<Map<String, String>> readAll({
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) async => Map<String, String>.from(_store);

  @override
  Future<void> deleteAll({
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) async => _store.clear();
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

class _NoopExternalTriggerTransport implements ExternalTriggerTransport {
  @override
  Future<bool> configureBluetoothTrigger({
    required bool enabled,
    required bool hidTriplePressEnabled,
    String? bleDeviceAddress,
    String? bleCharacteristicUuid,
  }) async => true;

  @override
  Future<bool> configureWearableMirror({required bool enabled}) async => true;

  @override
  Future<List<ExternalSosTriggerEvent>> consumePendingTriggers() async =>
      const [];

  @override
  Future<ExternalTriggerCapabilities> getTriggerCapabilities() async =>
      const ExternalTriggerCapabilities(
        supportsWidget: false,
        supportsQuickTile: false,
        supportsBleKeyfob: false,
        supportsWearable: false,
        bluetoothPermissionsGranted: false,
        isTileSupported: false,
      );

  @override
  Stream<ExternalSosTriggerEvent> get triggerEvents => const Stream.empty();

  @override
  Future<bool> requestPinWidget() async => false;

  @override
  Future<bool> requestBluetoothPermissions() async => false;

  @override
  Future<bool> simulateExternalTrigger({required String source}) async => true;
}

Future<AppState> _buildAppState({
  required FakeBackendStore store,
  required String uid,
  required String email,
  required String displayName,
  DateTime Function()? clock,
}) async {
  final api = store.clientFor(uid: uid, email: email);
  final storage = SecureStorageService(
    storage: _InMemoryFlutterSecureStorage(),
  );
  final crypto = CryptoService();
  final auth = AuthService(
    secureStorage: storage,
    cryptoService: crypto,
    apiClient: api,
  );
  final trustCircleService = TrustCircleService(
    apiProvider: () => api,
    secureStorage: storage,
    cryptoService: crypto,
    currentUidProvider: () => uid,
    clock: clock,
  );
  final appState = AppState(
    secureStorage: storage,
    cryptoService: crypto,
    authService: auth,
    apiClient: api,
    realtimeService: store.realtime,
    pushService: _NoopPushService(),
    sosAudioService: SosAudioService(backend: _SilentAudioBackend()),
    externalSosTriggerService: ExternalSosTriggerService(
      transport: _NoopExternalTriggerTransport(),
    ),
    trustCircleService: trustCircleService,
    enableTrustCircle: true,
    batteryLevelReader: () async => 92,
  );
  await appState.signInWithTestAccount(
    email: email,
    displayName: displayName,
    uid: uid,
  );
  return appState;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  group('R4.5: Trust Circle Auto-Expiring SOS-Only Grant', () {
    test('non-family neighbor accepts, decrypts active SOS via X25519, and loses access on expiry or resolution', () async {
      var now = DateTime.utc(2026, 12, 24, 12, 0, 0);
      final store = FakeBackendStore()..nowProvider = () => now;

      final ownerState = await _buildAppState(
        store: store,
        uid: 'owner_trust_uid1',
        email: 'owner@example.com',
        displayName: 'Chị Lan',
        clock: () => now,
      );
      final neighborState = await _buildAppState(
        store: store,
        uid: 'neighbor_trust_uid1',
        email: 'neighbor@example.com',
        displayName: 'Chú Tư Hàng Xóm',
        clock: () => now,
      );
      addTearDown(() {
        ownerState.dispose();
        neighborState.dispose();
      });

      // Owner belongs to a family, while neighbor is NOT a family member
      await ownerState.createFamily('Nhà Chị Lan', relation: 'Mẹ');
      expect(store.familyOf('neighbor_trust_uid1'), isNull);

      // Invite neighbor with 60-min auto-expiry
      final invErr = await ownerState.inviteTrustContact(
        trustedEmail: 'neighbor@example.com',
        contactName: 'Chú Tư Hàng Xóm',
        relationshipLabel: 'Hàng xóm',
        defaultTtlMinutes: 60,
      );
      expect(invErr, isNull);
      expect(ownerState.ownedTrustContacts.single.isPending, isTrue);

      // Neighbor sees incoming invite and accepts
      await neighborState.refreshTrustCircle();
      expect(neighborState.incomingTrustContacts.length, 1);
      final contactId = neighborState.incomingTrustContacts.first.contactId;
      final respErr = await neighborState.respondTrustContact(
        contactId,
        'accept',
      );
      expect(respErr, isNull);

      await ownerState.refreshTrustCircle();
      expect(ownerState.ownedTrustContacts.single.isActive, isTrue);

      // Before any SOS -> feed is empty (no daily location access)
      await neighborState.refreshTrustCircle();
      expect(neighborState.activeTrustSosGrants, isEmpty);

      // Owner triggers SOS -> trustCircleKeys wrapped with X25519
      final sosEvent = await ownerState.activateSos(
        lat: 21.02851,
        lng: 105.85422,
        isMocked: false,
        senderName: 'Chị Lan',
        triggerSource: 'manual',
      );
      await Future<void>.delayed(const Duration(milliseconds: 50));

      // Neighbor sees active grant & decrypts SOS coordinates
      await neighborState.refreshTrustCircle();
      expect(neighborState.activeTrustSosGrants.length, 1);
      final grant = neighborState.activeTrustSosGrants.first;
      expect(grant.sosId, sosEvent.sosId);
      expect(grant.encryptedSosKey, isNotNull);

      final decrypted = await neighborState.trustCircleService
          .decryptTrustedSosLocation(grant);
      expect(decrypted, isNotNull);
      expect(decrypted!.lat, closeTo(21.02851, 1e-5));
      expect(decrypted.lng, closeTo(105.85422, 1e-5));

      // Advance clock past 60m TTL -> grant expires & server rejects with 403 TRUST_GRANT_EXPIRED
      now = now.add(const Duration(minutes: 65));
      await neighborState.refreshTrustCircle();
      expect(neighborState.activeTrustSosGrants, isEmpty);
      expect(
        () => neighborState.trustCircleService.fetchGrantDetail(sosEvent.sosId),
        throwsA(
          isA<BackendApiException>().having(
            (e) => e.code,
            'code',
            'TRUST_GRANT_EXPIRED',
          ),
        ),
      );
      expect(
        () => neighborState.trustCircleService.decryptTrustedSosLocation(grant),
        throwsStateError,
      );

      // Second SOS -> resolving SOS immediately revokes trust grant
      now = now.add(const Duration(minutes: 5));
      final sos2 = await ownerState.activateSos(
        lat: 10.7769,
        lng: 106.7009,
        isMocked: false,
        senderName: 'Chị Lan',
      );
      await Future<void>.delayed(const Duration(milliseconds: 50));
      await neighborState.refreshTrustCircle();
      expect(neighborState.activeTrustSosGrants.length, 1);

      await ownerState.resolveSos();
      await Future<void>.delayed(const Duration(milliseconds: 50));
      await neighborState.refreshTrustCircle();
      expect(neighborState.activeTrustSosGrants, isEmpty);
      expect(
        () => neighborState.trustCircleService.fetchGrantDetail(sos2.sosId),
        throwsA(
          isA<BackendApiException>().having(
            (e) => e.code,
            'code',
            'TRUST_GRANT_EXPIRED',
          ),
        ),
      );
    });

    test('DeadManSwitchService forwards trustCircleKeys so watchdog grants decrypt on server expiry', () async {
      var now = DateTime.utc(2026, 12, 24, 14, 0, 0);
      final store = FakeBackendStore()..nowProvider = () => now;

      final ownerState = await _buildAppState(
        store: store,
        uid: 'owner_dms_tc1',
        email: 'ownerdms@example.com',
        displayName: 'Bác Hùng',
        clock: () => now,
      );
      final relState = await _buildAppState(
        store: store,
        uid: 'rel_dms_tc1',
        email: 'reldms@example.com',
        displayName: 'Cô Mai Họ Hàng',
        clock: () => now,
      );
      addTearDown(() {
        ownerState.dispose();
        relState.dispose();
      });

      await ownerState.inviteTrustContact(
        trustedEmail: 'reldms@example.com',
        contactName: 'Cô Mai Họ Hàng',
        relationshipLabel: 'Họ hàng',
        defaultTtlMinutes: 90,
      );
      await relState.refreshTrustCircle();
      await relState.respondTrustContact(
        relState.incomingTrustContacts.first.contactId,
        'accept',
      );
      await ownerState.refreshTrustCircle();

      final timer = await ownerState.deadManSwitchService.armTimer(
        duration: const Duration(minutes: 10),
        lat: 16.0544,
        lng: 108.2022,
      );
      expect(timer.isArmed, isTrue);

      // Watchdog triggers DMS after expiry
      now = now.add(const Duration(minutes: 12));
      final triggered = store.sweepExpiredDeadManSwitches(now: now);
      expect(triggered.length, 1);

      await relState.refreshTrustCircle();
      expect(relState.activeTrustSosGrants.length, 1);
      final loc = await relState.trustCircleService.decryptTrustedSosLocation(
        relState.activeTrustSosGrants.first,
      );
      expect(loc, isNotNull);
      expect(loc!.lat, closeTo(16.0544, 1e-5));
      expect(loc.lng, closeTo(108.2022, 1e-5));
    });

    testWidgets(
      'TrustCircleScreen invites, accepts, decrypts SOS feed & revokes contact',
      (tester) async {
        final store = FakeBackendStore();
        final ownerState = await _buildAppState(
          store: store,
          uid: 'ui_owner_tc1',
          email: 'uiowner@example.com',
          displayName: 'Anh Tuấn',
        );
        final neighborState = await _buildAppState(
          store: store,
          uid: 'ui_neighbor_tc1',
          email: 'uineighbor@example.com',
          displayName: 'Bác Bảo Vệ',
        );
        var disposed = false;
        addTearDown(() {
          if (!disposed) {
            ownerState.dispose();
            neighborState.dispose();
          }
        });

        // Neighbor has an incoming invitation + active SOS from owner
        await ownerState.inviteTrustContact(
          trustedEmail: 'uineighbor@example.com',
          contactName: 'Bác Bảo Vệ',
          relationshipLabel: 'Hàng xóm',
          defaultTtlMinutes: 60,
        );
        await neighborState.refreshTrustCircle();

        // Mount neighbor's TrustCircleScreen -> accept invite
        await tester.pumpWidget(
          AppScope(
            state: neighborState,
            child: const MaterialApp(home: TrustCircleScreen()),
          ),
        );
        await tester.pumpAndSettle();

        final acceptKey = Key(
          'trust_accept_${neighborState.incomingTrustContacts.first.contactId}',
        );
        await tester.ensureVisible(find.byKey(acceptKey));
        await tester.tap(find.byKey(acceptKey));
        await tester.pumpAndSettle();
        expect(neighborState.incomingTrustContacts.first.isActive, isTrue);

        // Owner fires SOS -> neighbor refreshes feed & decrypts coordinates in UI
        final sos = await tester.runAsync(() async {
          await ownerState.refreshTrustCircle();
          final event = await ownerState.activateSos(
            lat: 21.03012,
            lng: 105.84987,
            isMocked: false,
            senderName: 'Anh Tuấn',
          );
          await Future<void>.delayed(const Duration(milliseconds: 50));
          await neighborState.refreshTrustCircle();
          return event;
        });
        await tester.pumpAndSettle();

        final decryptBtn = find.byKey(Key('trust_decrypt_grant_${sos!.sosId}'));
        await tester.ensureVisible(decryptBtn);
        await tester.tap(decryptBtn);
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)),
        );
        await tester.pumpAndSettle();
        expect(find.textContaining('21.03012, 105.84987'), findsOneWidget);

        // Switch to owner's screen -> revoke neighbor contact
        await tester.pumpWidget(
          AppScope(
            state: ownerState,
            child: const MaterialApp(home: TrustCircleScreen()),
          ),
        );
        await tester.pumpAndSettle();
        final revokeKey = Key(
          'trust_revoke_${ownerState.ownedTrustContacts.first.contactId}',
        );
        await tester.ensureVisible(find.byKey(revokeKey));
        await tester.tap(find.byKey(revokeKey));
        await tester.pumpAndSettle();
        expect(ownerState.ownedTrustContacts, isEmpty);

        await tester.pumpWidget(const SizedBox.shrink());
        disposed = true;
        ownerState.dispose();
        neighborState.dispose();
        await tester.pump();
      },
    );

    test('Cấu hình mặc định (Trust Circle tắt): không gọi /trust-circle, không gửi trustCircleKeys trên SOS/Check-in và vẫn giữ nguyên E2EE gia đình (recipientKeys)', () async {
      final store = FakeBackendStore();
      final apiOwner = store.clientFor(uid: 'demo_m1', email: 'm1@gmail.com');
      final apiFamily = store.clientFor(uid: 'demo_m2', email: 'm2@gmail.com');
      final storageOwner = SecureStorageService(
        storage: _InMemoryFlutterSecureStorage(),
      );
      final storageFamily = SecureStorageService(
        storage: _InMemoryFlutterSecureStorage(),
      );
      final crypto = CryptoService();

      final ownerState = AppState(
        secureStorage: storageOwner,
        cryptoService: crypto,
        authService: AuthService(
          secureStorage: storageOwner,
          cryptoService: crypto,
          apiClient: apiOwner,
        ),
        apiClient: apiOwner,
        realtimeService: store.realtime,
        pushService: _NoopPushService(),
        sosAudioService: SosAudioService(backend: _SilentAudioBackend()),
        externalSosTriggerService: ExternalSosTriggerService(
          transport: _NoopExternalTriggerTransport(),
        ),
        batteryLevelReader: () async => 90,
      );
      final familyState = AppState(
        secureStorage: storageFamily,
        cryptoService: crypto,
        authService: AuthService(
          secureStorage: storageFamily,
          cryptoService: crypto,
          apiClient: apiFamily,
        ),
        apiClient: apiFamily,
        realtimeService: store.realtime,
        pushService: _NoopPushService(),
        sosAudioService: SosAudioService(backend: _SilentAudioBackend()),
        externalSosTriggerService: ExternalSosTriggerService(
          transport: _NoopExternalTriggerTransport(),
        ),
        batteryLevelReader: () async => 88,
      );
      addTearDown(() {
        ownerState.dispose();
        familyState.dispose();
      });

      expect(ownerState.isTrustCircleEnabled, isFalse);

      await ownerState.signInWithTestAccount(
        email: 'm1@gmail.com',
        displayName: 'Bố Hùng',
        uid: 'demo_m1',
      );
      await familyState.signInWithTestAccount(
        email: 'm2@gmail.com',
        displayName: 'Con Lan',
        uid: 'demo_m2',
      );
      await ownerState.createFamily('Nhà Mặc Định', relation: 'Bố');
      final famId = ownerState.myFamily!.id;
      await apiOwner.post('/api/families/$famId/members', {
        'uid': 'demo_m2',
        'role': 'child',
        'relation': 'Con',
      });

      // Giả lập dữ liệu lịch sử đã có một liên hệ Trust Circle ngoài gia đình trong DB
      store.trustCircleContacts['tc_legacy_1'] = <String, dynamic>{
        'contactId': 'tc_legacy_1',
        'ownerUid': 'demo_m1',
        'trustedUid': 'outside_neighbor_uid',
        'status': 'active',
        'defaultTtlMinutes': 60,
      };

      apiOwner.recordedCalls.clear();
      await ownerState.refreshFamilyData();
      await ownerState.refreshCircleMembers();
      await familyState.refreshFamilyData();
      await familyState.refreshCircleMembers();
      familyState.initSosListener();

      // Không có request nào tới /api/trust-circle
      expect(
        apiOwner.recordedCalls.where(
          (c) => c.path.toLowerCase().contains('trust-circle'),
        ),
        isEmpty,
      );
      // Gọi invite khi đang tắt không gửi request backend
      final inviteErr = await ownerState.inviteTrustContact(
        trustedUid: 'outside_neighbor_uid',
        contactName: 'Hàng xóm',
      );
      expect(inviteErr, isNotNull);
      expect(
        apiOwner.recordedCalls.where(
          (c) => c.path.toLowerCase().contains('trust-circle'),
        ),
        isEmpty,
      );

      // Phát SOS thủ công: KHÔNG gửi trustCircleKeys, thành viên gia đình vẫn giải mã được SOS
      final sos = await ownerState.activateSos(
        lat: 21.0285,
        lng: 105.8542,
        isMocked: false,
        senderName: 'Bố Hùng',
      );
      final sosPost = apiOwner.recordedCalls.lastWhere(
        (c) => c.method == 'POST' && c.path == '/api/sos-events',
      );
      expect(sosPost.body?.containsKey('trustCircleKeys'), isFalse);

      await familyState.refreshSosEventsFromServer();
      expect(familyState.isSosActive, isTrue);
      expect(familyState.activeSos?.sosId, sos.sosId);
      expect(familyState.activeSos?.lat, closeTo(21.0285, 1e-4));
      expect(familyState.activeSos?.lng, closeTo(105.8542, 1e-4));

      // Bật hẹn giờ Check-in: KHÔNG gửi trustCircleKeys, vẫn giữ recipientKeys gia đình
      await ownerState.deadManSwitchService.armTimer(
        duration: const Duration(minutes: 5),
        lat: 21.0285,
        lng: 105.8542,
      );
      final dmsPost = apiOwner.recordedCalls.lastWhere(
        (c) => c.method == 'POST' && c.path == '/api/dead-man-switches',
      );
      expect(dmsPost.body?.containsKey('trustCircleKeys'), isFalse);
      final recipientKeys = dmsPost.body?['recipientKeys'] as Map?;
      expect(recipientKeys, isNotNull);
      expect(recipientKeys!.containsKey('demo_m2'), isTrue);
    });
  });
}
