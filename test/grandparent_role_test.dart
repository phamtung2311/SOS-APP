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
import 'package:sos_safe_family/data/services/emergency_medical_card_service.dart';
import 'package:sos_safe_family/data/services/external_sos_trigger_service.dart';
import 'package:sos_safe_family/data/services/push_service.dart';
import 'package:sos_safe_family/data/services/secure_storage_service.dart';
import 'package:sos_safe_family/data/services/sos_audio_service.dart';
import 'package:sos_safe_family/presentation/screens/grandparent_home_screen.dart';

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

class _NoopMedicalCardLockTransport implements MedicalCardLockTransport {
  @override
  Future<bool> clearLockScreenCard() async => true;

  @override
  Future<bool> isLockScreenCardActive() async => false;

  @override
  Future<MedicalCardLockSyncResult> syncLockScreenCard(
    Map<String, dynamic> cardSummary,
  ) async => const MedicalCardLockSyncResult(
    status: MedicalCardLockSyncStatus.posted,
    cacheSaved: true,
    notificationPosted: true,
  );

  @override
  Future<bool> openNotificationSettings() async => true;

  @override
  Future<bool> requestNotificationPermission() async => true;

  @override
  void cancelPendingConfirmation() {}
}

class _FakeEmergencyDialer implements EmergencyDialer {
  final List<String> dialedNumbers = <String>[];

