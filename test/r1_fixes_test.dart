import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sos_safe_family/core/app_state.dart';
import 'package:sos_safe_family/data/models/family.dart';
import 'package:sos_safe_family/data/models/sos_event.dart';
import 'package:sos_safe_family/data/services/auth_service.dart';
import 'package:sos_safe_family/data/services/crypto_service.dart';
import 'package:sos_safe_family/data/services/encrypted_local_db_service.dart';
import 'package:sos_safe_family/data/services/native_security_service.dart';
import 'package:sos_safe_family/data/services/push_service.dart';
import 'package:sos_safe_family/data/services/secure_storage_service.dart';
import 'package:sos_safe_family/data/services/sos_audio_service.dart';
import 'package:sos_safe_family/presentation/screens/call_screen.dart';
import 'package:sos_safe_family/presentation/screens/chat_list_screen.dart';
import 'package:sos_safe_family/presentation/screens/safety_timeline_screen.dart';
import 'package:sos_safe_family/presentation/widgets/member_zenly_card.dart';
import 'package:sos_safe_family/presentation/widgets/sos_coordinate_share_sheet.dart';

import 'helper/fake_backend_client.dart';

class _MemorySecureStorage extends SecureStorageService {
  final Map<String, String> _store = <String, String>{};

  @override
  Future<void> saveUserPrivateKey(String uid, String privateKeyBase64) async {
    _store['priv_$uid'] = privateKeyBase64;
  }

  @override
  Future<String?> getUserPrivateKey(String uid) async => _store['priv_$uid'];

  @override
  Future<void> saveUserPublicKey(String uid, String publicKeyBase64) async {
    _store['pub_$uid'] = publicKeyBase64;
  }

  @override
  Future<String?> getUserPublicKey(String uid) async => _store['pub_$uid'];

  @override
  Future<void> deleteUserKeys(String uid) async {
    _store.remove('priv_$uid');
    _store.remove('pub_$uid');
  }
}

class _FakePushService extends PushService {
  void Function(RemoteMessage message)? foregroundHandler;
  void Function(RemoteMessage message)? openedAppHandler;

  @override
  Future<void> initialize({
    required String? currentUserUid,
    void Function(RemoteMessage message)? onForegroundMessage,
    void Function(RemoteMessage message)? onMessageOpenedApp,
  }) async {
    foregroundHandler = onForegroundMessage;
    openedAppHandler = onMessageOpenedApp;
  }

  @override
  void dispose() {}
}

class _SilentAudioHardware implements SosAudioHardwareBackend {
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

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('R1.2b — Native battery level reading & AppState refresh', () {
    test('NativeSecurityService.getBatteryLevel returns null safely without plugin', () async {
      const sec = NativeSecurityService();
      final level = await sec.getBatteryLevel();
      expect(level, isNull);
    });

    test('refreshBatteryLevel preserves manual non-null value when native returns null and updates on valid reading', () async {
      int? nativeValue;
      final state = AppState(
        batteryLevelReader: () async => nativeValue,
        sosAudioService: SosAudioService(backend: _SilentAudioHardware()),
      );

      state.updateBatteryLevel(67);
      expect(await state.refreshBatteryLevel(), 67);
      expect(state.batteryLevel, 67);

      nativeValue = 42;
      expect(await state.refreshBatteryLevel(), 42);
      expect(state.batteryLevel, 42);

      nativeValue = 89;
      final event = await state.activateSos(
        lat: 21.0285,
        lng: 105.8542,
        isMocked: false,
        senderName: 'Tùng',
      );
      expect(event.batteryLevel, 89);

      state.dispose();
    });
  });

