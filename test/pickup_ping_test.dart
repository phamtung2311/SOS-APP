import 'dart:convert';

import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:geolocator/geolocator.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sos_safe_family/core/app_state.dart';
import 'package:sos_safe_family/data/models/family.dart';
import 'package:sos_safe_family/data/services/auth_service.dart';
import 'package:sos_safe_family/data/services/backend_api_client.dart';
import 'package:sos_safe_family/data/services/crypto_service.dart';
import 'package:sos_safe_family/data/services/push_service.dart';
import 'package:sos_safe_family/data/services/secure_storage_service.dart';
import 'package:sos_safe_family/data/services/sos_audio_service.dart';
import 'package:sos_safe_family/presentation/screens/fake_call_screen.dart';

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

class _TrackingFakeRingtonePlayer implements FakeCallRingtonePlayer {
  int startCount = 0;
  int stopCount = 0;

  @override
  Future<void> startIncomingRingtone() async {
    startCount++;
  }

  @override
  Future<void> stop() async {
    stopCount++;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  AppState buildAppState({
    required FakeBackendStore store,
    required FakeBackendApiClient api,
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
      batteryLevelReader: () async => 74,
    );
  }

  group('R4.1: PickupPingService & AppState integration', () {
    test('sends Zero-Knowledge E2EE pickup-ping only to parents and handles offline fallback gracefully', () async {
      final store = FakeBackendStore();
      final parentApi = store.clientFor(uid: 'parent_1', email: 'me@gmail.com');
      final childApi = store.clientFor(uid: 'child_1', email: 'con@gmail.com');
      final siblingApi = store.clientFor(uid: 'child_2', email: 'em@gmail.com');
      store.users['parent_1'] = {'uid': 'parent_1', 'displayName': 'Mẹ'};
      store.users['child_1'] = {'uid': 'child_1', 'displayName': 'Linh'};
      store.users['child_2'] = {'uid': 'child_2', 'displayName': 'Minh'};

      final fam = await parentApi.createFamily('Gia đình Linh', relation: 'Mẹ');
      final famId = (fam['family'] as Map)['id'].toString();
      await parentApi.addFamilyMember(famId, uid: 'child_1', role: 'child');
      await parentApi.addFamilyMember(famId, uid: 'child_2', role: 'child');

      final childApp = buildAppState(store: store, api: childApi);
      await childApp.signInWithTestAccount(
        email: 'con@gmail.com',
        displayName: 'Linh',
        uid: 'child_1',
      );
      await childApp.refreshFamilyData();
      childApp.updatePosition(
        Position(
          latitude: 21.02851,
          longitude: 105.85421,
          timestamp: DateTime.now(),
          accuracy: 6.0,
          altitude: 0,
          altitudeAccuracy: 0,
          heading: 0,
          headingAccuracy: 0,
          speed: 0,
          speedAccuracy: 0,
        ),
      );

      const secretNote = 'Quan ca phe o pho Hue, don con voi';
      final result = await childApp.triggerPickupPing(
        callerLabel: 'Mẹ',
        delay: const Duration(seconds: 5),
        note: secretNote,
      );
      expect(result.pingSent, isTrue);
      expect(result.offlineFallback, isFalse);

      // Assert Zero-Knowledge: no plaintext lat/lng/note in POST body
      final pingCall = childApi.recordedCalls.firstWhere(
        (c) => c.method == 'POST' && c.path.endsWith('/pickup-ping'),
      );
      final serialized = jsonEncode(pingCall.body);
      expect(serialized.contains('21.02851'), isFalse);
      expect(serialized.contains('105.85421'), isFalse);
      expect(serialized.contains(secretNote), isFalse);
      expect(pingCall.body?['encryptedLocation'], isA<String>());
      expect(pingCall.body?['encryptedNote'], isA<String>());

      // Parent receives pickup_request alert; sibling does NOT
      final parentAlerts = await parentApi.getFamilyAlerts(famId);
      final siblingAlerts = await siblingApi.getFamilyAlerts(famId);
      expect(
        (parentAlerts['alerts'] as List).any(
          (a) => (a as Map)['type'] == 'pickup_request',
        ),
        isTrue,
      );
      expect(
        (siblingAlerts['alerts'] as List).any(
          (a) => (a as Map)['type'] == 'pickup_request',
        ),
        isFalse,
      );
      final parsedAlert = FamilyAlert.fromJson(
        Map<String, dynamic>.from((parentAlerts['alerts'] as List).first as Map),
      );
      expect(parsedAlert.isPickupRequest, isTrue);
      expect(parsedAlert.typeLabel, 'Yêu cầu đón con');

      // Offline failure returns offlineFallback=true without throwing so FakeCallScreen still launches
      childApi.simulateOffline = true;
      final offlineRes = await childApp.triggerPickupPing(
        callerLabel: 'Bố',
        note: 'Offline test',
      );
      expect(offlineRes.pingSent, isFalse);
      expect(offlineRes.offlineFallback, isTrue);
      expect(offlineRes.callerLabel, 'Bố');

      childApp.dispose();
    });
  });

  group('R4.1: FakeCallScreen UI lifecycle', () {
    testWidgets('transitions from ringing -> Nghe máy -> live MM:SS timer -> Kết thúc', (
      WidgetTester tester,
    ) async {
      final ringtone = _TrackingFakeRingtonePlayer();
      var ended = false;

      await tester.pumpWidget(
        MaterialApp(
          home: FakeCallScreen(
            callerLabel: 'Mẹ',
            ringtonePlayer: ringtone,
            onEnded: () => ended = true,
          ),
        ),
      );
      await tester.pump();

      expect(find.text('Mẹ'), findsOneWidget);
      expect(find.text('Cuộc gọi thoại đến...'), findsOneWidget);
      expect(ringtone.startCount, 1);

      // Tap "Nghe máy"
      await tester.tap(find.byKey(const Key('fake_call_accept_btn')));
      await tester.pump();
      expect(find.byKey(const Key('fake_call_timer_text')), findsOneWidget);
      expect(find.text('00:00'), findsOneWidget);
      expect(ringtone.stopCount, greaterThanOrEqualTo(1));

      // Advance 2 seconds -> timer increments to 00:02
      await tester.pump(const Duration(seconds: 2));
      expect(find.text('00:02'), findsOneWidget);

      // Toggle mute & speaker
      await tester.tap(find.byKey(const Key('fake_call_mute_btn')));
      await tester.tap(find.byKey(const Key('fake_call_speaker_btn')));
      await tester.pump();

      // Tap "Kết thúc"
      await tester.tap(find.byKey(const Key('fake_call_end_btn')));
      await tester.pumpAndSettle();
      expect(ended, isTrue);
    });
  });
}
