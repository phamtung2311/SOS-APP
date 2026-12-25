import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sos_safe_family/core/app_state.dart';
import 'package:sos_safe_family/data/services/auth_service.dart';
import 'package:sos_safe_family/data/services/crypto_service.dart';
import 'package:sos_safe_family/data/services/offline_sms_service.dart';
import 'package:sos_safe_family/data/services/push_service.dart';
import 'package:sos_safe_family/data/services/secure_storage_service.dart';
import 'package:sos_safe_family/data/services/sos_audio_service.dart';
import 'package:sos_safe_family/presentation/screens/offline_sms_settings_screen.dart';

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

class _FakeSmsCall {
  _FakeSmsCall(this.kind, this.recipients, this.message, this.dryRun);
  final String kind;
  final List<String> recipients;
  final String message;
  final bool dryRun;
}

class _FakeSmsTransport implements SmsTransport {
  PlatformSmsCapability capability = const PlatformSmsCapability(
    hasTelephony: true,
    sendSmsPermissionGranted: true,
    canSendSilently: true,
    requiresUserComposer: false,
    platform: 'android',
    osRestrictionNote: PlatformSmsCapability.androidPlayStoreNote,
  );
  bool permissionToGrant = true;
  bool directShouldSucceed = true;
  bool composerShouldSucceed = true;
  final List<_FakeSmsCall> calls = <_FakeSmsCall>[];

  @override
  Future<PlatformSmsCapability> getSmsCapabilities() async => capability;

  @override
  Future<bool> requestSmsPermission() async {
    capability = PlatformSmsCapability(
      hasTelephony: capability.hasTelephony,
      sendSmsPermissionGranted: permissionToGrant,
      canSendSilently:
          capability.platform != 'ios' &&
          capability.hasTelephony &&
          permissionToGrant,
      requiresUserComposer:
          capability.platform == 'ios' || !permissionToGrant,
      platform: capability.platform,
      osRestrictionNote: capability.osRestrictionNote,
    );
    return permissionToGrant;
  }

  @override
  Future<Map<String, dynamic>> sendDirectSms({
    required List<String> recipients,
    required String message,
    bool dryRun = false,
  }) async {
    calls.add(_FakeSmsCall('direct', recipients, message, dryRun));
    if (!directShouldSucceed) {
      return <String, dynamic>{
        'ok': false,
        'sentCount': 0,
        'mode': 'direct_sms',
        'reason': 'permission_denied',
      };
    }
    return <String, dynamic>{
      'ok': true,
      'sentCount': recipients.length,
      'mode': 'direct_sms',
    };
  }

