import 'dart:async';
import 'dart:convert';

import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sos_safe_family/core/app_state.dart';
import 'package:sos_safe_family/core/theme/app_theme.dart';
import 'package:sos_safe_family/data/models/family.dart';
import 'package:sos_safe_family/data/models/sos_event.dart';
import 'package:sos_safe_family/data/services/auth_service.dart';
import 'package:sos_safe_family/data/services/backend_api_client.dart';
import 'package:sos_safe_family/data/services/biometric_service.dart';
import 'package:sos_safe_family/data/services/crypto_service.dart';
import 'package:sos_safe_family/data/services/dead_man_switch_service.dart';
import 'package:sos_safe_family/data/services/duress_pin_service.dart';
import 'package:sos_safe_family/data/services/push_service.dart';
import 'package:sos_safe_family/data/services/secure_storage_service.dart';
import 'package:sos_safe_family/data/services/sos_audio_service.dart';
import 'package:sos_safe_family/data/services/sos_service.dart';
import 'package:sos_safe_family/presentation/screens/dead_man_switch_screen.dart';
import 'package:sos_safe_family/presentation/widgets/emergency_panel.dart';
import 'package:sos_safe_family/presentation/widgets/sos/sos_compact_banner.dart';
import 'package:sos_safe_family/presentation/widgets/sos/sos_emergency_banner.dart';
import 'package:sos_safe_family/presentation/widgets/sos/sos_identity_resolver.dart';
import 'package:sos_safe_family/presentation/widgets/sos/sos_primary_actions.dart';
import 'package:sos_safe_family/presentation/widgets/sos/sos_receiver_panel.dart';
import 'package:sos_safe_family/presentation/widgets/sos/sos_responder_status.dart';
import 'package:sos_safe_family/presentation/widgets/sos/sos_sender_identity.dart';

import 'helper/fake_backend_client.dart';

