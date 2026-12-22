import 'dart:async';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:geolocator/geolocator.dart';
import 'package:latlong2/latlong.dart';
import 'package:sos_safe_family/core/app_state.dart';
import 'package:sos_safe_family/data/models/call_session.dart';
import 'package:sos_safe_family/data/models/family.dart';
import 'package:sos_safe_family/data/models/journey_session.dart';
import 'package:sos_safe_family/data/services/auth_service.dart';
import 'package:sos_safe_family/data/services/backend_api_client.dart';
import 'package:sos_safe_family/data/services/biometric_service.dart';
import 'package:sos_safe_family/data/services/crypto_service.dart';
import 'package:sos_safe_family/data/services/location_share_service.dart';
import 'package:sos_safe_family/data/services/realtime_socket_service.dart';
import 'package:sos_safe_family/data/services/secure_storage_service.dart';
import 'package:sos_safe_family/data/services/sos_audio_service.dart';
import 'package:sos_safe_family/data/services/trip_share_service.dart';
import 'package:sos_safe_family/main.dart';
import 'package:sos_safe_family/presentation/screens/call_screen.dart';
import 'package:sos_safe_family/presentation/screens/chat_list_screen.dart';
import 'package:sos_safe_family/presentation/screens/contacts_screen.dart';
import 'package:sos_safe_family/presentation/screens/member_detail_screen.dart';
import 'package:sos_safe_family/presentation/screens/profile_screen.dart';
import 'package:sos_safe_family/presentation/screens/safety_map_screen.dart';
import 'package:sos_safe_family/presentation/widgets/ai_risk_badge.dart';
import 'package:sos_safe_family/presentation/widgets/find_my_draggable_sheet.dart';
import 'package:sos_safe_family/presentation/widgets/incoming_call_banner.dart';
import 'package:sos_safe_family/presentation/widgets/journey_tracker_sheet.dart';
import 'package:sos_safe_family/presentation/widgets/member_zenly_card.dart';
import 'package:sos_safe_family/presentation/widgets/radar_sos_fab.dart';
import 'package:sos_safe_family/presentation/widgets/sensitive_access_gate.dart';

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
  Future<void> savePinHash(String saltedHash) async {
    _store['pin_hash'] = saltedHash;
  }

  @override
  Future<String?> getPinHash() async => _store['pin_hash'];

  @override
  Future<void> saveLastBiometricAuthTime(DateTime time) async {
    _store['bio_time'] = time.toIso8601String();
  }

  @override
  Future<DateTime?> getLastBiometricAuthTime() async {
    final raw = _store['bio_time'];
    return raw == null ? null : DateTime.tryParse(raw);
  }

  @override
  Future<void> clearLastBiometricAuthTime() async {
    _store.remove('bio_time');
  }

  @override
  Future<int> getPinFailedAttempts() async =>
      int.tryParse(_store['pin_fails'] ?? '0') ?? 0;

  @override
  Future<void> savePinFailedAttempts(int count) async {
    _store['pin_fails'] = count.toString();
  }

  @override
  Future<DateTime?> getPinLockoutUntil() async {
    final raw = _store['pin_lock'];
    return raw == null ? null : DateTime.tryParse(raw);
  }

  @override
  Future<void> savePinLockoutUntil(DateTime? until) async {
    if (until == null) {
      _store.remove('pin_lock');
    } else {
      _store['pin_lock'] = until.toIso8601String();
    }
  }

  @override
  Future<void> clearPinLockout() async {
    _store.remove('pin_fails');
    _store.remove('pin_lock');
  }

  @override
  Future<void> deleteUserKeys(String uid) async {
    _store.remove('priv_$uid');
    _store.remove('pub_$uid');
  }

  @override
  Future<bool> getSensitiveDataLockEnabled() async =>
      _store['sensitive_data_lock'] == 'true';

  @override
  Future<void> saveSensitiveDataLockEnabled(bool enabled) async {
    _store['sensitive_data_lock'] = enabled ? 'true' : 'false';
  }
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

class _CountingBackendApi extends FakeBackendApiClient {
  _CountingBackendApi({
    required super.store,
    required super.actingUid,
    super.actingEmail,
    this.failDeleteMembers = false,
    this.failPairingPost = false,
  });

  final bool failDeleteMembers;
  final bool failPairingPost;
  int putLocationCalls = 0;

  @override
  Future<Map<String, dynamic>> put(
    String path, [
    Map<String, dynamic>? body,
  ]) async {
    if (path == '/api/locations/me') {
      putLocationCalls++;
    }
    return super.put(path, body);
  }

  @override
  Future<Map<String, dynamic>> post(
    String path, [
    Map<String, dynamic>? body,
  ]) async {
    if (failPairingPost && path.contains('/invite-codes')) {
      throw const BackendApiException(500, 'Server error');
    }
    return super.post(path, body);
  }

  @override
  Future<void> delete(String path) async {
    if (failDeleteMembers && path.contains('/members/')) {
      throw const BackendApiException(
        403,
        'Không thể ngắt kết nối với Phụ huynh đang giám hộ',
        code: 'GUARDIAN_LOCKED',
      );
    }
    return super.delete(path);
  }
}