  @override
  Future<bool> dialNumber(String number, {bool dryRun = false}) async {
    dialedNumbers.add(number);
    return true;
  }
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

Future<AppState> _buildTestAppState({
  required FakeBackendApiClient api,
  required _FakeEmergencyDialer dialer,
  required String uid,
  required String email,
  required String displayName,
}) async {
  final storage = SecureStorageService(
    storage: _InMemoryFlutterSecureStorage(),
  );
  final crypto = CryptoService();
  final auth = AuthService(
    secureStorage: storage,
    cryptoService: crypto,
    apiClient: api,
  );
  final medicalService = EmergencyMedicalCardService(
    lockTransport: _NoopMedicalCardLockTransport(),
    dialer: dialer,
    secureStorage: storage,
    cryptoService: crypto,
  );
  final appState = AppState(
    secureStorage: storage,
    cryptoService: crypto,
    authService: auth,
    apiClient: api,
    realtimeService: api.store.realtime,
    pushService: _NoopPushService(),
    sosAudioService: SosAudioService(backend: _SilentAudioBackend()),
    emergencyMedicalCardService: medicalService,
    externalSosTriggerService: ExternalSosTriggerService(
      transport: _NoopExternalTriggerTransport(),
    ),
    batteryLevelReader: () async => 88,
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

  group('R4.4: FamilyRole.elder model preservation', () {
    test(
      'normalizes elder distinctly from parent and marks isMonitoredRole',
      () {
        expect(FamilyRole.normalize('elder'), FamilyRole.elder);
        expect(FamilyRole.normalize('Ông/Bà'), FamilyRole.elder);
        expect(FamilyRole.label('elder'), 'Ông/Bà');

        final member = FamilyMember.fromJson({
          'uid': 'elder_1',
          'displayName': 'Ông Nội',
          'role': 'elder',
          'relation': 'Ông',
        });
        expect(member.isElder, isTrue);
        expect(member.isParent, isFalse);
        expect(member.isChild, isFalse);
        expect(member.isMonitoredRole, isTrue);
        expect(member.roleLabel, 'Ông/Bà');

        final family = Family.fromJson({
          'id': 'fam_1',
          'name': 'Nhà Họ Phạm',
          'myRole': 'elder',
          'members': [
            {'uid': 'parent_1', 'displayName': 'Bố', 'role': 'parent'},
            {'uid': 'elder_1', 'displayName': 'Ông Nội', 'role': 'elder'},
          ],
        });
        expect(family.iAmElder, isTrue);
        expect(family.iAmParent, isFalse);
        expect(family.iAmMonitoredRole, isTrue);
        expect(family.elders.map((e) => e.uid), ['elder_1']);
        expect(
          FamilyAlert.fromJson({
            'id': 'a1',
            'familyId': 'fam_1',
            'type': 'elder_morning_checkin',
          }).typeLabel,
          'Ông/Bà đã check-in buổi sáng',
        );
      },
    );
  });

  group('R4.4: Elder check-in idempotency, medication reminders & GrandparentHomeScreen', () {
    test('elder check-in is idempotent per day and medication reminders round-trip', () async {
      final store = FakeBackendStore();
      final parentApi = store.clientFor(
        uid: 'parent_uid_1',
        email: 'parent1@example.com',
      );
      final elderApi = store.clientFor(
        uid: 'elder_uid_1',
        email: 'elder1@example.com',
      );

      final parentDialer = _FakeEmergencyDialer();
      final elderDialer = _FakeEmergencyDialer();
      final parentState = await _buildTestAppState(
        api: parentApi,
        dialer: parentDialer,
        uid: 'parent_uid_1',
        email: 'parent1@example.com',
        displayName: 'Phụ huynh Minh',
      );
      final elderState = await _buildTestAppState(
        api: elderApi,
        dialer: elderDialer,
        uid: 'elder_uid_1',
        email: 'elder1@example.com',
        displayName: 'Ông Nội An',
      );

      var disposed = false;
      addTearDown(() {
        if (!disposed) {
          parentState.dispose();
          elderState.dispose();
        }
      });

      // Parent creates family and invite code for role 'elder'
      final famResp = await parentApi.post('/api/families', {
        'name': 'Gia đình Bình An',
      });
      final familyId = (famResp['family'] as Map)['id'].toString();
      final inviteResp = await parentApi.post(
        '/api/families/$familyId/invite-codes',
        {'role': 'elder', 'relation': 'Ông nội'},
      );
      await elderApi.post('/api/families/join', {'code': inviteResp['code']});

      await parentState.refreshFamilyData();
      await elderState.refreshFamilyData();

      expect(elderState.myFamilyRole, FamilyRole.elder);
      expect(elderState.isFamilyElderAccount, isTrue);
      expect(elderState.isGrandparentMode, isTrue);
      expect(elderState.hasElderCheckedInToday, isFalse);

      // First check-in creates checkin + alert
      final firstCheckin = await elderState.submitElderMorningCheckin();
      expect(firstCheckin.ok, isTrue);
      expect(firstCheckin.alreadyCheckedIn, isFalse);
      expect(elderState.hasElderCheckedInToday, isTrue);
      final alertCountAfterFirst = store.familyAlerts[familyId]!.length;

      // Second same-day check-in is idempotent
      final secondCheckin = await elderState.submitElderMorningCheckin();
      expect(secondCheckin.ok, isTrue);
      expect(secondCheckin.alreadyCheckedIn, isTrue);
      expect(store.familyAlerts[familyId]!.length, alertCountAfterFirst);

      // Parent creates medication reminder for elder
      final medErr = await parentState.createMedicationReminder(
        targetUid: 'elder_uid_1',
        medicationName: 'Thuốc huyết áp Amlodipine',
        dosage: '1 viên sau ăn sáng',
        timeOfDay: '08:00',
      );
      expect(medErr, isNull);

      await elderState.refreshFamilyData();
      expect(elderState.todayMedicationTasks.length, 1);
      final task = elderState.todayMedicationTasks.first;
      expect(task.category, 'medicine');
      expect(task.title, contains('Thuốc huyết áp Amlodipine'));
      expect(task.isOpen, isTrue);

      // Elder marks medicine done
      final doneErr = await elderState.markFamilyTaskDone(task);
      expect(doneErr, isNull);
      expect(elderState.todayMedicationTasks.first.isDone, isTrue);
    });

    testWidgets(
      'GrandparentHomeScreen enforces >=68dp targets, 1-tap check-in, medicine done, dial & SOS',
      (tester) async {
        final store = FakeBackendStore();
        final parentApi = store.clientFor(
          uid: 'parent_uid_w1',
          email: 'parentw1@example.com',
        );
        final elderApi = store.clientFor(
          uid: 'elder_uid_w1',
          email: 'elderw1@example.com',
        );
        final dialer = _FakeEmergencyDialer();
        final parentDialer = _FakeEmergencyDialer();

        final parentState = await _buildTestAppState(
          api: parentApi,
          dialer: parentDialer,
          uid: 'parent_uid_w1',
          email: 'parentw1@example.com',
          displayName: 'Phụ huynh Hoa',
        );
        final elderState = await _buildTestAppState(
          api: elderApi,
          dialer: dialer,
          uid: 'elder_uid_w1',
          email: 'elderw1@example.com',
          displayName: 'Bà Ngoại Lan',
        );
        var disposed = false;
        addTearDown(() {
          if (!disposed) {
            parentState.dispose();
            elderState.dispose();
          }
        });

        final famResp = await parentApi.post('/api/families', {
          'name': 'Gia đình Hạnh Phúc',
        });
        final familyId = (famResp['family'] as Map)['id'].toString();
        await parentApi.post('/api/families/$familyId/members', {
          'uid': 'elder_uid_w1',
          'role': 'elder',
          'relation': 'Bà ngoại',
        });
        await parentApi.post('/api/families/$familyId/medication-reminders', {
          'targetUid': 'elder_uid_w1',
          'medicationName': 'Vitamin D3',
          'dosage': '1 viên',
          'timeOfDay': '07:30',
        });

        await elderState.refreshFamilyData();
        final medTaskId = elderState.todayMedicationTasks.first.id;

        await tester.pumpWidget(
          AppScope(
            state: elderState,
            child: const MaterialApp(
              home: GrandparentHomeScreen(dryRunDial: true),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Verify >= 68dp touch targets & large readable typography
        final checkinBtn = find.byKey(const Key('elder_morning_checkin_btn'));
        final medBtn = find.byKey(Key('elder_med_done_$medTaskId'));
        final callBtn = find.byKey(const Key('elder_call_family_btn'));
        final sosBtn = find.byKey(const Key('elder_sos_btn'));

        expect(checkinBtn, findsOneWidget);
        expect(medBtn, findsOneWidget);
        expect(callBtn, findsOneWidget);
        expect(sosBtn, findsOneWidget);

        expect(tester.getSize(checkinBtn).height, greaterThanOrEqualTo(68));
        expect(tester.getSize(medBtn).height, greaterThanOrEqualTo(68));
        expect(tester.getSize(callBtn).height, greaterThanOrEqualTo(68));
        expect(tester.getSize(sosBtn).height, greaterThanOrEqualTo(68));

        final titleText = tester.widget<Text>(
          find.text('CHÀO BUỔI SÁNG — TÔI ỔN'),
        );
        expect(titleText.style?.fontSize ?? 0, greaterThanOrEqualTo(22));

        // 1-tap morning check-in
        await tester.tap(checkinBtn);
        await tester.pumpAndSettle();
        expect(find.textContaining('Đã check-in hôm nay'), findsOneWidget);

        // 1-tap medicine completion
        await tester.ensureVisible(medBtn);
        await tester.tap(medBtn);
        await tester.pumpAndSettle();
        expect(find.text('Đã uống xong'), findsOneWidget);
        // Dismiss active SnackBar so bottom SOS button isn't obscured
        ScaffoldMessenger.of(tester.element(find.byType(GrandparentHomeScreen)))
            .clearSnackBars();
        await tester.pumpAndSettle();

        // Call family -> dial 115 via FakeEmergencyDialer (zero real call)
        await tester.ensureVisible(callBtn);
        await tester.tap(callBtn);
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('elder_dial_115_btn')));
        await tester.pumpAndSettle();
        expect(dialer.dialedNumbers, contains('115'));

        // Giant SOS button triggers manual SOS
        await tester.ensureVisible(sosBtn);
        await tester.pumpAndSettle();
        await tester.tap(sosBtn);
        await tester.pump();
        for (var i = 0; i < 20 && store.sosEvents.isEmpty; i++) {
          await tester.pump(const Duration(milliseconds: 50));
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 25)),
          );
        }
        await tester.pumpAndSettle();
        expect(elderState.isSosActive, isTrue);
        expect(
          store.sosEvents.isNotEmpty,
          isTrue,
          reason: 'sosError=${elderState.sosError}',
        );

        // Unmount widget tree and cancel periodic location timers before _verifyInvariants
        await tester.pumpWidget(const SizedBox.shrink());
        disposed = true;
        parentState.dispose();
        elderState.dispose();
        await tester.pump();
      },
    );
  });
}