class _MemSecureStorage extends FlutterSecureStorage {
  final Map<String, String> _map = {};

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
      _map.remove(key);
    } else {
      _map[key] = value;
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
  }) async => _map[key];

  @override
  Future<void> delete({
    required String key,
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) async => _map.remove(key);

  @override
  Future<Map<String, String>> readAll({
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) async => Map<String, String>.from(_map);

  @override
  Future<void> deleteAll({
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) async => _map.clear();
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

AppState _buildWiredAppState({
  required FakeBackendStore store,
  required BackendApiClient api,
}) {
  final crypto = CryptoService();
  final storage = SecureStorageService(storage: _MemSecureStorage());
  final biometric = BiometricService(
    secureStorage: storage,
    cryptoService: crypto,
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
    biometricService: biometric,
    pushService: _NoopPushService(),
    sosAudioService: SosAudioService(backend: _SilentAudioBackend()),
    batteryLevelReader: () async => 92,
  );
}

Future<void> _pumpFrames(WidgetTester tester, [int steps = 6]) async {
  for (var i = 0; i < steps; i++) {
    await tester.pump(const Duration(milliseconds: 60));
  }
}

/// Tạo gia đình gồm A (`demo_m1`), B (`demo_m2`) và tùy chọn C (`demo_m3`) trên FakeBackendStore.
Future<
  ({
    AppState a,
    AppState b,
    AppState? c,
    FakeBackendApiClient apiA,
    FakeBackendApiClient apiB,
    FakeBackendApiClient? apiC,
  })
>
_setupFamily({required FakeBackendStore store, bool includeC = false}) async {
  final apiA = store.clientFor(uid: 'demo_m1', email: 'm1@gmail.com');
  final apiB = store.clientFor(uid: 'demo_m2', email: 'm2@gmail.com');
  final apiC = includeC
      ? store.clientFor(uid: 'demo_m3', email: 'm3@gmail.com')
      : null;

  final stateA = _buildWiredAppState(store: store, api: apiA);
  final stateB = _buildWiredAppState(store: store, api: apiB);
  final stateC = includeC
      ? _buildWiredAppState(store: store, api: apiC!)
      : null;

  await stateA.signInWithTestAccount(
    email: 'm1@gmail.com',
    displayName: 'Nguyễn Văn Hùng (M1)',
    uid: 'demo_m1',
  );
  await stateB.signInWithTestAccount(
    email: 'm2@gmail.com',
    displayName: 'Trần Thị Lan (M2)',
    uid: 'demo_m2',
  );
  if (stateC != null) {
    await stateC.signInWithTestAccount(
      email: 'm3@gmail.com',
      displayName: 'Nguyễn Gia Minh (M3)',
      uid: 'demo_m3',
    );
  }

  final famResp = await apiA.post('/api/families', {'name': 'Gia đình Test'});
  final familyId = (famResp['family'] as Map)['id'].toString();
  final inviteB = await apiA.post('/api/families/$familyId/invite-codes', {
    'role': 'child',
    'relation': 'Con',
  });
  await apiB.post('/api/families/join', {'code': inviteB['code']});
  if (apiC != null) {
    final inviteC = await apiA.post('/api/families/$familyId/invite-codes', {
      'role': 'child',
      'relation': 'Con trai',
    });
    await apiC.post('/api/families/join', {'code': inviteC['code']});
  }

  await stateA.refreshFamilyData();
  await stateA.refreshCircleMembers();
  await stateB.refreshFamilyData();
  await stateB.refreshCircleMembers();
  stateB.initSosListener();
  if (stateC != null) {
    await stateC.refreshFamilyData();
    await stateC.refreshCircleMembers();
  }

  return (a: stateA, b: stateB, c: stateC, apiA: apiA, apiB: apiB, apiC: apiC);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('vn.atbm.sos/trigger_events'),
          (_) async => null,
        );
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('vn.atbm.sos/trigger_events'),
          null,
        );
  });

  group('SosIdentityResolver — Phân giải danh tính & Phân loại SOS', () {
    test('loại bỏ placeholder, UID thô, email và câu cảnh báo', () {
      expect(SosIdentityResolver.isValidRealSenderName('Thành viên'), isFalse);
      expect(
        SosIdentityResolver.isValidRealSenderName('Thành viên gia đình'),
        isFalse,
      );
      expect(SosIdentityResolver.isValidRealSenderName('Chính chủ'), isFalse);
      expect(
        SosIdentityResolver.isValidRealSenderName(
          'demo_m1',
          senderUid: 'demo_m1',
        ),
        isFalse,
      );
      expect(
        SosIdentityResolver.isValidRealSenderName('m1@gmail.com'),
        isFalse,
      );
      expect(
        SosIdentityResolver.isValidRealSenderName(
          'Nguyễn Văn Hùng vừa phát SOS khẩn cấp.',
        ),
        isFalse,
      );
      expect(
        SosIdentityResolver.isValidRealSenderName('Nguyễn Văn Hùng (M1)'),
        isTrue,
      );
    });

    test('phân loại chuẩn: manual, dead_man_switch, duress_pin, và dữ liệu cũ thiếu triggerSource', () {
      final manual = SosIdentityResolver.classify(triggerSource: 'manual');
      expect(manual.heading, 'SOS KHẨN CẤP');
      expect(manual.subtitle, 'Đang cần trợ giúp');
      expect(manual.isAutomaticCheckIn, isFalse);

      final legacy = SosIdentityResolver.classify(triggerSource: null);
      expect(legacy.heading, 'SOS KHẨN CẤP');
      expect(legacy.subtitle, 'Đang cần trợ giúp');
      expect(legacy.isAutomaticCheckIn, isFalse);

      final dms = SosIdentityResolver.classify(
        triggerSource: 'dead_man_switch',
      );
      expect(dms.heading, 'SOS TỰ ĐỘNG');
      expect(dms.subtitle, 'Quá hạn xác nhận an toàn');
      expect(dms.isAutomaticCheckIn, isTrue);

      final dmsFromAlert = SosIdentityResolver.classify(
        triggerSource: null,
        familyAlertType: 'dead_man_triggered',
      );
      expect(dmsFromAlert.heading, 'SOS TỰ ĐỘNG');
      expect(dmsFromAlert.subtitle, 'Quá hạn xác nhận an toàn');

      // duress_pin KHÔNG BAO GIỜ bị gộp thành SOS TỰ ĐỘNG / Quá hạn Check-in
      final duress = SosIdentityResolver.classify(
        triggerSource: 'duress_pin',
        familyAlertType: 'dead_man_triggered',
        familyAlertTriggerSource: 'duress_pin',
      );
      expect(duress.heading, 'SOS KHẨN CẤP');
      expect(duress.subtitle, 'Đang cần trợ giúp');
      expect(duress.isAutomaticCheckIn, isFalse);
      expect(duress.isDuressPin, isTrue);
    });
  });

  testWidgets(
    'TEST 01: Thành viên A phát SOS thủ công -> B nhận banner có đúng tên thật & tiêu đề SOS KHẨN CẤP',
    (tester) async {
      final store = FakeBackendStore();
      late ({
        AppState a,
        AppState b,
        AppState? c,
        FakeBackendApiClient apiA,
        FakeBackendApiClient apiB,
        FakeBackendApiClient? apiC,
      })
      env;
      await tester.runAsync(() async {
        env = await _setupFamily(store: store);
        await env.a.activateSos(
          lat: 21.0285,
          lng: 105.8542,
          isMocked: false,
          senderName: 'Nguyễn Văn Hùng (M1)',
          triggerSource: 'manual',
        );
        await env.b.refreshSosEventsFromServer();
      });
      addTearDown(() {
        env.a.dispose();
        env.b.dispose();
      });

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.lightTheme,
          home: Scaffold(body: SosEmergencyBanner(appState: env.b)),
        ),
      );
      await _pumpFrames(tester);

      expect(find.text('SOS KHẨN CẤP'), findsOneWidget);
      expect(find.text('Nguyễn Văn Hùng (M1)'), findsOneWidget);
      expect(find.text('Đang cần trợ giúp'), findsOneWidget);
      expect(find.text('Thành viên gia đình'), findsNothing);
      expect(env.b.activeSosSenderUid, 'demo_m1');
      expect(env.b.activeSos?.triggerSource, 'manual');
    },
  );

  testWidgets(
    'TEST 02 & 03 & 04: A bật hẹn giờ 1 phút, mất mạng hoặc tắt app (dispose) -> server tạo SOS TỰ ĐỘNG, B nhận đúng tên A',
    (tester) async {
      var fakeNow = DateTime.now().toUtc();
      final store = FakeBackendStore()..nowProvider = () => fakeNow;
      late ({
        AppState a,
        AppState b,
        AppState? c,
        FakeBackendApiClient apiA,
        FakeBackendApiClient apiB,
        FakeBackendApiClient? apiC,
      })
      env;
      await tester.runAsync(() async {
        env = await _setupFamily(store: store);

        // A bật hẹn giờ 1 phút thành công trên server
        final armed = await env.a.deadManSwitchService.armTimer(
          duration: const Duration(minutes: 1),
          lat: 21.0285,
          lng: 105.8542,
        );
        expect(armed.isServerProtected, isTrue);

        // TEST 03 + 04: A ngắt hoàn toàn Internet VÀ tắt hẳn tiến trình (dispose)
        env.apiA.simulateOffline = true;
        env.a.dispose();

        // Server watchdog quét sau khi quá hạn 1 phút
        fakeNow = fakeNow.add(const Duration(seconds: 70));
        final swept = store.sweepExpiredDeadManSwitches(now: fakeNow);
        expect(swept.length, 1);
        expect(swept.first['sosEvent']['triggerSource'], 'dead_man_switch');

        // B đồng bộ từ server (mô phỏng nhận qua REST/realtime trong khi A vẫn tắt)
        await env.b.refreshSosEventsFromServer();
      });
      addTearDown(env.b.dispose);

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.lightTheme,
          home: Scaffold(body: SosEmergencyBanner(appState: env.b)),
        ),
      );
      await _pumpFrames(tester);

      expect(find.text('SOS TỰ ĐỘNG'), findsOneWidget);
      expect(find.text('Nguyễn Văn Hùng (M1)'), findsOneWidget);
      expect(find.text('Quá hạn xác nhận an toàn'), findsOneWidget);
      expect(find.text('Thành viên gia đình'), findsNothing);
      expect(env.b.activeSos?.triggerSource, 'dead_man_switch');
      expect(env.b.activeSos?.sosId, isNotEmpty);
      expect(env.b.activeSosSenderUid, 'demo_m1');
    },
  );

  testWidgets(
    'TEST 05: Không có Internet trước khi bật hẹn giờ -> báo lỗi rõ ràng, không giả lập đã được máy chủ bảo vệ',
    (tester) async {
      final store = FakeBackendStore();
      final apiA = store.clientFor(uid: 'demo_m1', email: 'm1@gmail.com');
      apiA.simulateOffline = true;
      final stateA = _buildWiredAppState(store: store, api: apiA);
      addTearDown(stateA.dispose);

      // Service ném DeadManRegistrationException chuẩn khi offline
      await expectLater(
        () => stateA.deadManSwitchService.armTimer(
          duration: const Duration(minutes: 15),
        ),
        throwsA(isA<DeadManRegistrationException>()),
      );
      expect(stateA.deadManSwitchService.isArmed, isFalse);
      expect(stateA.deadManSwitchService.isServerProtected, isFalse);

      // Kiểm tra luôn nhánh apiProvider == null (mặc định không tự tạo dms_local_ giả vờ được server bảo vệ)
      final bio = BiometricService(
        secureStorage: SecureStorageService(storage: _MemSecureStorage()),
      );
      final offlineOnlyDms = DeadManSwitchService(
        apiProvider: () => null,
        biometricService: bio,
        duressPinService: DuressPinService(biometricService: bio),
      );
      addTearDown(offlineOnlyDms.dispose);
      await expectLater(
        () => offlineOnlyDms.armTimer(duration: const Duration(minutes: 15)),
        throwsA(isA<DeadManRegistrationException>()),
      );
      expect(offlineOnlyDms.isArmed, isFalse);

      // Trên DeadManSwitchScreen: bấm kích hoạt khi offline -> hiển thị đúng thông báo yêu cầu
      tester.view.physicalSize = const Size(412, 915);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.lightTheme,
          home: DeadManSwitchScreen(appState: stateA),
        ),
      );
      await _pumpFrames(tester);

      await tester.scrollUntilVisible(
        find.text('Bật hẹn giờ Check-in an toàn'),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.tap(find.text('Bật hẹn giờ Check-in an toàn'));
      await _pumpFrames(tester);

      // Cuộn lên đầu để nhìn thông báo lỗi
      await tester.drag(find.byType(ListView), const Offset(0, 400));
      await _pumpFrames(tester);

      expect(
        find.text(
          'Chưa thể đăng ký hẹn giờ với máy chủ. Vui lòng kiểm tra kết nối Internet.',
        ),
        findsOneWidget,
      );
      expect(find.text('ĐANG GIÁM SÁT'), findsNothing);
    },
  );

  testWidgets(
    'TEST 06 & TEST 20: A và C phát SOS đồng thời -> kiểm chứng đầy đủ tên, avatar, Gọi(UID), Chỉ đường(lat,lng), Ack(sosId), chuyển qua lại và callback bất đồng bộ trả về muộn',
    (tester) async {
      final store = FakeBackendStore();
      late ({
        AppState a,
        AppState b,
        AppState? c,
        FakeBackendApiClient apiA,
        FakeBackendApiClient apiB,
        FakeBackendApiClient? apiC,
      })
      env;
      late SosEvent sosA;
      late SosEvent sosC;
      const photoA = 'https://example.test/avatars/member-a.png';
      const photoC = 'https://example.test/avatars/member-c.png';

      await tester.runAsync(() async {
        env = await _setupFamily(store: store, includeC: true);

        // Gán ảnh đại diện riêng biệt cho A và C trên store để kiểm tra avatar khớp đúng người.
        store.users['demo_m1']?['photoUrl'] = photoA;
        store.users['demo_m3']?['photoUrl'] = photoC;
        for (final fam in store.families.values) {
          final members = fam['members'] as List<dynamic>;
          for (final m in members) {
            if (m is Map && m['uid'] == 'demo_m1') m['photoUrl'] = photoA;
            if (m is Map && m['uid'] == 'demo_m3') m['photoUrl'] = photoC;
          }
        }
        await env.b.refreshFamilyData();
        await env.b.refreshCircleMembers();

        // A phát SOS thủ công tại Hà Nội
        sosA = await env.a.activateSos(
          lat: 21.0285,
          lng: 105.8542,
          isMocked: false,
          senderName: 'Nguyễn Văn Hùng (M1)',
          triggerSource: 'manual',
        );
        // C phát SOS tự động Check-in tại TP.HCM
        sosC = await env.c!.activateSos(
          lat: 10.7769,
          lng: 106.7009,
          isMocked: false,
          senderName: 'Nguyễn Gia Minh (M3)',
          triggerSource: 'dead_man_switch',
        );

        await env.b.refreshSosEventsFromServer();
      });
      addTearDown(() {
        env.a.dispose();
        env.b.dispose();
        env.c!.dispose();
      });
      expect(env.b.activeIncomingSosEvents.length, 2);

      final called = <({String uid, String name, String? photo})>[];
      final directions =
          <
            ({String sosId, String? uid, String name, double lat, double lng})
          >[];
      Completer<void>? delayedDirectionsCompleter;

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.lightTheme,
          home: Scaffold(
            body: AnimatedBuilder(
              animation: env.b,
              builder: (_, _) => SosEmergencyBanner(
                appState: env.b,
                onStartVoiceCall: (uid, name, photo) async {
                  called.add((uid: uid, name: name, photo: photo));
                },
                onOpenDirections: (event, uid, name) async {
                  directions.add((
                    sosId: event.sosId,
                    uid: uid,
                    name: name,
                    lat: event.lat,
                    lng: event.lng,
                  ));
                  final pending = delayedDirectionsCompleter;
                  if (pending != null) {
                    await pending.future;
                  }
                },
              ),
            ),
          ),
        ),
      );
      await _pumpFrames(tester);

      // 1. Đang hiển thị C: kiểm tra tên, avatar và phân loại SOS TỰ ĐỘNG
      expect(find.text('SOS TỰ ĐỘNG'), findsOneWidget);
      expect(find.text('Nguyễn Gia Minh (M3)'), findsOneWidget);
      expect(find.text('Quá hạn xác nhận an toàn'), findsOneWidget);
      expect(find.text('Nguyễn Văn Hùng (M1)'), findsNothing);
      final identityC = tester.widget<SosSenderIdentity>(
        find.byType(SosSenderIdentity),
      );
      expect(identityC.data.senderUid, 'demo_m3');
      expect(identityC.data.senderPhotoUrl, photoC);
      expect(identityC.data.senderPhotoUrl, isNot(photoA));

      // 2. Nhấn Gọi trên C -> đúng UID, tên, avatar C
      await tester.tap(find.byKey(SosPrimaryActions.callButtonKey));
      await _pumpFrames(tester);
      expect(called.last.uid, 'demo_m3');
      expect(called.last.name, 'Nguyễn Gia Minh (M3)');
      expect(called.last.photo, photoC);

      // 3. Nhấn Chỉ đường trên C -> callback nhận đúng cả lat & lng của C
      await tester.tap(find.byKey(SosPrimaryActions.directionsButtonKey));
      await _pumpFrames(tester);
      expect(directions.last.sosId, sosC.sosId);
      expect(directions.last.uid, 'demo_m3');
      expect(directions.last.name, 'Nguyễn Gia Minh (M3)');
      expect(directions.last.lat, closeTo(10.7769, 0.0001));
      expect(directions.last.lng, closeTo(106.7009, 0.0001));

      // Sau khi bấm Chỉ đường, banner thu gọn -> mở rộng lại để bấm Tôi đang đến
      await tester.tap(find.byKey(SosCompactBanner.expandButtonKey));
      await _pumpFrames(tester);

      // 4. Nhấn Tôi đang đến trên C -> ack đúng sosId của C
      await tester.tap(find.byKey(SosResponderStatus.ackButtonKey));
      await _pumpFrames(tester);
      expect(
        env.apiB.recordedCalls.any(
          (c) =>
              c.method == 'POST' &&
              c.path == '/api/sos-events/${sosC.sosId}/ack',
        ),
        isTrue,
      );
      expect(find.text('Bạn đang đến hỗ trợ'), findsOneWidget);

      // 5. Chuyển sang A
      await tester.tap(find.byKey(SosReceiverPanel.multiSosSwitcherKey));
      await _pumpFrames(tester);

      // Kiểm tra tên, avatar A & trạng thái ack của C KHÔNG truyền sang A
      expect(find.text('SOS KHẨN CẤP'), findsOneWidget);
      expect(find.text('Nguyễn Văn Hùng (M1)'), findsOneWidget);
      expect(find.text('Đang cần trợ giúp'), findsOneWidget);
      expect(find.text('Nguyễn Gia Minh (M3)'), findsNothing);
      expect(find.text('Tôi đang đến'), findsOneWidget);
      expect(find.text('Bạn đang đến hỗ trợ'), findsNothing);
      final identityA = tester.widget<SosSenderIdentity>(
        find.byType(SosSenderIdentity),
      );
      expect(identityA.data.senderUid, 'demo_m1');
      expect(identityA.data.senderPhotoUrl, photoA);
      expect(identityA.data.senderPhotoUrl, isNot(photoC));

      // 6. Nhấn Gọi trên A -> đúng UID, tên, avatar A
      await tester.tap(find.byKey(SosPrimaryActions.callButtonKey));
      await _pumpFrames(tester);
      expect(called.last.uid, 'demo_m1');
      expect(called.last.name, 'Nguyễn Văn Hùng (M1)');
      expect(called.last.photo, photoA);

      // 7. Nhấn Chỉ đường trên A -> callback nhận đúng cả lat & lng của A
      await tester.tap(find.byKey(SosPrimaryActions.directionsButtonKey));
      await _pumpFrames(tester);
      expect(directions.last.sosId, sosA.sosId);
      expect(directions.last.uid, 'demo_m1');
      expect(directions.last.name, 'Nguyễn Văn Hùng (M1)');
      expect(directions.last.lat, closeTo(21.0285, 0.0001));
      expect(directions.last.lng, closeTo(105.8542, 0.0001));

      // Mở rộng lại và nhấn Tôi đang đến cho A -> ack đúng sosId A
      await tester.tap(find.byKey(SosCompactBanner.expandButtonKey));
      await _pumpFrames(tester);
      await tester.tap(find.byKey(SosResponderStatus.ackButtonKey));
      await _pumpFrames(tester);
      expect(
        env.apiB.recordedCalls.any(
          (c) =>
              c.method == 'POST' &&
              c.path == '/api/sos-events/${sosA.sosId}/ack',
        ),
        isTrue,
      );
      expect(find.text('Bạn đang đến hỗ trợ'), findsOneWidget);

      // 8. Chuyển ngược lại C -> kiểm tra toàn bộ danh tính, avatar, vị trí & trạng thái phản hồi vẫn đúng
      await tester.tap(find.byKey(SosReceiverPanel.multiSosSwitcherKey));
      await _pumpFrames(tester);
      expect(find.text('SOS TỰ ĐỘNG'), findsOneWidget);
      expect(find.text('Nguyễn Gia Minh (M3)'), findsOneWidget);
      expect(find.text('Bạn đang đến hỗ trợ'), findsOneWidget);
      final identityCBack = tester.widget<SosSenderIdentity>(
        find.byType(SosSenderIdentity),
      );
      expect(identityCBack.data.senderUid, 'demo_m3');
      expect(identityCBack.data.senderPhotoUrl, photoC);

      // 9. Callback bất đồng bộ trả về muộn trên C KHÔNG được ghi đè/thu gọn thẻ A sau khi chuyển
      delayedDirectionsCompleter = Completer<void>();
      await tester.tap(find.byKey(SosPrimaryActions.directionsButtonKey));
      await tester.pump();
      // Đang chờ callback của C, chuyển ngay sang A
      await tester.tap(find.byKey(SosReceiverPanel.multiSosSwitcherKey));
      await _pumpFrames(tester);
      expect(find.text('Nguyễn Văn Hùng (M1)'), findsOneWidget);

      // Callback Chỉ đường muộn của C hoàn tất sau khi đã chuyển sang A -> thẻ A vẫn mở rộng & đúng danh tính A
      delayedDirectionsCompleter.complete();
      await _pumpFrames(tester);
      expect(find.text('Nguyễn Văn Hùng (M1)'), findsOneWidget);
      expect(find.text('Đang cần trợ giúp'), findsOneWidget);
      expect(find.byKey(SosCompactBanner.expandButtonKey), findsNothing);

      // Gói ack realtime muộn của C không ghi đè responder của A
      env.b.simulateSosAck({
        'sosId': sosC.sosId,
        'responders': [
          {'uid': 'other_helper', 'name': 'Bác Tư'},
        ],
      });
      await _pumpFrames(tester);
      expect(find.text('Nguyễn Văn Hùng (M1)'), findsOneWidget);
      expect(find.text('Bạn đang đến hỗ trợ'), findsOneWidget);
    },
  );

  testWidgets(
    'TEST 07 & 08: SOS có senderName rỗng vẫn hiện tên thật từ dữ liệu gia đình; dữ liệu thành viên tải chậm tự cập nhật banner',
    (tester) async {
      final store = FakeBackendStore();
      late ({
        AppState a,
        AppState b,
        AppState? c,
        FakeBackendApiClient apiA,
        FakeBackendApiClient apiB,
        FakeBackendApiClient? apiC,
      })
      env;
      final key = Uint8List.fromList(List<int>.filled(32, 21));
      await tester.runAsync(() async {
        env = await _setupFamily(store: store);

        // TEST 07: Sự kiện có senderName rỗng nhưng senderUid hợp lệ & dữ liệu gia đình đã có tên thật
        final payload = await SosService().encryptEvent(
          event: SosEvent(
            sosId: 'sos-empty-name-1',
            senderName: '',
            senderUid: 'demo_m1',
            triggerSource: 'manual',
            lat: 21.0285,
            lng: 105.8542,
            isMocked: false,
            timestamp: DateTime.now(),
          ),
          key: key,
        );
        await env.b.receiveIncomingSos(
          encryptedEventBase64: payload.encryptedEvent,
          encryptedLocationBase64: payload.encryptedLocation,
          key: key,
          sosId: 'sos-empty-name-1',
          senderUid: 'demo_m1',
          senderName: 'Thành viên',
        );
      });
      addTearDown(() {
        env.a.dispose();
        env.b.dispose();
      });

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.lightTheme,
          home: Scaffold(
            body: AnimatedBuilder(
              animation: env.b,
              builder: (_, _) => SosEmergencyBanner(appState: env.b),
            ),
          ),
        ),
      );
      await _pumpFrames(tester);
      expect(find.text('Nguyễn Văn Hùng (M1)'), findsOneWidget);
      expect(find.text('Thành viên gia đình'), findsNothing);

      // TEST 08: Tạo receiver mới chưa tải dữ liệu gia đình -> nhận SOS trước -> tải dữ liệu thành viên sau
      final lateApi = store.clientFor(uid: 'demo_m2', email: 'm2@gmail.com');
      final lateState = _buildWiredAppState(store: store, api: lateApi);
      addTearDown(lateState.dispose);
      await tester.runAsync(() async {
        await lateState.signInWithTestAccount(
          email: 'm2@gmail.com',
          displayName: 'Trần Thị Lan (M2)',
          uid: 'demo_m2',
        );
        // Tạm chặn mạng khi nhận gói SOS để kiểm chứng trạng thái chưa có tên không làm trễ banner
        lateApi.simulateOffline = true;

        final payloadLate = await SosService().encryptEvent(
          event: SosEvent(
            sosId: 'sos-late-hydrate-1',
            senderName: '',
            senderUid: 'demo_m1',
            triggerSource: 'dead_man_switch',
            lat: 21.0285,
            lng: 105.8542,
            isMocked: false,
            timestamp: DateTime.now(),
          ),
          key: key,
        );
        await lateState.receiveIncomingSos(
          encryptedEventBase64: payloadLate.encryptedEvent,
          encryptedLocationBase64: payloadLate.encryptedLocation,
          key: key,
          sosId: 'sos-late-hydrate-1',
          senderUid: 'demo_m1',
        );
      });

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.lightTheme,
          home: Scaffold(
            body: AnimatedBuilder(
              animation: lateState,
              builder: (_, _) => SosEmergencyBanner(appState: lateState),
            ),
          ),
        ),
      );
      await _pumpFrames(tester);
      // Banner hiện ngay lập tức với tiêu đề SOS TỰ ĐỘNG, không dùng "Thành viên gia đình"
      expect(find.text('SOS TỰ ĐỘNG'), findsOneWidget);
      expect(find.text('Thành viên gia đình'), findsNothing);

      // Có mạng trở lại -> tải dữ liệu thành viên -> banner tự cập nhật sang tên thật
      await tester.runAsync(() async {
        lateApi.simulateOffline = false;
        await lateState.refreshFamilyData();
      });
      await _pumpFrames(tester);
      expect(find.text('Nguyễn Văn Hùng (M1)'), findsOneWidget);
      expect(find.text('Chưa xác định được người gửi'), findsNothing);
    },
  );

  test('TEST 09: A xác nhận an toàn / hủy hẹn giờ trước hạn -> backend không tạo SOS ngoài ý muốn', () async {
    var fakeNow = DateTime.now().toUtc();
    final store = FakeBackendStore()..nowProvider = () => fakeNow;
    final env = await _setupFamily(store: store);
    addTearDown(() {
      env.a.dispose();
      env.b.dispose();
    });

    await env.a.deadManSwitchService.armTimer(
      duration: const Duration(minutes: 2),
      lat: 21.0285,
      lng: 105.8542,
    );
    await env.a.deadManSwitchService.checkInSafe();
    expect(env.a.deadManSwitchService.isArmed, isFalse);

    fakeNow = fakeNow.add(const Duration(minutes: 5));
    final swept = store.sweepExpiredDeadManSwitches(now: fakeNow);
    expect(swept, isEmpty);
    expect(store.sosEvents, isEmpty);
  });

  testWidgets(
    'TEST 10: Hồi quy dữ liệu cũ thiếu triggerSource, FamilyAlert đồng bộ không trùng banner và không lấy toàn bộ nội dung làm tên',
    (tester) async {
      // Roundtrip SosEvent cũ không có triggerSource
      final legacyJson = <String, dynamic>{
        'sosId': 'legacy-sos-1',
        'senderName': 'Nguyễn Văn Hùng (M1)',
        'lat': 21.0285,
        'lng': 105.8542,
        'isMocked': false,
        'timestamp': DateTime.now().millisecondsSinceEpoch,
        'status': 'ACTIVE',
      };
      final parsed = SosEvent.fromJson(legacyJson);
      expect(parsed.triggerSource, isNull);
      expect(parsed.isAutomaticCheckInSos, isFalse);
      expect(parsed.isDuressPinSos, isFalse);

      // FamilyAlert loại dead_man_triggered không có metadata senderName -> không lấy toàn bộ câu body làm tên
      final alertNoMeta = FamilyAlert.fromJson({
        'id': 'alert-dms-1',
        'familyId': 'fam-1',
        'childUid': 'demo_m1',
        'type': 'dead_man_triggered',
        'title': 'Cảnh báo khẩn cấp tự động',
        'body': 'Nguyễn Văn Hùng (M1) không xác nhận an toàn đúng hẹn.',
        'metadata': {'sosId': 'sos-dms-1', 'triggerSource': 'dead_man_switch'},
        'createdAt': DateTime.now().toIso8601String(),
      });

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.lightTheme,
          home: Scaffold(
            body: FamilyEmergencyPanel(alert: alertNoMeta, onDetails: () {}),
          ),
        ),
      );
      await _pumpFrames(tester);

      expect(find.text('SOS TỰ ĐỘNG'), findsOneWidget);
      expect(find.text('Quá hạn xác nhận an toàn'), findsOneWidget);
      expect(find.text('Chưa xác định được người gửi'), findsOneWidget);
      expect(
        find.text('Nguyễn Văn Hùng (M1) không xác nhận an toàn đúng hẹn.'),
        findsNothing,
      );
      expect(find.text('Cảnh báo khẩn cấp tự động'), findsNothing);
    },
  );

  // =========================================================================
  // VÒNG 2 — TEST 11 ĐẾN TEST 19 (ĐỘ TIN CẬY SERVER-BACKED & SIẾT METADATA)
  // =========================================================================

  group('Vòng 2 — Độ tin cậy Hẹn giờ Check-in & Siết điều kiện danh tính', () {
    test('TEST 11: Đăng ký thành công trên server -> apiProvider trả về null -> checkInSafe không được báo thành công giả hoặc xóa phiên', () async {
      final store = FakeBackendStore();
      final api = store.clientFor(uid: 'demo_m1', email: 'm1@gmail.com');
      await api.post('/api/families', {'name': 'Gia đình Test 11'});

      BackendApiClient? currentApi = api;
      final bio = BiometricService(
        secureStorage: SecureStorageService(storage: _MemSecureStorage()),
      );
      final dms = DeadManSwitchService(
        apiProvider: () => currentApi,
        biometricService: bio,
        duressPinService: DuressPinService(biometricService: bio),
      );
      addTearDown(dms.dispose);

      final armed = await dms.armTimer(duration: const Duration(minutes: 15));
      expect(armed.isServerProtected, isTrue);
      final originalExpiresAt = armed.expiresAt;

      // Mô phỏng API client đột ngột trở thành null
      currentApi = null;

      await expectLater(
        () => dms.checkInSafe(),
        throwsA(
          isA<DeadManOperationException>()
              .having((e) => e.code, 'code', 'OFFLINE')
              .having(
                (e) => e.message,
                'message',
                DeadManSwitchService.checkInFailedMessage,
              ),
        ),
      );

      // Phiên server-backed KHÔNG bị xóa và thời hạn ban đầu vẫn giữ nguyên
      expect(dms.isArmed, isTrue);
      expect(dms.activeTimer?.id, armed.id);
      expect(dms.activeTimer?.expiresAt, originalExpiresAt);
      expect(store.deadManSwitches[armed.id]?['status'], 'armed');
    });

    testWidgets(
      'TEST 12: Đăng ký thành công -> ngắt Internet (và api null) -> nhấn +15 phút không tự cộng cục bộ, báo lỗi rõ ràng',
      (tester) async {
        final store = FakeBackendStore();
        late ({
          AppState a,
          AppState b,
          AppState? c,
          FakeBackendApiClient apiA,
          FakeBackendApiClient apiB,
          FakeBackendApiClient? apiC,
        })
        env;
        late DeadManTimerState armed;
        await tester.runAsync(() async {
          env = await _setupFamily(store: store);
          armed = await env.a.deadManSwitchService.armTimer(
            duration: const Duration(minutes: 15),
          );
        });
        addTearDown(() {
          env.a.dispose();
          env.b.dispose();
        });

        final originalExpires = armed.expiresAt;
        final originalDuration = armed.durationSec;

        // Ngắt Internet trên thiết bị A
        env.apiA.simulateOffline = true;

        tester.view.physicalSize = const Size(412, 915);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.lightTheme,
            home: DeadManSwitchScreen(appState: env.a),
          ),
        );
        await _pumpFrames(tester);

        await tester.tap(find.text('+15 phút'));
        await _pumpFrames(tester);

        // Không được tự cộng 15 phút cục bộ; thông báo lỗi thân thiện hiển thị
        expect(env.a.deadManSwitchService.isArmed, isTrue);
        expect(
          env.a.deadManSwitchService.activeTimer?.durationSec,
          originalDuration,
        );
        expect(
          env.a.deadManSwitchService.activeTimer?.expiresAt,
          originalExpires,
        );
        expect(
          find.text(DeadManSwitchService.extendFailedMessage),
          findsOneWidget,
        );
        // Không lộ tên class Exception kỹ thuật
        expect(find.textContaining('Exception'), findsNothing);

        // Kiểm tra thêm nhánh api == null đối với phiên server-backed
        BackendApiClient? switchableApi = store.clientFor(
          uid: 'demo_m2',
          email: 'm2@gmail.com',
        );
        final bio2 = BiometricService(
          secureStorage: SecureStorageService(storage: _MemSecureStorage()),
        );
        final dmsNullExtend = DeadManSwitchService(
          apiProvider: () => switchableApi,
          biometricService: bio2,
          duressPinService: DuressPinService(biometricService: bio2),
        );
        addTearDown(dmsNullExtend.dispose);
        final armed2 = await dmsNullExtend.armTimer(
          duration: const Duration(minutes: 15),
        );
        switchableApi = null;
        await expectLater(
          () => dmsNullExtend.extendTimer(const Duration(minutes: 15)),
          throwsA(
            isA<DeadManOperationException>().having(
              (e) => e.message,
              'message',
              DeadManSwitchService.extendFailedMessage,
            ),
          ),
        );
        expect(dmsNullExtend.activeTimer?.durationSec, armed2.durationSec);
        expect(dmsNullExtend.activeTimer?.expiresAt, armed2.expiresAt);
      },
    );

    testWidgets(
      'TEST 13: Đăng ký thành công + có PIN -> ngắt Internet -> Hủy hẹn giờ với PIN thường không báo thành công giả',
      (tester) async {
        final store = FakeBackendStore();
        late ({
          AppState a,
          AppState b,
          AppState? c,
          FakeBackendApiClient apiA,
          FakeBackendApiClient apiB,
          FakeBackendApiClient? apiC,
        })
        env;
        late DeadManTimerState armed;
        await tester.runAsync(() async {
          env = await _setupFamily(store: store);
          await env.a.biometricService.registerPin('111111');
          armed = await env.a.deadManSwitchService.armTimer(
            duration: const Duration(minutes: 15),
          );
        });
        addTearDown(() {
          env.a.dispose();
          env.b.dispose();
        });

        env.apiA.simulateOffline = true;

        tester.view.physicalSize = const Size(412, 915);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.lightTheme,
            home: DeadManSwitchScreen(appState: env.a),
          ),
        );
        await _pumpFrames(tester);

        // Nhấn Hủy hẹn giờ -> mở hộp thoại nhập PIN -> nhập PIN thường 111111
        await tester.tap(find.text('Hủy hẹn giờ'));
        await _pumpFrames(tester);
        await tester.enterText(find.byType(TextField).last, '111111');
        await _pumpFrames(tester);
        await tester.tap(find.text('Xác nhận hủy'));
        await _pumpFrames(tester);

        expect(env.a.deadManSwitchService.isArmed, isTrue);
        expect(env.a.deadManSwitchService.activeTimer?.id, armed.id);
        expect(store.deadManSwitches[armed.id]?['status'], 'armed');
        expect(
          find.text(DeadManSwitchService.cancelFailedMessage),
          findsOneWidget,
        );
        expect(find.textContaining('Exception'), findsNothing);
      },
    );

    testWidgets(
      'TEST 14: Hủy hẹn giờ khi chưa cài PIN -> gọi đúng endpoint /cancel và backend chuyển trạng thái cancelled (không gọi /checkin)',
      (tester) async {
        final store = FakeBackendStore();
        late ({
          AppState a,
          AppState b,
          AppState? c,
          FakeBackendApiClient apiA,
          FakeBackendApiClient apiB,
          FakeBackendApiClient? apiC,
        })
        env;
        late DeadManTimerState armed;
        await tester.runAsync(() async {
          env = await _setupFamily(store: store);
          expect(await env.a.biometricService.hasRegisteredPin(), isFalse);
          armed = await env.a.deadManSwitchService.armTimer(
            duration: const Duration(minutes: 15),
          );
        });
        addTearDown(() {
          env.a.dispose();
          env.b.dispose();
        });

        tester.view.physicalSize = const Size(412, 915);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.lightTheme,
            home: DeadManSwitchScreen(appState: env.a),
          ),
        );
        await _pumpFrames(tester);

        // Thử khi offline trước -> phải báo lỗi và giữ phiên (không xóa ngầm)
        env.apiA.simulateOffline = true;
        await tester.tap(find.text('Hủy hẹn giờ'));
        await _pumpFrames(tester);
        expect(env.a.deadManSwitchService.isArmed, isTrue);
        expect(
          find.text(DeadManSwitchService.cancelFailedMessage),
          findsOneWidget,
        );

        // Bật mạng lại -> bấm Hủy hẹn giờ -> backend nhận đúng /cancel và status == 'cancelled'
        env.apiA.simulateOffline = false;
        await tester.tap(find.text('Hủy hẹn giờ'));
        await _pumpFrames(tester);

        expect(env.a.deadManSwitchService.isArmed, isFalse);
        expect(store.deadManSwitches[armed.id]?['status'], 'cancelled');
        expect(
          env.apiA.recordedCalls.any(
            (c) =>
                c.method == 'POST' &&
                c.path == '/api/dead-man-switches/${armed.id}/cancel',
          ),
          isTrue,
        );
        expect(
          env.apiA.recordedCalls.any(
            (c) =>
                c.method == 'POST' &&
                c.path == '/api/dead-man-switches/${armed.id}/checkin',
          ),
          isFalse,
        );
      },
    );

    test('TEST 15 & TEST 16: Backend xử lý thành công nhưng client timeout -> đối soát lại khi phục hồi mạng, không gia hạn/check-in 2 lần và hiển thị đúng trạng thái server', () async {
      final store = FakeBackendStore();
      final rawApi = store.clientFor(uid: 'demo_m1', email: 'm1@gmail.com');
      await rawApi.post('/api/families', {'name': 'Gia đình Test 15'});

      final api = _TimeoutSimulatingApiClient(rawApi);
      final bio = BiometricService(
        secureStorage: SecureStorageService(storage: _MemSecureStorage()),
      );
      final dms = DeadManSwitchService(
        apiProvider: () => api,
        biometricService: bio,
        duressPinService: DuressPinService(biometricService: bio),
      );
      addTearDown(dms.dispose);

      final armed = await dms.armTimer(duration: const Duration(minutes: 15));
      final initialDuration = armed.durationSec;
      final initialExpires = armed.expiresAt;

      // 1. Mô phỏng POST /extend được backend xử lý xong (duration -> 1800s) nhưng client timeout trước khi nhận response
      api.timeoutAfterServerSuccessPaths.add(
        '/api/dead-man-switches/${armed.id}/extend',
      );
      await expectLater(
        () => dms.extendTimer(const Duration(minutes: 15)),
        throwsA(
          isA<DeadManOperationException>().having(
            (e) => e.message,
            'message',
            DeadManSwitchService.extendFailedMessage,
          ),
        ),
      );

      // Client giữ thời hạn đã xác nhận gần nhất và đánh dấu cần đối soát
      expect(dms.activeTimer?.durationSec, initialDuration);
      expect(dms.activeTimer?.expiresAt, initialExpires);
      expect(dms.needsServerReconciliation, isTrue);
      // Nhưng server thực sự đã tăng thành 1800s
      expect(store.deadManSwitches[armed.id]?['durationSec'], 1800);

      // 2. Mạng hồi phục: người dùng nhấn +15 phút lại -> đối soát server thấy đã cộng rồi -> KHÔNG gửi POST /extend thứ 2!
      api.timeoutAfterServerSuccessPaths.clear();
      final extendPostsBefore = rawApi.recordedCalls
          .where((c) => c.method == 'POST' && c.path.endsWith('/extend'))
          .length;
      expect(extendPostsBefore, 1);

      final reconciled = await dms.extendTimer(const Duration(minutes: 15));
      final extendPostsAfter = rawApi.recordedCalls
          .where((c) => c.method == 'POST' && c.path.endsWith('/extend'))
          .length;

      expect(extendPostsAfter, 1); // KHÔNG gọi trùng!
      expect(reconciled?.durationSec, 1800);
      expect(dms.activeTimer?.durationSec, 1800);
      expect(store.deadManSwitches[armed.id]?['durationSec'], 1800);
      expect(dms.needsServerReconciliation, isFalse);

      // 3. TEST 16: Phục hồi mạng sau lỗi checkInSafe timeout -> syncActiveTimer đồng bộ đúng trạng thái trên server
      api.timeoutAfterServerSuccessPaths.add(
        '/api/dead-man-switches/${armed.id}/checkin',
      );
      await expectLater(
        () => dms.checkInSafe(),
        throwsA(
          isA<DeadManOperationException>().having(
            (e) => e.message,
            'message',
            DeadManSwitchService.checkInFailedMessage,
          ),
        ),
      );
      // Client vẫn giữ phiên vì chưa nhận phản hồi, dù server đã chuyển checked_in
      expect(dms.isArmed, isTrue);
      expect(store.deadManSwitches[armed.id]?['status'], 'checked_in');

      // Phục hồi kết nối -> gọi syncActiveTimer -> khớp đúng server (đã kết thúc) mà không gọi thêm POST /checkin
      api.timeoutAfterServerSuccessPaths.clear();
      final checkinPostsBefore = rawApi.recordedCalls
          .where((c) => c.method == 'POST' && c.path.endsWith('/checkin'))
          .length;
      final synced = await dms.syncActiveTimer();
      final checkinPostsAfter = rawApi.recordedCalls
          .where((c) => c.method == 'POST' && c.path.endsWith('/checkin'))
          .length;

      expect(synced, isNull);
      expect(dms.isArmed, isFalse);
      expect(checkinPostsAfter, checkinPostsBefore);
    });

    test('TEST 17: Hẹn giờ hết hạn/kích hoạt trong lúc request gia hạn hoặc xác nhận đang thực hiện -> không làm sống lại phiên đã kích hoạt', () async {
      var fakeNow = DateTime.now().toUtc();
      final store = FakeBackendStore()..nowProvider = () => fakeNow;
      final rawApi = store.clientFor(uid: 'demo_m1', email: 'm1@gmail.com');
      await rawApi.post('/api/families', {'name': 'Gia đình Test 17'});

      final api = _TimeoutSimulatingApiClient(rawApi);
      final bio = BiometricService(
        secureStorage: SecureStorageService(storage: _MemSecureStorage()),
      );
      var sosRefreshed = 0;
      final dms = DeadManSwitchService(
        apiProvider: () => api,
        biometricService: bio,
        duressPinService: DuressPinService(biometricService: bio),
        clock: () => fakeNow,
        onRefreshSosEvents: () async {
          sosRefreshed++;
        },
      );
      addTearDown(dms.dispose);

      // Trường hợp A: Hẹn giờ đã bị watchdog kích hoạt -> server trả 409 TIMER_NOT_ARMED khi extend hoặc checkin
      final armed1 = await dms.armTimer(duration: const Duration(minutes: 1));
      fakeNow = fakeNow.add(const Duration(seconds: 70));
      store.sweepExpiredDeadManSwitches(now: fakeNow);
      expect(store.deadManSwitches[armed1.id]?['status'], 'triggered');

      await expectLater(
        () => dms.extendTimer(const Duration(minutes: 15)),
        throwsA(
          isA<DeadManOperationException>().having(
            (e) => e.isTimerNoLongerArmed,
            'isTimerNoLongerArmed',
            isTrue,
          ),
        ),
      );
      expect(dms.isArmed, isFalse);
      expect(sosRefreshed, greaterThanOrEqualTo(1));

      // Trường hợp B: Phản hồi extend cũ trả về muộn SAU KHI phiên đã bị xóa do hết hạn -> tuyệt đối không làm sống lại
      final armed2 = await dms.armTimer(duration: const Duration(minutes: 1));
      final staleExtendGate = Completer<Map<String, dynamic>>();
      api.overridePostHandler = (path, body) {
        if (path.endsWith('/extend')) return staleExtendGate.future;
        return null;
      };

      final extendFuture = dms.extendTimer(const Duration(minutes: 15));
      // Trong lúc request extend đang treo, phiên hết hạn và bị xóa cục bộ qua sync/expiry
      fakeNow = fakeNow.add(const Duration(seconds: 70));
      store.sweepExpiredDeadManSwitches(now: fakeNow);
      await dms.handleServerBackedExpiry(armed2);
      expect(dms.isArmed, isFalse);

      // Phản hồi cũ từ request extend tới trễ mang status 'armed' giả định
      staleExtendGate.complete({
        'timer': {
          'id': armed2.id,
          'status': 'armed',
          'durationSec': 960,
          'gracePeriodSec': 60,
          'expiresAt': fakeNow
              .add(const Duration(minutes: 15))
              .toIso8601String(),
        },
        'serverNow': fakeNow.toIso8601String(),
      });

      await expectLater(
        () => extendFuture,
        throwsA(
          isA<DeadManOperationException>().having(
            (e) => e.isTimerNoLongerArmed,
            'isTimerNoLongerArmed',
            isTrue,
          ),
        ),
      );
      // Phiên đã kích hoạt KHÔNG được hồi sinh!
      expect(dms.isArmed, isFalse);
      expect(dms.activeTimer, isNull);

      // Trường hợp C: Server trả sai ID phiên trong response extend -> từ chối và giữ nguyên thời hạn cũ
      api.overridePostHandler = null;
      final armed3 = await dms.armTimer(duration: const Duration(minutes: 15));
      final oldExp3 = armed3.expiresAt;
      api.overridePostHandler = (path, body) {
        if (path.endsWith('/extend')) {
          return Future<Map<String, dynamic>>.value({
            'timer': {
              'id': 'dms_wrong_other_session',
              'status': 'armed',
              'durationSec': 1800,
              'gracePeriodSec': 60,
              'expiresAt': fakeNow
                  .add(const Duration(minutes: 30))
                  .toIso8601String(),
            },
            'serverNow': fakeNow.toIso8601String(),
          });
        }
        return null;
      };
      await expectLater(
        () => dms.extendTimer(const Duration(minutes: 15)),
        throwsA(
          isA<DeadManOperationException>().having(
            (e) => e.code,
            'code',
            'INVALID_RESPONSE',
          ),
        ),
      );
      expect(dms.activeTimer?.id, armed3.id);
      expect(dms.activeTimer?.expiresAt, oldExp3);
    });

    test('TEST 18: Hồi quy Duress PIN (ngụy trang vẫn hoạt động kể cả khi mất mạng) và phiên local hợp lệ (dms_local_)', () async {
      // 1. Duress PIN khi offline: KHÔNG áp dụng lỗi hủy thông thường, lập tức xóa bộ đếm ngụy trang & kích hoạt covert duress
      final store = FakeBackendStore();
      final api = store.clientFor(uid: 'demo_m1', email: 'm1@gmail.com');
      await api.post('/api/families', {'name': 'Gia đình Test 18'});

      final bio = BiometricService(
        secureStorage: SecureStorageService(storage: _MemSecureStorage()),
      );
      await bio.registerPin('111111');
      await bio.registerDuressPin('999999');
      final duressService = DuressPinService(biometricService: bio);
      final dms = DeadManSwitchService(
        apiProvider: () => api,
        biometricService: bio,
        duressPinService: duressService,
      );
      duressService.onDispatchDeadManFakeCancel =
          dms.dispatchDuressFakeCancelToBackend;
      addTearDown(dms.dispose);

      await dms.armTimer(duration: const Duration(minutes: 15));
      api.simulateOffline = true;

      final outcome = await dms.cancelTimerWithPin(pin: '999999');
      expect(outcome, PinVerificationOutcome.duress);
      expect(dms.isArmed, isFalse);
      expect(duressService.isCovertDuressActive, isTrue);

      // 2. Phiên local hợp lệ (allowLocalFallback: true khi api == null) vẫn gia hạn / check-in / hủy cục bộ được
      final localDms = DeadManSwitchService(
        apiProvider: () => null,
        biometricService: bio,
        duressPinService: DuressPinService(biometricService: bio),
      );
      addTearDown(localDms.dispose);

      final localTimer = await localDms.armTimer(
        duration: const Duration(minutes: 10),
        allowLocalFallback: true,
      );
      expect(localTimer.isServerProtected, isFalse);
      expect(localTimer.id.startsWith('dms_local_'), isTrue);

      final extendedLocal = await localDms.extendTimer(
        const Duration(minutes: 5),
      );
      expect(extendedLocal?.durationSec, 900);

      await localDms.cancelTimer();
      expect(localDms.isArmed, isFalse);
    });

    test('TEST 19: Siết điều kiện phân giải danh tính từ metadata — loại bỏ thiếu UID, thiếu sosId, sai UID, sai sosId, mâu thuẫn UID và chỉ nhận khi khớp đầy đủ', () {
      // 1. Metadata thiếu sosId -> KHÔNG được sử dụng
      final missingSosId = SosIdentityResolver.resolve(
        sosId: 'sos-100',
        senderUid: 'demo_m1',
        eventSenderName: '',
        alertMetadata: const {
          'senderUid': 'demo_m1',
          'senderName': 'Nguyễn Văn Hùng (M1)',
        },
      );
      expect(missingSosId.isResolved, isFalse);
      expect(missingSosId.displayName, SosIdentityResolver.unknownLabel);

      // 2. Metadata thiếu senderUid -> KHÔNG được sử dụng
      final missingUid = SosIdentityResolver.resolve(
        sosId: 'sos-100',
        senderUid: 'demo_m1',
        eventSenderName: '',
        alertMetadata: const {
          'sosId': 'sos-100',
          'senderName': 'Nguyễn Văn Hùng (M1)',
        },
      );
      expect(missingUid.isResolved, isFalse);
      expect(missingUid.displayName, SosIdentityResolver.unknownLabel);

      // 3. Metadata sai sosId -> KHÔNG được sử dụng
      final wrongSosId = SosIdentityResolver.resolve(
        sosId: 'sos-100',
        senderUid: 'demo_m1',
        eventSenderName: '',
        alertMetadata: const {
          'sosId': 'sos-999',
          'senderUid': 'demo_m1',
          'senderName': 'Người Khác (M9)',
        },
      );
      expect(wrongSosId.isResolved, isFalse);

      // 4. Metadata sai senderUid -> KHÔNG được sử dụng
      final wrongUid = SosIdentityResolver.resolve(
        sosId: 'sos-100',
        senderUid: 'demo_m1',
        eventSenderName: '',
        alertMetadata: const {
          'sosId': 'sos-100',
          'senderUid': 'demo_m3',
          'senderName': 'Nguyễn Gia Minh (M3)',
        },
      );
      expect(wrongUid.isResolved, isFalse);

      // 5. Target sosId hoặc senderUid rỗng -> KHÔNG coi chuỗi trống là khớp
      final emptyTargetSos = SosIdentityResolver.resolve(
        sosId: '',
        senderUid: 'demo_m1',
        eventSenderName: '',
        alertMetadata: const {
          'sosId': 'sos-100',
          'senderUid': 'demo_m1',
          'senderName': 'Nguyễn Văn Hùng (M1)',
        },
      );
      expect(emptyTargetSos.isResolved, isFalse);

      final emptyTargetUid = SosIdentityResolver.resolve(
        sosId: 'sos-100',
        senderUid: null,
        eventSenderName: '',
        alertMetadata: const {
          'sosId': 'sos-100',
          'senderUid': 'demo_m1',
          'senderName': 'Nguyễn Văn Hùng (M1)',
        },
      );
      expect(emptyTargetUid.isResolved, isFalse);

      // 6. FamilyAlert mâu thuẫn giữa childUid và metadata['senderUid'] -> loại bỏ
      final conflictingAlert = FamilyAlert.fromJson({
        'id': 'alert-conflict',
        'familyId': 'fam-1',
        'childUid': 'demo_m1',
        'type': 'sos',
        'title': 'SOS',
        'body': 'SOS',
        'metadata': {
          'sosId': 'sos-100',
          'senderUid': 'demo_m3',
          'senderName': 'Nguyễn Gia Minh (M3)',
        },
        'createdAt': DateTime.now().toIso8601String(),
      });
      final conflicted = SosIdentityResolver.resolve(
        sosId: 'sos-100',
        senderUid: 'demo_m1',
        eventSenderName: '',
        matchedAlert: conflictingAlert,
      );
      expect(conflicted.isResolved, isFalse);

      // 7. FamilyAlert khớp đầy đủ cả sosId và childUid cấu trúc (khi metadata không lặp senderUid) -> HỢP LỆ
      final structuredAlert = FamilyAlert.fromJson({
        'id': 'alert-valid',
        'familyId': 'fam-1',
        'childUid': 'demo_m1',
        'type': 'dead_man_triggered',
        'title': 'Cảnh báo',
        'body': 'Quá hạn',
        'metadata': {'sosId': 'sos-100', 'senderName': 'Nguyễn Văn Hùng (M1)'},
        'createdAt': DateTime.now().toIso8601String(),
      });
      final resolvedFromAlert = SosIdentityResolver.resolve(
        sosId: 'sos-100',
        senderUid: 'demo_m1',
        eventSenderName: '',
        matchedAlert: structuredAlert,
      );
      expect(resolvedFromAlert.isResolved, isTrue);
      expect(resolvedFromAlert.displayName, 'Nguyễn Văn Hùng (M1)');
      expect(resolvedFromAlert.verifiedUid, 'demo_m1');

      // 8. Metadata khớp đầy đủ cả sosId và senderUid -> HỢP LỆ
      final exactMatch = SosIdentityResolver.resolve(
        sosId: 'sos-100',
        senderUid: 'demo_m1',
        eventSenderName: '',
        alertMetadata: const {
          'sosId': 'sos-100',
          'senderUid': 'demo_m1',
          'senderName': 'Nguyễn Văn Hùng (M1)',
        },
      );
      expect(exactMatch.isResolved, isTrue);
      expect(exactMatch.displayName, 'Nguyễn Văn Hùng (M1)');
    });
  });

  // =========================================================================
  // VÒNG 3 — TEST 21 ĐẾN TEST 30 (ĐỐI SOÁT CHÍNH XÁC THEO TIMER ID & HEARTBEAT)
  // =========================================================================

  group('Vòng 3 — Nhất quán trạng thái Check-in & Chống ghi đè Heartbeat muộn', () {
    test('TEST 21: Check-in timeout trước khi server xử lý -> watchdog kích hoạt SOS -> phục hồi mạng đối soát nhận diện triggered, đồng bộ SOS và KHÔNG báo Check-in thành công', () async {
      var fakeNow = DateTime.now().toUtc();
      final store = FakeBackendStore()..nowProvider = () => fakeNow;
      final rawApi = store.clientFor(uid: 'demo_m1', email: 'm1@gmail.com');
      await rawApi.post('/api/families', {'name': 'Gia đình Test 21'});

      final api = _TimeoutSimulatingApiClient(rawApi);
      final bio = BiometricService(
        secureStorage: SecureStorageService(storage: _MemSecureStorage()),
      );
      var sosRefreshed = 0;
      final dms = DeadManSwitchService(
        apiProvider: () => api,
        biometricService: bio,
        duressPinService: DuressPinService(biometricService: bio),
        clock: () => fakeNow,
        onRefreshSosEvents: () async {
          sosRefreshed++;
        },
      );
      addTearDown(dms.dispose);

      final armed = await dms.armTimer(duration: const Duration(minutes: 1));
      expect(dms.isArmed, isTrue);

      // 1. Check-in timeout TRƯỚC khi backend nhận request
      api.timeoutBeforeServerPaths.add(
        '/api/dead-man-switches/${armed.id}/checkin',
      );
      await expectLater(
        () => dms.checkInSafe(),
        throwsA(isA<DeadManOperationException>()),
      );
      expect(dms.isArmed, isTrue);
      expect(dms.needsServerReconciliation, isTrue);
      expect(store.deadManSwitches[armed.id]?['status'], 'armed');

      // 2. Timer quá hạn và watchdog kích hoạt SOS trên server
      fakeNow = fakeNow.add(const Duration(seconds: 75));
      final swept = store.sweepExpiredDeadManSwitches(now: fakeNow);
      expect(swept.length, 1);
      expect(store.deadManSwitches[armed.id]?['status'], 'triggered');

      // 3. Mạng hồi phục -> đối soát chính xác nhận diện triggered, KHÔNG báo thành công
      api.timeoutBeforeServerPaths.clear();
      await expectLater(
        () => dms.checkInSafe(),
        throwsA(
          isA<DeadManOperationException>()
              .having((e) => e.code, 'code', 'TIMER_TRIGGERED')
              .having(
                (e) => e.message,
                'message',
                DeadManSwitchService.timerTriggeredSosMessage,
              ),
        ),
      );

      expect(dms.isArmed, isFalse);
      expect(dms.lastReconciledTimerId, armed.id);
      expect(dms.lastReconciledStatus, 'triggered');
      expect(sosRefreshed, greaterThanOrEqualTo(1));
      expect(
        rawApi.recordedCalls
            .where((c) => c.method == 'POST' && c.path.endsWith('/checkin'))
            .length,
        0,
      );
    });

    test('TEST 22: Hủy hẹn giờ timeout trước khi backend xử lý -> timer quá hạn phát SOS -> đối soát KHÔNG báo hủy thành công giả và đồng bộ SOS', () async {
      var fakeNow = DateTime.now().toUtc();
      final store = FakeBackendStore()..nowProvider = () => fakeNow;
      final rawApi = store.clientFor(uid: 'demo_m1', email: 'm1@gmail.com');
      await rawApi.post('/api/families', {'name': 'Gia đình Test 22'});

      final api = _TimeoutSimulatingApiClient(rawApi);
      final bio = BiometricService(
        secureStorage: SecureStorageService(storage: _MemSecureStorage()),
      );
      var sosRefreshed = 0;
      final dms = DeadManSwitchService(
        apiProvider: () => api,
        biometricService: bio,
        duressPinService: DuressPinService(biometricService: bio),
        clock: () => fakeNow,
        onRefreshSosEvents: () async {
          sosRefreshed++;
        },
      );
      addTearDown(dms.dispose);

      final armed = await dms.armTimer(duration: const Duration(minutes: 1));

      // 1. Cancel gặp timeout TRƯỚC khi backend xử lý
      api.timeoutBeforeServerPaths.add(
        '/api/dead-man-switches/${armed.id}/cancel',
      );
      await expectLater(
        () => dms.cancelTimer(),
        throwsA(
          isA<DeadManOperationException>().having(
            (e) => e.message,
            'message',
            DeadManSwitchService.cancelFailedMessage,
          ),
        ),
      );
      expect(dms.isArmed, isTrue);
      expect(dms.needsServerReconciliation, isTrue);

      // 2. Quá hạn -> Watchdog kích hoạt SOS
      fakeNow = fakeNow.add(const Duration(seconds: 75));
      store.sweepExpiredDeadManSwitches(now: fakeNow);
      expect(store.deadManSwitches[armed.id]?['status'], 'triggered');

      // 3. Mạng hồi phục -> đối soát phát hiện triggered, KHÔNG báo hủy thành công giả
      api.timeoutBeforeServerPaths.clear();
      await expectLater(
        () => dms.cancelTimer(),
        throwsA(
          isA<DeadManOperationException>()
              .having((e) => e.code, 'code', 'TIMER_TRIGGERED')
              .having(
                (e) => e.message,
                'message',
                DeadManSwitchService.timerTriggeredSosMessage,
              ),
        ),
      );
      expect(dms.isArmed, isFalse);
      expect(dms.lastReconciledStatus, 'triggered');
      expect(sosRefreshed, greaterThanOrEqualTo(1));
    });

    test('TEST 23: Backend đã xử lý Check-in thành công nhưng client timeout -> đối soát đúng timerId trả checked_in, không gửi POST trùng', () async {
      final store = FakeBackendStore();
      final rawApi = store.clientFor(uid: 'demo_m1', email: 'm1@gmail.com');
      await rawApi.post('/api/families', {'name': 'Gia đình Test 23'});

      final api = _TimeoutSimulatingApiClient(rawApi);
      final bio = BiometricService(
        secureStorage: SecureStorageService(storage: _MemSecureStorage()),
      );
      final dms = DeadManSwitchService(
        apiProvider: () => api,
        biometricService: bio,
        duressPinService: DuressPinService(biometricService: bio),
      );
      addTearDown(dms.dispose);

      final armed = await dms.armTimer(duration: const Duration(minutes: 15));

      api.timeoutAfterServerSuccessPaths.add(
        '/api/dead-man-switches/${armed.id}/checkin',
      );
      await expectLater(
        () => dms.checkInSafe(),
        throwsA(isA<DeadManOperationException>()),
      );
      expect(dms.isArmed, isTrue);
      expect(dms.needsServerReconciliation, isTrue);
      expect(store.deadManSwitches[armed.id]?['status'], 'checked_in');
      expect(
        rawApi.recordedCalls
            .where((c) => c.method == 'POST' && c.path.endsWith('/checkin'))
            .length,
        1,
      );

      // Đối soát qua GET /:id/status -> xác nhận checked_in, KHÔNG gửi POST /checkin thứ 2
      api.timeoutAfterServerSuccessPaths.clear();
      final outcome = await dms.checkInSafe();
      expect(outcome, PinVerificationOutcome.normal);
      expect(dms.isArmed, isFalse);
      expect(dms.needsServerReconciliation, isFalse);
      expect(dms.lastReconciledTimerId, armed.id);
      expect(dms.lastReconciledStatus, 'checked_in');
      expect(
        rawApi.recordedCalls
            .where(
              (c) =>
                  c.method == 'GET' &&
                  c.path == '/api/dead-man-switches/${armed.id}/status',
            )
            .length,
        1,
      );
      expect(
        rawApi.recordedCalls
            .where((c) => c.method == 'POST' && c.path.endsWith('/checkin'))
            .length,
        1,
      );
    });

    test('TEST 24: Backend đã xử lý hủy thành công nhưng client timeout -> đối soát đúng timerId trả cancelled, không gửi POST trùng', () async {
      final store = FakeBackendStore();
      final rawApi = store.clientFor(uid: 'demo_m1', email: 'm1@gmail.com');
      await rawApi.post('/api/families', {'name': 'Gia đình Test 24'});

      final api = _TimeoutSimulatingApiClient(rawApi);
      final bio = BiometricService(
        secureStorage: SecureStorageService(storage: _MemSecureStorage()),
      );
      final dms = DeadManSwitchService(
        apiProvider: () => api,
        biometricService: bio,
        duressPinService: DuressPinService(biometricService: bio),
      );
      addTearDown(dms.dispose);

      final armed = await dms.armTimer(duration: const Duration(minutes: 15));

      api.timeoutAfterServerSuccessPaths.add(
        '/api/dead-man-switches/${armed.id}/cancel',
      );
      await expectLater(
        () => dms.cancelTimer(),
        throwsA(isA<DeadManOperationException>()),
      );
      expect(dms.isArmed, isTrue);
      expect(dms.needsServerReconciliation, isTrue);
      expect(store.deadManSwitches[armed.id]?['status'], 'cancelled');

      // Đối soát qua GET /:id/status -> xác nhận cancelled, KHÔNG gửi POST /cancel thứ 2
      api.timeoutAfterServerSuccessPaths.clear();
      await dms.cancelTimer();
      expect(dms.isArmed, isFalse);
      expect(dms.needsServerReconciliation, isFalse);
      expect(dms.lastReconciledTimerId, armed.id);
      expect(dms.lastReconciledStatus, 'cancelled');
      expect(
        rawApi.recordedCalls
            .where((c) => c.method == 'POST' && c.path.endsWith('/cancel'))
            .length,
        1,
      );
    });

    test('TEST 25: GET /active không còn timer nhưng endpoint trạng thái trả lỗi hoặc sai định dạng -> KHÔNG suy diễn thành công', () async {
      final store = FakeBackendStore();
      final rawApi = store.clientFor(uid: 'demo_m1', email: 'm1@gmail.com');
      await rawApi.post('/api/families', {'name': 'Gia đình Test 25'});

      final api = _TimeoutSimulatingApiClient(rawApi);
      final bio = BiometricService(
        secureStorage: SecureStorageService(storage: _MemSecureStorage()),
      );
      final dms = DeadManSwitchService(
        apiProvider: () => api,
        biometricService: bio,
        duressPinService: DuressPinService(biometricService: bio),
      );
      addTearDown(dms.dispose);

      final armed = await dms.armTimer(duration: const Duration(minutes: 15));

      api.timeoutAfterServerSuccessPaths.add(
        '/api/dead-man-switches/${armed.id}/checkin',
      );
      await expectLater(
        () => dms.checkInSafe(),
        throwsA(isA<DeadManOperationException>()),
      );
      api.timeoutAfterServerSuccessPaths.clear();

      // A. GET /:id/status lỗi 500 trong khi GET /active trả timer: null
      api.overrideGetHandler = (path) {
        if (path.endsWith('/status')) {
          return Future<Map<String, dynamic>>.error(
            const BackendApiException(500, 'Internal error', code: 'SERVER'),
          );
        }
        return null;
      };

      await expectLater(
        () => dms.checkInSafe(),
        throwsA(
          isA<DeadManOperationException>()
              .having((e) => e.code, 'code', 'RECONCILE_UNVERIFIED')
              .having(
                (e) => e.message,
                'message',
                DeadManSwitchService.statusUnverifiedMessage,
              ),
        ),
      );
      expect(dms.isArmed, isTrue);
      expect(dms.needsServerReconciliation, isTrue);

      // syncActiveTimer cũng KHÔNG suy diễn thành công hay xóa cờ đối soát khi /status lỗi
      final synced = await dms.syncActiveTimer();
      expect(synced?.id, armed.id);
      expect(dms.isArmed, isTrue);
      expect(dms.needsServerReconciliation, isTrue);

      // B. GET /:id/status trả sai ID phiên -> vẫn từ chối suy diễn thành công
      api.overrideGetHandler = (path) {
        if (path.endsWith('/status')) {
          return Future<Map<String, dynamic>>.value({
            'timer': {'id': 'dms_different_id', 'status': 'checked_in'},
          });
        }
        return null;
      };
      await expectLater(
        () => dms.checkInSafe(),
        throwsA(
          isA<DeadManOperationException>().having(
            (e) => e.code,
            'code',
            'RECONCILE_UNVERIFIED',
          ),
        ),
      );
      expect(dms.isArmed, isTrue);
      expect(dms.needsServerReconciliation, isTrue);
    });

    test('TEST 26: Heartbeat phiên A đang chờ -> hủy phiên A thành công -> phản hồi heartbeat A về muộn KHÔNG làm sống lại phiên A trên UI hoặc cache', () async {
      final store = FakeBackendStore();
      final rawApi = store.clientFor(uid: 'demo_m1', email: 'm1@gmail.com');
      await rawApi.post('/api/families', {'name': 'Gia đình Test 26'});

      final api = _TimeoutSimulatingApiClient(rawApi);
      final bio = BiometricService(
        secureStorage: SecureStorageService(storage: _MemSecureStorage()),
      );
      final dms = DeadManSwitchService(
        apiProvider: () => api,
        biometricService: bio,
        duressPinService: DuressPinService(biometricService: bio),
      );
      addTearDown(dms.dispose);

      final timerA = await dms.armTimer(duration: const Duration(minutes: 15));
      final hbGate = Completer<Map<String, dynamic>>();
      api.overridePatchHandler = (path, body) {
        if (path == '/api/dead-man-switches/${timerA.id}/heartbeat') {
          return hbGate.future;
        }
        return null;
      };

      final hbFuture = dms.sendEncryptedHeartbeat(lat: 21.03, lng: 105.85);

      await dms.cancelTimer();
      expect(dms.isArmed, isFalse);
      expect(dms.activeTimer, isNull);

      hbGate.complete({
        'timer': {
          'id': timerA.id,
          'status': 'armed',
          'durationSec': timerA.durationSec,
          'gracePeriodSec': timerA.gracePeriodSec,
          'expiresAt': timerA.expiresAt.toIso8601String(),
          'lastHeartbeatAt': DateTime.now().toUtc().toIso8601String(),
        },
      });
      await hbFuture;

      expect(dms.isArmed, isFalse);
      expect(dms.activeTimer, isNull);
      expect(dms.lastHeartbeatSentAt, isNull);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString('dead_man_switch_active_v1'), isNull);
    });

    test('TEST 27: Heartbeat đang chờ -> người dùng gia hạn thành công +15 phút -> heartbeat cũ trở về vẫn giữ nguyên thời hạn mới', () async {
      final store = FakeBackendStore();
      final rawApi = store.clientFor(uid: 'demo_m1', email: 'm1@gmail.com');
      await rawApi.post('/api/families', {'name': 'Gia đình Test 27'});

      final api = _TimeoutSimulatingApiClient(rawApi);
      final bio = BiometricService(
        secureStorage: SecureStorageService(storage: _MemSecureStorage()),
      );
      final dms = DeadManSwitchService(
        apiProvider: () => api,
        biometricService: bio,
        duressPinService: DuressPinService(biometricService: bio),
      );
      addTearDown(dms.dispose);

      final timerA = await dms.armTimer(duration: const Duration(minutes: 15));
      final oldExpiresAt = timerA.expiresAt;
      final oldDurationSec = timerA.durationSec;

      final hbGate = Completer<Map<String, dynamic>>();
      api.overridePatchHandler = (path, body) {
        if (path == '/api/dead-man-switches/${timerA.id}/heartbeat') {
          return hbGate.future;
        }
        return null;
      };

      final hbFuture = dms.sendEncryptedHeartbeat(lat: 21.031, lng: 105.851);

      final extended = await dms.extendTimer(const Duration(minutes: 15));
      expect(extended, isNotNull);
      final newExpiresAt = extended!.expiresAt;
      final newDurationSec = extended.durationSec;
      expect(newDurationSec, 1800);
      expect(newExpiresAt.isAfter(oldExpiresAt), isTrue);

      final hbTime = DateTime.now().toUtc();
      hbGate.complete({
        'timer': {
          'id': timerA.id,
          'status': 'armed',
          'durationSec': oldDurationSec,
          'gracePeriodSec': timerA.gracePeriodSec,
          'expiresAt': oldExpiresAt.toIso8601String(),
          'lastHeartbeatAt': hbTime.toIso8601String(),
        },
      });
      await hbFuture;

      expect(dms.activeTimer?.id, timerA.id);
      expect(dms.activeTimer?.durationSec, newDurationSec);
      expect(dms.activeTimer?.expiresAt, newExpiresAt);
      expect(dms.activeTimer?.lastHeartbeatAt, isNotNull);

      final prefs = await SharedPreferences.getInstance();
      final cachedRaw = prefs.getString('dead_man_switch_active_v1');
      expect(cachedRaw, isNotNull);
      expect(cachedRaw!.contains('"durationSec":1800'), isTrue);
    });

    test('TEST 28: Heartbeat phiên A đang chờ -> phiên A kết thúc & phiên B được đăng ký -> phản hồi A về muộn KHÔNG đổi ID, trạng thái, thời hạn, cache hay throttle của B', () async {
      final store = FakeBackendStore();
      final rawApi = store.clientFor(uid: 'demo_m1', email: 'm1@gmail.com');
      await rawApi.post('/api/families', {'name': 'Gia đình Test 28'});

      final api = _TimeoutSimulatingApiClient(rawApi);
      final bio = BiometricService(
        secureStorage: SecureStorageService(storage: _MemSecureStorage()),
      );
      final dms = DeadManSwitchService(
        apiProvider: () => api,
        biometricService: bio,
        duressPinService: DuressPinService(biometricService: bio),
      );
      addTearDown(dms.dispose);

      final timerA = await dms.armTimer(duration: const Duration(minutes: 15));
      final hbAGate = Completer<Map<String, dynamic>>();
      api.overridePatchHandler = (path, body) {
        if (path == '/api/dead-man-switches/${timerA.id}/heartbeat') {
          return hbAGate.future;
        }
        return null;
      };

      final hbAFuture = dms.sendEncryptedHeartbeatIfNeeded(
        lat: 21.01,
        lng: 105.81,
      );

      await dms.cancelTimer();
      final timerB = await dms.armTimer(
        duration: const Duration(minutes: 30),
        lat: 10.77,
        lng: 106.70,
      );
      expect(timerB.id, isNot(timerA.id));
      final bExpiresAt = timerB.expiresAt;
      final bDurationSec = timerB.durationSec;
      final bLastHbLatBefore = dms.lastHeartbeatLat;
      final bLastHbLngBefore = dms.lastHeartbeatLng;

      hbAGate.complete({
        'timer': {
          'id': timerA.id,
          'status': 'armed',
          'durationSec': timerA.durationSec,
          'gracePeriodSec': timerA.gracePeriodSec,
          'expiresAt': timerA.expiresAt.toIso8601String(),
          'lastHeartbeatAt': DateTime.now().toUtc().toIso8601String(),
        },
      });
      final hbAResult = await hbAFuture;
      expect(hbAResult, isFalse);

      expect(dms.isArmed, isTrue);
      expect(dms.activeTimer?.id, timerB.id);
      expect(dms.activeTimer?.status, 'armed');
      expect(dms.activeTimer?.durationSec, bDurationSec);
      expect(dms.activeTimer?.expiresAt, bExpiresAt);
      expect(dms.lastHeartbeatLat, bLastHbLatBefore);
      expect(dms.lastHeartbeatLng, bLastHbLngBefore);

      final prefs = await SharedPreferences.getInstance();
      final cachedRaw = prefs.getString('dead_man_switch_active_v1');
      expect(cachedRaw, isNotNull);
      expect(cachedRaw!.contains(timerB.id), isTrue);
      expect(cachedRaw.contains(timerA.id), isFalse);
    });

    test('TEST 29: Người dùng không phải chủ sở hữu KHÔNG được phép đọc trạng thái timer của người khác qua GET /:id/status', () async {
      final store = FakeBackendStore();
      final apiA = store.clientFor(uid: 'demo_m1', email: 'm1@gmail.com');
      final apiB = store.clientFor(uid: 'demo_m2', email: 'm2@gmail.com');
      final fam = await apiA.post('/api/families', {'name': 'Gia đình 29'});
      final famId = (fam['family'] as Map)['id'].toString();
      final inv = await apiA.post('/api/families/$famId/invite-codes', {
        'role': 'child',
        'relation': 'Con',
      });
      await apiB.post('/api/families/join', {'code': inv['code']});

      final armed = await apiA.post('/api/dead-man-switches', {
        'durationSec': 900,
        'encryptedLocation': 'SECRET_LOC_A',
      });
      final timerId = (armed['timer'] as Map)['id'].toString();

      final ownerStatus = await apiA.get(
        '/api/dead-man-switches/$timerId/status',
      );
      expect((ownerStatus['timer'] as Map)['status'], 'armed');
      expect(
        (ownerStatus['timer'] as Map).containsKey('encryptedLocation'),
        isFalse,
      );

      await expectLater(
        () => apiB.get('/api/dead-man-switches/$timerId/status'),
        throwsA(
          isA<BackendApiException>()
              .having((e) => e.statusCode, 'statusCode', 403)
              .having((e) => e.code, 'code', 'FORBIDDEN'),
        ),
      );
    });

    test('TEST 30: Hồi quy Duress PIN — không làm lộ tín hiệu ngầm qua UI, thông báo hay endpoint GET /:id/status', () async {
      final store = FakeBackendStore();
      final apiA = store.clientFor(uid: 'demo_m1', email: 'm1@gmail.com');
      await apiA.post('/api/families', {'name': 'Gia đình 30'});

      final bio = BiometricService(
        secureStorage: SecureStorageService(storage: _MemSecureStorage()),
      );
      await bio.registerPin('111111');
      await bio.registerDuressPin('999999');
      final duressService = DuressPinService(biometricService: bio);
      final dms = DeadManSwitchService(
        apiProvider: () => apiA,
        biometricService: bio,
        duressPinService: duressService,
      );
      duressService.onDispatchDeadManFakeCancel =
          dms.dispatchDuressFakeCancelToBackend;
      addTearDown(dms.dispose);

      final armed = await dms.armTimer(duration: const Duration(minutes: 15));
      final outcome = await dms.cancelTimerWithPin(pin: '999999');
      expect(outcome, PinVerificationOutcome.duress);
      expect(dms.isArmed, isFalse);
      expect(duressService.isCovertDuressActive, isTrue);

      expect(store.deadManSwitches[armed.id]?['status'], 'triggered');

      final statusResp = await apiA.get(
        '/api/dead-man-switches/${armed.id}/status',
      );
      final timerMap = statusResp['timer'] as Map;
      expect(timerMap['id'], armed.id);
      expect(timerMap['status'], 'cancelled');
      expect(timerMap.containsKey('triggeredSosId'), isFalse);
      expect(statusResp.toString().contains('duress'), isFalse);
    });
  });

  // =========================================================================
  // VÒNG 4 — KHÔI PHỤC PHIÊN CHECK-IN SAU COLD START (TEST 31 – TEST 35 + ĐỔI TÀI KHOẢN)
  // =========================================================================

  group('Vòng 4 — Khôi phục phiên Check-in sau Cold Start thực sự', () {
    test('TEST 31: Phiên A đã đăng ký & lưu cache -> kill app -> instance mới (RAM trống) khởi động online khi server vẫn armed -> khôi phục đúng timerId và thời gian còn lại', () async {
      var fakeNow = DateTime.utc(2026, 12, 26, 10, 0, 0);
      final store = FakeBackendStore()..nowProvider = () => fakeNow;
      final api = store.clientFor(uid: 'demo_m1', email: 'm1@gmail.com');
      await api.post('/api/families', {'name': 'Gia đình Test 31'});

      final bio = BiometricService(
        secureStorage: SecureStorageService(storage: _MemSecureStorage()),
      );

      // Instance 1: đăng ký hẹn giờ 15 phút và ghi cache SharedPreferences
      final dms1 = DeadManSwitchService(
        apiProvider: () => api,
        biometricService: bio,
        duressPinService: DuressPinService(biometricService: bio),
        currentUserUidProvider: () => 'demo_m1',
        clock: () => fakeNow,
      );
      final armedA = await dms1.armTimer(duration: const Duration(minutes: 15));
      expect(armedA.isServerProtected, isTrue);

      // Xác nhận cache đã lưu kèm userId
      final prefs = await SharedPreferences.getInstance();
      final rawCache = prefs.getString('dead_man_switch_active_v1');
      expect(rawCache, isNotNull);
      expect(rawCache!.contains(armedA.id), isTrue);
      expect(rawCache.contains('demo_m1'), isTrue);

      // Kill hoàn toàn tiến trình (dispose instance 1, giữ nguyên SharedPreferences)
      dms1.dispose();

      // 5 phút trôi qua trong lúc app bị tắt
      fakeNow = fakeNow.add(const Duration(minutes: 5));

      // Instance 2 hoàn toàn mới với RAM trống
      final dms2 = DeadManSwitchService(
        apiProvider: () => api,
        biometricService: bio,
        duressPinService: DuressPinService(biometricService: bio),
        currentUserUidProvider: () => 'demo_m1',
        clock: () => fakeNow,
      );
      addTearDown(dms2.dispose);
      expect(dms2.activeTimer, isNull);
      expect(dms2.isArmed, isFalse);

      final restored = await dms2.syncActiveTimer();
      expect(restored, isNotNull);
      expect(restored!.id, armedA.id);
      expect(dms2.isArmed, isTrue);
      expect(dms2.isServerVerified, isTrue);
      expect(dms2.remainingDuration.inSeconds, closeTo(600, 2));
    });

    test('TEST 32: Phiên A lưu cache -> kill app -> watchdog kích hoạt SOS -> instance mới (RAM trống) online: GET /active=null -> gọi GET /:id/status của A -> nhận triggered, đồng bộ SOS, không tạo SOS trùng', () async {
      var fakeNow = DateTime.utc(2026, 12, 26, 10, 0, 0);
      final store = FakeBackendStore()..nowProvider = () => fakeNow;
      final api = store.clientFor(uid: 'demo_m1', email: 'm1@gmail.com');
      await api.post('/api/families', {'name': 'Gia đình Test 32'});

      final bio = BiometricService(
        secureStorage: SecureStorageService(storage: _MemSecureStorage()),
      );

      // Instance 1: bật hẹn giờ 1 phút, lưu cache rồi bị kill
      final dms1 = DeadManSwitchService(
        apiProvider: () => api,
        biometricService: bio,
        duressPinService: DuressPinService(biometricService: bio),
        currentUserUidProvider: () => 'demo_m1',
        clock: () => fakeNow,
      );
      final armedA = await dms1.armTimer(duration: const Duration(minutes: 1));
      dms1.dispose();

      // Watchdog backend kích hoạt SOS trong lúc app đang chết
      fakeNow = fakeNow.add(const Duration(seconds: 75));
      final swept = store.sweepExpiredDeadManSwitches(now: fakeNow);
      expect(swept.length, 1);
      expect(store.sosEvents.length, 1);
      expect(store.deadManSwitches[armedA.id]?['status'], 'triggered');

      api.recordedCalls.clear();
      var sosRefreshCalls = 0;

      // Instance 2 mới hoàn toàn (RAM trống) mở lại khi online
      final dms2 = DeadManSwitchService(
        apiProvider: () => api,
        biometricService: bio,
        duressPinService: DuressPinService(biometricService: bio),
        currentUserUidProvider: () => 'demo_m1',
        clock: () => fakeNow,
        onRefreshSosEvents: () async {
          sosRefreshCalls++;
        },
      );
      addTearDown(dms2.dispose);
      expect(dms2.activeTimer, isNull);
      expect(dms2.isArmed, isFalse);

      final synced = await dms2.syncActiveTimer();
      expect(synced, isNull);
      expect(dms2.isArmed, isFalse);
      expect(dms2.activeTimer, isNull);
      expect(dms2.lastReconciledTimerId, armedA.id);
      expect(dms2.lastReconciledStatus, 'triggered');
      expect(sosRefreshCalls, 1);

      // Xác minh thứ tự gọi API: GET /active rồi GET /:id/status của A, KHÔNG tạo thêm POST /sos-events
      final paths = api.recordedCalls
          .map((c) => '${c.method} ${c.path}')
          .toList();
      expect(paths, contains('GET /api/dead-man-switches/active'));
      expect(paths, contains('GET /api/dead-man-switches/${armedA.id}/status'));
      expect(
        api.recordedCalls.any(
          (c) => c.method == 'POST' && c.path == '/api/sos-events',
        ),
        isFalse,
      );
      expect(store.sosEvents.length, 1);

      // Cache cũ đã được dọn sạch
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString('dead_man_switch_active_v1'), isNull);
    });

    test('TEST 33: Cache còn phiên A nhưng backend đã checked_in hoặc cancelled -> cold start dọn sạch cache, không khôi phục đồng hồ và không phát SOS ngoài ý muốn', () async {
      final fakeNow = DateTime.utc(2026, 12, 26, 10, 0, 0);
      final store = FakeBackendStore()..nowProvider = () => fakeNow;
      final api = store.clientFor(uid: 'demo_m1', email: 'm1@gmail.com');
      await api.post('/api/families', {'name': 'Gia đình Test 33'});

      final bio = BiometricService(
        secureStorage: SecureStorageService(storage: _MemSecureStorage()),
      );

      // Nhánh 1: Backend đã checked_in (VD từ thiết bị khác hoặc trước khi kill)
      final dms1 = DeadManSwitchService(
        apiProvider: () => api,
        biometricService: bio,
        duressPinService: DuressPinService(biometricService: bio),
        currentUserUidProvider: () => 'demo_m1',
        clock: () => fakeNow,
      );
      final armed1 = await dms1.armTimer(duration: const Duration(minutes: 15));
      dms1.dispose();
      await api.post('/api/dead-man-switches/${armed1.id}/checkin', {});

      var sosRefreshed1 = 0;
      final dms2 = DeadManSwitchService(
        apiProvider: () => api,
        biometricService: bio,
        duressPinService: DuressPinService(biometricService: bio),
        currentUserUidProvider: () => 'demo_m1',
        clock: () => fakeNow,
        onRefreshSosEvents: () async => sosRefreshed1++,
      );
      addTearDown(dms2.dispose);
      expect(dms2.activeTimer, isNull);

      expect(await dms2.syncActiveTimer(), isNull);
      expect(dms2.isArmed, isFalse);
      expect(dms2.lastReconciledTimerId, armed1.id);
      expect(dms2.lastReconciledStatus, 'checked_in');
      expect(sosRefreshed1, 0);
      expect(store.sosEvents, isEmpty);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString('dead_man_switch_active_v1'), isNull);

      // Nhánh 2: Backend đã cancelled (bao gồm cả trường hợp ngụy trang Duress PIN)
      final dms3 = DeadManSwitchService(
        apiProvider: () => api,
        biometricService: bio,
        duressPinService: DuressPinService(biometricService: bio),
        currentUserUidProvider: () => 'demo_m1',
        clock: () => fakeNow,
      );
      final armed2 = await dms3.armTimer(duration: const Duration(minutes: 15));
      dms3.dispose();
      await api.post('/api/dead-man-switches/${armed2.id}/cancel', {});

      var sosRefreshed2 = 0;
      final dms4 = DeadManSwitchService(
        apiProvider: () => api,
        biometricService: bio,
        duressPinService: DuressPinService(biometricService: bio),
        currentUserUidProvider: () => 'demo_m1',
        clock: () => fakeNow,
        onRefreshSosEvents: () async => sosRefreshed2++,
      );
      addTearDown(dms4.dispose);
      expect(dms4.activeTimer, isNull);

      expect(await dms4.syncActiveTimer(), isNull);
      expect(dms4.isArmed, isFalse);
      expect(dms4.lastReconciledTimerId, armed2.id);
      expect(dms4.lastReconciledStatus, 'cancelled');
      expect(sosRefreshed2, 0);
      expect(store.sosEvents, isEmpty);
      expect(prefs.getString('dead_man_switch_active_v1'), isNull);
    });

    test('TEST 34: Cold start khi không có mạng hoặc endpoint status lỗi -> giữ nguyên cache để đối soát lại, đánh dấu chưa xác minh server -> khi có mạng đồng bộ đúng trạng thái thực tế', () async {
      var fakeNow = DateTime.utc(2026, 12, 26, 10, 0, 0);
      final store = FakeBackendStore()..nowProvider = () => fakeNow;
      final rawApi = store.clientFor(uid: 'demo_m1', email: 'm1@gmail.com');
      await rawApi.post('/api/families', {'name': 'Gia đình Test 34'});

      final api = _TimeoutSimulatingApiClient(rawApi);
      final bio = BiometricService(
        secureStorage: SecureStorageService(storage: _MemSecureStorage()),
      );

      // Instance 1 đăng ký hẹn giờ 1 phút, lưu cache rồi bị kill
      final dms1 = DeadManSwitchService(
        apiProvider: () => api,
        biometricService: bio,
        duressPinService: DuressPinService(biometricService: bio),
        currentUserUidProvider: () => 'demo_m1',
        clock: () => fakeNow,
      );
      final armedA = await dms1.armTimer(duration: const Duration(minutes: 1));
      dms1.dispose();

      // Watchdog kích hoạt SOS trên server trong lúc app đang tắt
      fakeNow = fakeNow.add(const Duration(seconds: 75));
      store.sweepExpiredDeadManSwitches(now: fakeNow);

      // 1. Cold start khi KHÔNG CÓ MẠNG -> giữ cache, đánh dấu isServerVerified=false
      rawApi.simulateOffline = true;
      var sosRefreshed = 0;
      final dms2 = DeadManSwitchService(
        apiProvider: () => api,
        biometricService: bio,
        duressPinService: DuressPinService(biometricService: bio),
        currentUserUidProvider: () => 'demo_m1',
        clock: () => fakeNow,
        onRefreshSosEvents: () async => sosRefreshed++,
      );
      addTearDown(dms2.dispose);
      expect(dms2.activeTimer, isNull);

      await dms2.syncActiveTimer();
      expect(dms2.activeTimer?.id, armedA.id);
      expect(dms2.isServerVerified, isFalse);
      expect(dms2.hasUnverifiedCachedTimer, isTrue);
      expect(dms2.needsServerReconciliation, isTrue);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString('dead_man_switch_active_v1'), isNotNull);

      // 2. Có mạng nhưng endpoint /:id/status trả lỗi 500 -> VẪN giữ cache & chưa suy diễn thành công
      rawApi.simulateOffline = false;
      api.overrideGetHandler = (path) {
        if (path.endsWith('/status')) {
          return Future<Map<String, dynamic>>.error(
            const BackendApiException(500, 'Status unavailable', code: '500'),
          );
        }
        return null;
      };
      await dms2.syncActiveTimer();
      expect(dms2.activeTimer?.id, armedA.id);
      expect(dms2.isServerVerified, isFalse);
      expect(dms2.lastReconciledStatus, 'unknown');
      expect(prefs.getString('dead_man_switch_active_v1'), isNotNull);

      // 3. Endpoint /:id/status phục hồi -> đồng bộ chính xác trạng thái triggered & đồng bộ SOS
      api.overrideGetHandler = null;
      final finalSynced = await dms2.syncActiveTimer();
      expect(finalSynced, isNull);
      expect(dms2.isArmed, isFalse);
      expect(dms2.lastReconciledTimerId, armedA.id);
      expect(dms2.lastReconciledStatus, 'triggered');
      expect(sosRefreshed, 1);
      expect(prefs.getString('dead_man_switch_active_v1'), isNull);
    });

    test('TEST 35: Cache có phiên A nhưng server hiện có phiên B -> ưu tiên B và không để dữ liệu/phản hồi cũ của A ghi đè B', () async {
      final fakeNow = DateTime.utc(2026, 12, 26, 10, 0, 0);
      final store = FakeBackendStore()..nowProvider = () => fakeNow;
      final api = store.clientFor(uid: 'demo_m1', email: 'm1@gmail.com');
      await api.post('/api/families', {'name': 'Gia đình Test 35'});

      final bio = BiometricService(
        secureStorage: SecureStorageService(storage: _MemSecureStorage()),
      );

      // Instance 1 bật phiên A và lưu cache -> bị kill
      final dms1 = DeadManSwitchService(
        apiProvider: () => api,
        biometricService: bio,
        duressPinService: DuressPinService(biometricService: bio),
        currentUserUidProvider: () => 'demo_m1',
        clock: () => fakeNow,
      );
      final timerA = await dms1.armTimer(duration: const Duration(minutes: 15));
      dms1.dispose();

      // Trên server: A đã kết thúc và thiết bị khác/phiên mới đã bật phiên B (30 phút)
      await api.post('/api/dead-man-switches/${timerA.id}/cancel', {});
      final respB = await api.post('/api/dead-man-switches', {
        'durationSec': 1800,
        'gracePeriodSec': 60,
      });
      final timerBId = (respB['timer'] as Map)['id'].toString();
      expect(timerBId, isNot(timerA.id));

      // Instance 2 mới (RAM trống, cache còn A) khởi động online -> ưu tiên B
      final dms2 = DeadManSwitchService(
        apiProvider: () => api,
        biometricService: bio,
        duressPinService: DuressPinService(biometricService: bio),
        currentUserUidProvider: () => 'demo_m1',
        clock: () => fakeNow,
      );
      addTearDown(dms2.dispose);
      expect(dms2.activeTimer, isNull);

      final synced = await dms2.syncActiveTimer();
      expect(synced?.id, timerBId);
      expect(dms2.activeTimer?.id, timerBId);
      expect(dms2.activeTimer?.durationSec, 1800);
      expect(dms2.isServerVerified, isTrue);

      // Cache đã cập nhật sang B, không còn A
      final prefs = await SharedPreferences.getInstance();
      final cachedRaw = prefs.getString('dead_man_switch_active_v1');
      expect(cachedRaw, isNotNull);
      expect(cachedRaw!.contains(timerBId), isTrue);
      expect(cachedRaw.contains(timerA.id), isFalse);
    });

    test('TEST 35B (Cô lập tài khoản sau Cold Start): Đổi tài khoản trên cùng thiết bị KHÔNG khôi phục cache của tài khoản trước', () async {
      final fakeNow = DateTime.utc(2026, 12, 26, 10, 0, 0);
      final store = FakeBackendStore()..nowProvider = () => fakeNow;
      final apiUserA = store.clientFor(uid: 'demo_m1', email: 'm1@gmail.com');
      final apiUserB = store.clientFor(uid: 'demo_m2', email: 'm2@gmail.com');
      final fam = await apiUserA.post('/api/families', {
        'name': 'Gia đình Test UID',
      });
      final famId = (fam['family'] as Map)['id'].toString();
      final inv = await apiUserA.post('/api/families/$famId/invite-codes', {
        'role': 'child',
        'relation': 'Con',
      });
      await apiUserB.post('/api/families/join', {'code': inv['code']});

      final bio = BiometricService(
        secureStorage: SecureStorageService(storage: _MemSecureStorage()),
      );

      // Tài khoản A bật hẹn giờ A -> cache lưu kèm userId = demo_m1 -> app bị kill
      final dmsUserA = DeadManSwitchService(
        apiProvider: () => apiUserA,
        biometricService: bio,
        duressPinService: DuressPinService(biometricService: bio),
        currentUserUidProvider: () => 'demo_m1',
        clock: () => fakeNow,
      );
      final timerA = await dmsUserA.armTimer(
        duration: const Duration(minutes: 15),
      );
      dmsUserA.dispose();

      // Tài khoản B đăng nhập trên cùng thiết bị (cả khi offline lẫn online)
      apiUserB.simulateOffline = true;
      final dmsUserB = DeadManSwitchService(
        apiProvider: () => apiUserB,
        biometricService: bio,
        duressPinService: DuressPinService(biometricService: bio),
        currentUserUidProvider: () => 'demo_m2',
        clock: () => fakeNow,
      );
      addTearDown(dmsUserB.dispose);

      // Khi offline: B tuyệt đối KHÔNG đọc/hiển thị phiên của A
      expect(await dmsUserB.syncActiveTimer(), isNull);
      expect(dmsUserB.isArmed, isFalse);
      expect(dmsUserB.activeTimer, isNull);

      // Khi online: B cũng KHÔNG gọi GET /${timerA.id}/status và KHÔNG khôi phục phiên A
      apiUserB.simulateOffline = false;
      apiUserB.recordedCalls.clear();
      expect(await dmsUserB.syncActiveTimer(), isNull);
      expect(dmsUserB.isArmed, isFalse);
      expect(
        apiUserB.recordedCalls.any((c) => c.path.contains(timerA.id)),
        isFalse,
      );
    });
  });

  // =========================================================================
  // VÒNG 5 — KHÔI PHỤC SOS PHÍA NGƯỜI GỬI SAU COLD START & SIẾT CACHE CHECK-IN
  // (TEST 36 – TEST 43)
  // =========================================================================

  group('Vòng 5 — Khôi phục SOS phía người gửi sau Cold Start & Siết Cache Check-in', () {
    testWidgets(
      'TEST 36: A bật Check-in -> kill app A -> Watchdog tạo SOS -> A khởi động lại với AppState mới -> khôi phục đúng SOS phía người gửi, đúng sosId gốc và Emergency Panel V3',
      (WidgetTester tester) async {
        var fakeNow = DateTime.now().toUtc().subtract(
          const Duration(seconds: 75),
        );
        final store = FakeBackendStore()..nowProvider = () => fakeNow;
        final env = await _setupFamily(store: store);
        addTearDown(env.b.dispose);

        // A bật hẹn giờ Check-in 1 phút trên instance AppState đầu tiên
        final armed = await env.a.deadManSwitchService.armTimer(
          duration: const Duration(minutes: 1),
          lat: 21.0285,
          lng: 105.8542,
        );
        expect(armed.isServerProtected, isTrue);

        // Mô phỏng force-stop hoàn toàn ứng dụng A (dispose instance 1, giữ nguyên SharedPreferences & backend)
        env.a.dispose();

        // Watchdog kích hoạt SOS tự động sau khi hết hạn
        fakeNow = fakeNow.add(const Duration(seconds: 75));
        final swept = store.sweepExpiredDeadManSwitches(now: fakeNow);
        expect(swept.length, 1);
        final triggeredSos = swept.first['sosEvent'] as Map<String, dynamic>;
        final originalSosId = triggeredSos['sosId'].toString();
        expect(originalSosId, startsWith('sos_dms_'));
        expect(store.sosEvents.length, 1);

        // B nhận SOS và bấm "Tôi đang tới" trong lúc A vẫn đang tắt
        await env.b.refreshSosEventsFromServer();
        expect(env.b.isSosActive, isTrue);
        expect(env.b.activeSos?.sosId, originalSosId);
        expect(await env.b.ackActiveSos(sosId: originalSosId), isTrue);

        // A mở lại ứng dụng với AppState hoàn toàn mới (RAM trống)
        final apiA2 = store.clientFor(uid: 'demo_m1', email: 'm1@gmail.com');
        final stateA2 = _buildWiredAppState(store: store, api: apiA2);
        addTearDown(stateA2.dispose);

        // Trước khi xác định tài khoản, refreshSosEventsFromServer không phân loại bừa
        await stateA2.refreshSosEventsFromServer();
        expect(stateA2.isSosActive, isFalse);
        expect(stateA2.activeIncomingSosEvents, isEmpty);

        apiA2.recordedCalls.clear();
        await stateA2.signInWithTestAccount(
          email: 'm1@gmail.com',
          displayName: 'Nguyễn Văn Hùng (M1)',
          uid: 'demo_m1',
        );
        await stateA2.refreshFamilyData();
        await stateA2.deadManSwitchService.syncActiveTimer();
        await stateA2.refreshSosEventsFromServer();
        await _pumpFrames(tester, 4);

        // Xác minh khôi phục đầy đủ trạng thái SOS phía người gửi
        expect(stateA2.isSosActive, isTrue);
        expect(stateA2.isMySos, isTrue);
        expect(stateA2.myActiveSos?.sosId, originalSosId);
        expect(stateA2.activeSos?.sosId, originalSosId);
        expect(stateA2.activeSos?.senderUid, 'demo_m1');
        expect(stateA2.activeSos?.triggerSource, 'dead_man_switch');
        expect(stateA2.activeSos?.status, SosStatus.active);
        expect(
          stateA2.activeSos?.timestamp.toUtc(),
          DateTime.parse(triggeredSos['createdAt'].toString()).toUtc(),
        );
        expect(stateA2.isSosDelivered, isTrue);
        expect(stateA2.sosError, isNull);
        expect(stateA2.isRecordingSosAudio, isFalse);
        expect(stateA2.activeIncomingSosEvents, isEmpty);
        expect(
          stateA2.sosResponders.any((r) => r['responderUid'] == 'demo_m2'),
          isTrue,
        );

        // Tuyệt đối không tạo SOS mới (POST /api/sos-events)
        expect(
          apiA2.recordedCalls.any(
            (c) => c.method == 'POST' && c.path == '/api/sos-events',
          ),
          isFalse,
        );
        expect(store.sosEvents.length, 1);

        // Render Emergency Panel V3 phía người gửi và kiểm chứng đúng giao diện
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(body: SosEmergencyBanner(appState: stateA2)),
          ),
        );
        await _pumpFrames(tester, 3);
        expect(find.text('TRẠNG THÁI KHẨN CẤP ĐANG BẬT'), findsOneWidget);
        expect(find.text('TÔI ĐÃ AN TOÀN'), findsOneWidget);
        expect(find.textContaining('Máy chủ đã nhận SOS'), findsOneWidget);
      },
    );

    testWidgets(
      'TEST 37: A mở lại khi có SOS tự động đang hoạt động -> nhấn TÔI ĐÃ AN TOÀN -> server chuyển đúng sosId sang resolved và B đồng bộ kết thúc',
      (WidgetTester tester) async {
        var fakeNow = DateTime.now().toUtc().subtract(
          const Duration(seconds: 75),
        );
        final store = FakeBackendStore()..nowProvider = () => fakeNow;
        final env = await _setupFamily(store: store);
        addTearDown(env.b.dispose);

        await env.a.deadManSwitchService.armTimer(
          duration: const Duration(minutes: 1),
          lat: 21.0285,
          lng: 105.8542,
        );
        env.a.dispose();

        fakeNow = fakeNow.add(const Duration(seconds: 75));
        final swept = store.sweepExpiredDeadManSwitches(now: fakeNow);
        final originalSosId = (swept.first['sosEvent'] as Map)['sosId']
            .toString();

        // B nhận SOS đang hoạt động
        await env.b.refreshSosEventsFromServer();
        expect(env.b.isSosActive, isTrue);
        expect(env.b.activeSos?.sosId, originalSosId);

        // A mở lại với AppState mới và khôi phục Emergency Panel
        final apiA2 = store.clientFor(uid: 'demo_m1', email: 'm1@gmail.com');
        final stateA2 = _buildWiredAppState(store: store, api: apiA2);
        addTearDown(stateA2.dispose);
        await stateA2.signInWithTestAccount(
          email: 'm1@gmail.com',
          displayName: 'Nguyễn Văn Hùng (M1)',
          uid: 'demo_m1',
        );
        await stateA2.refreshFamilyData();
        await stateA2.refreshSosEventsFromServer();
        expect(stateA2.isSosActive, isTrue);
        expect(stateA2.isMySos, isTrue);
        expect(stateA2.activeSos?.sosId, originalSosId);

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: Column(
                children: [
                  AnimatedBuilder(
                    animation: stateA2,
                    builder: (_, _) => SosEmergencyBanner(appState: stateA2),
                  ),
                  AnimatedBuilder(
                    animation: env.b,
                    builder: (_, _) => SosEmergencyBanner(appState: env.b),
                  ),
                ],
              ),
            ),
          ),
        );
        await _pumpFrames(tester, 3);
        expect(find.text('TRẠNG THÁI KHẨN CẤP ĐANG BẬT'), findsOneWidget);
        expect(find.text('TÔI ĐÃ AN TOÀN'), findsOneWidget);

        apiA2.recordedCalls.clear();
        // A nhấn TÔI ĐÃ AN TOÀN trên giao diện thật
        await tester.tap(find.text('TÔI ĐÃ AN TOÀN'));
        await _pumpFrames(tester, 6);

        // Xác minh backend chuyển đúng sosId gốc sang resolved, không tạo SOS mới
        expect(
          apiA2.recordedCalls.any(
            (c) =>
                c.method == 'PATCH' &&
                c.path == '/api/sos-events/$originalSosId' &&
                c.body?['status'] == 'resolved',
          ),
          isTrue,
        );
        expect(
          apiA2.recordedCalls.any(
            (c) => c.method == 'POST' && c.path == '/api/sos-events',
          ),
          isFalse,
        );
        expect(store.sosEvents.length, 1);
        expect(store.sosEvents[originalSosId]?['status'], 'resolved');

        // A và B đều đóng cảnh báo
        expect(stateA2.isSosActive, isFalse);
        expect(stateA2.isMySos, isFalse);
        expect(env.b.isSosActive, isFalse);
        expect(env.b.activeSos, isNull);
        expect(env.b.activeIncomingSosEvents, isEmpty);
        expect(find.text('TRẠNG THÁI KHẨN CẤP ĐANG BẬT'), findsNothing);
      },
    );

    testWidgets(
      'TEST 38: A mở lại khi SOS đã resolved -> không khôi phục banner cũ',
      (WidgetTester tester) async {
        var fakeNow = DateTime.utc(2026, 12, 26, 10, 0, 0);
        final store = FakeBackendStore()..nowProvider = () => fakeNow;
        final env = await _setupFamily(store: store);
        addTearDown(env.b.dispose);

        await env.a.deadManSwitchService.armTimer(
          duration: const Duration(minutes: 1),
        );
        env.a.dispose();

        fakeNow = fakeNow.add(const Duration(seconds: 75));
        final swept = store.sweepExpiredDeadManSwitches(now: fakeNow);
        final originalSosId = (swept.first['sosEvent'] as Map)['sosId']
            .toString();

        // Chuyển SOS sang resolved trên server
        await env.apiA.patch('/api/sos-events/$originalSosId', {
          'status': 'resolved',
        });
        expect(store.sosEvents[originalSosId]?['status'], 'resolved');

        // A khởi động lại với AppState mới
        final apiA3 = store.clientFor(uid: 'demo_m1', email: 'm1@gmail.com');
        final stateA3 = _buildWiredAppState(store: store, api: apiA3);
        addTearDown(stateA3.dispose);
        await stateA3.signInWithTestAccount(
          email: 'm1@gmail.com',
          displayName: 'Nguyễn Văn Hùng (M1)',
          uid: 'demo_m1',
        );
        await stateA3.refreshFamilyData();
        await stateA3.refreshSosEventsFromServer();
        // Cả khi WS phát lại bản ghi resolved
        store.realtime.emit('sos:updated', store.sosEvents[originalSosId]!);
        await _pumpFrames(tester, 4);

        expect(stateA3.isSosActive, isFalse);
        expect(stateA3.isMySos, isFalse);
        expect(stateA3.activeSos, isNull);
        expect(stateA3.activeIncomingSosEvents, isEmpty);

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(body: SosEmergencyBanner(appState: stateA3)),
          ),
        );
        await _pumpFrames(tester, 2);
        expect(find.text('TRẠNG THÁI KHẨN CẤP ĐANG BẬT'), findsNothing);
        expect(find.text('TÔI ĐÃ AN TOÀN'), findsNothing);
      },
    );

    test(
      'TEST 39: REST và WebSocket cùng trả về một SOS của A -> xử lý idempotent, không trùng sự kiện/nhật ký/tác dụng phụ, không để SOS cũ ghi đè SOS mới hoặc suy diễn thiếu triggerSource',
      () async {
        var fakeNow = DateTime.utc(2026, 12, 26, 10, 0, 0);
        final store = FakeBackendStore()..nowProvider = () => fakeNow;
        final env = await _setupFamily(store: store);
        addTearDown(env.b.dispose);

        await env.a.deadManSwitchService.armTimer(
          duration: const Duration(minutes: 1),
        );
        env.a.dispose();

        fakeNow = fakeNow.add(const Duration(seconds: 75));
        final swept = store.sweepExpiredDeadManSwitches(now: fakeNow);
        final sosMap = Map<String, dynamic>.from(
          swept.first['sosEvent'] as Map,
        );
        final sosId = sosMap['sosId'].toString();

        // Thêm 1 bản ghi thiếu triggerSource thuộc A -> tuyệt đối không suy diễn là dead_man_switch
        store.sosEvents['sos_missing_src'] = <String, dynamic>{
          'sosId': 'sos_missing_src',
          'familyId': sosMap['familyId'],
          'senderUid': 'demo_m1',
          'senderName': 'Nguyễn Văn Hùng (M1)',
          'status': 'active',
          'encryptedEvent': 'E2EE_LOCATION_UNAVAILABLE',
          'encryptedLocation': 'E2EE_LOCATION_UNAVAILABLE',
          'createdAt': fakeNow.add(const Duration(seconds: 30)).toIso8601String(),
        };

        // Thêm 1 bản ghi dead_man_switch cũ hơn -> không được ghi đè bản ghi mới hơn
        store.sosEvents['sos_dms_older'] = <String, dynamic>{
          ...sosMap,
          'sosId': 'sos_dms_older',
          'createdAt': fakeNow.subtract(const Duration(minutes: 10)).toIso8601String(),
        };

        final apiA2 = store.clientFor(uid: 'demo_m1', email: 'm1@gmail.com');
        final stateA2 = _buildWiredAppState(store: store, api: apiA2);
        addTearDown(stateA2.dispose);
        await stateA2.signInWithTestAccount(
          email: 'm1@gmail.com',
          displayName: 'Nguyễn Văn Hùng (M1)',
          uid: 'demo_m1',
        );
        apiA2.recordedCalls.clear();

        // Cả REST và WebSocket cùng trả về cùng một sosId nhiều lần
        await stateA2.refreshSosEventsFromServer();
        store.realtime.emit('sos:updated', sosMap);
        store.realtime.emit('sos:updated', sosMap);
        await stateA2.refreshSosEventsFromServer();
        // Gửi lại bản ghi cũ hơn qua WS -> không ghi đè
        store.realtime.emit('sos:updated', store.sosEvents['sos_dms_older']!);
        await Future<void>.delayed(const Duration(milliseconds: 50));

        expect(stateA2.isSosActive, isTrue);
        expect(stateA2.isMySos, isTrue);
        expect(stateA2.activeSos?.sosId, sosId);
        expect(stateA2.activeIncomingSosEvents, isEmpty);
        expect(stateA2.isRecordingSosAudio, isFalse);

        // Nhật ký khôi phục chỉ ghi đúng 1 lần cho sosId
        final restoreLogs = stateA2.auditLogs
            .where((line) => line.contains(sosId))
            .toList();
        expect(restoreLogs.length, 1);

        // Không có POST /api/sos-events nào được gọi khi khôi phục
        expect(
          apiA2.recordedCalls.any(
            (c) => c.method == 'POST' && c.path == '/api/sos-events',
          ),
          isFalse,
        );
      },
    );

    testWidgets(
      'TEST 40: SOS ngầm Duress PIN -> không bao giờ hiển thị hoặc làm lộ trên Emergency Panel phía người gửi sau khi khởi động lại',
      (WidgetTester tester) async {
        var fakeNow = DateTime.now().toUtc();
        final store = FakeBackendStore()..nowProvider = () => fakeNow;
        final env = await _setupFamily(store: store);
        addTearDown(env.b.dispose);

        final armed = await env.a.deadManSwitchService.armTimer(
          duration: const Duration(minutes: 15),
        );
        env.a.dispose();

        // Server tạo SOS ngầm Duress PIN (cả tiền tố sos_duress_ và trường hợp ID thường mang triggerSource = duress_pin)
        final triggered = store.triggerDeadManSwitchAtomically(
          armed.id,
          triggerSource: 'duress_pin',
        );
        expect(triggered, isNotNull);
        final duressSos = Map<String, dynamic>.from(
          triggered!['sosEvent'] as Map,
        );
        store.sosEvents['sos_custom_duress_id'] = <String, dynamic>{
          ...duressSos,
          'sosId': 'sos_custom_duress_id',
          'triggerSource': 'duress_pin',
        };

        // Người nhận B vẫn nhận cảnh báo ngầm bình thường
        await env.b.refreshSosEventsFromServer();
        expect(env.b.isSosActive, isTrue);

        // Người gửi A khởi động lại (AppState mới) và đồng bộ cả REST + WebSocket
        final apiA2 = store.clientFor(uid: 'demo_m1', email: 'm1@gmail.com');
        final stateA2 = _buildWiredAppState(store: store, api: apiA2);
        addTearDown(stateA2.dispose);
        await stateA2.signInWithTestAccount(
          email: 'm1@gmail.com',
          displayName: 'Nguyễn Văn Hùng (M1)',
          uid: 'demo_m1',
        );
        await stateA2.refreshFamilyData();
        await stateA2.refreshSosEventsFromServer();
        store.realtime.emit('sos:updated', duressSos);
        store.realtime.emit(
          'sos:updated',
          store.sosEvents['sos_custom_duress_id']!,
        );
        await _pumpFrames(tester, 4);

        // Tuyệt đối không lộ trên thiết bị người gửi A
        expect(stateA2.isSosActive, isFalse);
        expect(stateA2.isMySos, isFalse);
        expect(stateA2.myActiveSos, isNull);
        expect(stateA2.activeSos, isNull);
        expect(stateA2.activeIncomingSosEvents, isEmpty);

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(body: SosEmergencyBanner(appState: stateA2)),
          ),
        );
        await _pumpFrames(tester, 2);
        expect(find.text('TRẠNG THÁI KHẨN CẤP ĐANG BẬT'), findsNothing);
        expect(find.text('TÔI ĐÃ AN TOÀN'), findsNothing);
      },
    );

    test(
      'TEST 41: Mở ứng dụng khi tài khoản chưa xác định và cache chứa timer của A -> không hiển thị/không xóa cache -> đăng nhập B không dùng cache A -> xác định đúng A đối soát lại hợp lệ & chống đổi tài khoản giữa chừng',
      () async {
        final fakeNow = DateTime.utc(2026, 12, 26, 10, 0, 0);
        final store = FakeBackendStore()..nowProvider = () => fakeNow;
        final apiUserA = store.clientFor(uid: 'demo_m1', email: 'm1@gmail.com');
        final apiUserB = store.clientFor(uid: 'demo_m2', email: 'm2@gmail.com');
        final fam = await apiUserA.post('/api/families', {
          'name': 'Gia đình Test 41',
        });
        final famId = (fam['family'] as Map)['id'].toString();
        final inv = await apiUserA.post('/api/families/$famId/invite-codes', {
          'role': 'child',
          'relation': 'Con',
        });
        await apiUserB.post('/api/families/join', {'code': inv['code']});

        final bio = BiometricService(
          secureStorage: SecureStorageService(storage: _MemSecureStorage()),
        );

        // 1. Tài khoản A bật hẹn giờ -> lưu cache kèm userId = demo_m1 -> kill app
        final dmsA1 = DeadManSwitchService(
          apiProvider: () => apiUserA,
          biometricService: bio,
          duressPinService: DuressPinService(biometricService: bio),
          currentUserUidProvider: () => 'demo_m1',
          clock: () => fakeNow,
        );
        final timerA = await dmsA1.armTimer(
          duration: const Duration(minutes: 15),
        );
        dmsA1.dispose();

        final prefs = await SharedPreferences.getInstance();
        expect(prefs.getString('dead_man_switch_active_v1'), isNotNull);

        // 2. Mở app khi UID chưa sẵn sàng (null rồi rỗng '') -> không hiển thị timer, KHÔNG xóa cache
        String? activeUid;
        BackendApiClient? currentApi = apiUserA;
        final dmsCold = DeadManSwitchService(
          apiProvider: () => currentApi,
          biometricService: bio,
          duressPinService: DuressPinService(biometricService: bio),
          currentUserUidProvider: () => activeUid,
          clock: () => fakeNow,
        );
        addTearDown(dmsCold.dispose);

        expect(await dmsCold.syncActiveTimer(), isNull);
        expect(dmsCold.isArmed, isFalse);
        expect(dmsCold.activeTimer, isNull);
        expect(prefs.getString('dead_man_switch_active_v1'), isNotNull);

        activeUid = '   ';
        expect(await dmsCold.syncActiveTimer(), isNull);
        expect(dmsCold.isArmed, isFalse);
        expect(prefs.getString('dead_man_switch_active_v1'), isNotNull);

        // 3. Đăng nhập B (cả offline và online) -> KHÔNG dùng cache của A và KHÔNG xóa cache của A
        activeUid = 'demo_m2';
        currentApi = apiUserB;
        apiUserB.simulateOffline = true;
        expect(await dmsCold.syncActiveTimer(), isNull);
        expect(dmsCold.isArmed, isFalse);
        expect(prefs.getString('dead_man_switch_active_v1'), isNotNull);

        apiUserB.simulateOffline = false;
        apiUserB.recordedCalls.clear();
        expect(await dmsCold.syncActiveTimer(), isNull);
        expect(dmsCold.isArmed, isFalse);
        expect(
          apiUserB.recordedCalls.any((c) => c.path.contains(timerA.id)),
          isFalse,
        );
        expect(prefs.getString('dead_man_switch_active_v1'), isNotNull);

        // 4. Đổi tài khoản giữa lúc đang chờ phản hồi server của A -> dữ liệu của A KHÔNG ghi đè B
        final slowApiA = _TimeoutSimulatingApiClient(apiUserA);
        final activeCompleter = Completer<Map<String, dynamic>>();
        slowApiA.overrideGetHandler = (path) {
          if (path == '/api/dead-man-switches/active') {
            return activeCompleter.future;
          }
          return null;
        };
        activeUid = 'demo_m1';
        currentApi = slowApiA;
        final inFlightSyncA = dmsCold.syncActiveTimer();
        await Future<void>.delayed(const Duration(milliseconds: 10));
        // Đổi sang B trước khi server trả lời cho A
        activeUid = 'demo_m2';
        currentApi = apiUserB;
        activeCompleter.complete(
          await apiUserA.get('/api/dead-man-switches/active'),
        );
        await inFlightSyncA;
        expect(dmsCold.isArmed, isFalse);
        expect(dmsCold.activeTimer, isNull);

        // 5. Khi đúng tài khoản A được xác định -> đối soát lại hợp lệ với server
        activeUid = 'demo_m1';
        currentApi = apiUserA;
        final restored = await dmsCold.syncActiveTimer();
        expect(restored?.id, timerA.id);
        expect(dmsCold.isArmed, isTrue);
        expect(dmsCold.isServerVerified, isTrue);

        // 6. Cache thiếu userId: bị từ chối khi có provider, nhưng vẫn hoạt động khi không cấu hình provider
        await prefs.setString(
          'dead_man_switch_active_v1',
          jsonEncode(<String, dynamic>{
            'id': 'dms_no_uid_legacy',
            'status': 'armed',
            'durationSec': 600,
            'gracePeriodSec': 60,
            'expiresAt': fakeNow.add(const Duration(minutes: 10)).toIso8601String(),
          }),
        );
        final dmsWithProvider = DeadManSwitchService(
          apiProvider: () => null,
          biometricService: bio,
          duressPinService: DuressPinService(biometricService: bio),
          currentUserUidProvider: () => 'demo_m1',
          clock: () => fakeNow,
        );
        addTearDown(dmsWithProvider.dispose);
        expect(await dmsWithProvider.syncActiveTimer(), isNull);
        expect(dmsWithProvider.isArmed, isFalse);

        final dmsNoProvider = DeadManSwitchService(
          apiProvider: () => null,
          biometricService: bio,
          duressPinService: DuressPinService(biometricService: bio),
          clock: () => fakeNow,
        );
        addTearDown(dmsNoProvider.dispose);
        final legacyRestored = await dmsNoProvider.syncActiveTimer();
        expect(legacyRestored?.id, 'dms_no_uid_legacy');
        expect(dmsNoProvider.isArmed, isTrue);
      },
    );

    test(
      'TEST 42: A đang có SOS của chính mình đồng thời nhận SOS từ C -> kết thúc SOS của A không được xóa hoặc xử lý nhầm SOS của C',
      () async {
        var fakeNow = DateTime.utc(2026, 12, 26, 10, 0, 0);
        final store = FakeBackendStore()..nowProvider = () => fakeNow;
        final env = await _setupFamily(store: store, includeC: true);
        addTearDown(env.b.dispose);
        addTearDown(env.c!.dispose);

        // A bật Check-in rồi app A bị kill -> Watchdog tạo SOS của A (sosA)
        await env.a.deadManSwitchService.armTimer(
          duration: const Duration(minutes: 1),
        );
        env.a.dispose();

        fakeNow = fakeNow.add(const Duration(seconds: 75));
        final swept = store.sweepExpiredDeadManSwitches(now: fakeNow);
        final sosAId = (swept.first['sosEvent'] as Map)['sosId'].toString();

        // Đồng thời C phát một SOS khẩn cấp thật (sosC)
        final sosC = await env.c!.activateSos(
          lat: 21.0310,
          lng: 105.8520,
          isMocked: false,
          senderName: 'Nguyễn Gia Minh (M3)',
        );
        expect(store.sosEvents[sosAId]?['status'], 'active');
        expect(store.sosEvents[sosC.sosId]?['status'], 'active');

        // A khởi động lại (AppState mới) -> đồng bộ nhận cả sosA (của chính A) và sosC (của C)
        final apiA2 = store.clientFor(uid: 'demo_m1', email: 'm1@gmail.com');
        final stateA2 = _buildWiredAppState(store: store, api: apiA2);
        addTearDown(stateA2.dispose);
        await stateA2.signInWithTestAccount(
          email: 'm1@gmail.com',
          displayName: 'Nguyễn Văn Hùng (M1)',
          uid: 'demo_m1',
        );
        await stateA2.refreshFamilyData();
        await stateA2.refreshCircleMembers();
        await stateA2.refreshSosEventsFromServer();

        // A ưu tiên hiển thị Emergency Panel của chính mình, đồng thời vẫn giữ nguyên sosC trong hàng đợi SOS đến
        expect(stateA2.isSosActive, isTrue);
        expect(stateA2.isMySos, isTrue);
        expect(stateA2.activeSos?.sosId, sosAId);
        expect(
          stateA2.activeIncomingSosEvents.map((e) => e.sosId),
          contains(sosC.sosId),
        );

        // A bấm TÔI ĐÃ AN TOÀN -> chỉ resolve sosA
        await stateA2.resolveSos();

        // Backend: sosA chuyển resolved, sosC vẫn active
        expect(store.sosEvents[sosAId]?['status'], 'resolved');
        expect(store.sosEvents[sosC.sosId]?['status'], 'active');

        // Trên thiết bị A: sosA kết thúc, lập tức giữ nguyên và hiển thị SOS của C (không mất hoặc xóa nhầm)
        expect(stateA2.myActiveSos, isNull);
        expect(stateA2.isSosActive, isTrue);
        expect(stateA2.isMySos, isFalse);
        expect(stateA2.activeSos?.sosId, sosC.sosId);
        expect(
          stateA2.activeIncomingSosEvents.map((e) => e.sosId),
          contains(sosC.sosId),
        );
      },
    );

    testWidgets(
      'TEST 43: Khôi phục SOS của A thành công -> ngắt mạng rồi nhấn TÔI ĐÃ AN TOÀN -> không báo thành công giả -> khi mạng phục hồi đối soát đúng trạng thái server và chống phản hồi đến muộn đóng nhầm SOS mới',
      (WidgetTester tester) async {
        var fakeNow = DateTime.utc(2026, 12, 26, 10, 0, 0);
        final store = FakeBackendStore()..nowProvider = () => fakeNow;
        final env = await _setupFamily(store: store);
        addTearDown(env.b.dispose);

        await env.a.deadManSwitchService.armTimer(
          duration: const Duration(minutes: 1),
        );
        env.a.dispose();

        fakeNow = fakeNow.add(const Duration(seconds: 75));
        final swept = store.sweepExpiredDeadManSwitches(now: fakeNow);
        final sosAId = (swept.first['sosEvent'] as Map)['sosId'].toString();

        final rawApiA2 = store.clientFor(uid: 'demo_m1', email: 'm1@gmail.com');
        final apiA2 = _TimeoutSimulatingApiClient(rawApiA2);
        final stateA2 = _buildWiredAppState(store: store, api: apiA2);
        addTearDown(stateA2.dispose);
        await stateA2.signInWithTestAccount(
          email: 'm1@gmail.com',
          displayName: 'Nguyễn Văn Hùng (M1)',
          uid: 'demo_m1',
        );
        await stateA2.refreshFamilyData();
        await stateA2.refreshSosEventsFromServer();
        expect(stateA2.isSosActive, isTrue);
        expect(stateA2.isMySos, isTrue);
        expect(stateA2.activeSos?.sosId, sosAId);

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: AnimatedBuilder(
                animation: stateA2,
                builder: (_, _) => SosEmergencyBanner(appState: stateA2),
              ),
            ),
          ),
        );
        await _pumpFrames(tester, 3);
        expect(find.text('TRẠNG THÁI KHẨN CẤP ĐANG BẬT'), findsOneWidget);

        // 1. Ngắt mạng rồi nhấn TÔI ĐÃ AN TOÀN -> tuyệt đối không giả lập thành công
        rawApiA2.simulateOffline = true;
        await expectLater(stateA2.resolveSos(), throwsA(anything));
        expect(stateA2.isSosActive, isTrue);
        expect(stateA2.isMySos, isTrue);
        expect(stateA2.activeSos?.sosId, sosAId);
        expect(store.sosEvents[sosAId]?['status'], 'active');

        // Nhấn qua nút UI khi đang mất mạng -> hiện lỗi SnackBar và vẫn giữ nguyên Emergency Panel
        await tester.tap(find.text('TÔI ĐÃ AN TOÀN'));
        await _pumpFrames(tester, 4);
        expect(find.text('TRẠNG THÁI KHẨN CẤP ĐANG BẬT'), findsOneWidget);
        expect(find.textContaining('Lỗi cập nhật trạng thái an toàn'), findsOneWidget);
        expect(stateA2.isSosActive, isTrue);

        // 2. Phục hồi mạng khi server vẫn active -> đối soát giữ nguyên active, sau đó resolve thành công
        rawApiA2.simulateOffline = false;
        await stateA2.refreshSosEventsFromServer();
        expect(stateA2.isSosActive, isTrue);
        expect(stateA2.activeSos?.sosId, sosAId);

        await stateA2.resolveSos();
        expect(store.sosEvents[sosAId]?['status'], 'resolved');
        expect(stateA2.isSosActive, isFalse);

        // 3. Chống phản hồi resolve đến muộn đóng nhầm SOS mới hơn
        final sosOld = (await tester.runAsync(
          () => stateA2.activateSos(
            lat: 21.0285,
            lng: 105.8542,
            isMocked: false,
            senderName: 'Nguyễn Văn Hùng (M1)',
          ),
        ))!;
        final delayedPatchCompleter = Completer<Map<String, dynamic>>();
        apiA2.overridePatchHandler = (path, body) {
          if (path == '/api/sos-events/${sosOld.sosId}') {
            return delayedPatchCompleter.future;
          }
          return null;
        };

        final lateResolveFuture = stateA2.resolveSos();
        await tester.pump(const Duration(milliseconds: 20));

        // Một SOS mới hơn được kích hoạt trước khi phản hồi PATCH cũ trở về
        apiA2.overridePatchHandler = null;
        final sosNew = (await tester.runAsync(
          () => stateA2.activateSos(
            lat: 21.0290,
            lng: 105.8550,
            isMocked: false,
            senderName: 'Nguyễn Văn Hùng (M1)',
          ),
        ))!;
        expect(stateA2.activeSos?.sosId, sosNew.sosId);

        // Phản hồi PATCH của sosOld về muộn -> KHÔNG được đóng sosNew
        delayedPatchCompleter.complete(<String, dynamic>{
          'event': <String, dynamic>{
            'sosId': sosOld.sosId,
            'status': 'resolved',
          },
        });
        await lateResolveFuture;
        expect(stateA2.isSosActive, isTrue);
        expect(stateA2.isMySos, isTrue);
        expect(stateA2.activeSos?.sosId, sosNew.sosId);
      },
    );
  });
}

