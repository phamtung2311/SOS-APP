import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sos_safe_family/core/app_state.dart';
import 'package:sos_safe_family/data/services/auth_service.dart';
import 'package:sos_safe_family/data/services/crypto_service.dart';
import 'package:sos_safe_family/data/services/external_sos_trigger_service.dart';
import 'package:sos_safe_family/data/services/push_service.dart';
import 'package:sos_safe_family/data/services/secure_storage_service.dart';
import 'package:sos_safe_family/data/services/sos_audio_service.dart';
import 'package:sos_safe_family/presentation/screens/quick_trigger_settings_screen.dart';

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

class _FakeExternalTriggerTransport implements ExternalTriggerTransport {
  final List<ExternalSosTriggerEvent> pending = <ExternalSosTriggerEvent>[];
  final StreamController<ExternalSosTriggerEvent> _controller =
      StreamController<ExternalSosTriggerEvent>.broadcast();

  ExternalTriggerCapabilities capabilities =
      const ExternalTriggerCapabilities(
    supportsWidget: true,
    supportsQuickTile: true,
    supportsBleKeyfob: true,
    supportsWearable: true,
    bluetoothPermissionsGranted: true,
    isTileSupported: true,
  );

  bool pinWidgetCalled = false;
  bool requestBluetoothPermissionsCalled = false;
  bool bluetoothPermissionsResult = true;
  bool? lastBluetoothEnabled;
  bool? lastHidTriplePressEnabled;
  String? lastBleAddress;
  String? lastBleUuid;
  bool? lastWearableMirrorEnabled;
  final List<String> simulatedSources = <String>[];

  void emitLive(ExternalSosTriggerEvent event) {
    _controller.add(event);
  }

  @override
  Future<List<ExternalSosTriggerEvent>> consumePendingTriggers() async {
    final copy = List<ExternalSosTriggerEvent>.from(pending);
    pending.clear();
    return copy;
  }

  @override
  Future<ExternalTriggerCapabilities> getTriggerCapabilities() async =>
      capabilities;

  @override
  Future<bool> requestPinWidget() async {
    pinWidgetCalled = true;
    return true;
  }

  @override
  Future<bool> requestBluetoothPermissions() async {
    requestBluetoothPermissionsCalled = true;
    if (bluetoothPermissionsResult) {
      capabilities = ExternalTriggerCapabilities(
        supportsWidget: capabilities.supportsWidget,
        supportsQuickTile: capabilities.supportsQuickTile,
        supportsBleKeyfob: capabilities.supportsBleKeyfob,
        supportsWearable: capabilities.supportsWearable,
        bluetoothPermissionsGranted: true,
        isTileSupported: capabilities.isTileSupported,
      );
    }
    return bluetoothPermissionsResult;
  }

  @override
  Future<bool> configureBluetoothTrigger({
    required bool enabled,
    required bool hidTriplePressEnabled,
    String? bleDeviceAddress,
    String? bleCharacteristicUuid,
  }) async {
    lastBluetoothEnabled = enabled;
    lastHidTriplePressEnabled = hidTriplePressEnabled;
    lastBleAddress = bleDeviceAddress;
    lastBleUuid = bleCharacteristicUuid;
    return true;
  }

  @override
  Future<bool> configureWearableMirror({required bool enabled}) async {
    lastWearableMirrorEnabled = enabled;
    return true;
  }

  @override
  Future<bool> simulateExternalTrigger({required String source}) async {
    simulatedSources.add(source);
    _controller.add(
      ExternalSosTriggerEvent(
        source: source,
        triggeredAtMs: DateTime.now().millisecondsSinceEpoch,
        requestId: 'sim_${source}_${simulatedSources.length}',
      ),
    );
    return true;
  }

  @override
  Stream<ExternalSosTriggerEvent> get triggerEvents => _controller.stream;

