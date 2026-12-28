import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sos_safe_family/core/app_state.dart';
import 'package:sos_safe_family/data/models/medical_card.dart';
import 'package:sos_safe_family/data/services/auth_service.dart';
import 'package:sos_safe_family/data/services/crypto_service.dart';
import 'package:sos_safe_family/data/services/emergency_medical_card_service.dart';
import 'package:sos_safe_family/data/services/push_service.dart';
import 'package:sos_safe_family/data/services/secure_storage_service.dart';
import 'package:sos_safe_family/data/services/sos_audio_service.dart';
import 'package:sos_safe_family/presentation/screens/medical_card_screen.dart';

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

class _FakeMedicalCardLockTransport implements MedicalCardLockTransport {
  final List<Map<String, dynamic>> syncedPayloads = <Map<String, dynamic>>[];
  int clearCount = 0;
  int openSettingsCount = 0;
  int requestPermissionCount = 0;
  bool notificationActiveForConfirm = true;
  late final MedicalCardNotificationConfirmer confirmer =
      MedicalCardNotificationConfirmer(
        isNotificationActive: () async => notificationActiveForConfirm,
        checkDelays: const <Duration>[
          Duration(milliseconds: 5),
          Duration(milliseconds: 5),
          Duration(milliseconds: 5),
        ],
      );
  bool requestPermissionGranted = false;
  bool active = false;
  final List<MedicalCardLockSyncResult> syncResultQueue =
      <MedicalCardLockSyncResult>[];
  MedicalCardLockSyncResult nextSyncResult = const MedicalCardLockSyncResult(
    status: MedicalCardLockSyncStatus.posted,
    cacheSaved: true,
    notificationPosted: true,
    hasPostPermission: true,
    notificationsEnabled: true,
    channelImportance: 3,
    notificationActive: true,
  );

  @override
  Future<MedicalCardLockSyncResult> syncLockScreenCard(
    Map<String, dynamic> cardSummary,
  ) async {
    syncedPayloads.add(Map<String, dynamic>.from(cardSummary));
    final result = syncResultQueue.isNotEmpty
        ? syncResultQueue.removeAt(0)
        : nextSyncResult;
    active = result.cacheSaved;
    return confirmer.confirm(result);
  }

  @override
  @override
  void cancelPendingConfirmation() => confirmer.cancel();

  @override
  Future<bool> clearLockScreenCard() async {
    confirmer.cancel();
    clearCount++;
    active = false;
    return true;
  }

  @override
  Future<bool> isLockScreenCardActive() async => active;

  @override
  Future<bool> openNotificationSettings() async {
    openSettingsCount++;
    return true;
  }

  @override
  Future<bool> requestNotificationPermission() async {
    requestPermissionCount++;
    return requestPermissionGranted;
  }
}

class _FakeEmergencyDialer implements EmergencyDialer {
  final List<String> dialedNumbers = <String>[];

  @override
  Future<bool> dialNumber(String number, {bool dryRun = false}) async {
    dialedNumbers.add(number);
    return true;
  }
}

class _ThrowingCryptoService extends CryptoService {
  bool throwOnEncrypt = false;

