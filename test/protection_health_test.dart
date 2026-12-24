import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sos_safe_family/core/app_state.dart';
import 'package:sos_safe_family/data/models/family.dart';
import 'package:sos_safe_family/data/services/auth_service.dart';
import 'package:sos_safe_family/data/services/backend_api_client.dart';
import 'package:sos_safe_family/data/services/crypto_service.dart';
import 'package:sos_safe_family/data/services/protection_health_service.dart';
import 'package:sos_safe_family/data/services/push_service.dart';
import 'package:sos_safe_family/data/services/secure_storage_service.dart';
import 'package:sos_safe_family/data/services/sos_audio_service.dart';
import 'package:sos_safe_family/presentation/screens/protection_health_screen.dart';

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

class _FakeProtectionHealthProbe implements ProtectionHealthProbe {
  bool gpsEnabled = true;
  ProtectionLocationPermission permission = ProtectionLocationPermission.always;
  bool backgroundServiceRunning = true;
  NativeHealthSignals nativeSignals = const NativeHealthSignals(
    notificationsEnabled: true,
    batteryOptimizationExempt: true,
    oemManufacturer: 'Xiaomi',
    deviceModel: 'Redmi Note 13',
    sdkInt: 34,
    hasOemAutoStartSettings: true,
  );

  int openedBatteryOptCount = 0;
  int openedOemAutoStartCount = 0;
  int openedLocationCount = 0;
  int openedPermissionsCount = 0;

  @override
  Future<bool> isGpsEnabled() async => gpsEnabled;

  @override
  Future<ProtectionLocationPermission> checkLocationPermission() async =>
      permission;

  @override
  Future<bool> isBackgroundServiceRunning() async => backgroundServiceRunning;

  @override
  Future<NativeHealthSignals> getNativeHealthSignals() async => nativeSignals;

  @override
  Future<bool> openBatteryOptimizationSettings() async {
    openedBatteryOptCount++;
    return true;
  }

  @override
  Future<bool> openOemAutoStartSettings() async {
    openedOemAutoStartCount++;
    return true;
  }

  @override
  Future<bool> openLocationSettings() async {
    openedLocationCount++;
    return true;
  }