/// Wrapper API client cho phép mô phỏng chính xác:
/// - Request timeout TRƯỚC khi tới server (TEST 21, 22).
/// - Backend đã xử lý xong request nhưng client bị `TimeoutException` trước khi nhận phản hồi (TEST 15, 23, 24).
/// - Request GET/POST/PATCH phản hồi trễ hoặc trả dữ liệu bất thường (TEST 17, 25, 26, 27, 28).
class _TimeoutSimulatingApiClient implements BackendApiClient {
  _TimeoutSimulatingApiClient(this._inner);

  final FakeBackendApiClient _inner;
  final Set<String> timeoutBeforeServerPaths = <String>{};
  final Set<String> timeoutAfterServerSuccessPaths = <String>{};
  Future<Map<String, dynamic>>? Function(String path)? overrideGetHandler;
  Future<Map<String, dynamic>>? Function(
    String path,
    Map<String, dynamic>? body,
  )?
  overridePostHandler;
  Future<Map<String, dynamic>>? Function(
    String path,
    Map<String, dynamic>? body,
  )?
  overridePatchHandler;

  @override
  Future<Map<String, dynamic>> get(String path) {
    final override = overrideGetHandler?.call(path);
    if (override != null) return override;
    return _inner.get(path);
  }

  @override
  Future<Map<String, dynamic>> post(
    String path, [
    Map<String, dynamic>? body,
  ]) async {
    final override = overridePostHandler?.call(path, body);
    if (override != null) return override;

    if (timeoutBeforeServerPaths.contains(path)) {
      throw TimeoutException(
        'Simulated timeout before server received request',
      );
    }

    final result = await _inner.post(path, body);
    if (timeoutAfterServerSuccessPaths.contains(path)) {
      throw TimeoutException('Simulated client timeout after server commit');
    }
    return result;
  }

  @override
  Future<Map<String, dynamic>> patch(
    String path, [
    Map<String, dynamic>? body,
  ]) {
    final override = overridePatchHandler?.call(path, body);
    if (override != null) return override;
    return _inner.patch(path, body);
  }

  @override
  Future<Map<String, dynamic>> put(String path, [Map<String, dynamic>? body]) =>
      _inner.put(path, body);

  @override
  Future<void> delete(String path) => _inner.delete(path);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