  Future<void> dispose() => _controller.close();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  AppState buildAppState({
    required FakeBackendStore store,
    required FakeBackendApiClient api,
    required _FakeExternalTriggerTransport transport,
  }) {
    final crypto = CryptoService();
    final secureStorage = SecureStorageService(
      storage: _InMemoryFlutterSecureStorage(),
    );
    final externalService = ExternalSosTriggerService(transport: transport);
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
      externalSosTriggerService: externalService,
      batteryLevelReader: () async => 92,
    );
  }

  group('R3.1: ExternalSosTriggerService & AppState integration', () {
    test('consumes pending cold-start triggers on bootstrap and deduplicates by requestId', () async {
      final store = FakeBackendStore();
      final api = store.clientFor(uid: 'demo_m1', email: 'm1@gmail.com');
      final transport = _FakeExternalTriggerTransport()
        ..pending.add(
          ExternalSosTriggerEvent(
            source: ExternalSosTriggerSource.quickTile,
            triggeredAtMs: DateTime.now().millisecondsSinceEpoch,
            requestId: 'req_cold_1',
          ),
        );

      final appState = buildAppState(
        store: store,
        api: api,
        transport: transport,
      );
      for (var i = 0; i < 40; i++) {
        if (api.recordedCalls.any(
          (c) => c.method == 'POST' && c.path == '/api/sos-events',
        )) {
          break;
        }
        await Future<void>.delayed(const Duration(milliseconds: 50));
      }

      final sosCalls = api.recordedCalls
          .where((c) => c.method == 'POST' && c.path == '/api/sos-events')
          .toList();
      expect(sosCalls.length, 1);
      expect(sosCalls.first.body?['triggerSource'], 'quick_tile');

      // Duplicate live stream emission with the SAME requestId must NOT double-trigger SOS
      transport.emitLive(
        ExternalSosTriggerEvent(
          source: ExternalSosTriggerSource.quickTile,
          triggeredAtMs: DateTime.now().millisecondsSinceEpoch,
          requestId: 'req_cold_1',
        ),
      );
      await Future<void>.delayed(const Duration(milliseconds: 100));

      final sosCallsAfterDup = api.recordedCalls
          .where((c) => c.method == 'POST' && c.path == '/api/sos-events')
          .toList();
      expect(sosCallsAfterDup.length, 1);

      appState.dispose();
      await transport.dispose();
    });

    test('deduplicates empty requestId triggers within timestamp window', () async {
      var now = DateTime.utc(2026, 12, 24, 10, 0, 0);
      final transport = _FakeExternalTriggerTransport();
      final dispatched = <ExternalSosTriggerEvent>[];
      final service = ExternalSosTriggerService(
        transport: transport,
        dedupeWindow: const Duration(seconds: 10),
        clock: () => now,
        onTrigger: (event) async => dispatched.add(event),
      );
      await service.initialize();

      transport.emitLive(
        ExternalSosTriggerEvent(
          source: ExternalSosTriggerSource.bluetoothButton,
          triggeredAtMs: now.millisecondsSinceEpoch,
          requestId: '',
        ),
      );
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(dispatched.length, 1);

      // Second event 3s later without requestId -> deduplicated
      now = now.add(const Duration(seconds: 3));
      transport.emitLive(
        ExternalSosTriggerEvent(
          source: ExternalSosTriggerSource.bluetoothButton,
          triggeredAtMs: now.millisecondsSinceEpoch,
          requestId: '',
        ),
      );
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(dispatched.length, 1);

      // Third event after dedupe window -> accepted
      now = now.add(const Duration(seconds: 15));
      transport.emitLive(
        ExternalSosTriggerEvent(
          source: ExternalSosTriggerSource.bluetoothButton,
          triggeredAtMs: now.millisecondsSinceEpoch,
          requestId: '',
        ),
      );
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(dispatched.length, 2);

      service.dispose();
      await transport.dispose();
    });

    test('dispatches E2EE SOS for all 4 external sources through AppState + FakeBackendApiClient', () async {
      final store = FakeBackendStore();
      const uid = 'demo_m1';
      final api = store.clientFor(uid: uid, email: 'm1@gmail.com');
      final transport = _FakeExternalTriggerTransport();
      final appState = buildAppState(
        store: store,
        api: api,
        transport: transport,
      );
      await appState.signInWithTestAccount(
        email: 'm1@gmail.com',
        displayName: 'An',
        uid: uid,
      );
      await appState.createFamily('Gia đình An', relation: 'Bố');
      store.enforceFamilyForSos = true;

      for (final source in ExternalSosTriggerSource.validSources) {
        final event = await appState.triggerSosFromExternal(source);
        expect(event.sosId, isNotEmpty);
        final stored = store.sosEvents[event.sosId];
        expect(stored, isNotNull);
        expect(stored?['triggerSource'], source);
        expect(stored?['encryptedEvent'], isA<String>());
        expect(stored?['encryptedLocation'], isA<String>());
        expect(jsonEncode(stored).contains('"lat":'), isFalse);
      }

      expect(
        () => appState.triggerSosFromExternal('invalid_source'),
        throwsArgumentError,
      );

      appState.dispose();
      await transport.dispose();
    });
  });

  group('R3.1: QuickTriggerSettingsScreen UI & persistence', () {
    testWidgets('renders sections, toggles switches, saves BLE config, and runs safe dry-run without sending real SOS', (
      WidgetTester tester,
    ) async {
      final store = FakeBackendStore();
      final api = store.clientFor(uid: 'demo_m1', email: 'm1@gmail.com');
      final transport = _FakeExternalTriggerTransport();
      final appState = buildAppState(
        store: store,
        api: api,
        transport: transport,
      );
      await tester.pumpWidget(
        MaterialApp(
          home: AppScope(
            state: appState,
            child: const QuickTriggerSettingsScreen(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final mainScrollable = find.byType(Scrollable).first;
      expect(find.text('Widget SOS Khẩn cấp'), findsOneWidget);
      expect(find.text('Ô "SOS Khẩn cấp"'), findsOneWidget);
      await tester.scrollUntilVisible(
        find.text('Phản chiếu nút SOS lên đồng hồ'),
        200,
        scrollable: mainScrollable,
      );
      expect(find.text('Phản chiếu nút SOS lên đồng hồ'), findsOneWidget);
      await tester.scrollUntilVisible(
        find.text('Bấm 3 lần nút Bluetooth / Chụp ảnh HID'),
        200,
        scrollable: mainScrollable,
      );
      expect(
        find.text('Bấm 3 lần nút Bluetooth / Chụp ảnh HID'),
        findsOneWidget,
      );

      // Pin widget button
      await tester.scrollUntilVisible(
        find.byKey(const Key('pin_widget_btn')),
        -200,
        scrollable: mainScrollable,
      );
      await Scrollable.ensureVisible(
        tester.element(find.byKey(const Key('pin_widget_btn'))),
        alignment: 0.5,
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('pin_widget_btn')));
      await tester.pumpAndSettle();
      expect(transport.pinWidgetCalled, isTrue);

      // Toggle wearable mirror
      await tester.scrollUntilVisible(
        find.byKey(const Key('wearable_mirror_switch')),
        200,
        scrollable: mainScrollable,
      );
      await Scrollable.ensureVisible(
        tester.element(find.byKey(const Key('wearable_mirror_switch'))),
        alignment: 0.5,
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('wearable_mirror_switch')));
      await tester.pumpAndSettle();
      expect(appState.externalSosTriggerService.wearableMirrorEnabled, isTrue);
      expect(transport.lastWearableMirrorEnabled, isTrue);

      // Toggle HID triple press and configure BLE MAC + UUID
      await tester.scrollUntilVisible(
        find.byKey(const Key('hid_triple_press_switch')),
        200,
        scrollable: mainScrollable,
      );
      await Scrollable.ensureVisible(
        tester.element(find.byKey(const Key('hid_triple_press_switch'))),
        alignment: 0.5,
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('hid_triple_press_switch')));
      await tester.pumpAndSettle();
      expect(appState.externalSosTriggerService.hidTriplePressEnabled, isTrue);
      expect(transport.lastHidTriplePressEnabled, isTrue);

      await tester.scrollUntilVisible(
        find.byKey(const Key('ble_address_field')),
        200,
        scrollable: mainScrollable,
      );
      await tester.enterText(
        find.byKey(const Key('ble_address_field')),
        'AA:BB:CC:DD:EE:FF',
      );
      await tester.enterText(
        find.byKey(const Key('ble_uuid_field')),
        '0000ffe1-0000-1000-8000-00805f9b34fb',
      );
      await tester.scrollUntilVisible(
        find.byKey(const Key('save_bluetooth_config_btn')),
        200,
        scrollable: mainScrollable,
      );
      await Scrollable.ensureVisible(
        tester.element(find.byKey(const Key('save_bluetooth_config_btn'))),
        alignment: 0.5,
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('save_bluetooth_config_btn')));
      await tester.pumpAndSettle();

      expect(transport.lastBluetoothEnabled, isTrue);
      expect(transport.lastBleAddress, 'AA:BB:CC:DD:EE:FF');
      expect(
        transport.lastBleUuid,
        '0000ffe1-0000-1000-8000-00805f9b34fb',
      );

      // Safe dry-run button MUST NOT dispatch real POST /api/sos-events
      await tester.scrollUntilVisible(
        find.byKey(const Key('dry_run_trigger_btn')),
        200,
        scrollable: mainScrollable,
      );
      await Scrollable.ensureVisible(
        tester.element(find.byKey(const Key('dry_run_trigger_btn'))),
        alignment: 0.5,
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('dry_run_trigger_btn')));
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        find.byKey(const Key('dry_run_result_banner')),
        200,
        scrollable: mainScrollable,
      );
      expect(find.byKey(const Key('dry_run_result_banner')), findsOneWidget);
      expect(
        api.recordedCalls.any(
          (c) => c.method == 'POST' && c.path == '/api/sos-events',
        ),
        isFalse,
      );

      appState.dispose();
      await transport.dispose();
    });

    testWidgets('shows Bluetooth permission request button when denied and updates capabilities on grant', (
      WidgetTester tester,
    ) async {
      final store = FakeBackendStore();
      final api = store.clientFor(uid: 'demo_m1', email: 'm1@gmail.com');
      final transport = _FakeExternalTriggerTransport()
        ..capabilities = const ExternalTriggerCapabilities(
          supportsWidget: true,
          supportsQuickTile: true,
          supportsBleKeyfob: true,
          supportsWearable: true,
          bluetoothPermissionsGranted: false,
          isTileSupported: true,
        );
      final appState = buildAppState(
        store: store,
        api: api,
        transport: transport,
      );
      await tester.pumpWidget(
        MaterialApp(
          home: AppScope(
            state: appState,
            child: const QuickTriggerSettingsScreen(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final mainScrollable = find.byType(Scrollable).first;
      await tester.scrollUntilVisible(
        find.byKey(const Key('request_bluetooth_permissions_btn')),
        200,
        scrollable: mainScrollable,
      );
      await tester.ensureVisible(
        find.byKey(const Key('request_bluetooth_permissions_btn')),
      );
      await tester.pumpAndSettle();
      expect(
        find.byKey(const Key('request_bluetooth_permissions_btn')),
        findsOneWidget,
      );

      await tester.tap(
        find.byKey(const Key('request_bluetooth_permissions_btn')),
      );
      await tester.pumpAndSettle();

      expect(transport.requestBluetoothPermissionsCalled, isTrue);
      expect(
        appState.externalSosTriggerService.capabilities
            .bluetoothPermissionsGranted,
        isTrue,
      );
      expect(
        find.byKey(const Key('request_bluetooth_permissions_btn')),
        findsNothing,
      );

      appState.dispose();
      await transport.dispose();
    });
  });
}
