import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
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
  bool active = false;

  @override
  Future<bool> syncLockScreenCard(Map<String, dynamic> cardSummary) async {
    syncedPayloads.add(Map<String, dynamic>.from(cardSummary));
    active = true;
    return true;
  }

  @override
  Future<bool> clearLockScreenCard() async {
    clearCount++;
    active = false;
    return true;
  }

  @override
  Future<bool> isLockScreenCardActive() async => active;
}

class _FakeEmergencyDialer implements EmergencyDialer {
  final List<String> dialedNumbers = <String>[];

  @override
  Future<bool> dialNumber(String number, {bool dryRun = false}) async {
    dialedNumbers.add(number);
    return true;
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
    testWidgets('dials 112, 113, 114, 115 via FakeEmergencyDialer and toggles lock screen switch', (
      WidgetTester tester,
    ) async {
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
        MaterialApp(
          home: MedicalCardScreen(service: service),
        ),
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
      await tester.tap(find.byKey(const Key('medical_card_lockscreen_switch')));
      await tester.pumpAndSettle();
      expect(service.isLockScreenEnabled, isTrue);
      expect(transport.active, isTrue);

      service.dispose();
    });
  });
}
