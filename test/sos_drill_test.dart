import 'dart:typed_data';

import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sos_safe_family/core/app_state.dart';
import 'package:sos_safe_family/data/models/family.dart';
import 'package:sos_safe_family/data/services/auth_service.dart';
import 'package:sos_safe_family/data/services/crypto_service.dart';
import 'package:sos_safe_family/data/services/external_sos_trigger_service.dart';
import 'package:sos_safe_family/data/services/offline_sms_service.dart';
import 'package:sos_safe_family/data/services/push_service.dart';
import 'package:sos_safe_family/data/services/secure_storage_service.dart';
import 'package:sos_safe_family/data/services/sos_audio_service.dart';
import 'package:sos_safe_family/presentation/screens/sos_drill_screen.dart';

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

class _RecordingSmsTransport implements SmsTransport {
  int sendCount = 0;

  @override
  Future<PlatformSmsCapability> getSmsCapabilities() async =>
      const PlatformSmsCapability(
        hasTelephony: true,
        sendSmsPermissionGranted: true,
        canSendSilently: true,
        requiresUserComposer: false,
        platform: 'android',
      );

  @override
  Future<Map<String, dynamic>> openSmsComposer({
    required List<String> recipients,
    required String message,
    bool dryRun = false,
  }) async {
    sendCount++;
    return const <String, dynamic>{
      'ok': true,
      'sentCount': 1,
      'mode': 'intent_composer',
    };
  }

  @override
  Future<bool> requestSmsPermission() async => true;

  @override
  Future<Map<String, dynamic>> sendDirectSms({
    required List<String> recipients,
    required String message,
    bool dryRun = false,
  }) async {
    sendCount++;
    return const <String, dynamic>{
      'ok': true,
      'sentCount': 1,
      'mode': 'direct_sms',
    };
  }
}