Position _pos(double lat, double lng, {double speedMs = 5.0}) => Position(
  latitude: lat,
  longitude: lng,
  timestamp: DateTime.now(),
  accuracy: 5.0,
  altitude: 10.0,
  altitudeAccuracy: 1.0,
  heading: 0.0,
  headingAccuracy: 1.0,
  speed: speedMs,
  speedAccuracy: 0.5,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  tearDown(() {
    HttpBackendApiClient.shared.setDemoToken(null);
    SocketIoRealtimeService.shared.setDemoToken(null);
  });

  group('Part 2 — AuditLog tap-to-focus, AEAD failure, multi-member geofence & throttling', () {
    test('decryptGeofenceDoc throws on AEAD failure instead of returning (0.0, 0.0)', () async {
      final crypto = CryptoService();
      final locService = LocationShareService(cryptoService: crypto);
      final kp1 = await crypto.generateKeyPairX25519();
      final kp2 = await crypto.generateKeyPairX25519();
      final key1 = await crypto.deriveSharedKey(
        myKeyPair: kp1,
        theirPublicKey: await kp2.extractPublicKey(),
      );
      final wrongKey = SecretKey(List<int>.filled(32, 99));

      final encrypted = await crypto.encryptLocationPayload(
        lat: 21.0285,
        lng: 105.8542,
        key: key1,
      );

      await expectLater(
        locService.decryptGeofenceDoc(
          docData: <String, dynamic>{
            'eventId': 'geo-bad-mac',
            'uid': 'userA',
            'senderName': 'Alice',
            'fenceName': 'Nhà',
            'action': 'exit',
            'encryptedEvent': encrypted,
          },
          key: wrongKey,
        ),
        throwsA(isA<SecretBoxAuthenticationError>()),
      );
    });

    test('multi-member geofence transition encrypts recipientKeys so both peers decrypt', () async {
      final store = FakeBackendStore();
      final crypto = CryptoService();
      const uidA = 'AliceGeoMultiUid12345678901A';
      const uidB = 'BobGeoMultiUid0987654321098B';
      const uidC = 'CarolGeoMultiUid55555555555C';
      final sA = _MemorySecureStorage();
      final sB = _MemorySecureStorage();
      final sC = _MemorySecureStorage();
      final apiA = store.clientFor(uid: uidA, email: 'a@example.com');
      final apiB = store.clientFor(uid: uidB, email: 'b@example.com');
      final apiC = store.clientFor(uid: uidC, email: 'c@example.com');

      final alice = AppState(
        authService: AuthService(
          apiClient: apiA,
          cryptoService: crypto,
          secureStorage: sA,
        ),
        cryptoService: crypto,
        apiClient: apiA,
        realtimeService: store.realtime,
        secureStorage: sA,
        sosAudioService: SosAudioService(backend: _SilentAudioHardware()),
      );
      final bob = AppState(
        authService: AuthService(
          apiClient: apiB,
          cryptoService: crypto,
          secureStorage: sB,
        ),
        cryptoService: crypto,
        apiClient: apiB,
        realtimeService: store.realtime,
        secureStorage: sB,
        sosAudioService: SosAudioService(backend: _SilentAudioHardware()),
      );
      final carol = AppState(
        authService: AuthService(
          apiClient: apiC,
          cryptoService: crypto,
          secureStorage: sC,
        ),
        cryptoService: crypto,
        apiClient: apiC,
        realtimeService: store.realtime,
        secureStorage: sC,
        sosAudioService: SosAudioService(backend: _SilentAudioHardware()),
      );

      await alice.signInWithTestAccount(
        uid: uidA,
        email: 'a@example.com',
        displayName: 'Alice',
      );
      await bob.signInWithTestAccount(
        uid: uidB,
        email: 'b@example.com',
        displayName: 'Bob',
      );
      await carol.signInWithTestAccount(
        uid: uidC,
        email: 'c@example.com',
        displayName: 'Carol',
      );

      alice.addFamilyMember(
        name: 'Bob',
        relation: 'Người thân',
        uid: uidB,
        email: 'b@example.com',
        status: MemberConnectionStatus.accepted,
      );
      alice.addFamilyMember(
        name: 'Carol',
        relation: 'Người thân',
        uid: uidC,
        email: 'c@example.com',
        status: MemberConnectionStatus.accepted,
      );
      bob.addFamilyMember(
        name: 'Alice',
        relation: 'Người thân',
        uid: uidA,
        email: 'a@example.com',
        status: MemberConnectionStatus.accepted,
      );
      carol.addFamilyMember(
        name: 'Alice',
        relation: 'Người thân',
        uid: uidA,
        email: 'a@example.com',
        status: MemberConnectionStatus.accepted,
      );

      bob.initLocationListeners();
      carol.initLocationListeners();

      // Đưa Alice vào vùng Nhà riêng (21.0285, 105.8542) -> kích hoạt transition ENTER
      alice.updatePosition(_pos(21.0285, 105.8542));
      for (var i = 0; i < 30 && store.geofenceEvents.isEmpty; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 30));
      }
      await Future<void>.delayed(const Duration(milliseconds: 100));

      expect(store.geofenceEvents, isNotEmpty);
      expect(store.geofenceEvents.first['recipientKeys'], isA<Map>());
      expect(bob.auditLogs.any((l) => l.contains('vùng an toàn')), isTrue);
      expect(carol.auditLogs.any((l) => l.contains('vùng an toàn')), isTrue);

      alice.dispose();
      bob.dispose();
      carol.dispose();
    });

    test('pauseLocationRespectingGuardians is throttled & refreshLocationsNow refreshes battery', () async {
      final store = FakeBackendStore();
      const uid = 'ChildThrottleUid123456789012';
      const parentUid = 'ParentThrottleUid12345678901';
      final api = _CountingBackendApi(
        store: store,
        actingUid: uid,
        actingEmail: 'c@example.com',
      );
      var batteryReads = 0;
      final state = AppState(
        authService: AuthService(
          apiClient: api,
          secureStorage: _MemorySecureStorage(),
        ),
        apiClient: api,
        realtimeService: store.realtime,
        secureStorage: _MemorySecureStorage(),
        sosAudioService: SosAudioService(backend: _SilentAudioHardware()),
        batteryLevelReader: () async {
          batteryReads++;
          return 73;
        },
      );
      await state.signInWithTestAccount(
        uid: uid,
        email: 'c@example.com',
        displayName: 'Child',
      );
      state.addFamilyMember(
        name: 'Bố',
        relation: 'Bố',
        uid: parentUid,
        email: 'p@example.com',
        status: MemberConnectionStatus.accepted,
      );
      state.markMemberGuardedForTest(parentUid, guarded: true);

      // Tắt chia sẻ vị trí (force: true) -> gọi pause 1 lần
      state.setMyLocationSharing(false);
      await Future<void>.delayed(const Duration(milliseconds: 50));
      final callsAfterDisable = api.putLocationCalls;

      // 3 lần updatePosition liên tiếp trong < 30s không được spam PUT /api/locations/me
      state.updatePosition(_pos(21.0285, 105.8542));
      state.updatePosition(_pos(21.0286, 105.8543));
      state.updatePosition(_pos(21.0287, 105.8544));
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(api.putLocationCalls, callsAfterDisable);

      final beforeRefresh = batteryReads;
      await state.refreshLocationsNow();
      expect(batteryReads, greaterThan(beforeRefresh));
      expect(state.batteryLevel, 73);

      state.dispose();
    });

    testWidgets(
      'AuditLogScreen tapping geofence log with coordinates jumps to map',
      (tester) async {
        final state = AppState(
          sosAudioService: SosAudioService(backend: _SilentAudioHardware()),
        );
        state.addAuditLog(
          '10:15 - Đã rời vùng an toàn "Nhà riêng"',
          location: const LatLng(21.0333, 105.8555),
          memberId: 'childUid123456789012345678',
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

        expect(find.text('Xem bản đồ'), findsOneWidget);
        await tester.tap(find.text('Xem bản đồ'));
        await tester.pumpAndSettle();

        expect(state.selectedNavIndex, 2);
        expect(state.focusedLocation?.latitude, closeTo(21.0333, 1e-5));
        expect(find.text('Mở nhật ký'), findsOneWidget);
        state.dispose();
      },
    );
  });

  group(
    'Part 3 — Zero-Knowledge Journey, Partner Sync & 6-digit Trip Share Code',
    () {
      test('startJourney omits plaintext destinationName, syncs via journey:updated, and TripShare hashes code', () async {
        final store = FakeBackendStore();
        final crypto = CryptoService();
        const uidA = 'AliceJourneyUid123456789012A';
        const uidB = 'BobJourneyUid09876543210987B';
        final sA = _MemorySecureStorage();
        final sB = _MemorySecureStorage();
        final apiA = store.clientFor(uid: uidA, email: 'ja@example.com');
        final apiB = store.clientFor(uid: uidB, email: 'jb@example.com');

        final alice = AppState(
          authService: AuthService(
            apiClient: apiA,
            cryptoService: crypto,
            secureStorage: sA,
          ),
          cryptoService: crypto,
          apiClient: apiA,
          realtimeService: store.realtime,
          secureStorage: sA,
          sosAudioService: SosAudioService(backend: _SilentAudioHardware()),
        );
        final bob = AppState(
          authService: AuthService(
            apiClient: apiB,
            cryptoService: crypto,
            secureStorage: sB,
          ),
          cryptoService: crypto,
          apiClient: apiB,
          realtimeService: store.realtime,
          secureStorage: sB,
          sosAudioService: SosAudioService(backend: _SilentAudioHardware()),
        );

        await alice.signInWithTestAccount(
          uid: uidA,
          email: 'ja@example.com',
          displayName: 'Alice',
        );
        await bob.signInWithTestAccount(
          uid: uidB,
          email: 'jb@example.com',
          displayName: 'Bob',
        );
        alice.addFamilyMember(
          name: 'Bob',
          relation: 'Người thân',
          uid: uidB,
          email: 'jb@example.com',
          status: MemberConnectionStatus.accepted,
        );
        bob.addFamilyMember(
          name: 'Alice',
          relation: 'Người thân',
          uid: uidA,
          email: 'ja@example.com',
          status: MemberConnectionStatus.accepted,
        );
        store.addBidirectionalCircle(uidA, uidB);

        final (code, share) = await TripShareService(cryptoService: crypto)
            .createTripShare();
        final publishedShare = await alice.publishTripShare(
          share: share,
          destinationName: 'Trường Bách Khoa',
          destLatitude: 21.0050,
          destLongitude: 105.8430,
        );

        final journeyId = publishedShare.tripId!;
        final rawRecord = store.journeys[journeyId]!;
        expect(rawRecord.containsKey('destinationName'), isFalse);
        expect(rawRecord['encryptedDestination'], isA<String>());
        expect(rawRecord['shareCodeHash'], share.codeHash);
        expect(rawRecord.values.join(' '), isNot(contains(code)));
        expect(rawRecord.values.join(' '), isNot(contains('Trường Bách Khoa')));

        // Bob nhận sự kiện journey:updated / tra cứu bằng mã 6 số
        final found = await bob.lookupSharedJourneyByCode(code);
        expect(found, isNotNull);
        expect(found!.destinationName, 'Trường Bách Khoa');
        expect(bob.circleJourneys, isNotEmpty);

        // Alice đi lệch tuyến -> Bob nhận journey:updated status deviated
        alice.updatePosition(_pos(21.0200, 105.8430));
        await Future<void>.delayed(const Duration(milliseconds: 50));
        await alice.updateJourneyLocation(_pos(21.0200, 105.8700));
        await Future<void>.delayed(const Duration(milliseconds: 80));

        expect(bob.activePartnerJourney?.status, JourneyStatus.deviated);
        expect(
          bob.auditLogs.any((l) => l.contains('lệch tuyến đường')),
          isTrue,
        );

        alice.dispose();
        bob.dispose();
      });

      testWidgets(
        'FindMyDraggableSheet Journey tab allows starting E2EE journey & showing partner JourneyTrackerSheet',
        (tester) async {
          final store = FakeBackendStore();
          const uid = 'JourneyTabUserUid12345678901';
          final api = store.clientFor(uid: uid, email: 'jtab@example.com');
          final storage = _MemorySecureStorage();
          final state = AppState(
            authService: AuthService(apiClient: api, secureStorage: storage),
            apiClient: api,
            realtimeService: store.realtime,
            secureStorage: storage,
            sosAudioService: SosAudioService(backend: _SilentAudioHardware()),
          );
          await state.signInWithTestAccount(
            uid: uid,
            email: 'jtab@example.com',
            displayName: 'Journey User',
          );

          await tester.pumpWidget(
            AppScope(
              state: state,
              child: MaterialApp(
                home: Scaffold(
                  body: Stack(
                    children: [
                      FindMyDraggableSheet(
                        appState: state,
                        initialChildSize: 0.86,
                        myLocation: const LatLng(21.0285, 105.8542),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();

          await tester.tap(find.byKey(findMyTabJourneyKey));
          await tester.pumpAndSettle();

          expect(find.byKey(findMyStartJourneyButtonKey), findsOneWidget);
          await tester.ensureVisible(find.byKey(findMyStartJourneyButtonKey));
          await tester.tap(find.byKey(findMyStartJourneyButtonKey));
          await tester.pumpAndSettle();

          await tester.tap(find.text('Bắt đầu'));
          await tester.pumpAndSettle();

          expect(state.isJourneyActive, isTrue);
          expect(find.byKey(journeyTrackerSheetKey), findsOneWidget);

          state.dispose();
        },
      );

      testWidgets(
        'Nhập mã 6 số -> Xem hành trình runs lookup after pop with zero _dependents.isEmpty crash',
        (tester) async {
          final store = FakeBackendStore();
          final crypto = CryptoService();
          const uidA = 'AliceLookupDialogUid12345678';
          const uidB = 'BobLookupDialogUid0987654321';
          final sA = _MemorySecureStorage();
          final sB = _MemorySecureStorage();
          final apiA = store.clientFor(uid: uidA, email: 'la@example.com');
          final apiB = store.clientFor(uid: uidB, email: 'lb@example.com');

          final alice = AppState(
            authService: AuthService(
              apiClient: apiA,
              cryptoService: crypto,
              secureStorage: sA,
            ),
            cryptoService: crypto,
            apiClient: apiA,
            realtimeService: store.realtime,
            secureStorage: sA,
            sosAudioService: SosAudioService(backend: _SilentAudioHardware()),
          );
          final bob = AppState(
            authService: AuthService(
              apiClient: apiB,
              cryptoService: crypto,
              secureStorage: sB,
            ),
            cryptoService: crypto,
            apiClient: apiB,
            realtimeService: store.realtime,
            secureStorage: sB,
            sosAudioService: SosAudioService(backend: _SilentAudioHardware()),
          );

          await alice.signInWithTestAccount(
            uid: uidA,
            email: 'la@example.com',
            displayName: 'Alice',
          );
          await bob.signInWithTestAccount(
            uid: uidB,
            email: 'lb@example.com',
            displayName: 'Bob',
          );
          alice.addFamilyMember(
            name: 'Bob',
            relation: 'Người thân',
            uid: uidB,
            email: 'lb@example.com',
            status: MemberConnectionStatus.accepted,
          );
          bob.addFamilyMember(
            name: 'Alice',
            relation: 'Người thân',
            uid: uidA,
            email: 'la@example.com',
            status: MemberConnectionStatus.accepted,
          );
          store.addBidirectionalCircle(uidA, uidB);

          final (code, share) = await TripShareService(cryptoService: crypto)
              .createTripShare();
          await alice.publishTripShare(
            share: share,
            destinationName: 'Bệnh viện Bạch Mai',
            destLatitude: 21.0020,
            destLongitude: 105.8400,
          );

          await tester.pumpWidget(
            AppScope(
              state: bob,
              child: MaterialApp(
                home: Scaffold(
                  body: Stack(
                    children: [
                      FindMyDraggableSheet(
                        appState: bob,
                        initialChildSize: 0.86,
                        myLocation: const LatLng(21.0285, 105.8542),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();

          await tester.tap(find.byKey(findMyTabJourneyKey));
          await tester.pumpAndSettle();

          await tester.ensureVisible(find.byKey(findMyLookupTripCodeButtonKey));
          await tester.tap(find.byKey(findMyLookupTripCodeButtonKey));
          await tester.pumpAndSettle();

          expect(find.text('Theo dõi bằng mã 6 số'), findsOneWidget);
          await tester.enterText(find.byType(TextField), code);
          await tester.tap(find.text('Xem hành trình'));
          // Pump across route exit transition & async lookup + focusLocation/notifyListeners
          for (var i = 0; i < 12; i++) {
            await tester.pump(const Duration(milliseconds: 50));
          }
          await tester.pumpAndSettle();

          expect(tester.takeException(), isNull);
          expect(bob.circleJourneys, isNotEmpty);
          expect(
            bob.circleJourneys.first.destinationName,
            'Bệnh viện Bạch Mai',
          );
          expect(bob.selectedNavIndex, 2);
          expect(bob.focusedLocation, isNotNull);

          alice.dispose();
          bob.dispose();
        },
      );

      test('remote E2EE journey decryption uses recipientKeys and rejects AEAD failure without (0,0) fallback', () async {
        final store = FakeBackendStore();
        final crypto = CryptoService();
        const uidA = 'AliceDecJourneyUid1234567890';
        const uidB = 'BobDecJourneyUid098765432109';
        final sA = _MemorySecureStorage();
        final sB = _MemorySecureStorage();
        final apiA = store.clientFor(uid: uidA, email: 'da@example.com');
        final apiB = store.clientFor(uid: uidB, email: 'db@example.com');

        final alice = AppState(
          authService: AuthService(
            apiClient: apiA,
            cryptoService: crypto,
            secureStorage: sA,
          ),
          cryptoService: crypto,
          apiClient: apiA,
          realtimeService: store.realtime,
          secureStorage: sA,
          sosAudioService: SosAudioService(backend: _SilentAudioHardware()),
        );
        final bob = AppState(
          authService: AuthService(
            apiClient: apiB,
            cryptoService: crypto,
            secureStorage: sB,
          ),
          cryptoService: crypto,
          apiClient: apiB,
          realtimeService: store.realtime,
          secureStorage: sB,
          sosAudioService: SosAudioService(backend: _SilentAudioHardware()),
        );

        await alice.signInWithTestAccount(
          uid: uidA,
          email: 'da@example.com',
          displayName: 'Alice',
        );
        await bob.signInWithTestAccount(
          uid: uidB,
          email: 'db@example.com',
          displayName: 'Bob',
        );
        alice.addFamilyMember(
          name: 'Bob',
          relation: 'Người thân',
          uid: uidB,
          email: 'db@example.com',
          status: MemberConnectionStatus.accepted,
        );
        bob.addFamilyMember(
          name: 'Alice',
          relation: 'Người thân',
          uid: uidA,
          email: 'da@example.com',
          status: MemberConnectionStatus.accepted,
        );
        store.addBidirectionalCircle(uidA, uidB);

        alice.updatePosition(_pos(21.0285, 105.8542));
        final session = await alice.startJourney(
          destinationName: 'Sân bay Nội Bài',
          destLatitude: 21.2212,
          destLongitude: 105.8072,
        );

        await bob.syncCircleJourneys();
        expect(bob.circleJourneys.length, 1);
        final decoded = bob.circleJourneys.first;
        expect(decoded.id, session.id);
        expect(decoded.destinationName, 'Sân bay Nội Bài');
        expect(decoded.destLatitude, closeTo(21.2212, 1e-5));
        expect(decoded.destLongitude, closeTo(105.8072, 1e-5));
        expect(decoded.waypoints, isNotEmpty);

        // Bản ghi bị can thiệp AEAD (không có plaintext destLatitude/destLongitude) -> phải bị bỏ qua, không tạo (0.0, 0.0)
        store.realtime.emit('journey:updated', <String, dynamic>{
          'id': 'tampered-journey-1',
          'userId': uidA,
          'encryptedDestination': 'invalid_aead_payload_base64',
          'status': 'active',
          'recipientKeys': store.journeys[session.id]!['recipientKeys'],
        });
        await Future<void>.delayed(const Duration(milliseconds: 50));
        expect(
          bob.circleJourneys.any((j) => j.id == 'tampered-journey-1'),
          isFalse,
        );
        expect(
          bob.circleJourneys.any(
            (j) => j.destLatitude == 0.0 && j.destLongitude == 0.0,
          ),
          isFalse,
        );

        alice.dispose();
        bob.dispose();
      });
    },
  );

  group('Part 4 — AiRiskBadge mounted on SafetyMapScreen', () {
    testWidgets(
      'SafetyMapScreen renders AiRiskBadge and opens _AiRiskDetailSheet on tap',
      (tester) async {
        final state = AppState(
          sosAudioService: SosAudioService(backend: _SilentAudioHardware()),
        );
        state.evaluateRisk(isMockGps: true);

        await tester.pumpWidget(
          AppScope(
            state: state,
            child: const MaterialApp(home: SafetyMapScreen()),
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 200));

        expect(find.byKey(aiRiskBadgeKey), findsOneWidget);
        await tester.tap(find.byKey(aiRiskBadgeKey));
        for (var i = 0; i < 6; i++) {
          await tester.pump(const Duration(milliseconds: 100));
        }

        expect(find.byKey(aiRiskDetailSheetKey), findsOneWidget);
        expect(find.text('Phân tích Nguy cơ Khẩn cấp (AI)'), findsOneWidget);

        await tester.tap(find.text('Đã hiểu'));
        for (var i = 0; i < 6; i++) {
          await tester.pump(const Duration(milliseconds: 100));
        }
        expect(find.byKey(aiRiskDetailSheetKey), findsNothing);

        state.dispose();
      },
    );
  });

  group('Part 5 — MemberDetailScreen no premature pop & removeFamilyMember/pairing guard', () {
    test('removeFamilyMember keeps member when backend returns 403 GUARDIAN_LOCKED, and handles circle:member_removed', () async {
      final store = FakeBackendStore();
      const uid = 'ChildGuardianLockUid1234567890';
      const parentUid = 'ParentGuardianLockUid123456789';
      final api = _CountingBackendApi(
        store: store,
        actingUid: uid,
        actingEmail: 'child@example.com',
        failDeleteMembers: true,
      );
      final state = AppState(
        authService: AuthService(
          apiClient: api,
          secureStorage: _MemorySecureStorage(),
        ),
        apiClient: api,
        realtimeService: store.realtime,
        secureStorage: _MemorySecureStorage(),
        sosAudioService: SosAudioService(backend: _SilentAudioHardware()),
      );
      await state.signInWithTestAccount(
        uid: uid,
        email: 'child@example.com',
        displayName: 'Child',
      );
      state.addFamilyMember(
        name: 'Mẹ',
        relation: 'Mẹ',
        uid: parentUid,
        email: 'm@example.com',
        status: MemberConnectionStatus.accepted,
      );
      await state.createFamily('Gia đình');
      await state.addMemberToFamily(
        uid: parentUid,
        role: 'parent',
        relation: 'Mẹ',
      );

      await expectLater(
        state.removeFamilyMember(parentUid),
        throwsA(isA<StateError>()),
      );
      expect(state.familyMembers.any((m) => m.id == parentUid), isTrue);

      // Khi đối phương ngắt kết nối -> circle:member_removed tự xóa khỏi vòng tròn
      store.realtime.emit('circle:member_removed', <String, dynamic>{
        'byUid': parentUid,
        'memberUid': uid,
      });
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(state.familyMembers.any((m) => m.id == parentUid), isFalse);

      state.dispose();
    });

    test(
      'generatePairingCode does not set myPairingCode when backend POST fails',
      () async {
        final store = FakeBackendStore();
        const uid = 'PairFailUid123456789012345678';
        final api = _CountingBackendApi(
          store: store,
          actingUid: uid,
          actingEmail: 'p@example.com',
          failPairingPost: true,
        );
        final state = AppState(
          authService: AuthService(
            apiClient: api,
            secureStorage: _MemorySecureStorage(),
          ),
          apiClient: api,
          realtimeService: store.realtime,
          secureStorage: _MemorySecureStorage(),
          sosAudioService: SosAudioService(backend: _SilentAudioHardware()),
        );
        await state.signInWithTestAccount(
          uid: uid,
          email: 'p@example.com',
          displayName: 'User',
        );

        await expectLater(
          state.generatePairingCode(),
          throwsA(isA<StateError>()),
        );
        expect(state.myPairingCode, isNull);
        state.dispose();
      },
    );

    testWidgets(
      'MemberDetailScreen opens device details and disconnect dialog without premature pop',
      (tester) async {
        final state = AppState(
          sosAudioService: SosAudioService(backend: _SilentAudioHardware()),
        );
        const memberUid = 'PeerMemberDetailUid1234567890';
        state.addFamilyMember(
          name: 'Minh Anh',
          relation: 'Em',
          uid: memberUid,
          email: 'ma@example.com',
          status: MemberConnectionStatus.accepted,
        );
        final member = state.findMemberById(memberUid)!;

        await tester.pumpWidget(
          AppScope(
            state: state,
            child: MaterialApp(
              home: Scaffold(
                body: Builder(
                  builder: (context) => ElevatedButton(
                    onPressed: () => Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (_) => MemberDetailScreen(member: member),
                      ),
                    ),
                    child: const Text('Chi tiết'),
                  ),
                ),
              ),
            ),
          ),
        );

        await tester.tap(find.text('Chi tiết'));
        await tester.pumpAndSettle();

        await tester.ensureVisible(find.text('Thông tin thiết bị'));
        await tester.tap(find.text('Thông tin thiết bị'));
        await tester.pumpAndSettle();

        expect(find.byType(CupertinoAlertDialog), findsOneWidget);
        await tester.tap(find.text('Đóng'));
        await tester.pumpAndSettle();

        // Vẫn đang ở MemberDetailScreen (không bị pop sớm)
        expect(find.text('Thông tin thành viên'), findsOneWidget);

        await tester.ensureVisible(find.text('Ngắt kết nối bảo mật'));
        await tester.tap(find.text('Ngắt kết nối bảo mật'));
        await tester.pumpAndSettle();

        expect(find.text('Ngắt kết nối thành viên'), findsOneWidget);
        await tester.tap(find.text('Xác nhận xóa'));
        await tester.pumpAndSettle();

        // Chỉ pop sau khi xóa thành công
        expect(find.text('Thông tin thành viên'), findsNothing);
        expect(find.text('Chi tiết'), findsOneWidget);

        state.dispose();
      },
    );
  });

  group('Part 6 — CallScreen receiver display, Semantics & active chat preview update', () {
    testWidgets(
      'CallScreen shows receiverName for outgoing call and Semantics on controls',
      (tester) async {
        final semHandle = tester.ensureSemantics();
        final state = AppState(
          sosAudioService: SosAudioService(backend: _SilentAudioHardware()),
        );
        final session = CallSession(
          callId: 'call-r2-test-1',
          callerUid: 'callerUid123456789012345',
          callerName: 'Tôi (Người gọi)',
          receiverUid: 'receiverUid1234567890123',
          receiverName: 'Mẹ Yêu',
          createdAt: DateTime.now(),
        );

        await tester.pumpWidget(
          AppScope(
            state: state,
            child: MaterialApp(
              home: CallScreen(session: session, isIncoming: false),
            ),
          ),
        );
        await tester.pump();

        expect(find.text('Mẹ Yêu'), findsOneWidget);
        expect(find.text('Tôi (Người gọi)'), findsNothing);
        expect(find.bySemanticsLabel('Kết thúc'), findsOneWidget);

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: IncomingCallBanner(
                session: session,
                onAccept: () {},
                onReject: () {},
              ),
            ),
          ),
        );
        await tester.pump();
        expect(find.bySemanticsLabel('Nhận cuộc gọi'), findsOneWidget);
        expect(find.bySemanticsLabel('Từ chối'), findsOneWidget);

        semHandle.dispose();
        state.dispose();
      },
    );

    test('chat preview updates with createdAt even while activeChatPeerUid is open', () async {
      final store = FakeBackendStore();
      final crypto = CryptoService();
      const uidA = 'AliceChatPreviewUid123456789';
      const uidB = 'BobChatPreviewUid09876543210';
      final sA = _MemorySecureStorage();
      final sB = _MemorySecureStorage();
      final apiA = store.clientFor(uid: uidA, email: 'ca@example.com');
      final apiB = store.clientFor(uid: uidB, email: 'cb@example.com');

      final alice = AppState(
        authService: AuthService(
          apiClient: apiA,
          cryptoService: crypto,
          secureStorage: sA,
        ),
        cryptoService: crypto,
        apiClient: apiA,
        realtimeService: store.realtime,
        secureStorage: sA,
        sosAudioService: SosAudioService(backend: _SilentAudioHardware()),
      );
      final bob = AppState(
        authService: AuthService(
          apiClient: apiB,
          cryptoService: crypto,
          secureStorage: sB,
        ),
        cryptoService: crypto,
        apiClient: apiB,
        realtimeService: store.realtime,
        secureStorage: sB,
        sosAudioService: SosAudioService(backend: _SilentAudioHardware()),
      );

      await alice.signInWithTestAccount(
        uid: uidA,
        email: 'ca@example.com',
        displayName: 'Alice',
      );
      await bob.signInWithTestAccount(
        uid: uidB,
        email: 'cb@example.com',
        displayName: 'Bob',
      );
      alice.addFamilyMember(
        name: 'Bob',
        relation: 'Người thân',
        uid: uidB,
        email: 'cb@example.com',
        status: MemberConnectionStatus.accepted,
      );
      bob.addFamilyMember(
        name: 'Alice',
        relation: 'Người thân',
        uid: uidA,
        email: 'ca@example.com',
        status: MemberConnectionStatus.accepted,
      );

      // Bob đang mở phòng chat với Alice
      bob.setActiveChatPeerUid(uidA);

      final chatId = AppState.buildChatRoomId(
        myUid: uidA,
        peerUid: uidB,
        myEmail: 'ca@example.com',
        peerEmail: 'cb@example.com',
      );
      final key = await alice.resolveChatKeyForPeer(
        peerUid: uidB,
        chatId: chatId,
      );
      final enc = await crypto.encryptTextMessage('Đang về nhà rồi ạ', key);
      final sentAt = DateTime(2026, 12, 15, 14, 25);

      store.realtime.emit('chat:message', <String, dynamic>{
        'id': 'msg-preview-1',
        'chatId': chatId,
        'senderUid': uidA,
        'senderEmail': 'ca@example.com',
        'ciphertextBase64': enc.ciphertextBase64,
        'nonceBase64': enc.nonceBase64,
        'macBase64': enc.macBase64,
        'type': 'text',
        'createdAt': sentAt.toIso8601String(),
      });

      for (var i = 0; i < 30 && bob.getChatPreview(uidA) == null; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 30));
      }

      final preview = bob.getChatPreview(uidA);
      expect(preview, isNotNull);
      expect(preview!.lastMessageText, 'Đang về nhà rồi ạ');
      expect(preview.unreadCount, 0);
      expect(preview.timestamp.hour, 14);
      expect(preview.timestamp.minute, 25);
      expect(bob.activeChatNotification, isNull);

      alice.dispose();
      bob.dispose();
    });
  });

  group('Part 8 — SecurityScreen Biometric/PIN + KeyBackup + Profile Device Info + Gate', () {
    testWidgets(
      'SecurityScreen exposes Biometric/PIN + E2EE KeyBackup v2 and ProfileScreen shows real device info',
      (tester) async {
        final storage = _MemorySecureStorage();
        final state = AppState(
          secureStorage: storage,
          biometricService: BiometricService(secureStorage: storage),
          sosAudioService: SosAudioService(backend: _SilentAudioHardware()),
        );
        expect(state.sensitiveDataLockEnabled, isFalse);

        await tester.pumpWidget(
          AppScope(
            state: state,
            child: const MaterialApp(home: ProfileScreen()),
          ),
        );
        await tester.pump();

        expect(find.text('Thông tin thiết bị không khả dụng'), findsNothing);
        expect(find.text('Thiết bị liên kết'), findsOneWidget);

        await tester.tap(find.text('Bảo mật'));
        await tester.pumpAndSettle();

        expect(find.text('Khóa sinh trắc học & PIN 6 số'), findsOneWidget);
        expect(find.text('Sao lưu khóa E2EE v2'), findsOneWidget);
        expect(find.text('Khôi phục khóa E2EE từ mật mã'), findsOneWidget);

        state.dispose();
      },
    );

    testWidgets(
      'SensitiveAccessGate locks CircleScreen, ChatListScreen & AuditLogScreen only when enabled and unlocks with PIN',
      (tester) async {
        final storage = _MemorySecureStorage();
        final state = AppState(
          secureStorage: storage,
          biometricService: BiometricService(secureStorage: storage),
          sosAudioService: SosAudioService(backend: _SilentAudioHardware()),
        );
        await state.biometricService.registerPin('123456');
        await state.biometricService.lock();
        state.setSensitiveDataLock(true);

        for (final screen in const <Widget>[
          CircleScreen(),
          ChatListScreen(),
          AuditLogScreen(),
        ]) {
          await state.biometricService.lock();
          await tester.pumpWidget(
            AppScope(
              state: state,
              child: MaterialApp(home: screen),
            ),
          );
          await tester.pumpAndSettle();
          expect(find.byKey(sensitiveAccessGateLockKey), findsOneWidget);
        }

        // Nhập PIN 123456 để mở khóa
        await tester.enterText(find.byKey(sensitivePinInputKey), '123456');
        await tester.tap(find.byKey(sensitivePinUnlockButtonKey));
        await tester.pumpAndSettle();

        expect(find.byKey(sensitiveAccessGateLockKey), findsNothing);
        expect(state.isSensitiveSessionUnlocked, isTrue);

        state.dispose();
      },
    );

    test(
      'sensitiveDataLockEnabled persists across AppState re-instantiation',
      () async {
        final sharedStorage = _MemorySecureStorage();
        final state1 = AppState(
          secureStorage: sharedStorage,
          biometricService: BiometricService(secureStorage: sharedStorage),
          sosAudioService: SosAudioService(backend: _SilentAudioHardware()),
        );
        await state1.loadSensitiveDataLockSetting();
        expect(state1.sensitiveDataLockEnabled, isFalse);

        await state1.setSensitiveDataLock(true);
        expect(state1.sensitiveDataLockEnabled, isTrue);
        state1.dispose();

        final state2 = AppState(
          secureStorage: sharedStorage,
          biometricService: BiometricService(secureStorage: sharedStorage),
          sosAudioService: SosAudioService(backend: _SilentAudioHardware()),
        );
        await state2.loadSensitiveDataLockSetting();
        expect(state2.sensitiveDataLockEnabled, isTrue);
        state2.dispose();
      },
    );

    testWidgets(
      'ChatListScreen handles startVoiceCall errors gracefully with SnackBar',
      (tester) async {
        final store = FakeBackendStore();
        const uid = 'CallerErrorUid12345678901234';
        const peerUid = 'CalleeErrorUid09876543210987';
        final failingApi = _FailingCallApi(
          store: store,
          actingUid: uid,
          actingEmail: 'errcall@example.com',
        );
        final state = AppState(
          authService: AuthService(
            apiClient: failingApi,
            secureStorage: _MemorySecureStorage(),
          ),
          apiClient: failingApi,
          realtimeService: store.realtime,
          secureStorage: _MemorySecureStorage(),
          sosAudioService: SosAudioService(backend: _SilentAudioHardware()),
        );
        await state.signInWithTestAccount(
          uid: uid,
          email: 'errcall@example.com',
          displayName: 'Caller',
        );
        state.addFamilyMember(
          name: 'Callee',
          relation: 'Con',
          uid: peerUid,
          email: 'callee@example.com',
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

        await tester.tap(find.text('Gọi thoại bảo mật'));
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);
        expect(
          find.textContaining('Không thể thực hiện cuộc gọi:'),
          findsOneWidget,
        );

        state.dispose();
      },
    );

    testWidgets(
      'SecurityScreen PIN setup dialog disposes controllers cleanly without crash',
      (tester) async {
        final storage = _MemorySecureStorage();
        final state = AppState(
          secureStorage: storage,
          biometricService: BiometricService(secureStorage: storage),
          sosAudioService: SosAudioService(backend: _SilentAudioHardware()),
        );

        await tester.pumpWidget(
          AppScope(
            state: state,
            child: const MaterialApp(home: SecurityScreen()),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.text('Thiết lập mã PIN 6 số'));
        await tester.pumpAndSettle();

        final fields = find.byType(TextField);
        expect(fields, findsNWidgets(2));
        await tester.enterText(fields.at(0), '123456');
        await tester.enterText(fields.at(1), '123456');
        await tester.tap(find.text('Lưu mã PIN'));

        for (var i = 0; i < 10; i++) {
          await tester.pump(const Duration(milliseconds: 50));
        }
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);
        expect(await state.biometricService.hasRegisteredPin(), isTrue);
        expect(find.textContaining('Đã lưu mã PIN 6 số'), findsOneWidget);

        state.dispose();
      },
    );

    testWidgets(
      'RadarSosFab does not reopen countdown while activateSos() is in-flight',
      (tester) async {
        final batteryCompleter = Completer<int?>();
        final state = AppState(
          secureStorage: _MemorySecureStorage(),
          sosAudioService: SosAudioService(backend: _SilentAudioHardware()),
          batteryLevelReader: () => batteryCompleter.future,
        );

        await tester.pumpWidget(
          AppScope(
            state: state,
            child: const MaterialApp(home: MainScreen()),
          ),
        );
        await tester.pump();

        await tester.tap(find.byKey(sosFabButtonKey));
        for (var i = 0; i < 6; i++) {
          await tester.pump(const Duration(milliseconds: 100));
        }
        expect(find.text('CHẾ ĐỘ KHẨN CẤP SẮP KÍCH HOẠT'), findsOneWidget);

        // Chờ đếm ngược 3 giây hoàn tất -> vào _triggerSos() đang await batteryCompleter
        for (var i = 0; i < 34; i++) {
          await tester.pump(const Duration(milliseconds: 100));
        }
        expect(find.text('CHẾ ĐỘ KHẨN CẤP SẮP KÍCH HOẠT'), findsNothing);

        // Trong lúc activateSos() chưa hoàn tất, chạm tiếp RadarSosFab không được mở lại countdown
        await tester.tap(find.byKey(sosFabButtonKey));
        for (var i = 0; i < 5; i++) {
          await tester.pump(const Duration(milliseconds: 100));
        }
        expect(find.text('CHẾ ĐỘ KHẨN CẤP SẮP KÍCH HOẠT'), findsNothing);

        batteryCompleter.complete(88);
        for (var i = 0; i < 6; i++) {
          await tester.pump(const Duration(milliseconds: 100));
        }
        expect(state.isSosActive, isTrue);

        state.dispose();
      },
    );
  });
}

class _FailingCallApi extends FakeBackendApiClient {
  _FailingCallApi({
    required super.store,
    required super.actingUid,
    super.actingEmail,
  });

  @override
  Future<Map<String, dynamic>> post(
    String path, [
    Map<String, dynamic>? body,
  ]) async {
    if (path == '/api/calls') {
      throw const BackendApiException(503, 'Call signaling unavailable');
    }
    return super.post(path, body);
  }
}
