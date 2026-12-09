import 'dart:convert';
import 'dart:typed_data';
import 'package:cryptography/cryptography.dart';
import 'package:flutter/material.dart';
import 'package:latlong2/latlong.dart';
import 'package:sos_safe_family/core/app_state.dart';
import 'package:sos_safe_family/data/models/sos_event.dart';
import 'package:sos_safe_family/data/services/auth_service.dart';
import 'package:sos_safe_family/data/services/call_service.dart';
import 'package:sos_safe_family/data/services/crypto_service.dart';
import 'package:sos_safe_family/data/services/tamper_detector.dart';

import 'e2e_contract_stubs.dart';
import 'fake_backend_client.dart';
import 'mock_services.dart';

/// Đại diện cho một thiết bị người dùng độc lập trong mô phỏng đa thiết bị E2E.
class TestDevice {
  final String uid;
  final String email;
  final String displayName;
  final FakeBackendStore backendStore;

  late final FakeBackendApiClient apiClient;
  late final FakeSecureStorageService secureStorage;
  late final FakeBiometricService biometricService;
  late final MockNativeSecurityService nativeSecurity;
  late final CryptoService crypto;
  late final TamperDetector tamperDetector;
  late final AuthService authService;
  late final CallService callService;
  late final AppState appState;

  SimpleKeyPair? keyPair;
  String? publicKeyBase64;
  final Map<String, Uint8List> pairwiseSharedKeys = {};

  TestDevice({
    required this.uid,
    required this.email,
    required this.displayName,
    required this.backendStore,
  }) {
    apiClient = backendStore.clientFor(uid: uid, email: email);
    secureStorage = FakeSecureStorageService();
    biometricService = FakeBiometricService(storage: secureStorage);
    nativeSecurity = MockNativeSecurityService();
    crypto = CryptoService();
    tamperDetector = TamperDetector();
    authService = AuthService(
      apiClient: apiClient,
      cryptoService: crypto,
      secureStorage: secureStorage,
    );
    callService = CallService(
      apiClient: apiClient,
      realtimeService: backendStore.realtime,
    );

    appState = AppState(
      cryptoService: crypto,
      biometricService: biometricService,
      tamperDetector: tamperDetector,
      authService: authService,
      callService: callService,
      apiClient: apiClient,
      realtimeService: backendStore.realtime,
    );
  }

  Future<void> initialize() async {
    keyPair = await crypto.generateKeyPairX25519();
    publicKeyBase64 = await crypto.exportPublicKey(keyPair!);

    await secureStorage.saveUserPublicKey(uid, publicKeyBase64!);
    final privBytes = await crypto.exportPrivateKey(keyPair!);
    await secureStorage.saveUserPrivateKey(uid, privBytes);

    await appState.signInWithTestAccount(
      uid: uid,
      email: email,
      displayName: displayName,
    );

    backendStore.users[uid] = <String, dynamic>{
      'uid': uid,
      'email': email,
      'displayName': displayName,
      'publicKey': publicKeyBase64,
      'updatedAt': DateTime.now().toIso8601String(),
    };
  }

  Future<Uint8List> establishSharedKeyWith(TestDevice peer) async {
    if (keyPair == null) {
      await initialize();
    }
    if (peer.keyPair == null) {
      await peer.initialize();
    }

    final peerPubKey = await crypto.importPublicKey(peer.publicKeyBase64!);
    final sharedSecret = await crypto.deriveSharedKey(
      myKeyPair: keyPair!,
      theirPublicKey: peerPubKey,
    );
    final rawKey = Uint8List.fromList(await sharedSecret.extractBytes());
    pairwiseSharedKeys[peer.uid] = rawKey;
    return rawKey;
  }

  Future<EncryptedPayload> encryptMessageTo(
    TestDevice peer,
    String plaintext,
  ) async {
    final sharedKey = pairwiseSharedKeys[peer.uid] ??
        await establishSharedKeyWith(peer);
    return crypto.encryptTextMessage(plaintext, sharedKey);
  }

  Future<String> decryptMessageFrom(
    TestDevice peer,
    EncryptedPayload payload,
  ) async {
    final sharedKey = pairwiseSharedKeys[peer.uid] ??
        await establishSharedKeyWith(peer);
    final decryptedBytes = await crypto.decryptMediaBytes(payload, sharedKey);
    return utf8.decode(decryptedBytes);
  }

