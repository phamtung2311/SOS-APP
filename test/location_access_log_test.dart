import 'dart:typed_data';

import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sos_safe_family/core/app_state.dart';
import 'package:sos_safe_family/data/models/location_access_log.dart';
import 'package:sos_safe_family/data/services/auth_service.dart';
import 'package:sos_safe_family/data/services/crypto_service.dart';
import 'package:sos_safe_family/data/services/external_sos_trigger_service.dart';
import 'package:sos_safe_family/data/services/push_service.dart';
import 'package:sos_safe_family/data/services/secure_storage_service.dart';
import 'package:sos_safe_family/data/services/sos_audio_service.dart';
import 'package:sos_safe_family/presentation/screens/location_access_log_screen.dart';
import 'package:sos_safe_family/presentation/screens/member_detail_screen.dart';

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
    batteryLevelReader: () async => 90,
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

  group('R4.7: LocationAccessLog model & deduplicated audit trail', () {
    test('maps accessTypeLabel accurately', () {
      expect(
        const LocationAccessLog(
          logId: '1',
          viewerUid: 'u1',
          viewerName: 'Bố',
          accessType: 'map_view',
        ).accessTypeLabel,
        'Xem vị trí trên bản đồ',
      );
      expect(
        const LocationAccessLog(
          logId: '2',
          viewerUid: 'u1',
          viewerName: 'Bố',
          accessType: 'sos_view',
        ).accessTypeLabel,
        'Xem vị trí SOS',
      );
      expect(
        const LocationAccessLog(
          logId: '3',
          viewerUid: 'u1',
          viewerName: 'Bố',
          accessType: 'journey_view',
        ).accessTypeLabel,
        'Xem hành trình',
      );
      expect(
        const LocationAccessLog(
          logId: '4',
          viewerUid: 'u1',
          viewerName: 'Bố',
          accessType: 'safe_zone_check',
        ).accessTypeLabel,
        'Kiểm tra vùng an toàn',
      );
    });

    test('records map_view/sos_view with 60s dedupe, ignores self-views, and isolates subject logs', () async {
      var now = DateTime.utc(2026, 12, 24, 15, 0, 0);
      final store = FakeBackendStore()..nowProvider = () => now;

      final parentState = await _buildAppState(
        store: store,
        uid: 'log_parent_1',
        email: 'logparent@example.com',
        displayName: 'Bố Hùng',
      );
      final childState = await _buildAppState(
        store: store,
        uid: 'log_child_1',
        email: 'logchild@example.com',
        displayName: 'Con Minh',
      );
      addTearDown(() {
        parentState.dispose();
        childState.dispose();
      });

      await parentState.createFamily('Gia đình Minh Bạch', relation: 'Bố');
      final inv = await parentState.createFamilyInvite(
        role: 'child',
        relation: 'Con',
      );
      final childApi = store.clientFor(
        uid: 'log_child_1',
        email: 'logchild@example.com',
      );
      await childApi.post('/api/families/join', {'code': inv.code});
      await parentState.refreshFamilyData();
      await childState.refreshFamilyData();

      // Self-view is a strict no-op
      await childState.recordLocationView('log_child_1', accessType: 'map_view');
      await childState.fetchLocationAccessLogs();
      expect(childState.locationAccessLogs, isEmpty);

      // Parent views child location -> logged
      await parentState.recordLocationView('log_child_1', accessType: 'map_view');
      // Repeated view within 60s -> deduplicated
      now = now.add(const Duration(seconds: 30));
      await parentState.recordLocationView('log_child_1', accessType: 'map_view');

      await childState.fetchLocationAccessLogs();
      expect(childState.locationAccessLogs.length, 1);
      expect(childState.locationAccessLogs.first.viewerUid, 'log_parent_1');
      expect(childState.locationAccessLogs.first.viewerName, 'Bố Hùng');
      expect(childState.locationAccessLogs.first.viewerRelation, 'Bố');
      expect(childState.locationAccessLogs.first.accessType, 'map_view');

      // Parent views child's location again after 61s -> new entry
      now = now.add(const Duration(seconds: 61));
      await parentState.recordLocationView('log_child_1', accessType: 'map_view');
      await childState.fetchLocationAccessLogs();
      expect(childState.locationAccessLogs.length, 2);

      // Auto-logging on active SOS view
      final sos = await childState.activateSos(
        lat: 21.0285,
        lng: 105.8542,
        isMocked: false,
        senderName: 'Con Minh',
      );
      final parentApi = store.clientFor(
        uid: 'log_parent_1',
        email: 'logparent@example.com',
      );
      await parentApi.get('/api/sos-events/${sos.sosId}');
      await childState.fetchLocationAccessLogs();
      expect(
        childState.locationAccessLogs.any((l) => l.accessType == 'sos_view'),
        isTrue,
      );

      // Parent did NOT get child's logs
      await parentState.fetchLocationAccessLogs();
      expect(parentState.locationAccessLogs, isEmpty);

      // signOut clears logs
      await childState.signOut();
      expect(childState.locationAccessLogs, isEmpty);
    });

    testWidgets('LocationAccessLogScreen renders empty/populated logs and MemberDetailScreen logs view', (tester) async {
      final store = FakeBackendStore();
      final parentState = await _buildAppState(
        store: store,
        uid: 'ui_log_parent',
        email: 'uilogp@example.com',
        displayName: 'Mẹ Lan',
      );
      final childState = await _buildAppState(
        store: store,
        uid: 'ui_log_child',
        email: 'uilogc@example.com',
        displayName: 'Bé An',
      );
      var disposed = false;
      addTearDown(() {
        if (!disposed) {
          parentState.dispose();
          childState.dispose();
        }
      });

      await parentState.createFamily('Nhà Mẹ Lan', relation: 'Mẹ');
      final inv = await parentState.createFamilyInvite(
        role: 'child',
        relation: 'Con',
      );
      final childApi = store.clientFor(
        uid: 'ui_log_child',
        email: 'uilogc@example.com',
      );
      await childApi.post('/api/families/join', {'code': inv.code});
      await parentState.refreshFamilyData();
      await childState.refreshFamilyData();

      // 1. Empty state on LocationAccessLogScreen
      await tester.pumpWidget(
        AppScope(
          state: childState,
          child: const MaterialApp(home: LocationAccessLogScreen()),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('location_access_log_header')), findsOneWidget);
      expect(find.byKey(const Key('location_access_log_empty')), findsOneWidget);

      // 2. Parent opens MemberDetailScreen for Bé An -> automatically logs map_view
      final childMember = FamilyMemberItem(
        id: 'ui_log_child',
        name: 'Bé An',
        relation: 'Con',
        avatarColor: Colors.blue,
        isSharing: true,
        status: MemberConnectionStatus.accepted,
      );
      await tester.pumpWidget(
        AppScope(
          state: parentState,
          child: MaterialApp(home: MemberDetailScreen(member: childMember)),
        ),
      );
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await tester.pumpAndSettle();

      // 3. Switch back to Bé An's LocationAccessLogScreen -> shows Mẹ Lan + Xem vị trí trên bản đồ
      await tester.pumpWidget(
        AppScope(
          state: childState,
          child: const MaterialApp(home: LocationAccessLogScreen()),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Mẹ Lan'), findsOneWidget);
      expect(find.text('Xem vị trí trên bản đồ'), findsOneWidget);

      await tester.pumpWidget(const SizedBox.shrink());
      disposed = true;
      parentState.dispose();
      childState.dispose();
      await tester.pump();
    });
  });
}