  group('R1.2a client — FCM SOS push fallback fetches event by sosId', () {
    test('foreground FCM sos message fetches /api/sos-events/:sosId and decrypts activeSos', () async {
      final store = FakeBackendStore();
      final crypto = CryptoService();
      final storageA = _MemorySecureStorage();
      final storageB = _MemorySecureStorage();

      const uidA = 'AliceFcmSosUid1234567890123A';
      const emailA = 'alice_fcm@example.com';
      const uidB = 'BobFcmSosUid098765432109876B';
      const emailB = 'bob_fcm@example.com';

      final apiA = store.clientFor(uid: uidA, email: emailA);
      final apiB = store.clientFor(uid: uidB, email: emailB);
      final fakePushB = _FakePushService();

      final alice = AppState(
        authService: AuthService(
          apiClient: apiA,
          cryptoService: crypto,
          secureStorage: storageA,
        ),
        cryptoService: crypto,
        apiClient: apiA,
        realtimeService: store.realtime,
        secureStorage: storageA,
        sosAudioService: SosAudioService(backend: _SilentAudioHardware()),
        batteryLevelReader: () async => 81,
      );
      final bob = AppState(
        authService: AuthService(
          apiClient: apiB,
          cryptoService: crypto,
          secureStorage: storageB,
        ),
        cryptoService: crypto,
        apiClient: apiB,
        realtimeService: store.realtime,
        secureStorage: storageB,
        pushService: fakePushB,
        sosAudioService: SosAudioService(backend: _SilentAudioHardware()),
        batteryLevelReader: () async => null,
      );

      await alice.signInWithTestAccount(
        uid: uidA,
        email: emailA,
        displayName: 'Alice FCM',
      );
      await bob.signInWithTestAccount(
        uid: uidB,
        email: emailB,
        displayName: 'Bob FCM',
      );
      alice.addFamilyMember(
        name: 'Bob FCM',
        relation: 'Người thân',
        email: emailB,
        uid: uidB,
        status: MemberConnectionStatus.accepted,
      );
      bob.addFamilyMember(
        name: 'Alice FCM',
        relation: 'Người thân',
        email: emailA,
        uid: uidA,
        status: MemberConnectionStatus.accepted,
      );

      final sent = await alice.activateSos(
        lat: 21.0285,
        lng: 105.8542,
        isMocked: false,
        senderName: 'Alice FCM',
      );

      expect(bob.activeSos, isNull);
      expect(fakePushB.foregroundHandler, isNotNull);

      fakePushB.foregroundHandler!(
        RemoteMessage(
          data: <String, dynamic>{
            'type': 'sos',
            'sosId': sent.sosId,
            'senderUid': uidA,
          },
        ),
      );

      for (var i = 0; i < 30 && bob.activeSos == null; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 50));
      }

      expect(bob.activeSos, isNotNull);
      expect(bob.activeSos!.sosId, sent.sosId);
      expect(bob.activeSos!.batteryLevel, 81);

      alice.dispose();
      bob.dispose();
    });
  });

  group('R1.4 — SOS Coordinate Share Sheet overlay toast', () {
    testWidgets(
      'copying coords renders feedback toast in Overlay above modal bottom sheet',
      (tester) async {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(
              SystemChannels.platform,
              (call) async => null,
            );
        addTearDown(() {
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
              .setMockMethodCallHandler(SystemChannels.platform, null);
        });

        final event = SosEvent(
          sosId: 'sos-share-toast-1',
          senderName: 'Tùng Phạm',
          lat: 21.028511,
          lng: 105.804817,
          isMocked: false,
          batteryLevel: 75,
          timestamp: DateTime(2026, 12, 15, 10, 30),
        );

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: Builder(
                builder: (context) => ElevatedButton(
                  onPressed: () => showSosCoordinateShareSheet(
                    context: context,
                    event: event,
                  ),
                  child: const Text('Mở chia sẻ'),
                ),
              ),
            ),
          ),
        );

        await tester.tap(find.text('Mở chia sẻ'));
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(sosCopyCoordsButtonKey));
        await tester.pump();

        expect(
          find.text('Đã sao chép tọa độ: 21.028511, 105.804817'),
          findsOneWidget,
        );

        await tester.tap(find.byIcon(Icons.close_rounded));
        await tester.pumpAndSettle();
      },
    );
  });

  group(
    'R1.5 — Persist sos:updated audio & clearIncomingSos + AuditLogScreen UI',
    () {
      test('sos:updated audio attach and clearIncomingSos persist to EncryptedLocalDbService', () async {
        final store = FakeBackendStore();
        final crypto = CryptoService();
        final storageA = _MemorySecureStorage();
        final storageB = _MemorySecureStorage();
        final localDbB = EncryptedLocalDbService(
          backend: InMemoryEncryptedDbBackend(),
          fixedKeyForTesting: Uint8List.fromList(List<int>.filled(32, 7)),
        );

        const uidA = 'AlicePersistUid123456789012A';
        const emailA = 'alice_persist@example.com';
        const uidB = 'BobPersistUid09876543210987B';
        const emailB = 'bob_persist@example.com';

        final apiA = store.clientFor(uid: uidA, email: emailA);
        final apiB = store.clientFor(uid: uidB, email: emailB);

        final alice = AppState(
          authService: AuthService(
            apiClient: apiA,
            cryptoService: crypto,
            secureStorage: storageA,
          ),
          cryptoService: crypto,
          apiClient: apiA,
          realtimeService: store.realtime,
          secureStorage: storageA,
          sosAudioService: SosAudioService(backend: _SilentAudioHardware()),
        );
        final bob = AppState(
          authService: AuthService(
            apiClient: apiB,
            cryptoService: crypto,
            secureStorage: storageB,
          ),
          cryptoService: crypto,
          apiClient: apiB,
          realtimeService: store.realtime,
          secureStorage: storageB,
          encryptedLocalDb: localDbB,
          sosAudioService: SosAudioService(backend: _SilentAudioHardware()),
        );

        await alice.signInWithTestAccount(
          uid: uidA,
          email: emailA,
          displayName: 'Alice Persist',
        );
        await bob.signInWithTestAccount(
          uid: uidB,
          email: emailB,
          displayName: 'Bob Persist',
        );
        alice.addFamilyMember(
          name: 'Bob Persist',
          relation: 'Người thân',
          email: emailB,
          uid: uidB,
          status: MemberConnectionStatus.accepted,
        );
        bob.addFamilyMember(
          name: 'Alice Persist',
          relation: 'Người thân',
          email: emailA,
          uid: uidA,
          status: MemberConnectionStatus.accepted,
        );

        bob.initSosListener();

        final sent = await alice.activateSos(
          lat: 21.0285,
          lng: 105.8542,
          isMocked: false,
          senderName: 'Alice Persist',
        );

        for (var i = 0; i < 30 && bob.activeSos == null; i++) {
          await Future<void>.delayed(const Duration(milliseconds: 50));
        }
        expect(bob.activeSos?.sosId, sent.sosId);
        expect(bob.activeSos?.hasAudio, isFalse);

        // Phát bổ sung ghi âm qua sos:updated
        final sessKey = await alice.resolveSosSessionKey(targetUid: uidB);
        final audioEnc = await SosAudioService(backend: _SilentAudioHardware())
            .encryptAudioBytes(
              rawAudioBytes: Uint8List.fromList(<int>[1, 2, 3, 4, 5, 6]),
              sessionKey: sessKey,
              durationSeconds: 15,
            );
        store.realtime.emit('sos:updated', <String, dynamic>{
          'sosId': sent.sosId,
          'senderUid': uidA,
          'senderEmail': emailA,
          'senderName': 'Alice Persist',
          'status': 'active',
          'encryptedAudio': audioEnc.encryptedBase64,
          'audioDurationSec': 15,
          'audioMimeType': 'audio/mp4',
        });

        for (var i = 0; i < 30 && !bob.hasIncomingSosAudio; i++) {
          await Future<void>.delayed(const Duration(milliseconds: 50));
        }
        await Future<void>.delayed(const Duration(milliseconds: 50));

        final historyWithAudio = await bob.getEncryptedSosHistory();
        expect(historyWithAudio, hasLength(1));
        expect(historyWithAudio.first.hasAudio, isTrue);
        expect(historyWithAudio.first.audioDurationSec, 15);
        expect(historyWithAudio.first.isResolved, isFalse);

        // Khi Alice xác nhận an toàn -> clearIncomingSos lưu trạng thái resolved vào DB cục bộ.
        bob.clearIncomingSos(sent.sosId);
        await Future<void>.delayed(const Duration(milliseconds: 50));

        final historyResolved = await bob.loadLocalEncryptedSosHistory();
        expect(historyResolved, hasLength(1));
        expect(historyResolved.first.isResolved, isTrue);
        expect(historyResolved.first.hasAudio, isTrue);

        alice.dispose();
        bob.dispose();
      });

      testWidgets(
        'AuditLogScreen displays Encrypted SOS History tab with audio badge and tap-to-focus',
        (tester) async {
          final localDb = EncryptedLocalDbService(
            backend: InMemoryEncryptedDbBackend(),
            fixedKeyForTesting: Uint8List.fromList(List<int>.filled(32, 4)),
          );
          final state = AppState(
            encryptedLocalDb: localDb,
            sosAudioService: SosAudioService(backend: _SilentAudioHardware()),
          );
          await localDb.saveSosEvent(
            ownerUid: 'local_guest',
            event: SosEvent(
              sosId: 'sos-ui-hist-1',
              senderName: 'Phạm Văn Tùng',
              lat: 21.02851,
              lng: 105.85421,
              isMocked: false,
              batteryLevel: 88,
              timestamp: DateTime(2026, 12, 15, 11, 20),
              hasAudio: true,
              audioDurationSec: 15,
            ),
          );

          await tester.pumpWidget(
            AppScope(
              state: state,
              child: MaterialApp(
                home: Scaffold(
                  body: Builder(
                    builder: (context) => ElevatedButton(
                      onPressed: () => Navigator.of(context).push(
                        MaterialPageRoute<void>(
                          builder: (_) => const AuditLogScreen(),
                        ),
                      ),
                      child: const Text('Mở nhật ký'),
                    ),
                  ),
                ),
              ),
            ),
          );

          await tester.tap(find.text('Mở nhật ký'));
          await tester.pumpAndSettle();

          expect(find.text('Nhật ký bảo mật'), findsOneWidget);
          expect(find.text('Lịch sử SOS (Mã hóa)'), findsOneWidget);

          await tester.tap(find.text('Lịch sử SOS (Mã hóa)'));
          await tester.pumpAndSettle();

          expect(find.text('Phạm Văn Tùng'), findsOneWidget);
          expect(find.text('Đang khẩn cấp'), findsOneWidget);
          expect(find.text('Pin 88%'), findsOneWidget);
          expect(find.text('🎙️ Ghi âm 15s (E2EE)'), findsOneWidget);

          // Bấm Xem bản đồ -> focusLocation + pop về màn hình gốc.
          await tester.tap(find.text('Xem bản đồ'));
          await tester.pumpAndSettle();

          expect(state.selectedNavIndex, 2);
          expect(state.focusedLocation?.latitude, closeTo(21.02851, 1e-5));
          expect(find.text('Mở nhật ký'), findsOneWidget);

          state.dispose();
        },
      );
    },
  );

  group('R2 Fix — ChatListScreen MemberZenlyCard.onCall starts voice call', () {
    testWidgets(
      'tapping Gọi thoại bảo mật in ChatListScreen opens CallScreen',
      (tester) async {
        final store = FakeBackendStore();
        const myUid = 'MyChatCallUid123456789012345';
        const peerUid = 'PeerChatCallUid1234567890123';
        final api = store.clientFor(uid: myUid, email: 'me@example.com');

        final state = AppState(
          apiClient: api,
          realtimeService: store.realtime,
          authService: AuthService(
            apiClient: api,
            secureStorage: _MemorySecureStorage(),
          ),
          sosAudioService: SosAudioService(backend: _SilentAudioHardware()),
        );
        await state.signInWithTestAccount(
          uid: myUid,
          email: 'me@example.com',
          displayName: 'Tôi',
        );
        state.addFamilyMember(
          name: 'Người Thân',
          relation: 'Con',
          uid: peerUid,
          email: 'peer@example.com',
          status: MemberConnectionStatus.accepted,
        );
        await state.createFamily('Gia đình mẫu');
        await state.addMemberToFamily(uid: peerUid, role: 'child', relation: 'Con');

        tester.view.physicalSize = const Size(800, 1400);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);
        await tester.pumpWidget(
          AppScope(
            state: state,
            child: const MaterialApp(home: ChatListScreen()),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(memberMenuButtonKey(peerUid)));
        await tester.pumpAndSettle();

        expect(find.text('Gọi thoại bảo mật'), findsOneWidget);
        await tester.tap(find.text('Gọi thoại bảo mật'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));

        expect(state.activeCallSession, isNotNull);
        expect(find.byType(CallScreen), findsOneWidget);

        state.dispose();
      },
    );
  });
}