  @override
  Future<Map<String, dynamic>> openSmsComposer({
    required List<String> recipients,
    required String message,
    bool dryRun = false,
  }) async {
    calls.add(_FakeSmsCall('composer', recipients, message, dryRun));
    if (!composerShouldSucceed) {
      return <String, dynamic>{
        'ok': false,
        'sentCount': 0,
        'mode': 'intent_composer',
        'reason': 'no_sms_app',
      };
    }
    return <String, dynamic>{
      'ok': true,
      'sentCount': recipients.length,
      'mode': 'intent_composer',
    };
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  group('R3.2: OfflineSmsService fail-closed default OFF, encryption & GSM-7 format', () {
    test('isEnabled is synchronously false before initialize and defaults OFF on fresh install with zero transport calls', () async {
      final transport = _FakeSmsTransport();
      final storage = SecureStorageService(
        storage: _InMemoryFlutterSecureStorage(),
      );
      final service = OfflineSmsService(
        transport: transport,
        secureStorage: storage,
      );

      // Synchronous check BEFORE initialize() completes
      expect(service.isEnabled, isFalse);

      await service.initialize();
      expect(service.isEnabled, isFalse);
      expect(service.userOptInConfirmedAt, isNull);

      final res = await service.sendOfflineSos(
        sosId: 'sos_disabled_1',
        senderName: 'Tùng',
        lat: 21.0285,
        lng: 105.8542,
        batteryPercent: 80,
      );
      expect(res.status, SmsDispatchStatus.disabled);
      expect(transport.calls, isEmpty);

      // Even if SharedPreferences somehow had enabled=true without opt-in timestamp, fail-closed stays OFF
      SharedPreferences.setMockInitialValues(<String, Object>{
        OfflineSmsService.prefEnabledKey: true,
      });
      await service.initialize(forceReload: true);
      expect(service.isEnabled, isFalse);

      service.dispose();
    });

    test('enabling requires Prominent Disclosure, encrypts contacts via SecureStorageService, and formats <= 160 char GSM-7 message', () async {
      final transport = _FakeSmsTransport();
      final storage = SecureStorageService(
        storage: _InMemoryFlutterSecureStorage(),
      );
      final fixedTime = DateTime.utc(2026, 12, 24, 9, 45);
      final service = OfflineSmsService(
        transport: transport,
        secureStorage: storage,
        clock: () => fixedTime,
      );
      await service.initialize();

      // Cannot enable without Prominent Disclosure acceptance
      await expectLater(
        () => service.setEnabled(
          enabled: true,
          prominentDisclosureAccepted: false,
        ),
        throwsStateError,
      );
      expect(service.isEnabled, isFalse);

      // Accept disclosure & add test-only contact (0900000001)
      await service.setEnabled(
        enabled: true,
        prominentDisclosureAccepted: true,
      );
      expect(service.isEnabled, isTrue);
      expect(service.userOptInConfirmedAt, fixedTime);

      await service.addEmergencyContact(
        const OfflineSmsContact(name: 'Mẹ', phone: '0900000001'),
      );

      // Verify SharedPreferences stores ONLY encrypted blob (no plaintext phone number)
      final prefs = await SharedPreferences.getInstance();
      final rawCipher = prefs.getString(
        OfflineSmsService.prefEncryptedContactsKey,
      );
      expect(rawCipher, isNotNull);
      expect(rawCipher!.contains('0900000001'), isFalse);

      // Reload service from storage & verify decrypted contact
      final reloaded = OfflineSmsService(
        transport: transport,
        secureStorage: storage,
      );
      await reloaded.initialize();
      expect(reloaded.isEnabled, isTrue);
      expect(reloaded.emergencyContacts.length, 1);
      expect(reloaded.emergencyContacts.first.phone, '0900000001');

      // Message formatting checks (with coords, long name, and without coords)
      final msgWithCoords = OfflineSmsService.buildSosSmsMessage(
        senderName: 'Nguyễn Hoàng Tùng',
        lat: 21.028512,
        lng: 105.854201,
        timestamp: DateTime(2026, 12, 24, 14, 5),
        batteryPercent: 34,
      );
      expect(msgWithCoords.length, lessThanOrEqualTo(160));
      expect(msgWithCoords, contains('21.02851,105.85420'));
      expect(msgWithCoords, contains('14:05'));
      expect(msgWithCoords, contains('Pin:34%'));
      // Strictly GSM-7 ASCII
      expect(
        msgWithCoords.codeUnits.every((u) => u >= 0x20 && u <= 0x7E),
        isTrue,
      );

      final msgLongName = OfflineSmsService.buildSosSmsMessage(
        senderName:
            'Tên rất rất rất dài vượt quá giới hạn một trăm sáu mươi ký tự của một tin nhắn SMS chuẩn GSM-7 thông thường',
        lat: 21.028512,
        lng: 105.854201,
        timestamp: DateTime(2026, 12, 24, 8, 30),
        batteryPercent: 12,
      );
      expect(msgLongName.length, lessThanOrEqualTo(160));
      expect(msgLongName, contains('21.02851,105.85420'));
      expect(msgLongName, contains('08:30'));
      expect(msgLongName, contains('Pin:12%'));

      final msgNoCoords = OfflineSmsService.buildSosSmsMessage(
        senderName: 'Đức Anh',
        lat: null,
        lng: null,
        timestamp: DateTime(2026, 12, 24, 23, 59),
        batteryPercent: null,
      );
      expect(msgNoCoords.length, lessThanOrEqualTo(160));
      expect(msgNoCoords, contains('khong ro vi tri'));
      expect(msgNoCoords, contains('23:59'));
      expect(msgNoCoords, contains('Pin:?%'));

      service.dispose();
      reloaded.dispose();
    });

    test('supports direct_sms, falls back to intent_composer when SEND_SMS denied or iOS simulated, and deduplicates by sosId', () async {
      final transport = _FakeSmsTransport();
      final storage = SecureStorageService(
        storage: _InMemoryFlutterSecureStorage(),
      );
      final service = OfflineSmsService(
        transport: transport,
        secureStorage: storage,
      );
      await service.initialize();
      await service.setEnabled(
        enabled: true,
        prominentDisclosureAccepted: true,
      );
      await service.setSendMode(OfflineSmsSendMode.directSms);
      await service.addEmergencyContact(
        const OfflineSmsContact(name: 'Bố', phone: '0900000002'),
      );

      // 1. Direct SMS succeeds when Android SEND_SMS granted
      final resDirect = await service.sendOfflineSos(
        sosId: 'sos_1',
        senderName: 'An',
        lat: 21.01,
        lng: 105.82,
        batteryPercent: 55,
      );
      expect(resDirect.status, SmsDispatchStatus.sentDirect);
      expect(transport.calls.length, 1);
      expect(transport.calls.last.kind, 'direct');
      expect(transport.calls.last.recipients, ['0900000002']);

      // 2. Duplicate sosId is ignored
      final resDup = await service.sendOfflineSos(
        sosId: 'sos_1',
        senderName: 'An',
        lat: 21.01,
        lng: 105.82,
      );
      expect(resDup.status, SmsDispatchStatus.duplicate);
      expect(transport.calls.length, 1);

      // 3. Fallback when direct_sms fails / SEND_SMS denied
      transport.directShouldSucceed = false;
      final resFallback = await service.sendOfflineSos(
        sosId: 'sos_2',
        senderName: 'An',
        lat: 21.01,
        lng: 105.82,
      );
      expect(resFallback.status, SmsDispatchStatus.openedComposer);
      expect(transport.calls.last.kind, 'composer');

      // 4. iOS capability prohibits silent SMS -> automatically uses composer without calling direct
      transport.calls.clear();
      transport.directShouldSucceed = true;
      transport.capability = PlatformSmsCapability.forIos();
      final resIos = await service.sendOfflineSos(
        sosId: 'sos_3',
        senderName: 'An',
        lat: 21.01,
        lng: 105.82,
      );
      expect(resIos.status, SmsDispatchStatus.openedComposer);
      expect(transport.calls.length, 1);
      expect(transport.calls.single.kind, 'composer');

      service.dispose();
    });
  });

  group('R3.2: AppState offline SOS & DMS fallback integration', () {
    AppState buildState({
      required FakeBackendStore store,
      required FakeBackendApiClient api,
      required OfflineSmsService smsService,
    }) {
      final crypto = CryptoService();
      final storage = SecureStorageService(
        storage: _InMemoryFlutterSecureStorage(),
      );
      return AppState(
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
        offlineSmsService: smsService,
        batteryLevelReader: () async => 66,
      );
    }

    test('triggers FakeSmsTransport on offline SOS & offline DMS expiry ONLY when opted in, and stays silent when OFF', () async {
      final store = FakeBackendStore();
      final api = store.clientFor(uid: 'demo_m1', email: 'm1@gmail.com');
      final transport = _FakeSmsTransport();
      final storage = SecureStorageService(
        storage: _InMemoryFlutterSecureStorage(),
      );
      final smsService = OfflineSmsService(
        transport: transport,
        secureStorage: storage,
      );

      final appState = buildState(
        store: store,
        api: api,
        smsService: smsService,
      );
      await appState.signInWithTestAccount(
        email: 'm1@gmail.com',
        displayName: 'An',
        uid: 'demo_m1',
      );
      await appState.offlineSmsService.addEmergencyContact(
        const OfflineSmsContact(name: 'Mẹ', phone: '0900000001'),
      );

      // Arm DMS while online
      final armed = await appState.deadManSwitchService.armTimer(
        duration: const Duration(minutes: 5),
        lat: 21.0285,
        lng: 105.8542,
      );

      // Go offline while SMS fallback is still OFF (default)
      api.simulateOffline = true;
      await expectLater(
        () => appState.triggerSos(lat: 21.0285, lng: 105.8542),
        throwsException,
      );
      await appState.deadManSwitchService.handleServerBackedExpiry(armed);
      expect(transport.calls, isEmpty);

      // Opt-in explicitly -> now offline SOS and offline DMS expiry dispatch SMS
      await appState.offlineSmsService.setEnabled(
        enabled: true,
        prominentDisclosureAccepted: true,
      );

      await expectLater(
        () => appState.triggerSos(lat: 21.0285, lng: 105.8542),
        throwsException,
      );
      expect(transport.calls.length, 1);
      expect(transport.calls.last.recipients, ['0900000001']);
      expect(transport.calls.last.message, contains('Pin:66%'));

      await appState.deadManSwitchService.handleServerBackedExpiry(armed);
      expect(transport.calls.length, 2);

      appState.dispose();
    });
  });

  group('R3.2: OfflineSmsSettingsScreen UI', () {
    testWidgets('defaults OFF, shows Prominent Disclosure before enabling, adds fake contact, and runs dry-run preview', (
      WidgetTester tester,
    ) async {
      final transport = _FakeSmsTransport();
      final storage = SecureStorageService(
        storage: _InMemoryFlutterSecureStorage(),
      );
      final service = OfflineSmsService(
        transport: transport,
        secureStorage: storage,
      );
      await service.initialize();

      await tester.pumpWidget(
        MaterialApp(
          home: OfflineSmsSettingsScreen(service: service),
        ),
      );
      await tester.pumpAndSettle();

      expect(service.isEnabled, isFalse);

      // Tap toggle -> Prominent Disclosure appears -> decline keeps OFF
      await tester.tap(find.byKey(const Key('offline_sms_enable_switch')));
      await tester.pumpAndSettle();
      expect(
        find.text('Công bố sử dụng dữ liệu vị trí & SMS'),
        findsOneWidget,
      );
      await tester.tap(find.byKey(const Key('disclosure_decline_btn')));
      await tester.pumpAndSettle();
      expect(service.isEnabled, isFalse);

      // Tap toggle again -> accept turns ON
      await tester.tap(find.byKey(const Key('offline_sms_enable_switch')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('disclosure_accept_btn')));
      await tester.pumpAndSettle();
      expect(service.isEnabled, isTrue);

      final mainScrollable = find.byType(Scrollable).first;
      await tester.scrollUntilVisible(
        find.byKey(const Key('sms_contact_phone_field')),
        200,
        scrollable: mainScrollable,
      );
      await tester.enterText(
        find.byKey(const Key('sms_contact_name_field')),
        'Bố',
      );
      await tester.enterText(
        find.byKey(const Key('sms_contact_phone_field')),
        '0900000001',
      );
      await tester.scrollUntilVisible(
        find.byKey(const Key('add_sms_contact_btn')),
        200,
        scrollable: mainScrollable,
      );
      await tester.tap(find.byKey(const Key('add_sms_contact_btn')));
      await tester.pumpAndSettle();
      expect(service.emergencyContacts.length, 1);

      // Safe dry-run preview (dryRun: true)
      await tester.scrollUntilVisible(
        find.byKey(const Key('sms_dry_run_btn')),
        200,
        scrollable: mainScrollable,
      );
      await tester.ensureVisible(find.byKey(const Key('sms_dry_run_btn')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('sms_dry_run_btn')));
      await tester.pumpAndSettle();
      await tester.ensureVisible(
        find.byKey(const Key('sms_dry_run_preview_box')),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('sms_dry_run_preview_box')), findsOneWidget);
      expect(transport.calls.every((c) => c.dryRun), isTrue);

      service.dispose();
    });
  });
}