  @override
  Future<EncryptedPayload> encryptTextMessage(
    String plaintext,
    Uint8List sharedKey,
  ) {
    if (throwOnEncrypt) {
      throw StateError('forced encrypt failure');
    }
    return super.encryptTextMessage(plaintext, sharedKey);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  group('R4.2: EmergencyMedicalCardService (Zero-Server-PHI, Lock-Screen OFF default)', () {
    test('defaults showOnLockScreen to false, encrypts PHI locally, and syncs/clears lock screen only on explicit opt-in', () async {
      final transport = _FakeMedicalCardLockTransport();
      final dialer = _FakeEmergencyDialer();
      final storage = SecureStorageService(
        storage: _InMemoryFlutterSecureStorage(),
      );
      final service = EmergencyMedicalCardService(
        lockTransport: transport,
        dialer: dialer,
        secureStorage: storage,
      );

      // Synchronous default OFF before initialize()
      expect(service.isLockScreenEnabled, isFalse);
      expect(const MedicalCard().showOnLockScreen, isFalse);

      await service.initialize();
      expect(service.isLockScreenEnabled, isFalse);
      expect(transport.syncedPayloads, isEmpty);

      // Save PHI with default showOnLockScreen == false -> NEVER calls syncLockScreenCard
      await service.saveCard(
        const MedicalCard(
          fullName: 'Nguyễn Minh An',
          dateOfBirth: '15/08/1998',
          bloodType: 'AB-',
          allergies: ['Penicillin', 'Hai san'],
          chronicConditions: ['Hen suyen'],
          medications: ['Ventolin'],
          emergencyContacts: [
            MedicalEmergencyContact(
              name: 'Mẹ',
              phone: '0900000001',
              relation: 'Mẹ',
            ),
          ],
          notes: 'Mang theo binh xit',
        ),
      );
      expect(transport.syncedPayloads, isEmpty);
      expect(transport.clearCount, greaterThanOrEqualTo(1));

      // Verify SharedPreferences stores ONLY encrypted ciphertext (Zero plaintext PHI)
      final prefs = await SharedPreferences.getInstance();
      final blob = prefs.getString(
        EmergencyMedicalCardService.prefEncryptedCardKey,
      );
      expect(blob, isNotNull);
      expect(blob!.contains('AB-'), isFalse);
      expect(blob.contains('Penicillin'), isFalse);
      expect(blob.contains('Hen suyen'), isFalse);
      expect(blob.contains('0900000001'), isFalse);

      // Reload from encrypted local storage
      final reloaded = EmergencyMedicalCardService(
        lockTransport: transport,
        dialer: dialer,
        secureStorage: storage,
      );
      await reloaded.initialize();
      expect(reloaded.card.fullName, 'Nguyễn Minh An');
      expect(reloaded.card.bloodType, 'AB-');
      expect(reloaded.card.allergies, ['Penicillin', 'Hai san']);
      expect(reloaded.isLockScreenEnabled, isFalse);

      // Explicit opt-in -> syncs lock-screen summary
      await reloaded.setShowOnLockScreen(true);
      expect(reloaded.isLockScreenEnabled, isTrue);
      expect(transport.active, isTrue);
      expect(transport.syncedPayloads.length, 1);
      expect(transport.syncedPayloads.first['bloodType'], 'AB-');

      // Turn OFF -> immediately clears lock-screen cache
      await reloaded.setShowOnLockScreen(false);
      expect(reloaded.isLockScreenEnabled, isFalse);
      expect(transport.active, isFalse);

      // Re-enable then wipe() -> deletes local card & clears lock screen
      await reloaded.setShowOnLockScreen(true);
      expect(transport.active, isTrue);
      await reloaded.wipe();
      expect(reloaded.isLockScreenEnabled, isFalse);
      expect(reloaded.card.bloodType, isEmpty);
      expect(transport.active, isFalse);
      expect(
        prefs.getString(EmergencyMedicalCardService.prefEncryptedCardKey),
        isNull,
      );

      service.dispose();
      reloaded.dispose();
    });

    test('Zero-Server-PHI: AppState saves/toggles medical card with zero HTTP calls and wipes on signOut', () async {
      final store = FakeBackendStore();
      final api = store.clientFor(uid: 'demo_m1', email: 'm1@gmail.com');
      final transport = _FakeMedicalCardLockTransport();
      final dialer = _FakeEmergencyDialer();
      final storage = SecureStorageService(
        storage: _InMemoryFlutterSecureStorage(),
      );
      final crypto = CryptoService();
      final medService = EmergencyMedicalCardService(
        lockTransport: transport,
        dialer: dialer,
        secureStorage: storage,
        cryptoService: crypto,
      );

      final appState = AppState(
        authService: AuthService(
          apiClient: api,
          cryptoService: crypto,
          secureStorage: storage,
        ),
        cryptoService: crypto,
        apiClient: api,
        realtimeService: store.realtime,
        secureStorage: storage,
        pushService: _NoopPushService(),
        sosAudioService: SosAudioService(backend: _SilentAudioBackend()),
        emergencyMedicalCardService: medService,
        batteryLevelReader: () async => 90,
      );

      await appState.signInWithTestAccount(
        email: 'm1@gmail.com',
        displayName: 'An',
        uid: 'demo_m1',
      );
      await Future<void>.delayed(const Duration(milliseconds: 30));
      api.recordedCalls.clear();

      await appState.saveMedicalCard(
        const MedicalCard(
          fullName: 'An',
          bloodType: 'O+',
          allergies: ['Phan hoa'],
        ),
      );
      await appState.setMedicalCardLockScreenEnabled(true);

      // Zero HTTP calls for medical card PHI!
      expect(api.recordedCalls, isEmpty);
      expect(transport.active, isTrue);

      // signOut (also triggered by REMOTE_WIPE) clears lock screen card
      await appState.signOut();
      await Future<void>.delayed(const Duration(milliseconds: 30));
      expect(transport.active, isFalse);

      appState.dispose();
    });
  });

  group('R4.2: MedicalCardScreen UI & Quick Dial 112/113/114/115', () {
    testWidgets(
      'dials 112, 113, 114, 115 via FakeEmergencyDialer and toggles lock screen switch',
      (WidgetTester tester) async {
        final transport = _FakeMedicalCardLockTransport();
        final dialer = _FakeEmergencyDialer();
        final storage = SecureStorageService(
          storage: _InMemoryFlutterSecureStorage(),
        );
        final service = EmergencyMedicalCardService(
          lockTransport: transport,
          dialer: dialer,
          secureStorage: storage,
        );
        await service.initialize();

        await tester.pumpWidget(
          MaterialApp(home: MedicalCardScreen(service: service)),
        );
        await tester.pumpAndSettle();

        // Quick dial buttons 112, 113, 114, 115
        await tester.tap(find.byKey(const Key('quick_dial_112')));
        await tester.tap(find.byKey(const Key('quick_dial_113')));
        await tester.tap(find.byKey(const Key('quick_dial_114')));
        await tester.tap(find.byKey(const Key('quick_dial_115')));
        await tester.pump();
        expect(dialer.dialedNumbers, ['112', '113', '114', '115']);

        // Lock screen defaults OFF; toggling ON syncs lock screen card
        expect(service.isLockScreenEnabled, isFalse);
        final mainScrollable = find.byType(Scrollable).first;
        await tester.scrollUntilVisible(
          find.byKey(const Key('medical_card_lockscreen_switch')),
          200,
          scrollable: mainScrollable,
        );
        await tester.ensureVisible(
          find.byKey(const Key('medical_card_lockscreen_switch')),
        );
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const Key('medical_card_lockscreen_switch')),
        );
        await tester.pumpAndSettle();
        expect(service.isLockScreenEnabled, isTrue);
        expect(transport.active, isTrue);

        service.dispose();
      },
    );
  });

  group('Hồi quy: lối tắt màn hình khóa không báo thành công giả', () {
    test(
      'thiếu quyền thông báo: giữ opt-in, báo đúng trạng thái và hướng dẫn',
      () async {
        final transport = _FakeMedicalCardLockTransport()
          ..nextSyncResult = const MedicalCardLockSyncResult(
            status: MedicalCardLockSyncStatus.permissionDenied,
            cacheSaved: true,
            notificationPosted: false,
            hasPostPermission: false,
            notificationsEnabled: false,
            notificationActive: false,
          );
        final service = EmergencyMedicalCardService(
          lockTransport: transport,
          dialer: _FakeEmergencyDialer(),
          secureStorage: SecureStorageService(
            storage: _InMemoryFlutterSecureStorage(),
          ),
        );
        await service.initialize();
        await service.saveCard(
          const MedicalCard(fullName: 'Người dùng kiểm thử', bloodType: 'O+'),
        );

        final result = await service.setShowOnLockScreen(true);

        expect(result.isPosted, isFalse);
        expect(result.needsNotificationSettings, isTrue);
        expect(result.userMessage, contains('quyền thông báo'));
        expect(
          service.lastLockSyncResult?.status,
          MedicalCardLockSyncStatus.permissionDenied,
        );
        // Opt-in của người dùng được giữ để đồng bộ lại sau khi cấp quyền.
        expect(service.isLockScreenEnabled, isTrue);

        // Sau khi cấp quyền, đồng bộ lại đăng được lối tắt.
        transport.nextSyncResult = const MedicalCardLockSyncResult(
          status: MedicalCardLockSyncStatus.posted,
          cacheSaved: true,
          notificationPosted: true,
        );
        final retry = await service.resyncLockScreenCard();
        expect(retry?.isPosted, isTrue);

        service.dispose();
      },
    );

    test('parse trạng thái native: channel bị chặn và bị hạ mức hiển thị', () {
      final blocked = MedicalCardLockSyncResult.fromNative(<String, dynamic>{
        'ok': false,
        'status': 'channel_blocked',
        'cacheSaved': true,
        'notificationPosted': false,
        'hasPostPermission': true,
        'notificationsEnabled': true,
        'channelImportance': 0,
        'notificationActive': false,
      });
      expect(blocked.status, MedicalCardLockSyncStatus.channelBlocked);
      expect(blocked.isPosted, isFalse);
      expect(blocked.needsNotificationSettings, isTrue);
      expect(blocked.channelImportance, 0);

      final low = MedicalCardLockSyncResult.fromNative(<String, dynamic>{
        'ok': false,
        'status': 'posted_low_importance',
        'cacheSaved': true,
        'notificationPosted': true,
        'channelImportance': 2,
        'notificationActive': true,
      });
      expect(low.status, MedicalCardLockSyncStatus.postedLowImportance);
      expect(low.isPosted, isFalse);
      expect(low.userMessage, contains('nhóm thông báo im lặng'));
    });

    test(
      'MethodChannel transport chuyển đúng trạng thái và mở cài đặt',
      () async {
        const channel = MethodChannel('vn.atbm.sos/medical_card_test');
        final calls = <String>[];
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, (call) async {
              calls.add(call.method);
              return switch (call.method) {
                'syncLockScreenCard' => <String, dynamic>{
                  'ok': false,
                  'status': 'permission_denied',
                  'cacheSaved': true,
                  'notificationPosted': false,
                  'hasPostPermission': false,
                  'notificationsEnabled': false,
                  'channelImportance': 3,
                  'notificationActive': false,
                },
                'openNotificationSettings' => true,
                _ => null,
              };
            });
        addTearDown(() {
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
              .setMockMethodCallHandler(channel, null);
        });

        final transport = MethodChannelMedicalCardLockTransport(
          channel: channel,
        );
        final result = await transport.syncLockScreenCard(<String, dynamic>{
          'showOnLockScreen': true,
          'bloodType': 'O+',
        });
        expect(result.status, MedicalCardLockSyncStatus.permissionDenied);
        expect(result.cacheSaved, isTrue);
        expect(result.notificationPosted, isFalse);
        expect(await transport.openNotificationSettings(), isTrue);
        expect(calls, ['syncLockScreenCard', 'openNotificationSettings']);
      },
    );

    testWidgets('UI cảnh báo khi thiếu quyền và có nút mở cài đặt thông báo', (
      WidgetTester tester,
    ) async {
      final transport = _FakeMedicalCardLockTransport()
        ..nextSyncResult = const MedicalCardLockSyncResult(
          status: MedicalCardLockSyncStatus.permissionDenied,
          cacheSaved: true,
          notificationPosted: false,
          hasPostPermission: false,
          notificationsEnabled: false,
        );
      final service = EmergencyMedicalCardService(
        lockTransport: transport,
        dialer: _FakeEmergencyDialer(),
        secureStorage: SecureStorageService(
          storage: _InMemoryFlutterSecureStorage(),
        ),
      );
      await service.initialize();

      await tester.pumpWidget(
        MaterialApp(home: MedicalCardScreen(service: service)),
      );
      await tester.pumpAndSettle();

      final mainScrollable = find.byType(Scrollable).first;
      await tester.scrollUntilVisible(
        find.byKey(const Key('medical_card_lockscreen_switch')),
        200,
        scrollable: mainScrollable,
      );
      await tester.ensureVisible(
        find.byKey(const Key('medical_card_lockscreen_switch')),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('medical_card_lockscreen_switch')));
      await tester.pumpAndSettle();

      // Không báo thành công giả: hiện cảnh báo đúng tình trạng.
      expect(
        find.byKey(const Key('medical_card_lock_warning')),
        findsOneWidget,
      );
      expect(find.textContaining('chưa có quyền thông báo'), findsWidgets);
      expect(
        find.textContaining('Đã bật hiển thị Thẻ Y Tế trên màn hình khóa.'),
        findsNothing,
      );

      await tester.ensureVisible(
        find.byKey(const Key('medical_card_open_notification_settings_btn')),
      );
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const Key('medical_card_open_notification_settings_btn')),
      );
      await tester.pump();
      expect(transport.openSettingsCount, 1);

      service.dispose();
    });

    test(
      'bật opt-in thiếu quyền: xin quyền theo thao tác, được cấp thì đăng lại',
      () async {
        final transport = _FakeMedicalCardLockTransport()
          ..requestPermissionGranted = true
          ..syncResultQueue.addAll(<MedicalCardLockSyncResult>[
            const MedicalCardLockSyncResult(
              status: MedicalCardLockSyncStatus.permissionDenied,
              cacheSaved: true,
              notificationPosted: false,
              hasPostPermission: false,
            ),
            const MedicalCardLockSyncResult(
              status: MedicalCardLockSyncStatus.posted,
              cacheSaved: true,
              notificationPosted: true,
              hasPostPermission: true,
              deviceManufacturer: 'Xiaomi',
            ),
          ]);
        final service = EmergencyMedicalCardService(
          lockTransport: transport,
          dialer: _FakeEmergencyDialer(),
          secureStorage: SecureStorageService(
            storage: _InMemoryFlutterSecureStorage(),
          ),
        );
        await service.initialize();
        await service.saveCard(
          const MedicalCard(fullName: 'Người dùng kiểm thử', bloodType: 'O+'),
        );
        // Lưu thẻ khi chưa opt-in không tự xin quyền.
        expect(transport.requestPermissionCount, 0);

        final result = await service.setShowOnLockScreen(true);

        expect(transport.requestPermissionCount, 1);
        expect(result.isPosted, isTrue);
        expect(result.isMiuiFamilyDevice, isTrue);
        // Tạo được lối tắt không đồng nghĩa chắc chắn hiện màn hình khóa.
        expect(result.userMessage, contains('Đã tạo lối tắt Thẻ Y tế'));
        expect(result.userMessage, contains('khóa máy để kiểm tra'));
        expect(result.userMessage, isNot(contains('active')));
        expect(
          result.userMessage,
          isNot(contains('đang hiển thị trên màn hình khóa')),
        );
        service.dispose();
      },
    );

    test(
      'bật opt-in bị từ chối quyền: báo đúng và hướng dẫn mở Cài đặt',
      () async {
        final transport = _FakeMedicalCardLockTransport()
          ..requestPermissionGranted = false
          ..nextSyncResult = const MedicalCardLockSyncResult(
            status: MedicalCardLockSyncStatus.permissionDenied,
            cacheSaved: true,
            notificationPosted: false,
            hasPostPermission: false,
            notificationsEnabled: false,
          );
        final service = EmergencyMedicalCardService(
          lockTransport: transport,
          dialer: _FakeEmergencyDialer(),
          secureStorage: SecureStorageService(
            storage: _InMemoryFlutterSecureStorage(),
          ),
        );
        await service.initialize();

        final result = await service.setShowOnLockScreen(true);

        expect(transport.requestPermissionCount, 1);
        expect(result.status, MedicalCardLockSyncStatus.permissionDenied);
        expect(result.isPosted, isFalse);
        expect(result.needsNotificationSettings, isTrue);
        expect(result.userMessage, contains('Cài đặt'));
        service.dispose();
      },
    );

    testWidgets(
      'quay lại từ Settings: đồng bộ lại, hiện hướng dẫn MIUI và nút cài đặt',
      (WidgetTester tester) async {
        final transport = _FakeMedicalCardLockTransport()
          ..requestPermissionGranted = false
          ..nextSyncResult = const MedicalCardLockSyncResult(
            status: MedicalCardLockSyncStatus.permissionDenied,
            cacheSaved: true,
            notificationPosted: false,
            hasPostPermission: false,
            notificationsEnabled: false,
            deviceManufacturer: 'Xiaomi',
          );
        final service = EmergencyMedicalCardService(
          lockTransport: transport,
          dialer: _FakeEmergencyDialer(),
          secureStorage: SecureStorageService(
            storage: _InMemoryFlutterSecureStorage(),
          ),
        );
        await service.initialize();

        await tester.pumpWidget(
          MaterialApp(home: MedicalCardScreen(service: service)),
        );
        await tester.pumpAndSettle();

        final mainScrollable = find.byType(Scrollable).first;
        await tester.scrollUntilVisible(
          find.byKey(const Key('medical_card_lockscreen_switch')),
          200,
          scrollable: mainScrollable,
        );
        await tester.ensureVisible(
          find.byKey(const Key('medical_card_lockscreen_switch')),
        );
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const Key('medical_card_lockscreen_switch')),
        );
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('medical_card_lock_warning')),
          findsOneWidget,
        );
        expect(transport.requestPermissionCount, 1);

        // Người dùng cấp quyền trong Cài đặt rồi quay lại ứng dụng.
        transport.nextSyncResult = const MedicalCardLockSyncResult(
          status: MedicalCardLockSyncStatus.posted,
          cacheSaved: true,
          notificationPosted: true,
          hasPostPermission: true,
          notificationsEnabled: true,
          channelImportance: 3,
          notificationActive: true,
          deviceManufacturer: 'Xiaomi',
        );
        for (final state in <AppLifecycleState>[
          AppLifecycleState.inactive,
          AppLifecycleState.hidden,
          AppLifecycleState.paused,
          AppLifecycleState.hidden,
          AppLifecycleState.inactive,
          AppLifecycleState.resumed,
        ]) {
          tester.binding.handleAppLifecycleStateChanged(state);
        }
        await tester.pumpAndSettle();

        expect(
          find.byKey(const Key('medical_card_lock_status')),
          findsOneWidget,
        );
        expect(find.textContaining('Đã tạo lối tắt Thẻ Y tế'), findsWidgets);
        expect(find.textContaining('active'), findsNothing);
        // Hướng dẫn chi tiết nằm trong mục mở rộng.
        expect(
          find.byKey(const Key('medical_card_lock_guidance_tile')),
          findsOneWidget,
        );
        await tester.ensureVisible(
          find.byKey(const Key('medical_card_lock_guidance_tile')),
        );
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const Key('medical_card_lock_guidance_tile')),
        );
        await tester.pumpAndSettle();
        expect(find.textContaining('Xiaomi/Redmi'), findsWidgets);
        expect(
          find.textContaining('đang hiển thị trên màn hình khóa'),
          findsNothing,
        );
        // Luôn có đường dẫn cài đặt kể cả khi thông báo đã đăng.
        expect(
          find.byKey(const Key('medical_card_open_notification_settings_btn')),
          findsOneWidget,
        );

        service.dispose();
      },
    );

    test('xác nhận chậm: chờ bất đồng bộ rồi mới báo đã đăng', () async {
      var checks = 0;
      final confirmer = MedicalCardNotificationConfirmer(
        isNotificationActive: () async => ++checks >= 3,
        checkDelays: const <Duration>[
          Duration(milliseconds: 1),
          Duration(milliseconds: 1),
          Duration(milliseconds: 1),
          Duration(milliseconds: 1),
        ],
      );
      const pending = MedicalCardLockSyncResult(
        status: MedicalCardLockSyncStatus.postedPending,
        cacheSaved: true,
        notificationPosted: true,
      );

      final result = await confirmer.confirm(pending);

      expect(result.status, MedicalCardLockSyncStatus.posted);
      expect(result.notificationActive, isTrue);
      expect(checks, 3);
    });

    test('xác nhận timeout: chưa xác nhận, không báo thất bại', () async {
      final confirmer = MedicalCardNotificationConfirmer(
        isNotificationActive: () async => false,
        checkDelays: const <Duration>[
          Duration(milliseconds: 1),
          Duration(milliseconds: 1),
        ],
      );
      const pending = MedicalCardLockSyncResult(
        status: MedicalCardLockSyncStatus.postedPending,
        cacheSaved: true,
        notificationPosted: true,
      );

      final result = await confirmer.confirm(pending);

      expect(result.status, MedicalCardLockSyncStatus.postedUnconfirmed);
      expect(result.isPosted, isFalse);
      expect(result.userMessage, contains('chưa xác nhận được'));
      expect(
        MedicalCardLockSyncResult.fromNative(<String, dynamic>{
          'status': 'posted_pending',
        }).status,
        MedicalCardLockSyncStatus.postedPending,
      );
    });

    test(
      'tắt opt-in/wipe trong lúc chờ xác nhận: hủy và không hiện lại',
      () async {
        final transport = _FakeMedicalCardLockTransport()
          ..notificationActiveForConfirm = false
          ..nextSyncResult = const MedicalCardLockSyncResult(
            status: MedicalCardLockSyncStatus.postedPending,
            cacheSaved: true,
            notificationPosted: true,
          );
        final service = EmergencyMedicalCardService(
          lockTransport: transport,
          dialer: _FakeEmergencyDialer(),
          secureStorage: SecureStorageService(
            storage: _InMemoryFlutterSecureStorage(),
          ),
        );
        await service.initialize();

        // Tắt opt-in trong lúc chờ xác nhận.
        final enabling = service.setShowOnLockScreen(true);
        await Future<void>.delayed(Duration.zero);
        final disabled = await service.setShowOnLockScreen(false);
        final enablingResult = await enabling;
        expect(enablingResult.status, MedicalCardLockSyncStatus.cancelled);
        expect(disabled.status, MedicalCardLockSyncStatus.cleared);
        expect(transport.active, isFalse);
        expect(service.isLockScreenEnabled, isFalse);

        // Wipe trong lúc chờ xác nhận.
        final enablingAgain = service.setShowOnLockScreen(true);
        await Future<void>.delayed(Duration.zero);
        await service.wipe();
        final enablingAgainResult = await enablingAgain;
        expect(enablingAgainResult.status, MedicalCardLockSyncStatus.cancelled);
        expect(transport.active, isFalse);
        expect(service.isLockScreenEnabled, isFalse);
        service.dispose();
      },
    );

    test('fail-closed: tắt opt-in gặp lỗi lưu vẫn xóa cache native; '
        'bật gặp lỗi lưu không lệch switch', () async {
      final transport = _FakeMedicalCardLockTransport();
      final crypto = _ThrowingCryptoService();
      final service = EmergencyMedicalCardService(
        lockTransport: transport,
        dialer: _FakeEmergencyDialer(),
        secureStorage: SecureStorageService(
          storage: _InMemoryFlutterSecureStorage(),
        ),
        cryptoService: crypto,
      );
      await service.initialize();
      await service.setShowOnLockScreen(true);
      expect(transport.active, isTrue);
      final clearBefore = transport.clearCount;

      crypto.throwOnEncrypt = true;
      final offResult = await service.setShowOnLockScreen(false);
      expect(offResult.status, MedicalCardLockSyncStatus.saveFailed);
      expect(service.isLockScreenEnabled, isFalse);
      expect(transport.clearCount, greaterThan(clearBefore));
      expect(transport.active, isFalse);

      final onResult = await service.setShowOnLockScreen(true);
      expect(onResult.status, MedicalCardLockSyncStatus.saveFailed);
      expect(service.isLockScreenEnabled, isFalse);
      expect(transport.active, isFalse);
      service.dispose();
    });

    test(
      'race thế hệ: lượt cũ cancelled không đè cleared/posted của lượt mới',
      () async {
        final transport = _FakeMedicalCardLockTransport()
          ..notificationActiveForConfirm = false
          ..nextSyncResult = const MedicalCardLockSyncResult(
            status: MedicalCardLockSyncStatus.postedPending,
            cacheSaved: true,
            notificationPosted: true,
          );
        final service = EmergencyMedicalCardService(
          lockTransport: transport,
          dialer: _FakeEmergencyDialer(),
          secureStorage: SecureStorageService(
            storage: _InMemoryFlutterSecureStorage(),
          ),
        );
        await service.initialize();

        // Bật đang chờ xác nhận rồi tắt ngay.
        final enabling = service.setShowOnLockScreen(true);
        await Future<void>.delayed(Duration.zero);
        await service.setShowOnLockScreen(false);
        await enabling;
        expect(
          service.lastLockSyncResult?.status,
          MedicalCardLockSyncStatus.cleared,
        );

        // Bật đang chờ rồi wipe.
        final enablingAgain = service.setShowOnLockScreen(true);
        await Future<void>.delayed(Duration.zero);
        await service.wipe();
        await enablingAgain;
        expect(
          service.lastLockSyncResult?.status,
          MedicalCardLockSyncStatus.cleared,
        );

        // Lượt sync mới trả ngay posted hủy lượt pending cũ.
        transport.nextSyncResult = const MedicalCardLockSyncResult(
          status: MedicalCardLockSyncStatus.postedPending,
          cacheSaved: true,
          notificationPosted: true,
        );
        final pendingRound = service.setShowOnLockScreen(true);
        await Future<void>.delayed(Duration.zero);
        transport.nextSyncResult = const MedicalCardLockSyncResult(
          status: MedicalCardLockSyncStatus.posted,
          cacheSaved: true,
          notificationPosted: true,
          notificationActive: true,
        );
        await service.resyncLockScreenCard();
        await pendingRound;
        expect(
          service.lastLockSyncResult?.status,
          MedicalCardLockSyncStatus.posted,
        );
        service.dispose();
      },
    );

    testWidgets(
      'nút Lưu khi postedUnconfirmed không hiện lỗi giả chưa đăng được',
      (WidgetTester tester) async {
        final transport = _FakeMedicalCardLockTransport()
          ..nextSyncResult = const MedicalCardLockSyncResult(
            status: MedicalCardLockSyncStatus.postedUnconfirmed,
            cacheSaved: true,
            notificationPosted: true,
          );
        final service = EmergencyMedicalCardService(
          lockTransport: transport,
          dialer: _FakeEmergencyDialer(),
          secureStorage: SecureStorageService(
            storage: _InMemoryFlutterSecureStorage(),
          ),
        );
        await service.initialize();
        await service.setShowOnLockScreen(true);

        await tester.pumpWidget(
          MaterialApp(home: MedicalCardScreen(service: service)),
        );
        await tester.pumpAndSettle();
        await tester.scrollUntilVisible(
          find.byKey(const Key('save_medical_card_btn')),
          200,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.ensureVisible(
          find.byKey(const Key('save_medical_card_btn')),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('save_medical_card_btn')));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));

        expect(find.textContaining('chưa đăng được'), findsNothing);
        expect(find.textContaining('chưa xác nhận được'), findsWidgets);
        service.dispose();
      },
    );
  });
}