Future<(AppState, _RecordingSmsTransport)> _buildAppState({
  required FakeBackendStore store,
  required String uid,
  required String email,
  required String displayName,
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
  final smsTransport = _RecordingSmsTransport();
  final smsService = OfflineSmsService(
    transport: smsTransport,
    secureStorage: storage,
    cryptoService: crypto,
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
    offlineSmsService: smsService,
    enableSosDrill: true,
    batteryLevelReader: () async => 85,
  );
  await appState.signInWithTestAccount(
    email: email,
    displayName: displayName,
    uid: uid,
  );
  return (appState, smsTransport);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  group('R4.6: Monthly SOS Drill', () {
    test('drill never creates sos_events or SMS, auto-acks delivered, and reports unreachable members', () async {
      final store = FakeBackendStore();
      final (parentState, parentSms) = await _buildAppState(
        store: store,
        uid: 'drill_parent_1',
        email: 'dparent@example.com',
        displayName: 'Bố Hùng',
      );
      final (child1State, child1Sms) = await _buildAppState(
        store: store,
        uid: 'drill_child_1',
        email: 'dchild1@example.com',
        displayName: 'Bé Minh',
      );
      // Child 2 is registered in backend family without active socket listener (simulating killed app / blocked notifications)
      store.users['drill_child_2'] = <String, dynamic>{
        'uid': 'drill_child_2',
        'displayName': 'Bé Lan (tắt thông báo)',
        'email': 'dchild2@example.com',
      };
      addTearDown(() {
        parentState.dispose();
        child1State.dispose();
      });

      expect(
        FamilyAlert.fromJson({
          'id': 'a1',
          'familyId': 'f1',
          'type': 'sos_drill',
        }).typeLabel,
        'Diễn tập SOS hằng tháng',
      );

      await parentState.createFamily('Gia đình Diễn Tập', relation: 'Bố');
      final famId = parentState.myFamily!.id;
      final inv1 = await parentState.createFamilyInvite(
        role: 'child',
        relation: 'Con',
      );
      final child1Api = store.clientFor(
        uid: 'drill_child_1',
        email: 'dchild1@example.com',
      );
      await child1Api.post('/api/families/join', {'code': inv1.code});
      final parentApi = store.clientFor(
        uid: 'drill_parent_1',
        email: 'dparent@example.com',
      );
      await parentApi.post('/api/families/$famId/members', {
        'uid': 'drill_child_2',
        'role': 'child',
        'relation': 'Con',
      });
      await parentState.refreshFamilyData();
      await child1State.refreshFamilyData();

      expect(parentState.sosDrillCadence.isDue, isTrue);

      // Start drill
      final started = await parentState.startMonthlySosDrill();
      expect(started.error, isNull);
      expect(started.report, isNotNull);
      expect(started.report!.drill.isDrill, isTrue);

      // Allow family:drill socket event -> child1 auto-acks delivered
      await Future<void>.delayed(const Duration(milliseconds: 50));

      // Drill MUST NEVER create real sos_events or SMS
      expect(store.sosEvents, isEmpty);
      expect(parentSms.sendCount, 0);
      expect(child1Sms.sendCount, 0);
      expect(parentState.isSosActive, isFalse);
      expect(child1State.isSosActive, isFalse);

      // Child 1 sees clear drill notice and taps participate
      expect(child1State.activeSosDrillNotice, isNotNull);
      final partErr = await child1State.participateInSosDrill();
      expect(partErr, isNull);
      expect(child1State.activeSosDrillNotice, isNull);

      // Parent refreshes report: 2 delivered (parent + child1), 1 participated, 1 notReceived (child2!)
      await parentState.refreshSosDrills();
      final report = parentState.latestSosDrillReport!;
      expect(report.totalMembers, 3);
      expect(report.deliveredCount, 2);
      expect(report.participatedCount, 1);
      expect(report.notReceivedCount, 1);
      expect(report.notReceivedMembers.single.uid, 'drill_child_2');
      expect(report.cadence.isDue, isFalse);

      final c1Receipt = report.members.firstWhere(
        (m) => m.uid == 'drill_child_1',
      );
      expect(c1Receipt.delivered, isTrue);
      expect(c1Receipt.participated, isTrue);
      expect(c1Receipt.healthSnapshot, isNotNull);
    });

    testWidgets(
      'SosDrillScreen displays non-real drill banner, cadence, buttons & unreachable device list',
      (tester) async {
        final store = FakeBackendStore();
        final (parentState, _) = await _buildAppState(
          store: store,
          uid: 'ui_drill_parent',
          email: 'uidp@example.com',
          displayName: 'Mẹ Thảo',
        );
        store.users['ui_drill_child_offline'] = <String, dynamic>{
          'uid': 'ui_drill_child_offline',
          'displayName': 'Bé Nam (Mất mạng)',
          'email': 'nam@example.com',
        };
        var disposed = false;
        addTearDown(() {
          if (!disposed) parentState.dispose();
        });

        await parentState.createFamily('Nhà Mẹ Thảo', relation: 'Mẹ');
        final famId = parentState.myFamily!.id;
        final parentApi = store.clientFor(
          uid: 'ui_drill_parent',
          email: 'uidp@example.com',
        );
        await parentApi.post('/api/families/$famId/members', {
          'uid': 'ui_drill_child_offline',
          'role': 'child',
          'relation': 'Con',
        });
        await parentState.refreshFamilyData();

        await tester.pumpWidget(
          AppScope(
            state: parentState,
            child: const MaterialApp(home: SosDrillScreen()),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.byKey(const Key('sos_drill_banner')), findsOneWidget);
        expect(
          find.text('DIỄN TẬP SOS — KHÔNG PHẢI TÌNH HUỐNG THẬT'),
          findsOneWidget,
        );
        expect(find.byKey(const Key('sos_drill_cadence_card')), findsOneWidget);

        // Tap start drill button
        final startBtn = find.byKey(const Key('start_sos_drill_btn'));
        await tester.ensureVisible(startBtn);
        await tester.tap(startBtn);
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)),
        );
        await tester.pumpAndSettle();

        // Report renders & highlights unreachable device
        expect(find.byKey(const Key('sos_drill_report_card')), findsOneWidget);
        expect(
          find.byKey(const Key('sos_drill_not_received_section')),
          findsOneWidget,
        );
        expect(find.textContaining('Bé Nam (Mất mạng)'), findsWidgets);
        expect(store.sosEvents, isEmpty);

        // Parent taps participate button
        final partBtn = find.byKey(const Key('participate_sos_drill_btn'));
        await tester.ensureVisible(partBtn);
        await tester.tap(partBtn);
        await tester.pumpAndSettle();
        expect(parentState.latestSosDrillReport!.participatedCount, 1);

        await tester.pumpWidget(const SizedBox.shrink());
        disposed = true;
        parentState.dispose();
        await tester.pump();
      },
    );

    test('Cấu hình mặc định (SOS Drill tắt): không tải /drills, không lắng nghe family:drill, không tự gửi ack và từ chối tạo diễn tập mới', () async {
      final store = FakeBackendStore();
      final api = store.clientFor(
        uid: 'drill_off_parent',
        email: 'doff@example.com',
      );
      final storage = SecureStorageService(
        storage: _InMemoryFlutterSecureStorage(),
      );
      final crypto = CryptoService();
      final appState = AppState(
        secureStorage: storage,
        cryptoService: crypto,
        authService: AuthService(
          secureStorage: storage,
          cryptoService: crypto,
          apiClient: api,
        ),
        apiClient: api,
        realtimeService: store.realtime,
        pushService: _NoopPushService(),
        sosAudioService: SosAudioService(backend: _SilentAudioBackend()),
        externalSosTriggerService: ExternalSosTriggerService(
          transport: _NoopExternalTriggerTransport(),
        ),
        batteryLevelReader: () async => 90,
      );
      addTearDown(appState.dispose);

      expect(appState.isSosDrillEnabled, isFalse);

      await appState.signInWithTestAccount(
        email: 'doff@example.com',
        displayName: 'Bố Minh',
        uid: 'drill_off_parent',
      );
      await appState.createFamily('Nhà Tắt Diễn Tập', relation: 'Bố');
      api.recordedCalls.clear();

      await appState.refreshFamilyData();
      appState.initSosListener();

      // Phát sự kiện family:drill legacy -> không xử lý và không gửi ack
      store.realtime.emit('family:drill', {
        'drillId': 'drill_legacy_1',
        'familyId': appState.myFamily!.id,
        'type': 'sos_drill',
        'isDrill': true,
      });
      await Future<void>.delayed(const Duration(milliseconds: 40));

      expect(appState.activeSosDrillNotice, isNull);
      expect(appState.isSosActive, isFalse);
      expect(
        api.recordedCalls.where((c) => c.path.contains('/drills')),
        isEmpty,
      );

      final started = await appState.startMonthlySosDrill();
      expect(started.report, isNull);
      expect(started.error, isNotNull);
      expect(
        api.recordedCalls.where((c) => c.path.contains('/drills')),
        isEmpty,
      );
    });

    test(
      'Cấu hình mặc định (SOS Drill tắt): không tải /drills, không lắng nghe family:drill, không tự gửi ack và từ chối tạo diễn tập mới',
      () async {
        final store = FakeBackendStore();
        final api = store.clientFor(
          uid: 'drill_off_parent',
          email: 'doff@example.com',
        );
        final storage = SecureStorageService(
          storage: _InMemoryFlutterSecureStorage(),
        );
        final crypto = CryptoService();
        final appState = AppState(
          secureStorage: storage,
          cryptoService: crypto,
          authService: AuthService(
            secureStorage: storage,
            cryptoService: crypto,
            apiClient: api,
          ),
          apiClient: api,
          realtimeService: store.realtime,
          pushService: _NoopPushService(),
          sosAudioService: SosAudioService(backend: _SilentAudioBackend()),
          externalSosTriggerService: ExternalSosTriggerService(
            transport: _NoopExternalTriggerTransport(),
          ),
          batteryLevelReader: () async => 90,
        );
        addTearDown(appState.dispose);

        expect(appState.isSosDrillEnabled, isFalse);

        await appState.signInWithTestAccount(
          email: 'doff@example.com',
          displayName: 'Bố Minh',
          uid: 'drill_off_parent',
        );
        await appState.createFamily('Nhà Tắt Diễn Tập', relation: 'Bố');
        api.recordedCalls.clear();

        await appState.refreshFamilyData();
        appState.initSosListener();

        // Phát sự kiện family:drill legacy -> không xử lý và không gửi ack
        store.realtime.emit('family:drill', {
          'drillId': 'drill_legacy_1',
          'familyId': appState.myFamily!.id,
          'type': 'sos_drill',
          'isDrill': true,
        });
        await Future<void>.delayed(const Duration(milliseconds: 40));

        expect(appState.activeSosDrillNotice, isNull);
        expect(appState.isSosActive, isFalse);
        expect(
          api.recordedCalls.where((c) => c.path.contains('/drills')),
          isEmpty,
        );

        final started = await appState.startMonthlySosDrill();
        expect(started.report, isNull);
        expect(started.error, isNotNull);
        expect(
          api.recordedCalls.where((c) => c.path.contains('/drills')),
          isEmpty,
        );
      },
    );
  });
}