  Future<SosEvent> activateSos({
    required double lat,
    required double lng,
    bool isMocked = false,
  }) async {
    return appState.activateSos(
      lat: lat,
      lng: lng,
      isMocked: isMocked,
      senderName: displayName,
    );
  }

  Future<void> resolveSos() async {
    await appState.resolveSos();
  }

  void addAcceptedCircleMember({
    required String memberUid,
    required String memberName,
    required String memberEmail,
    String? nickname,
    LatLng? location,
    int? battery,
    bool isMocked = false,
  }) {
    appState.addFamilyMember(
      uid: memberUid,
      name: memberName,
      relation: 'Gia đình',
      color: Colors.blueAccent,
      email: memberEmail,
      location: location ?? const LatLng(21.0285, 105.8542),
      status: MemberConnectionStatus.accepted,
    );
  }

  Future<void> setNickname(String memberUid, String nickname) async {
    await appState.setMemberNickname(memberUid, nickname);
  }

  void dispose() {
    appState.dispose();
  }
}

/// Môi trường kiểm thử đa thiết bị (Harness) cho các kịch bản E2E Tiers 1-4.
class E2ETestHarness {
  late final FakeBackendStore backendStore;
  late final TestDevice alice;
  late final TestDevice bob;
  late final TestDevice carol;

  final DefaultAiRiskAnalysisService aiRiskService =
      const DefaultAiRiskAnalysisService();
  final DefaultJourneyStreamService journeyService =
      DefaultJourneyStreamService();

  Future<void> setUp() async {
    backendStore = FakeBackendStore();

    alice = TestDevice(
      uid: 'aliceUid100000000001',
      email: 'alice@family.vn',
      displayName: 'Alice Pham',
      backendStore: backendStore,
    );

    bob = TestDevice(
      uid: 'bobUid20000000000002',
      email: 'bob@family.vn',
      displayName: 'Bob Pham',
      backendStore: backendStore,
    );

    carol = TestDevice(
      uid: 'carolUid300000000003',
      email: 'carol@family.vn',
      displayName: 'Carol Pham',
      backendStore: backendStore,
    );

    await Future.wait([
      alice.initialize(),
      bob.initialize(),
      carol.initialize(),
    ]);
  }

  Future<void> establishFamilyCircle() async {
    await Future.wait([
      alice.establishSharedKeyWith(bob),
      alice.establishSharedKeyWith(carol),
      bob.establishSharedKeyWith(alice),
      bob.establishSharedKeyWith(carol),
      carol.establishSharedKeyWith(alice),
      carol.establishSharedKeyWith(bob),
    ]);

    backendStore.addBidirectionalCircle(alice.uid, bob.uid);
    backendStore.addBidirectionalCircle(alice.uid, carol.uid);
    backendStore.addBidirectionalCircle(bob.uid, carol.uid);

    alice.addAcceptedCircleMember(
      memberUid: bob.uid,
      memberName: bob.displayName,
      memberEmail: bob.email,
      nickname: 'Bố',
      location: const LatLng(21.0285, 105.8542),
      battery: 90,
    );
    alice.addAcceptedCircleMember(
      memberUid: carol.uid,
      memberName: carol.displayName,
      memberEmail: carol.email,
      nickname: 'Con Gái',
      location: const LatLng(21.0310, 105.8500),
      battery: 75,
    );

    bob.addAcceptedCircleMember(
      memberUid: alice.uid,
      memberName: alice.displayName,
      memberEmail: alice.email,
      nickname: 'Mẹ',
      location: const LatLng(21.0285, 105.8542),
      battery: 85,
    );
    bob.addAcceptedCircleMember(
      memberUid: carol.uid,
      memberName: carol.displayName,
      memberEmail: carol.email,
      nickname: 'Carol',
      location: const LatLng(21.0310, 105.8500),
      battery: 75,
    );

    carol.addAcceptedCircleMember(
      memberUid: alice.uid,
      memberName: alice.displayName,
      memberEmail: alice.email,
      nickname: 'Mẹ',
      location: const LatLng(21.0285, 105.8542),
      battery: 85,
    );
    carol.addAcceptedCircleMember(
      memberUid: bob.uid,
      memberName: bob.displayName,
      memberEmail: bob.email,
      nickname: 'Bố',
      location: const LatLng(21.0285, 105.8542),
      battery: 90,
    );
  }

  void dispose() {
    alice.dispose();
    bob.dispose();
    carol.dispose();
  }
}