  @override
  Future<bool> openAppPermissionsSettings() async {
    openedPermissionsCount++;
    return true;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  group('R3.3: ProtectionHealthService classification & OEM guidance', () {
    test('classifies healthy, degraded (Xiaomi/Oppo/Vivo battery opt or background permission), and critical (GPS off)', () async {
      final probe = _FakeProtectionHealthProbe();
      var sharingActive = false;
      final service = ProtectionHealthService(
        probe: probe,
        isLocationSharingActive: () => sharingActive,
      );

      // 1. All signals healthy
      final healthySnap = await service.checkHealth();
      expect(healthySnap.status, ProtectionHealthStatus.healthy);
      expect(healthySnap.issues, isEmpty);

      // 2. Xiaomi battery optimization active -> degraded
      probe.nativeSignals = const NativeHealthSignals(
        notificationsEnabled: true,
        batteryOptimizationExempt: false,
        oemManufacturer: 'Xiaomi',
        deviceModel: '2312DRA50G',
        sdkInt: 34,
        hasOemAutoStartSettings: true,
      );
      final xiaomiDegraded = await service.checkHealth();
      expect(xiaomiDegraded.status, ProtectionHealthStatus.degraded);
      expect(
        xiaomiDegraded.issues,
        contains(ProtectionIssueCode.batteryOptimizationActive),
      );
      final xiaomiGuide = ProtectionHealthService.oemGuideFor(
        xiaomiDegraded.oemManufacturer,
        hasAutoStartDeepLink: true,
      );
      expect(xiaomiGuide.oemDisplayName, contains('Xiaomi'));
      expect(xiaomiGuide.steps.join(' '), contains('AutoStart'));

      // 3. Oppo whileInUse background location missing -> degraded
      probe.nativeSignals = const NativeHealthSignals(
        notificationsEnabled: true,
        batteryOptimizationExempt: true,
        oemManufacturer: 'OPPO',
        deviceModel: 'CPH2591',
        sdkInt: 34,
        hasOemAutoStartSettings: true,
      );
      probe.permission = ProtectionLocationPermission.whileInUse;
      final oppoDegraded = await service.checkHealth();
      expect(oppoDegraded.status, ProtectionHealthStatus.degraded);
      expect(
        oppoDegraded.issues,
        contains(ProtectionIssueCode.backgroundLocationMissing),
      );
      final oppoGuide = ProtectionHealthService.oemGuideFor('OPPO');
      expect(oppoGuide.oemDisplayName, contains('OPPO'));

      // 4. Vivo background service stopped while sharing -> degraded
      probe.permission = ProtectionLocationPermission.always;
      sharingActive = true;
      probe.backgroundServiceRunning = false;
      probe.nativeSignals = const NativeHealthSignals(
        notificationsEnabled: true,
        batteryOptimizationExempt: true,
        oemManufacturer: 'vivo',
        deviceModel: 'V2307',
        sdkInt: 34,
        hasOemAutoStartSettings: true,
      );
      final vivoDegraded = await service.checkHealth();
      expect(vivoDegraded.status, ProtectionHealthStatus.degraded);
      expect(
        vivoDegraded.issues,
        contains(ProtectionIssueCode.backgroundServiceStopped),
      );
      expect(
        ProtectionHealthService.oemGuideFor('vivo').oemDisplayName,
        contains('Vivo'),
      );

      // 5. GPS off -> critical
      probe.gpsEnabled = false;
      final criticalSnap = await service.checkHealth();
      expect(criticalSnap.status, ProtectionHealthStatus.critical);
      expect(
        criticalSnap.issues,
        contains(ProtectionIssueCode.gpsDisabled),
      );

      // 6. Location permission denied -> critical
      probe.gpsEnabled = true;
      probe.permission = ProtectionLocationPermission.deniedForever;
      final permCritical = await service.checkHealth();
      expect(permCritical.status, ProtectionHealthStatus.critical);
      expect(
        permCritical.issues,
        contains(ProtectionIssueCode.locationPermissionDenied),
      );

      service.dispose();
    });
  });

  group('R3.3: Backend sync, cooldown, recovery & AppState integration', () {
    test('syncs PUT /api/users/me/protection-health, emits family alert with cooldown & recovery, and reads GET /api/families/:id/protection-health', () async {
      final store = FakeBackendStore();
      var currentNow = DateTime.utc(2026, 12, 24, 10, 0, 0);
      store.nowProvider = () => currentNow;

      final parentApi = store.clientFor(uid: 'parent_1', email: 'p@gmail.com');
      final childApi = store.clientFor(uid: 'child_1', email: 'c@gmail.com');
      store.users['parent_1'] = {'uid': 'parent_1', 'displayName': 'Bố'};
      store.users['child_1'] = {'uid': 'child_1', 'displayName': 'Bé Na'};

      final createdFam = await parentApi.createFamily('Gia đình Na', relation: 'Bố');
      final famId = (createdFam['family'] as Map)['id'].toString();
      await parentApi.addFamilyMember(
        famId,
        uid: 'child_1',
        role: 'child',
        relation: 'Con',
      );

      final childProbe = _FakeProtectionHealthProbe();
      final childHealthService = ProtectionHealthService(
        probe: childProbe,
        apiProvider: () => childApi,
        clock: () => currentNow,
      );

      // Initial healthy sync -> no alerts
      await childHealthService.checkHealth(forceSync: true);
      expect(store.familyAlerts[famId], isNull);

      // Child turns off GPS -> critical -> creates protection_health_degraded alert
      childProbe.gpsEnabled = false;
      await childHealthService.checkHealth();
      final alerts1 = store.familyAlerts[famId] ?? [];
      expect(alerts1.length, 1);
      expect(alerts1.first['type'], 'protection_health_degraded');

      final parsedAlert = FamilyAlert.fromJson(alerts1.first);
      expect(parsedAlert.typeLabel, 'Sức khỏe bảo vệ suy giảm');
      expect(parsedAlert.isUrgent, isTrue);

      // Repeated critical sync 5 min later -> deduped within 30 min cooldown
      currentNow = currentNow.add(const Duration(minutes: 5));
      await childHealthService.checkHealth(forceSync: true);
      expect((store.familyAlerts[famId] ?? []).length, 1);

      // Child turns GPS back on -> healthy -> emits protection_health_recovered
      childProbe.gpsEnabled = true;
      currentNow = currentNow.add(const Duration(minutes: 1));
      await childHealthService.checkHealth();
      final alerts2 = store.familyAlerts[famId] ?? [];
      expect(alerts2.length, 2);
      expect(alerts2.first['type'], 'protection_health_recovered');
      expect(
        FamilyAlert.fromJson(alerts2.first).typeLabel,
        'Sức khỏe bảo vệ đã khôi phục',
      );

      // Parent AppState fetches family protection health
      final parentProbe = _FakeProtectionHealthProbe();
      final parentStorage = SecureStorageService(
        storage: _InMemoryFlutterSecureStorage(),
      );
      final crypto = CryptoService();
      final parentApp = AppState(
        authService: AuthService(
          apiClient: parentApi,
          cryptoService: crypto,
          secureStorage: parentStorage,
        ),
        cryptoService: crypto,
        apiClient: parentApi,
        realtimeService: store.realtime,
        secureStorage: parentStorage,
        pushService: _NoopPushService(),
        sosAudioService: SosAudioService(backend: _SilentAudioBackend()),
        protectionHealthService: ProtectionHealthService(
          probe: parentProbe,
          apiProvider: () => parentApi,
          clock: () => currentNow,
        ),
        batteryLevelReader: () async => 95,
      );
      await parentApp.signInWithTestAccount(
        email: 'p@gmail.com',
        displayName: 'Bố',
        uid: 'parent_1',
      );
      await parentApp.refreshFamilyData();
      expect(parentApp.familyProtectionHealth.length, 2);
      expect(
        parentApp.protectionHealthService.healthForMember('child_1')?.isHealthy,
        isTrue,
      );

      parentApp.dispose();
      childHealthService.dispose();
    });
  });

  group('R3.3: ProtectionHealthScreen UI & remediation', () {
    testWidgets('renders traffic-light banner, OEM guidance, family health list, and triggers remediation actions', (
      WidgetTester tester,
    ) async {
      final store = FakeBackendStore();
      final api = store.clientFor(uid: 'parent_1', email: 'p@gmail.com');
      store.users['parent_1'] = {'uid': 'parent_1', 'displayName': 'Bố'};
      store.users['child_1'] = {'uid': 'child_1', 'displayName': 'Bé Minh'};
      final fam = await api.createFamily('Nhà Minh', relation: 'Bố');
      final famId = (fam['family'] as Map)['id'].toString();
      await api.addFamilyMember(famId, uid: 'child_1', role: 'child');
      store.protectionHealthByUid['child_1'] = {
        'status': 'degraded',
        'issues': ['battery_optimization_active'],
        'oemManufacturer': 'OPPO',
        'batteryOptExempt': false,
        'gpsEnabled': true,
        'backgroundLocationGranted': true,
        'notificationsEnabled': true,
        'backgroundServiceRunning': true,
      };

      final probe = _FakeProtectionHealthProbe()
        ..gpsEnabled = false
        ..nativeSignals = const NativeHealthSignals(
          notificationsEnabled: true,
          batteryOptimizationExempt: false,
          oemManufacturer: 'Xiaomi',
          deviceModel: 'Redmi Note 13',
          sdkInt: 34,
          hasOemAutoStartSettings: true,
        );
      final service = ProtectionHealthService(
        probe: probe,
        apiProvider: () => api,
      );

      await tester.pumpWidget(
        MaterialApp(
          home: ProtectionHealthScreen(service: service, familyId: famId),
        ),
      );
      await tester.pumpAndSettle();

      // Critical banner shown because GPS is off
      expect(
        find.byKey(const Key('protection_health_banner_critical')),
        findsOneWidget,
      );
      expect(find.text('Nghiêm trọng'), findsAtLeastNWidgets(1));

      // Tap remediation for gps_disabled
      await tester.tap(find.byKey(const Key('remediate_gps_disabled_btn')));
      await tester.pumpAndSettle();
      expect(probe.openedLocationCount, 1);

      // Scroll to OEM wizard and tap AutoStart + Battery Optimization buttons
      final mainScrollable = find.byType(Scrollable).first;
      await tester.scrollUntilVisible(
        find.byKey(const Key('open_oem_autostart_btn')),
        200,
        scrollable: mainScrollable,
      );
      await tester.ensureVisible(
        find.byKey(const Key('open_oem_autostart_btn')),
      );
      await tester.pumpAndSettle();
      expect(
        find.textContaining('Xiaomi / Redmi / POCO (MIUI / HyperOS)'),
        findsOneWidget,
      );

      await tester.tap(find.byKey(const Key('open_oem_autostart_btn')));
      await tester.pumpAndSettle();
      expect(probe.openedOemAutoStartCount, 1);

      await tester.ensureVisible(find.byKey(const Key('open_battery_opt_btn')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('open_battery_opt_btn')));
      await tester.pumpAndSettle();
      expect(probe.openedBatteryOptCount, 1);

      // Scroll to family health list
      await tester.scrollUntilVisible(
        find.byKey(const Key('family_health_member_child_1')),
        200,
        scrollable: mainScrollable,
      );
      expect(
        find.byKey(const Key('family_health_member_child_1')),
        findsOneWidget,
      );
      expect(find.text('Bé Minh'), findsOneWidget);

      service.dispose();
    });
  });
}
